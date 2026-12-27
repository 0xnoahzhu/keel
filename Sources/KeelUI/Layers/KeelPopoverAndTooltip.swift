import AppKit
import KeelCore

// MARK: - Popover & Tooltip Window-Bounded Placement (`KU.place`)

/// Preferred or resolved side relative to an anchor rectangle (`keel-ui.js` `KU.place`).
public enum KeelPopoverSide: String, Sendable, Hashable, Codable {
    case bottom
    case top
    case right
    case left

    /// Direction the popover's triangular arrow points toward the anchor (`GLASS-KIT.md` R3).
    public var arrowDirection: KeelPopoverSide {
        switch self {
        case .bottom: return .top
        case .top: return .bottom
        case .right: return .left
        case .left: return .right
        }
    }
}

/// Cross-axis alignment of a placed popover or menu (`keel-ui.js` `KU.place`).
public enum KeelPopoverAlignment: String, Sendable, Hashable, Codable {
    case start
    case center
    case end
}

/// Resolved geometry returned by `KeelPlacement.place` keeping overlays inside window bounds.
public struct KeelPlacedGeometry: Sendable, Hashable {
    public let frame: CGRect
    public let side: KeelPopoverSide
    /// Cross-axis coordinate (inside `frame.bounds`) of the arrow tip center.
    public let arrowCenterOffset: CGFloat

    public init(frame: CGRect, side: KeelPopoverSide, arrowCenterOffset: CGFloat) {
        self.frame = frame
        self.side = side
        self.arrowCenterOffset = arrowCenterOffset
    }
}

/// Deterministic window-bounded anchor placement port of `keel-ui.js` `KU.place`.
public enum KeelPlacement {
    public static func place(
        anchor: OverlayAnchorRect,
        size: CGSize,
        preferredSide: KeelPopoverSide = .bottom,
        alignment: KeelPopoverAlignment = .center,
        gap: CGFloat = 11,
        bounds: CGRect = CGRect(x: 8, y: 28, width: 1424, height: 864),
        hasArrow: Bool = false
    ) -> KeelPlacedGeometry {
        place(
            anchor: CGRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
            size: size,
            preferredSide: preferredSide,
            alignment: alignment,
            gap: gap,
            bounds: bounds,
            hasArrow: hasArrow
        )
    }

    public static func place(
        anchor: CGRect,
        size: CGSize,
        preferredSide: KeelPopoverSide = .bottom,
        alignment: KeelPopoverAlignment = .center,
        gap: CGFloat = 11,
        bounds: CGRect = CGRect(x: 8, y: 28, width: 1424, height: 864),
        hasArrow: Bool = false
    ) -> KeelPlacedGeometry {
        let isVertical = (preferredSide == .top || preferredSide == .bottom)

        let m0 = isVertical ? anchor.minY : anchor.minX
        let mS = isVertical ? anchor.height : anchor.width
        let pS = isVertical ? size.height : size.width
        let bm = isVertical ? bounds.minY : bounds.minX
        let bS = isVertical ? bounds.height : bounds.width

        let c0 = isVertical ? anchor.minX : anchor.minY
        let cS = isVertical ? anchor.width : anchor.height
        let qS = isVertical ? size.width : size.height
        let bc = isVertical ? bounds.minX : bounds.minY
        let bQ = isVertical ? bounds.width : bounds.height

        let roomAfter = bm + bS - (m0 + mS + gap)
        let roomBefore = m0 - gap - bm
        var forward = (preferredSide == .bottom || preferredSide == .right)
        let wantedRoom = forward ? roomAfter : roomBefore
        let oppositeRoom = forward ? roomBefore : roomAfter
        if wantedRoom < pS && oppositeRoom > wantedRoom {
            forward.toggle()
        }

        func fit(_ value: CGFloat, lo: CGFloat, length: CGFloat, room: CGFloat) -> CGFloat {
            let hi = max(lo, floor(lo + room - length))
            return min(hi, max(lo, value.rounded()))
        }

        let mainCoord = fit(forward ? (m0 + mS + gap) : (m0 - gap - pS), lo: bm, length: pS, room: bS)
        let anchorMid = c0 + cS * 0.5

        var crossCoord: CGFloat
        switch alignment {
        case .center:
            crossCoord = anchorMid - qS * 0.5
        case .end:
            crossCoord = c0 + cS - qS
        case .start:
            crossCoord = c0
        }
        if alignment == .start && crossCoord + qS > bc + bQ && c0 + cS - qS >= bc {
            crossCoord = c0 + cS - qS
        } else if alignment == .end && crossCoord < bc && c0 + qS <= bc + bQ {
            crossCoord = c0
        }

        let pad: CGFloat
        if hasArrow {
            // The arrow tip stays at the middle of its control; the panel gives way so the arrow base starts where the round corner ends.
            pad = KeelLayerCard.Arrow.minimumCornerInset(forSideLength: qS, cardSize: size)
            let minCrossForArrow = anchorMid - (qS - pad)
            let maxCrossForArrow = anchorMid - pad
            if crossCoord < minCrossForArrow {
                crossCoord = ceil(minCrossForArrow)
            } else if crossCoord > maxCrossForArrow {
                crossCoord = floor(maxCrossForArrow)
            }
        } else {
            pad = min(isVertical ? 20 : 13.5, qS * 0.5)
        }
        crossCoord = fit(crossCoord, lo: bc, length: qS, room: bQ)

        let rawArrowOffset = anchorMid - crossCoord
        let clampedArrow = min(max(pad, rawArrowOffset), max(pad, qS - pad))

        let resolvedSide: KeelPopoverSide
        if isVertical {
            resolvedSide = forward ? .bottom : .top
        } else {
            resolvedSide = forward ? .right : .left
        }

        let x = isVertical ? crossCoord : mainCoord
        let y = isVertical ? mainCoord : crossCoord
        return KeelPlacedGeometry(
            frame: CGRect(x: x, y: y, width: size.width, height: size.height),
            side: resolvedSide,
            arrowCenterOffset: clampedArrow
        )
    }
}

// MARK: - Glass Popover View (`pop` + `pop-arrow`)

/// Anchored Liquid Glass popover with directional triangular arrow hosting standard content controls (`GLASS-KIT.md` R3, `LIQUID-GLASS-RULES.md` §8, `A13` item 5).
public final class KeelPopoverView: NSView, KeelThemeable, KeelGlassGround {
    public let contentView: NSView

    public var arrowDirection: KeelPopoverSide {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var arrowCenterOffset: CGFloat {
        didSet { needsLayout = true }
    }

    /// Without an arrow the card lies 6 below its button, as a menu does (the calendar of the time line).
    public let showsArrow: Bool

    private var arrowHeight: CGFloat { showsArrow ? KeelMetrics.popoverArrowHeight : 0 }

    public var contentInsets: NSEdgeInsets {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            contentView.applyKeelTheme(theme.onGlass)
            needsLayout = true
        }
    }

    public var onCancel: (() -> Void)?

    private let surface: KeelLayerSurfaceView
    private var hasToOpen = false

    public init(
        contentView: NSView,
        arrowDirection: KeelPopoverSide = .top,
        arrowCenterOffset: CGFloat = 48,
        contentInsets: NSEdgeInsets = NSEdgeInsets(top: 10, left: 8, bottom: 10, right: 8),
        showsArrow: Bool = true,
        leavesKeyboard: Bool = false,
        theme: KeelTheme = .default,
        onCancel: (() -> Void)? = nil
    ) {
        self.contentView = contentView
        self.arrowDirection = arrowDirection
        self.arrowCenterOffset = arrowCenterOffset
        self.contentInsets = contentInsets
        self.showsArrow = showsArrow
        self.theme = theme
        self.onCancel = onCancel
        self.surface = KeelLayerSurfaceView(kind: .popover, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        addSubview(surface)
        addSubview(contentView)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        // The matches below a field: the person goes on typing in it.
        if !leavesKeyboard { takesKeyboard() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    /// The distance between a button and the card of its popover; the tip of the arrow lies over the edge of the button.
    public static let usualGap: CGFloat = 6

    /// Positions this popover relative to `anchor` inside `bounds` (including its `9 pt` arrow protrusion).
    @discardableResult
    public func place(
        at anchor: CGRect,
        bodySize: CGSize,
        preferredSide: KeelPopoverSide = .bottom,
        alignment: KeelPopoverAlignment = .center,
        gap: CGFloat = usualGap,
        bounds: CGRect
    ) -> KeelPlacedGeometry {
        let arrowH = arrowHeight
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: bodySize,
            preferredSide: preferredSide,
            alignment: alignment,
            gap: gap,
            bounds: bounds,
            hasArrow: showsArrow
        )
        arrowDirection = placed.side.arrowDirection
        var expanded = placed.frame
        switch arrowDirection {
        case .top:
            expanded.origin.y -= arrowH
            expanded.size.height += arrowH
        case .bottom:
            expanded.size.height += arrowH
        case .left:
            expanded.origin.x -= arrowH
            expanded.size.width += arrowH
        case .right:
            expanded.size.width += arrowH
        }
        frame = expanded
        arrowCenterOffset = placed.arrowCenterOffset
        needsLayout = true
        needsDisplay = true
        return placed
    }

    private var cardBodyRect: CGRect {
        let a = arrowHeight
        switch arrowDirection {
        case .top:
            return CGRect(x: 0, y: a, width: bounds.width, height: max(0, bounds.height - a))
        case .bottom:
            return CGRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - a))
        case .left:
            return CGRect(x: a, y: 0, width: max(0, bounds.width - a), height: bounds.height)
        case .right:
            return CGRect(x: 0, y: 0, width: max(0, bounds.width - a), height: bounds.height)
        }
    }

    /// Whether a part of the content was built with the theme of the page, or was given it again by who holds the popover.
    private static func hasPageTheme(_ view: NSView) -> Bool {
        if let themeable = view as? any KeelThemeable, !themeable.theme.isOnGlass { return true }
        return view.subviews.contains(where: hasPageTheme)
    }

    override public func layout() {
        super.layout()
        if Self.hasPageTheme(contentView) { contentView.applyKeelTheme(theme.onGlass) }
        let body = cardBodyRect
        contentView.frame = CGRect(
            x: body.minX + contentInsets.left,
            y: body.minY + contentInsets.top,
            width: max(0, body.width - contentInsets.left - contentInsets.right),
            height: max(0, body.height - contentInsets.top - contentInsets.bottom)
        )
        let arrow = showsArrow ? KeelLayerCard.Arrow(side: arrowDirection, center: arrowCenterOffset) : nil
        surface.place(in: bounds, card: body, radius: KeelMetrics.popoverCornerRadius, arrow: arrow, theme: theme)
        if hasToOpen, bounds.width > 0 {
            hasToOpen = false
            KeelLayerMotion.grow(self, from: arrowTip, theme: theme)
        }
    }

    /// The point of the control that the popover belongs to, in its own bounds.
    public var arrowTipPoint: CGPoint { arrowTip }

    private var arrowTip: CGPoint {
        switch arrowDirection {
        case .top: CGPoint(x: arrowCenterOffset, y: 0)
        case .bottom: CGPoint(x: arrowCenterOffset, y: bounds.maxY)
        case .left: CGPoint(x: 0, y: arrowCenterOffset)
        case .right: CGPoint(x: bounds.maxX, y: arrowCenterOffset)
        }
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { KeelLayerMotion.noteLeaving(self) }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hasToOpen = KeelLayerMotion.opensNow(self, theme: theme)
        needsLayout = true
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            // Asked after the store, which hears the key too: Esc closes one thing.
            Task { @MainActor in onCancel?() }
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Convenience top-left-origin (`isFlipped == true`) container view for programmatic layout inside popovers and sheets.
open class KeelFlippedView: NSView {
    override open var isFlipped: Bool { true }
}

/// What lies below other layers of a window: the page below its toolbar and its preview panel, and all of them below the sheets,
/// questions and popovers.
///
/// AppKit offers a right click, another button and the wheel that a layer has no use for to the view that lies below it at that
/// place, and that view would open its menu through a sheet. Where something lies above this layer it answers itself, and does
/// nothing. So whatever is added above it later is covered too.
public final class KeelCoveredLayer: KeelFlippedView {
    /// Popovers lie above this layer: a right click beside one closes it, like every other click.
    public var closesPopovers = false

    private func layerAbove(at point: NSPoint) -> NSView? {
        guard let superview, let place = superview.subviews.firstIndex(of: self) else { return nil }
        return superview.subviews[(place + 1)...].last { !$0.isHidden && $0.hitTest(point) != nil }
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        layerAbove(at: point) == nil ? super.hitTest(point) : self
    }

    override public func rightMouseDown(with event: NSEvent) {
        guard closesPopovers, let superview else { return }
        let point = superview.convert(event.locationInWindow, from: nil)
        // Beside the card of a popover the layer itself is hit, and closes; on a sheet it does nothing.
        if let above = layerAbove(at: point), !(above is KeelMenuView), above.hitTest(point) === above { above.mouseDown(with: event) }
    }

    override public func otherMouseDown(with event: NSEvent) {}
    override public func scrollWheel(with event: NSEvent) {}
}

// MARK: - Tooltip View (`tip` / `TooltipOverlay`)

/// Compact wrapping tooltip / help tag (`chrome.css` `.cr-tip`, `TooltipOverlay`, `A13` item 5).
public final class KeelTooltipView: NSView, KeelThemeable {
    public var text: String {
        didSet {
            setAccessibilityLabel(text)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public init(text: String, theme: KeelTheme = .default) {
        self.text = text
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.helpTag)
        setAccessibilityLabel(text)
    }

    public convenience init(overlay: TooltipOverlay, bounds: CGRect, theme: KeelTheme = .default) {
        self.init(text: overlay.text, theme: theme)
        place(at: overlay.anchor, bounds: bounds)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    public func measuredSize(maxWidth: CGFloat = KeelMetrics.tooltipMaxWidth) -> CGSize {
        let attrs = KeelTypography.attributes(
            style: .subheadline,
            color: theme.text,
            lineBreakMode: .byWordWrapping
        )
        let innerMaxW = max(40, maxWidth - 14)
        let box = (Localizer.nonBreakingClock(text) as NSString).boundingRect(
            with: CGSize(width: innerMaxW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return CGSize(width: ceil(min(maxWidth, box.width + 14)), height: ceil(box.height + 6))
    }

    override public var intrinsicContentSize: NSSize {
        measuredSize()
    }

    @discardableResult
    public func place(at anchor: OverlayAnchorRect, bounds: CGRect) -> KeelPlacedGeometry {
        let size = measuredSize()
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: size,
            preferredSide: .bottom,
            alignment: .center,
            gap: 6,
            bounds: bounds
        )
        frame = placed.frame
        needsDisplay = true
        return placed
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let r = KeelMetrics.tooltipCornerRadius
        NSGraphicsContext.current?.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.tooltipFill)
        NSGraphicsContext.current?.restoreGraphicsState()
        KeelDrawing.strokeRoundedRect(rect.insetBy(dx: -0.5, dy: -0.5), radius: r + 0.5, lineWidth: 0.5, color: theme.text.withAlphaComponent(0.2))
        KeelTypography.drawWrapped(
            text,
            in: rect.insetBy(dx: 7, dy: 3),
            style: .subheadline,
            color: theme.text,
            alignment: .left
        )
    }
}
