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
        bounds: CGRect = CGRect(x: 8, y: 28, width: 1424, height: 864)
    ) -> KeelPlacedGeometry {
        place(
            anchor: CGRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
            size: size,
            preferredSide: preferredSide,
            alignment: alignment,
            gap: gap,
            bounds: bounds
        )
    }

    public static func place(
        anchor: CGRect,
        size: CGSize,
        preferredSide: KeelPopoverSide = .bottom,
        alignment: KeelPopoverAlignment = .center,
        gap: CGFloat = 11,
        bounds: CGRect = CGRect(x: 8, y: 28, width: 1424, height: 864)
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

        var crossCoord: CGFloat
        switch alignment {
        case .center:
            crossCoord = c0 + cS * 0.5 - qS * 0.5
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
        crossCoord = fit(crossCoord, lo: bc, length: qS, room: bQ)

        let rawArrowOffset = (c0 + cS * 0.5) - crossCoord
        let pad = min(22, qS * 0.5)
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
public final class KeelPopoverView: NSView, KeelThemeable {
    public let contentView: NSView

    public var arrowDirection: KeelPopoverSide {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var arrowCenterOffset: CGFloat {
        didSet { needsDisplay = true }
    }

    public var contentInsets: NSEdgeInsets {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            contentView.applyKeelTheme(theme)
            needsDisplay = true
        }
    }

    public var onCancel: (() -> Void)?

    public init(
        contentView: NSView,
        arrowDirection: KeelPopoverSide = .top,
        arrowCenterOffset: CGFloat = 48,
        contentInsets: NSEdgeInsets = NSEdgeInsets(top: 10, left: 8, bottom: 10, right: 8),
        theme: KeelTheme = .default,
        onCancel: (() -> Void)? = nil
    ) {
        self.contentView = contentView
        self.arrowDirection = arrowDirection
        self.arrowCenterOffset = arrowCenterOffset
        self.contentInsets = contentInsets
        self.theme = theme
        self.onCancel = onCancel
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(contentView)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        takesKeyboard()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    /// Positions this popover relative to `anchor` inside `bounds` (including its `9 pt` arrow protrusion).
    @discardableResult
    public func place(
        at anchor: CGRect,
        bodySize: CGSize,
        preferredSide: KeelPopoverSide = .bottom,
        alignment: KeelPopoverAlignment = .center,
        bounds: CGRect
    ) -> KeelPlacedGeometry {
        let arrowH = KeelMetrics.popoverArrowHeight
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: bodySize,
            preferredSide: preferredSide,
            alignment: alignment,
            gap: arrowH + 2,
            bounds: bounds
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
        let a = KeelMetrics.popoverArrowHeight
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

    override public func layout() {
        super.layout()
        let body = cardBodyRect
        contentView.frame = CGRect(
            x: body.minX + contentInsets.left,
            y: body.minY + contentInsets.top,
            width: max(0, body.width - contentInsets.left - contentInsets.right),
            height: max(0, body.height - contentInsets.top - contentInsets.bottom)
        )
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            // Asked after the store, which hears the key too: Esc closes one thing.
            Task { @MainActor in onCancel?() }
        } else {
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let body = cardBodyRect
        guard body.width > 0, body.height > 0 else { return }

        let fill = theme.glassFill(
            for: .popover,
            isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
        )
        let border = theme.glassBorderRing
        let r = KeelMetrics.popoverCornerRadius
        let aw = KeelMetrics.popoverArrowWidth * 0.5
        let ah = KeelMetrics.popoverArrowHeight

        KeelDrawing.fillRoundedRect(body, radius: r, color: fill)
        KeelDrawing.strokeRoundedRect(body, radius: r, lineWidth: 1.0, color: border)

        let arrowFillPath = NSBezierPath()
        let arrowEdgePath = NSBezierPath()
        switch arrowDirection {
        case .top:
            let cx = min(body.maxX - r - aw, max(body.minX + r + aw, body.minX + arrowCenterOffset))
            arrowFillPath.move(to: CGPoint(x: cx - aw, y: body.minY + 1.5))
            arrowFillPath.line(to: CGPoint(x: cx, y: body.minY - ah))
            arrowFillPath.line(to: CGPoint(x: cx + aw, y: body.minY + 1.5))
            arrowEdgePath.move(to: CGPoint(x: cx - aw, y: body.minY + 0.5))
            arrowEdgePath.line(to: CGPoint(x: cx, y: body.minY - ah))
            arrowEdgePath.line(to: CGPoint(x: cx + aw, y: body.minY + 0.5))
        case .bottom:
            let cx = min(body.maxX - r - aw, max(body.minX + r + aw, body.minX + arrowCenterOffset))
            arrowFillPath.move(to: CGPoint(x: cx - aw, y: body.maxY - 1.5))
            arrowFillPath.line(to: CGPoint(x: cx, y: body.maxY + ah))
            arrowFillPath.line(to: CGPoint(x: cx + aw, y: body.maxY - 1.5))
            arrowEdgePath.move(to: CGPoint(x: cx - aw, y: body.maxY - 0.5))
            arrowEdgePath.line(to: CGPoint(x: cx, y: body.maxY + ah))
            arrowEdgePath.line(to: CGPoint(x: cx + aw, y: body.maxY - 0.5))
        case .left:
            let cy = min(body.maxY - r - aw, max(body.minY + r + aw, body.minY + arrowCenterOffset))
            arrowFillPath.move(to: CGPoint(x: body.minX + 1.5, y: cy - aw))
            arrowFillPath.line(to: CGPoint(x: body.minX - ah, y: cy))
            arrowFillPath.line(to: CGPoint(x: body.minX + 1.5, y: cy + aw))
            arrowEdgePath.move(to: CGPoint(x: body.minX + 0.5, y: cy - aw))
            arrowEdgePath.line(to: CGPoint(x: body.minX - ah, y: cy))
            arrowEdgePath.line(to: CGPoint(x: body.minX + 0.5, y: cy + aw))
        case .right:
            let cy = min(body.maxY - r - aw, max(body.minY + r + aw, body.minY + arrowCenterOffset))
            arrowFillPath.move(to: CGPoint(x: body.maxX - 1.5, y: cy - aw))
            arrowFillPath.line(to: CGPoint(x: body.maxX + ah, y: cy))
            arrowFillPath.line(to: CGPoint(x: body.maxX - 1.5, y: cy + aw))
            arrowEdgePath.move(to: CGPoint(x: body.maxX - 0.5, y: cy - aw))
            arrowEdgePath.line(to: CGPoint(x: body.maxX + ah, y: cy))
            arrowEdgePath.line(to: CGPoint(x: body.maxX - 0.5, y: cy + aw))
        }
        arrowFillPath.close()
        fill.setFill()
        arrowFillPath.fill()

        border.setStroke()
        arrowEdgePath.lineWidth = 1.0
        arrowEdgePath.lineJoinStyle = .round
        arrowEdgePath.stroke()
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
            style: .callout,
            color: theme.text,
            lineBreakMode: .byWordWrapping
        )
        let innerMaxW = max(40, maxWidth - 18)
        let box = (text as NSString).boundingRect(
            with: CGSize(width: innerMaxW, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return CGSize(width: ceil(min(maxWidth, box.width + 18)), height: ceil(max(24, box.height + 10)))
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
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.liftedSurface)
        KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 1.0, color: theme.line)
        KeelTypography.drawWrapped(
            text,
            in: rect.insetBy(dx: 9, dy: 5),
            style: .callout,
            color: theme.text,
            alignment: .left
        )
    }
}
