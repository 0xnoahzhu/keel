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
    }

    /// How far a shadow reaches beyond its card.
    static let shadowReach: CGFloat = 84

    /// The outline of a card in one line, so that no seam shows where the arrow stands.
    public static func outline(_ card: CGRect, radius: CGFloat, arrow: Arrow? = nil) -> NSBezierPath {
        guard let arrow else { return NSBezierPath(roundedRect: card, xRadius: radius, yRadius: radius) }
        // Drawn with the arrow on top and turned to its side afterwards.
        let isUpright = arrow.side == .top || arrow.side == .bottom
        let box = isUpright ? card : CGRect(x: card.minY, y: card.minX, width: card.height, height: card.width)
        let half = KeelMetrics.popoverArrowWidth * 0.5, high = KeelMetrics.popoverArrowHeight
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

/// What a popover, a menu, a question or a sheet lies on: the shadow, the blur of the glass and the fill with its edges.
/// It takes no clicks; the view that holds it stays the one that is hit.
public final class KeelLayerSurfaceView: NSView {
    private let shadowView = KeelPaintView()
    private let effectView = NSVisualEffectView()
    private let paint = KeelPaintView()
    /// Nil for a sheet, which is opaque.
    private let kind: KeelGlassKind?
    private var card = CGRect.zero
    private var radius: CGFloat = 0
    private var arrow: KeelLayerCard.Arrow?
    private var theme: KeelTheme

    public init(kind: KeelGlassKind?, theme: KeelTheme) {
        self.kind = kind
        self.theme = theme
        super.init(frame: .zero)
        effectView.blendingMode = .withinWindow
        shadowView.onDraw = { [weak self] _ in
            guard let self else { return }
            let outline = KeelLayerCard.outline(card, radius: radius, arrow: arrow)
            outline.transform(using: AffineTransform(translationByX: -shadowView.frame.minX, byY: -shadowView.frame.minY))
            KeelLayerCard.drawShadow(of: outline, kind: self.kind)
        }
        paint.onDraw = { [weak self] _ in self?.drawCard() }
        for view in [shadowView, effectView, paint] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Lays the surface out behind `card`, which is measured in the bounds of the view that holds it.
    public func place(in bounds: CGRect, card: CGRect, radius: CGFloat, arrow: KeelLayerCard.Arrow? = nil, theme: KeelTheme) {
        let isSame = frame == bounds && self.card == card && self.radius == radius && self.arrow == arrow && self.theme == theme
            && effectView.isHidden == usesPlainFill
        guard !isSame else { return }
        self.card = card
        self.radius = radius
        self.arrow = arrow
        self.theme = theme
        frame = bounds
        shadowView.frame = card.insetBy(dx: -KeelLayerCard.shadowReach, dy: -KeelLayerCard.shadowReach)
        paint.frame = CGRect(origin: .zero, size: bounds.size)
        effectView.frame = paint.frame
        effectView.isHidden = usesPlainFill
        if let kind, !usesPlainFill {
            effectView.material = theme.visualEffectMaterial(for: kind)
            // Menus, popovers and questions never dim with the window.
            effectView.state = .active
            effectView.maskImage = NSImage(size: bounds.size, flipped: true) { _ in
                NSColor.black.setFill()
                KeelLayerCard.outline(card, radius: radius, arrow: arrow).fill()
                return true
            }
        }
        shadowView.needsDisplay = true
        paint.needsDisplay = true
    }

    private var usesPlainFill: Bool {
        kind == nil || window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency || theme.increaseContrast
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        effectView.isHidden = usesPlainFill
        superview?.needsLayout = true
    }

    private func drawCard() {
        let outline = KeelLayerCard.outline(card, radius: radius, arrow: arrow)
        guard let kind else {
            KeelLayerCard.drawSheet(outline, theme: theme)
            return
        }
        effectView.isHidden = usesPlainFill
        theme.glassFill(for: kind, isOffscreen: usesPlainFill).setFill()
        outline.fill()
        KeelLayerCard.drawEdges(card, radius: radius, arrow: arrow, theme: theme)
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
