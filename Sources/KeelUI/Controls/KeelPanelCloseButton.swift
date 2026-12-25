import AppKit

/// Closes a panel inside the window: the round grey disc with a cross that the preview panel of the system has (`panel.css`, `.x-ctl`;
/// the owner, 2026-12-24). It is always visible, has no word and no help tag, and like the buttons of a window it is no stop of Tab: Esc
/// does the same.
public final class KeelPanelCloseButton: NSButton, KeelThemeable {
    /// The disc that is seen, and the area that hears the click.
    public static let discSize: CGFloat = 15
    public static let hitSize: CGFloat = 28

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onClose: (() -> Void)?

    private var isPointedAt = false
    private var isHeld = false
    private var pointerArea: NSTrackingArea?

    public init(spokenTitle: String, theme: KeelTheme = .default, onClose: (() -> Void)? = nil) {
        self.spokenTitle = spokenTitle
        self.theme = theme
        self.onClose = onClose
        super.init(frame: CGRect(x: 0, y: 0, width: Self.hitSize, height: Self.hitSize))
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        refusesFirstResponder = true
        focusRingType = .none
        target = self
        action = #selector(close)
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
    /// One button, not a button and its cell inside it, as large as the area that hears the click.
    override public func accessibilityChildren() -> [Any]? { [] }
    override public func accessibilityFrame() -> NSRect {
        window.map { $0.convertToScreen(convert(bounds, to: nil)) } ?? .zero
    }

    override public var isFlipped: Bool { true }
    override public var intrinsicContentSize: NSSize { NSSize(width: Self.hitSize, height: Self.hitSize) }
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override public var mouseDownCanMoveWindow: Bool { false }

    /// Puts the disc with its left edge at `x` and its middle at `midY`; the area to hit stands around it.
    public func place(discLeft x: CGFloat, midY: CGFloat) {
        let side = Self.hitSize
        frame = CGRect(x: x + Self.discSize / 2 - side / 2, y: midY - side / 2, width: side, height: side)
    }

    @objc private func close() { onClose?() }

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

    /// A panel that went under the pointer comes back quiet: nobody tells a hidden view that the pointer has left.
    override public func viewDidHide() {
        super.viewDidHide()
        letGo()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { letGo() }
    }

    private func letGo() {
        isPointedAt = false
        isHeld = false
        needsDisplay = true
    }

    override public func mouseEntered(with event: NSEvent) {
        isPointedAt = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isPointedAt = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isHeld = true
        isPointedAt = true
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        let isInside = bounds.contains(convert(event.locationInWindow, from: nil))
        if isPointedAt != isInside {
            isPointedAt = isInside
            needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard isHeld else { return }
        isHeld = false
        needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { close() }
    }

    // MARK: - Drawing

    /// How strong the ink of the window is in the disc: as a secondary label, stronger under the pointer and full while a press on it would count.
    var strength: CGFloat {
        if isHeld && isPointedAt { return 1 }
        if isPointedAt { return 0.86 }
        return theme.increaseContrast ? 0.8 : 0.6
    }

    override public func draw(_ dirtyRect: NSRect) {
        KeelDrawing.drawSymbol(
            named: "xmark.circle.fill",
            in: bounds,
            pointSize: KeelDrawing.symbolPointSize(for: "xmark.circle.fill", box: Self.discSize) ?? Self.discSize,
            color: theme.text.faded(by: strength)
        )
    }
}
