import AppKit
import KeelCore

/// Closes a panel or sheet inside the window: a 14 pt circle of Liquid Glass with a 7 pt cross (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
/// Always visible, sits 19 pt from the left and top edges of a 52 pt head (matching macOS window buttons on a toolbar),
/// has no word and no help tag, keeps a 28 × 28 pt hit target, and is no stop of Tab (Esc closes the panel too).
public final class KeelPanelCloseButton: NSButton, KeelThemeable {
    /// The glass circle that is seen, its distance from the panel's left and top edges, the head height, and the hit area.
    public static let discSize: CGFloat = CGFloat(KeelPanelHeadMetrics.closeDiscSize)
    public static let edgeInset: CGFloat = CGFloat(KeelPanelHeadMetrics.closeEdgeInset)
    public static let headHeight: CGFloat = CGFloat(KeelPanelHeadMetrics.headHeight)
    public static let hitSize: CGFloat = 28

    /// The Liquid Glass circle centered inside the 28 × 28 hit target.
    let glassBody: KeelGlassBody

    /// The frame of the visible 14 pt glass circle in this button's coordinates.
    public var discFrame: CGRect { glassBody.frame }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBody()
            needsDisplay = true
        }
    }

    override public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelPointerState(clearHover: true) }
            syncGlassBody()
            needsDisplay = true
        }
    }

    public var onClose: (() -> Void)?

    private var isPointedAt = false
    private var isHeld = false
    private var pointerArea: NSTrackingArea?

    public init(spokenTitle: String, theme: KeelTheme = .default, onClose: (() -> Void)? = nil) {
        self.spokenTitle = spokenTitle
        self.theme = theme
        self.onClose = onClose
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: CGRect(x: 0, y: 0, width: Self.hitSize, height: Self.hitSize))
        wantsLayer = true
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        imagePosition = .imageOnly
        image = nil
        refusesFirstResponder = true
        focusRingType = .none
        target = self
        action = #selector(close)

        glassBody.onDraw = { [weak self] rect in self?.drawDiscContent(in: rect) }
        addSubview(glassBody)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
        layoutDisc()
        syncGlassBody()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// What VoiceOver reads, such as "Close this panel". Nothing of it is seen.
    public var spokenTitle: String

    override public func isAccessibilityElement() -> Bool { true }
    override public func accessibilityRole() -> NSAccessibility.Role? { .button }
    override public func accessibilityLabel() -> String? { spokenTitle }
    /// One button, not a button and its glass children inside it, as large as the area that hears the click.
    override public func accessibilityChildren() -> [Any]? { [] }
    override public func accessibilityFrame() -> NSRect {
        window.map { $0.convertToScreen(convert(bounds, to: nil)) } ?? .zero
    }

    override public var isFlipped: Bool { true }
    override public var intrinsicContentSize: NSSize { NSSize(width: Self.hitSize, height: Self.hitSize) }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override public var mouseDownCanMoveWindow: Bool { false }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody.needsDisplay = true
        }
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutDisc()
    }

    override public func layout() {
        super.layout()
        layoutDisc()
    }

    private func layoutDisc() {
        let d = Self.discSize
        let next = CGRect(x: (bounds.width - d) * 0.5, y: (bounds.height - d) * 0.5, width: d, height: d)
        if glassBody.frame != next { glassBody.frame = next }
    }

    private func syncGlassBody() {
        glassBody.theme = theme
        glassBody.isUsable = isEnabled
        glassBody.plainFill = isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
        glassBody.needsDisplay = true
    }

    /// Puts the glass circle with its left edge at `x` and its middle at `midY`; the 28 × 28 hit area stands around it.
    public func place(discLeft x: CGFloat, midY: CGFloat) {
        let side = Self.hitSize
        let next = CGRect(x: x + Self.discSize / 2 - side / 2, y: midY - side / 2, width: side, height: side)
        if frame != next { frame = next }
    }

    /// Places the 14 pt glass circle at `edgeInset` (19 pt) from the left and top of the 52 pt panel head starting at `origin`.
    public func placeInHead(origin: CGPoint = .zero) {
        place(discLeft: origin.x + Self.edgeInset, midY: origin.y + Self.headHeight * 0.5)
    }

    @objc private func close() {
        guard isEnabled else { return }
        onClose?()
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        close()
        return true
    }

    // MARK: - Pointer

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        pointerArea.map(removeTrackingArea)
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        pointerArea = area
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = isHeld || (clearHover && isPointedAt)
        isHeld = false
        if clearHover { isPointedAt = false }
        if had { needsDisplay = true }
    }

    override public func mouseEntered(with event: NSEvent) {
        isPointedAt = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isPointedAt = false
        needsDisplay = true
    }

    private func isExposedAt(_ windowPoint: NSPoint) -> Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        guard let window, let contentView = window.contentView else { return true }
        let hitPoint = contentView.superview.map { $0.convert(windowPoint, from: nil) }
            ?? contentView.convert(windowPoint, from: nil)
        guard let hit = contentView.hitTest(hitPoint) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled, !isHiddenOrHasHiddenAncestor else { return }
        isHeld = true
        isPointedAt = true
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isHeld else { return }
        let isInside = bounds.contains(convert(event.locationInWindow, from: nil))
        if isPointedAt != isInside {
            isPointedAt = isInside
            needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard isHeld else { return }
        isHeld = false
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        isPointedAt = inside
        needsDisplay = true
        if isEnabled, inside, isExposedAt(event.locationInWindow) { close() }
    }

    // MARK: - Drawing

    /// Whether the cross is drawn at full ink (pointed at or held while active and enabled).
    var isCrossFullInk: Bool {
        isEnabled && !theme.isWindowInactive && (isPointedAt || isHeld)
    }

    private func drawDiscContent(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if !isEnabled {
            if theme.controlEdge == nil {
                KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 0.5, color: theme.text.withAlphaComponent(0.1))
            }
        } else if !theme.isWindowInactive, isPointedAt || isHeld {
            let glow = isHeld && isPointedAt && glassBody.isPlain ? theme.glassPress : theme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }
        let crossColor: NSColor
        if !isEnabled {
            crossColor = theme.faint.faded(by: 0.6)
        } else if isCrossFullInk {
            crossColor = theme.glassInk
        } else {
            crossColor = theme.glassSecondaryInk
        }
        KeelDrawing.drawCross(in: rect, radius: 2.8, lineWidth: 1.4, color: crossColor)
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Glass body and cross are rendered by `glassBody`.
    }
}
