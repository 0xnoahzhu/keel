import AppKit

/// The card of whatever lies above the page: its outline with the arrow of a popover, its shadow and its edges.
///
/// A view that covers the whole window draws its card with `draw`. A popover, a menu and a question put a `KeelLayerSurfaceView`
/// below their content instead, which adds the blur of the glass.
public enum KeelLayerCard {
    public struct Arrow: Sendable, Hashable {
        public var side: KeelPopoverSide
        /// The tip, measured along the side it stands on.
        public var center: CGFloat

        public init(side: KeelPopoverSide, center: CGFloat) {
            self.side = side
            self.center = center
        }

        /// Half the base width of the arrow as drawn by `KeelLayerCard.outline`.
        public static var halfBase: CGFloat { KeelMetrics.popoverArrowWidth * 0.5 }

        /// Smallest distance from either corner to the arrow tip so the arrow's base begins where the round corner ends
        /// (`radius + halfBase`), derived from `KeelLayerCard.outline`.
        public static func minimumCornerInset(
            forSideLength sideLength: CGFloat,
            cardSize: CGSize? = nil,
            radius: CGFloat = KeelMetrics.popoverCornerRadius
        ) -> CGFloat {
            let effectiveRadius: CGFloat
            if let cardSize {
                effectiveRadius = min(radius, min(cardSize.width, cardSize.height) * 0.5)
            } else {
                effectiveRadius = min(radius, sideLength * 0.5)
            }
            return min(effectiveRadius + halfBase, sideLength * 0.5)
        }
    }

    /// How far a shadow reaches beyond its card.
    static let shadowReach: CGFloat = 84

    /// The outline of a card in one line, so that no seam shows where the arrow stands.
    public static func outline(
        _ card: CGRect,
        radius: CGFloat,
        arrow: Arrow? = nil,
        arrowHeight: CGFloat = KeelMetrics.popoverArrowHeight
    ) -> NSBezierPath {
        guard let arrow else { return NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius) }
        // Drawn with the arrow on top and turned to its side afterwards.
        let isUpright = arrow.side == .top || arrow.side == .bottom
        let box = isUpright ? card : CGRect(x: card.minY, y: card.minX, width: card.height, height: card.width)
        let half = KeelMetrics.popoverArrowWidth * 0.5, high = arrowHeight
        let r = min(radius, min(box.width, box.height) * 0.5)
        let start = isUpright ? card.minX : card.minY
        let least = min(half + 2.5, box.width * 0.5)
        let tip = min(box.maxX - least, max(box.minX + least, start + arrow.center))
        // An arrow near a corner grows out of its curve: there the curve ends early, `leaves` degrees before it is level.
        func leaves(at room: CGFloat) -> CGFloat {
            r > 0 && room < r ? 90 - acos(min(1, (r - max(room, r * 0.3)) / r)) * 180 / .pi : 0
        }
        let leaveLeft = leaves(at: tip - half - box.minX), leaveRight = leaves(at: box.maxX - tip - half)
        let path = NSBezierPath()
        path.appendArc(withCenter: CGPoint(x: box.minX + r, y: box.minY + r), radius: r, startAngle: 180, endAngle: 270 - leaveLeft)
        if leaveLeft == 0 { path.line(to: CGPoint(x: tip - half, y: box.minY)) }
        let (left, slope) = (path.currentPoint, leaveLeft * .pi / 180)
        path.curve(
            to: CGPoint(x: tip, y: box.minY - high),
            controlPoint1: leaveLeft == 0 ? CGPoint(x: tip - 6, y: box.minY) : CGPoint(x: left.x + 5 * cos(slope), y: left.y - 5 * sin(slope)),
            controlPoint2: CGPoint(x: tip - 3.5, y: box.minY - high)
        )
        let turn = leaveRight * .pi / 180
        let right = leaveRight == 0
            ? CGPoint(x: tip + half, y: box.minY)
            : CGPoint(x: box.maxX - r + r * sin(turn), y: box.minY + r - r * cos(turn))
        path.curve(
            to: right,
            controlPoint1: CGPoint(x: tip + 3.5, y: box.minY - high),
            controlPoint2: leaveRight == 0 ? CGPoint(x: tip + 6, y: box.minY) : CGPoint(x: right.x - 5 * cos(turn), y: right.y - 5 * sin(turn))
        )
        path.appendArc(withCenter: CGPoint(x: box.maxX - r, y: box.minY + r), radius: r, startAngle: 270 + leaveRight, endAngle: 360)
        path.appendArc(withCenter: CGPoint(x: box.maxX - r, y: box.maxY - r), radius: r, startAngle: 0, endAngle: 90)
        path.appendArc(withCenter: CGPoint(x: box.minX + r, y: box.maxY - r), radius: r, startAngle: 90, endAngle: 180)
        path.close()
        switch arrow.side {
        case .top:
            break
        case .bottom:
            path.transform(using: AffineTransform(m11: 1, m12: 0, m21: 0, m22: -1, tX: 0, tY: card.minY + card.maxY))
        case .left:
            path.transform(using: AffineTransform(m11: 0, m12: 1, m21: 1, m22: 0, tX: 0, tY: 0))
        case .right:
            path.transform(using: AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: card.minX + card.maxX, tY: 0))
        }
        return path
    }

    /// The shadow around a card. Nothing of it lies below the card, which may be glass.
    static func drawShadow(of outline: NSBezierPath, kind: KeelGlassKind?) {
        guard let context = NSGraphicsContext.current else { return }
        let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        clipOutside(outline)
        let shadow = NSShadow()
        if kind == nil {
            shadow.shadowColor = .black.withAlphaComponent(isDark ? 0.5 : 0.24)
            shadow.shadowBlurRadius = 60
            shadow.shadowOffset = NSSize(width: 0, height: -22)
        } else {
            shadow.shadowColor = .black.withAlphaComponent(isDark ? 0.24 : 0.18)
            shadow.shadowBlurRadius = 33
            shadow.shadowOffset = NSSize(width: 0, height: -10)
        }
        shadow.set()
        NSColor.black.setFill()
        outline.fill()
    }

    private static func clipOutside(_ outline: NSBezierPath) {
        let outside = NSBezierPath(rect: outline.bounds.insetBy(dx: -shadowReach, dy: -shadowReach))
        outside.append(outline)
        outside.windingRule = .evenOdd
        outside.addClip()
    }

    /// The dark hairline outside a glass card and the light on its upper and lower rim.
    static func drawEdges(_ card: CGRect, radius: CGFloat, arrow: Arrow? = nil, theme: KeelTheme) {
        guard let context = NSGraphicsContext.current else { return }
        let outline = outline(card, radius: radius, arrow: arrow)
        if theme.increaseContrast || theme.showBorders {
            context.saveGraphicsState()
            outline.addClip()
            outline.lineWidth = 2
            theme.glassBorderRing.setStroke()
            outline.stroke()
            context.restoreGraphicsState()
            if theme.increaseContrast { return }
        }
        context.saveGraphicsState()
        clipOutside(outline)
        outline.lineWidth = 1
        (theme.showBorders ? NSColor.black.withAlphaComponent(0.17) : theme.glassBorderRing).setStroke()
        outline.stroke()
        context.restoreGraphicsState()

        drawRims(card, radius: radius, color: theme.glassTopRim)
    }

    /// Light along the upper and the lower rim.
    static func drawRims(_ card: CGRect, radius: CGFloat, color: NSColor) {
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius).addClip()
        color.setFill()
        for shift: CGFloat in [0.5, 1, -0.5, -1] {
            // What a card that is moved by `shift` leaves free of this one is a crescent along its rim.
            let crescent = NSBezierPath(rect: card.insetBy(dx: -4, dy: -4))
            crescent.append(NSBezierPath(roundedRect: card.offsetBy(dx: 0, dy: shift), xRadius: radius, yRadius: radius))
            crescent.windingRule = .evenOdd
            crescent.fill()
        }
        context.restoreGraphicsState()
    }

    /// All that `draw` makes of a card: nothing of its shadow lies outside.
    public static func reach(of card: CGRect) -> CGRect { card.insetBy(dx: -shadowReach, dy: -shadowReach) }

    /// Draws a card with its shadow in a view that covers the window: opaque with `kind` nil (a sheet), else the plain tone of the glass.
    public static func draw(_ card: CGRect, radius: CGFloat, kind: KeelGlassKind? = nil, theme: KeelTheme) {
        let outline = outline(card, radius: radius)
        drawShadow(of: outline, kind: kind)
        guard let kind else {
            drawSheet(outline, theme: theme)
            return
        }
        theme.glassFill(for: kind, isOffscreen: true).setFill()
        outline.fill()
        drawEdges(card, radius: radius, theme: theme)
    }

    fileprivate static func drawSheet(_ outline: NSBezierPath, theme: KeelTheme) {
        theme.panel.setFill()
        outline.fill()
        NSGraphicsContext.current?.saveGraphicsState()
        clipOutside(outline)
        outline.lineWidth = 1
        theme.sheetEdge.setStroke()
        outline.stroke()
        NSGraphicsContext.current?.restoreGraphicsState()
    }
}

/// What a popover, a menu, a question or a sheet lies on: real Liquid Glass (`NSGlassEffectView`, with a small melted arrow piece
/// in an `NSGlassEffectContainerView` for arrowed popovers), or the opaque sheet / plain fallback where there can be no glass.
/// It takes no clicks; the view that holds it stays the one that is hit.
public final class KeelLayerSurfaceView: NSView {
    private static let arrowDotDiameter: CGFloat = 12
    private static let arrowDotReach: CGFloat = 8
    private static let meltSpacing: CGFloat = 24
    private static let meltPad: CGFloat = 24

    private let shadowView = KeelPaintView()
    private let paint = KeelPaintView()
    private let cardGlass = NSGlassEffectView()
    private var arrowGlass: NSGlassEffectView?
    private var meltContainer: NSGlassEffectContainerView?
    private var meltInner: KeelFlippedView?

    /// Nil for a sheet, which is opaque.
    private let kind: KeelGlassKind?
    private var card = CGRect.zero
    private var radius: CGFloat = 0
    private var arrow: KeelLayerCard.Arrow?
    private var theme: KeelTheme
    private var lastWasPlain = true
    private var lastUsedVeil = false
    private weak var observedWindow: NSWindow?

    public init(kind: KeelGlassKind?, theme: KeelTheme) {
        self.kind = kind
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        cardGlass.effectIsInteractive = false
        shadowView.onDraw = { [weak self] _ in
            guard let self else { return }
            let outline = KeelLayerCard.outline(card, radius: radius, arrow: arrow)
            outline.transform(using: AffineTransform(translationByX: -shadowView.frame.minX, byY: -shadowView.frame.minY))
            KeelLayerCard.drawShadow(of: outline, kind: self.kind)
        }
        paint.onDraw = { [weak self] _ in self?.drawPaint() }
        addSubview(shadowView)
        addSubview(paint)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public func hitTest(_ point: NSPoint) -> NSView? { nil }
    override public func accessibilityChildren() -> [Any]? { [] }

    /// Whether a plain fill stands here in place of real Liquid Glass.
    public var isPlain: Bool {
        kind == nil || window == nil || OffscreenRenderer.isRenderingOffscreen || theme.isGlassPlain
    }

    /// Lays the surface out behind `card`, which is measured in the bounds of the view that holds it.
    public func place(in bounds: CGRect, card: CGRect, radius: CGFloat, arrow: KeelLayerCard.Arrow? = nil, theme: KeelTheme) {
        let plain = kind == nil || window == nil || OffscreenRenderer.isRenderingOffscreen || theme.isGlassPlain
        let veil = needsInactiveTintVeil
        let isSame = frame == bounds && self.card == card && self.radius == radius && self.arrow == arrow
            && self.theme == theme && lastWasPlain == plain && lastUsedVeil == veil
        guard !isSame else { return }
        self.card = card
        self.radius = radius
        self.arrow = arrow
        self.theme = theme
        frame = bounds
        syncViews()
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if let old = observedWindow {
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: old)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: old)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeMainNotification, object: old)
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignMainNotification, object: old)
            observedWindow = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            observedWindow = window
            for name in [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.didBecomeMainNotification,
                NSWindow.didResignMainNotification
            ] {
                NotificationCenter.default.addObserver(self, selector: #selector(windowKeyStateChanged(_:)), name: name, object: window)
            }
        }
        syncViews()
        superview?.needsLayout = true
    }

    @objc private func windowKeyStateChanged(_ notification: Notification) {
        syncViews()
    }

    override public func layout() {
        super.layout()
        if lastWasPlain != isPlain || lastUsedVeil != needsInactiveTintVeil {
            syncViews()
        }
    }

    /// macOS 27 `NSGlassEffectView` ignores `tintColor` when its window lacks active appearance (such as a non-activating
    /// floating panel that can never become key, or a window behind another). When that holds, `paint` adds the same tint
    /// veil over the glass so text keeps >= 4.5:1 contrast.
    private var needsInactiveTintVeil: Bool {
        guard let window, kind != nil else { return false }
        return !window.canBecomeKey || (!window.isKeyWindow && !window.isMainWindow)
    }

    /// Dynamic glass tint calibrated with `CARenderer` so text maintains >= 4.5:1 contrast over bright charts, white, and transparent windows.
    public static func popoverGlassTint(for theme: KeelTheme) -> NSColor {
        let (darkAlpha, lightAlpha): (CGFloat, CGFloat) = switch theme.glassLevel {
        case .clear: (0.55, 0.55)
        case .default: (0.72, 0.80)
        case .tinted: (0.90, 0.92)
        }
        return NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastDarkAqua,
                .darkAqua,
                .accessibilityHighContrastAqua,
                .aqua
            ])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            return isDark
                ? KeelTheme.srgb(0x26, 0x26, 0x2E, alpha: darkAlpha)
                : KeelTheme.srgb(0xF6, 0xF6, 0xF6, alpha: lightAlpha)
        }
    }

    private var glassTintColor: NSColor? {
        guard kind != nil else { return nil }
        return Self.popoverGlassTint(for: theme)
    }

    private func arrowDotRect(for card: CGRect, arrow: KeelLayerCard.Arrow) -> CGRect {
        let d = Self.arrowDotDiameter
        let halfD = d * 0.5
        let reach = Self.arrowDotReach
        let halfArrow = KeelMetrics.popoverArrowWidth * 0.5
        switch arrow.side {
        case .top:
            let least = min(halfArrow + 2.5, card.width * 0.5)
            let cx = min(card.maxX - least, max(card.minX + least, card.minX + arrow.center))
            return CGRect(x: cx - halfD, y: card.minY - reach, width: d, height: d)
        case .bottom:
            let least = min(halfArrow + 2.5, card.width * 0.5)
            let cx = min(card.maxX - least, max(card.minX + least, card.minX + arrow.center))
            return CGRect(x: cx - halfD, y: card.maxY + reach - d, width: d, height: d)
        case .left:
            let least = min(halfArrow + 2.5, card.height * 0.5)
            let cy = min(card.maxY - least, max(card.minY + least, card.minY + arrow.center))
            return CGRect(x: card.minX - reach, y: cy - halfD, width: d, height: d)
        case .right:
            let least = min(halfArrow + 2.5, card.height * 0.5)
            let cy = min(card.maxY - least, max(card.minY + least, card.minY + arrow.center))
            return CGRect(x: card.maxX + reach - d, y: cy - halfD, width: d, height: d)
        }
    }

    private func paintBounds(for card: CGRect, arrow: KeelLayerCard.Arrow?) -> CGRect {
        var box = card
        if let arrow {
            let h = KeelMetrics.popoverArrowHeight
            switch arrow.side {
            case .top: box = CGRect(x: box.minX, y: box.minY - h, width: box.width, height: box.height + h)
            case .bottom: box = CGRect(x: box.minX, y: box.minY, width: box.width, height: box.height + h)
            case .left: box = CGRect(x: box.minX - h, y: box.minY, width: box.width + h, height: box.height)
            case .right: box = CGRect(x: box.minX, y: box.minY, width: box.width + h, height: box.height)
            }
        }
        return box.insetBy(dx: -4, dy: -4)
    }

    private func syncViews() {
        let plain = isPlain
        let veil = !plain && needsInactiveTintVeil
        lastWasPlain = plain
        lastUsedVeil = veil
        let hasSize = card.width > 0 && card.height > 0

        if plain || !hasSize {
            // Remove glass views rather than hiding: `cacheDisplay` draws hidden `NSGlassEffectView` as a flat block.
            cardGlass.removeFromSuperview()
            meltContainer?.removeFromSuperview()
            shadowView.isHidden = !hasSize
            paint.isHidden = !hasSize
            if hasSize {
                shadowView.frame = KeelLayerCard.reach(of: card)
                paint.frame = paintBounds(for: card, arrow: arrow)
                shadowView.needsDisplay = true
                paint.needsDisplay = true
            } else {
                shadowView.frame = .zero
                paint.frame = .zero
            }
            return
        }

        // Real Liquid Glass: NSGlassEffectView renders its own rim, refraction, and shadow.
        shadowView.isHidden = true
        shadowView.frame = .zero

        let tint = glassTintColor
        let clampedRadius = min(radius, min(card.width, card.height) * 0.5)
        cardGlass.cornerRadius = clampedRadius
        cardGlass.tintColor = tint

        if let arrow {
            let dotRect = arrowDotRect(for: card, arrow: arrow)
            let containerFrame = card.union(dotRect).insetBy(dx: -Self.meltPad, dy: -Self.meltPad)

            let container: NSGlassEffectContainerView
            let inner: KeelFlippedView
            let dot: NSGlassEffectView
            if let existingContainer = meltContainer, let existingInner = meltInner, let existingDot = arrowGlass {
                container = existingContainer
                inner = existingInner
                dot = existingDot
            } else {
                container = NSGlassEffectContainerView()
                container.spacing = Self.meltSpacing
                inner = KeelFlippedView()
                inner.wantsLayer = true
                container.contentView = inner
                dot = NSGlassEffectView()
                dot.effectIsInteractive = false
                dot.cornerRadius = Self.arrowDotDiameter * 0.5
                meltContainer = container
                meltInner = inner
                arrowGlass = dot
            }

            container.frame = containerFrame
            inner.frame = CGRect(origin: .zero, size: containerFrame.size)
            if cardGlass.superview !== inner {
                cardGlass.removeFromSuperview()
                inner.addSubview(cardGlass)
            }
            if dot.superview !== inner {
                dot.removeFromSuperview()
                inner.addSubview(dot)
            }
            cardGlass.frame = card.offsetBy(dx: -containerFrame.minX, dy: -containerFrame.minY)
            dot.frame = dotRect.offsetBy(dx: -containerFrame.minX, dy: -containerFrame.minY)
            dot.cornerRadius = Self.arrowDotDiameter * 0.5
            dot.tintColor = tint
            if container.superview !== self {
                addSubview(container, positioned: .below, relativeTo: paint)
            }
        } else {
            meltContainer?.removeFromSuperview()
            if cardGlass.superview !== self {
                cardGlass.removeFromSuperview()
                addSubview(cardGlass, positioned: .below, relativeTo: paint)
            }
            cardGlass.frame = card
        }

        if veil || theme.showBorders {
            paint.isHidden = false
            paint.frame = paintBounds(for: card, arrow: arrow)
            paint.needsDisplay = true
        } else {
            paint.isHidden = true
            paint.frame = .zero
        }
    }

    private func drawPaint() {
        let localCard = card.offsetBy(dx: -paint.frame.minX, dy: -paint.frame.minY)
        let outline = KeelLayerCard.outline(localCard, radius: radius, arrow: arrow)
        guard let kind else {
            KeelLayerCard.drawSheet(outline, theme: theme)
            return
        }
        if !isPlain {
            if needsInactiveTintVeil, let veilColor = glassTintColor {
                veilColor.setFill()
                KeelLayerCard.outline(localCard, radius: radius, arrow: arrow, arrowHeight: Self.arrowDotReach).fill()
            }
            if theme.showBorders {
                NSGraphicsContext.current?.saveGraphicsState()
                outline.addClip()
                outline.lineWidth = 2
                theme.glassBorderRing.setStroke()
                outline.stroke()
                NSGraphicsContext.current?.restoreGraphicsState()
            }
            return
        }
        theme.glassFill(for: kind, isOffscreen: true).setFill()
        outline.fill()
        KeelLayerCard.drawEdges(localCard, radius: radius, arrow: arrow, theme: theme)
    }
}

/// How layers open: a popover, a menu and a question grow out of the place they point at, a sheet comes down a little.
/// Nothing moves with Reduce Motion, in a picture, or when a refresh puts a new view in the place of an open one.
@MainActor
public enum KeelLayerMotion {
    private static let curve = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
    /// Kinds of layers that left a window in this turn of the main loop: what comes now is the same layer, made anew.
    private static var justLeft: Set<ObjectIdentifier> = []

    /// How many layers have moved while they opened; the movement itself is over before anybody can look at it.
    private(set) static var openings = 0

    /// To be called from `viewWillMove(toWindow:)`.
    static func noteLeaving(_ view: NSView) {
        guard view.window != nil else { return }
        let kind = ObjectIdentifier(type(of: view))
        justLeft.insert(kind)
        DispatchQueue.main.async { MainActor.assumeIsolated { _ = justLeft.remove(kind) } }
    }

    static func opensNow(_ view: NSView, theme: KeelTheme) -> Bool {
        guard let window = view.window, window.isVisible, !theme.reduceMotion, !OffscreenRenderer.isRenderingOffscreen else { return false }
        return !justLeft.contains(ObjectIdentifier(type(of: view)))
    }

    /// For a layer of the app that lies on a surface of its own: call it once, when it opens.
    public static func opens(_ view: NSView, from point: CGPoint, theme: KeelTheme) {
        if opensNow(view, theme: theme) { grow(view, from: point, theme: theme) }
    }

    /// `point` in the bounds of the view stays where it is while the view grows to its size.
    static func grow(_ view: NSView, from point: CGPoint, theme: KeelTheme) {
        move(view, around: point, scale: 0.94, by: 0, duration: theme.popoverAnimationDuration)
    }

    /// The card and what lies on it come down; the scrim stands there at once.
    static func comeDown(_ host: NSView, card: CGRect, theme: KeelTheme) {
        for view in host.subviews {
            let center = CGPoint(x: card.midX - view.frame.minX, y: card.midY - view.frame.minY)
            move(view, around: center, scale: 0.97, by: -18, duration: theme.sheetAnimationDuration)
        }
    }

    private static func move(_ view: NSView, around point: CGPoint, scale: CGFloat, by dy: CGFloat, duration: TimeInterval) {
        guard duration > 0 else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let anchor = CGPoint(x: layer.anchorPoint.x * layer.bounds.width, y: layer.anchorPoint.y * layer.bounds.height)
        let away = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
        var start = CATransform3DMakeTranslation(away.x * (1 - scale), away.y * (1 - scale) + dy, 0)
        start = CATransform3DScale(start, scale, scale, 1)
        let grow = CABasicAnimation(keyPath: "transform")
        grow.fromValue = NSValue(caTransform3D: start)
        grow.duration = duration
        grow.timingFunction = curve
        layer.add(grow, forKey: "keel.open")
        openings += 1
    }
}
