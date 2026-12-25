import AppKit

/// Shared Liquid Glass body for input fields (`KeelTextField`, `KeelNumberField`, `KeelSearchField`, and page-drawn fields).
///
/// Renders the glass surface (`KeelGlassBody`) in a capsule (`cornerRadius == nil`) or rounded rectangle (`cornerRadius`),
/// with weak hover light (half button glow) and no press give (`isInteractive == false`) for editable fields,
/// full hover light and press give when `isInteractive == true` (toolbar search launcher),
/// a darker frosted body on a chosen table row (`isOnSelectedRow`), flat hairline styling when disabled (`!isEnabled`),
/// an inset 1.5 pt red ring for an invalid value (`hasError`), and an unclipped accent focus ring outside the shape (`isFocused`).
///
/// Focus and error changes only repaint the lightweight ring overlay and never rebuild, move, or re-lay `glassBody`.
public final class KeelFieldGlassView: NSView, KeelThemeable {
    /// Outward padding around the field box so the accent focus ring never clips against this view's bounds.
    public static let focusPad: CGFloat = 6

    /// Visual air between the round end of a capsule field and its first/last character: 12 pt for heights >= 24, 10 pt below 24.
    public nonisolated static func textInset(forHeight height: CGFloat) -> CGFloat {
        height < 24 ? 10 : 12
    }

    /// Horizontal inset for an AppKit borderless `NSTextField` inside its glass box (`NSTextFieldCell` adds 2 pt of its own).
    public nonisolated static func textFieldFrameInset(forHeight height: CGFloat) -> CGFloat {
        max(0, textInset(forHeight: height) - 2)
    }

    /// Underlying Liquid Glass surface (exposed for diagnostics and zero-churn tests).
    public let glassBody: KeelGlassBody

    /// Optional content drawn on top of the glass body (for example, `KeelSearchField`'s magnifier, placeholder, and clear button).
    public var onDrawContent: ((CGRect) -> Void)? {
        didSet { glassBody.needsDisplay = true }
    }

    /// `nil` for a capsule (single-line fields); an explicit radius (such as `14` or `11`) for multi-line or PIN boxes.
    public var cornerRadius: CGFloat? {
        didSet {
            guard cornerRadius != oldValue else { return }
            glassBody.cornerRadius = cornerRadius
            overlayView.needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncBody()
            overlayView.needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { isHovered = false }
            updateTrackingAreas()
            syncBody()
            overlayView.needsDisplay = true
        }
    }

    public var isFocused: Bool = false {
        didSet {
            guard isFocused != oldValue else { return }
            overlayView.needsDisplay = true
        }
    }

    public var hasError: Bool = false {
        didSet {
            guard hasError != oldValue else { return }
            overlayView.needsDisplay = true
        }
    }

    public var isHovered: Bool = false {
        didSet {
            let effective = isEnabled ? isHovered : false
            if isHovered != effective {
                isHovered = effective
                return
            }
            guard isHovered != oldValue else { return }
            glassBody.needsDisplay = true
        }
    }

    /// `false` for editable fields (no give under a press, weak half-strength hover light); `true` only for a button-like launcher field.
    public var isInteractive: Bool {
        didSet {
            guard isInteractive != oldValue else { return }
            syncBody()
        }
    }

    /// `true` when the field sits on a selected blue table row (uses the darker frosted `--lq-row-body` fill).
    public var isOnSelectedRow: Bool = false {
        didSet {
            guard isOnSelectedRow != oldValue else { return }
            syncBody()
            overlayView.needsDisplay = true
        }
    }

    /// Whether this view installs its own `NSTrackingArea` for pointer hover.
    public var tracksHover: Bool = true {
        didSet {
            guard tracksHover != oldValue else { return }
            updateTrackingAreas()
        }
    }

    let overlayView = KeelPaintView()
    private var hoverArea: NSTrackingArea?

    public init(
        cornerRadius: CGFloat? = nil,
        isInteractive: Bool = false,
        isEnabled: Bool = true,
        theme: KeelTheme = .default
    ) {
        self.cornerRadius = cornerRadius
        self.isInteractive = isInteractive
        self.isEnabled = isEnabled
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: cornerRadius, isInteractive: isInteractive, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false

        glassBody.onDraw = { [weak self] rect in self?.drawGlassForeground(in: rect) }
        addSubview(glassBody)

        overlayView.wantsLayer = true
        overlayView.onDraw = { [weak self] rect in self?.drawOverlayRings(in: rect) }
        addSubview(overlayView)

        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self, clearHover, self.isHovered else { return }
            self.isHovered = false
        }
        syncBody()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var mouseDownCanMoveWindow: Bool { false }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard isInteractive, isEnabled, !isHiddenOrHasHiddenAncestor else { return nil }
        return glassBody.hitTest(convert(point, from: superview))
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody.needsDisplay = true
            overlayView.needsDisplay = true
        }
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    private func layoutParts() {
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let bodyFrame = valid ? bounds : .zero
        let ringFrame = valid ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if overlayView.frame != ringFrame { overlayView.frame = ringFrame }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = nil
        guard tracksHover, isEnabled else { return }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override public func mouseEntered(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    private func syncBody() {
        glassBody.theme = theme
        glassBody.isUsable = isEnabled
        glassBody.isInteractive = isInteractive
        if !isEnabled {
            glassBody.tint = nil
            glassBody.plainFill = theme.controlSubtleFill.faded(by: 0.6)
            glassBody.tintsPlainFill = true
        } else if isOnSelectedRow {
            let rowFill = theme.glassRowBody
            glassBody.tint = rowFill
            glassBody.plainFill = rowFill
            glassBody.tintsPlainFill = false
        } else {
            glassBody.tint = nil
            glassBody.plainFill = nil
            glassBody.tintsPlainFill = true
        }
    }

    /// Resolved corner radius for `rect`.
    func resolvedRadius(in rect: CGRect) -> CGFloat {
        guard rect.width > 0, rect.height > 0 else { return 0 }
        return min(cornerRadius ?? .infinity, min(rect.width, rect.height) * 0.5)
    }

    /// Hover glow strength drawn on the glass body (`0.5` for editable fields, `1.0` for interactive launchers, `0` when inactive/disabled).
    public var hoverGlowStrength: CGFloat {
        guard isEnabled, isHovered, !theme.isWindowInactive else { return 0 }
        return isInteractive ? 1.0 : 0.5
    }

    private func drawGlassForeground(in rect: CGRect) {
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let glowStrength = hoverGlowStrength
        if glowStrength > 0 {
            let glow = glowStrength < 1 ? theme.glassGlow.faded(by: glowStrength) : theme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: resolvedRadius(in: rect), color: glow)
        }
        onDrawContent?(rect)
    }

    private func drawOverlayRings(in rect: CGRect) {
        guard isEnabled, hasError || isFocused else { return }
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let box = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !box.isNull, box.width > 0, box.height > 0 else { return }
        let radius = resolvedRadius(in: box)
        if hasError {
            KeelDrawing.strokeRoundedRect(box, radius: radius, lineWidth: 1.5, color: theme.dangerFill)
        }
        if isFocused {
            let ringColor = isOnSelectedRow ? theme.onTint.withAlphaComponent(0.70) : theme.focusRing
            KeelDrawing.drawFocusRing(box, radius: radius, color: ringColor)
        }
    }
}
