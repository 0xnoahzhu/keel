import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Which account IB Gateway is signed in to: the masked number and its tag under the title (`PLAN.md` A62, `design/r13/ACCOUNT.md`).
/// Plain text with one sentence as help. Only a login with several accounts makes it a button, whose menu has exactly these accounts.
@MainActor
final class AccountTitleView: KeelFlippedView, KeelThemeable {
    let tagView: KeelTagView
    var onPress: (() -> Void)?

    var theme: KeelTheme {
        didSet {
            tagView.theme = theme
            needsDisplay = true
        }
    }

    /// Empty for the demo market, and as long as no account was ever named.
    private(set) var numberText = ""
    private var isOpen = false
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    static let height: CGFloat = 20
    private static let inset: CGFloat = 5
    private static let gap: CGFloat = 5
    private static let chevronWidth: CGFloat = 10
    private var font: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true) }

    init(theme: KeelTheme) {
        self.theme = theme
        tagView = KeelTagView(text: "", tone: .warning, isCompact: true, theme: theme)
        super.init(frame: .zero)
        addSubview(tagView)
        tagView.setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The login has several accounts: only then there is something to press.
    private(set) var isButton = false
    /// Whether there is an account at all; without one only the hours stand under the title.
    private var hasAccount: Bool { !tagView.isHidden }

    func show(_ status: ToolbarStatusSnapshot, isOpen: Bool, localizer: Localizer) {
        numberText = status.isDemo ? "" : status.account?.masked ?? ""
        isButton = status.accountsOfLogin.count > 1
        self.isOpen = isOpen && isButton
        let mode = status.isDemo ? nil : status.account?.mode
        tagView.model = KeelTagModel(
            text: status.accountModeBadgeText, tone: mode == .live ? .danger : mode == .paper ? .warning : .neutral, isCompact: true
        )
        tagView.isHidden = status.account == nil
        tagView.setAccessibilityElement(false)
        setAccessibilityElement(hasAccount)
        setAccessibilityRole(isButton ? .popUpButton : .staticText)
        let words = localizer.format("account.button.label", numberText.isEmpty ? status.accountModeBadgeText : "\(status.accountModeBadgeText) \(numberText)")
        setAccessibilityLabel(words)
        // A plain text is read by its value.
        setAccessibilityValue(isButton ? nil : words)
        setAccessibilityExpanded(self.isOpen)
        toolTip = Self.help(status, localizer: localizer)
        setAccessibilityHelp(toolTip)
        if !isButton {
            (isHovered, isPressed) = (false, false)
            // The keys do not stay at a text.
            if window?.firstResponder === self { window?.makeFirstResponder(nil) }
        }
        needsLayout = true
        needsDisplay = true
    }

    static func help(_ status: ToolbarStatusSnapshot, localizer: Localizer) -> String? {
        guard let account = status.account else { return nil }
        if status.isDemo { return localizer.string("account.help.demo") }
        guard status.isConnected else { return localizer.string("account.help.notConnected") }
        let kind = account.mode == .live ? "live" : "paper", count = status.accountsOfLogin.count
        return count > 1 ? localizer.format("account.help.several.\(kind)", KeelFormat.integer(count)) : localizer.string("account.help.\(kind)")
    }

    /// With the space after it.
    private var numberWidth: CGFloat {
        numberText.isEmpty ? 0 : KeelTypography.measureSingleLine(numberText, font: font).width + 2 + Self.gap
    }

    /// With the room around the text that lights up under the pointer.
    override var intrinsicContentSize: NSSize {
        guard hasAccount else { return NSSize(width: 0, height: Self.height) }
        let arrow = isButton ? Self.gap + Self.chevronWidth : 0
        return NSSize(width: Self.inset * 2 + numberWidth + tagView.intrinsicContentSize.width + arrow, height: Self.height)
    }

    override func layout() {
        super.layout()
        let size = tagView.intrinsicContentSize
        tagView.frame = CGRect(x: Self.inset + numberWidth, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The plain text is there for its help.
        guard hasAccount, let superview else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var acceptsFirstResponder: Bool { isButton && !isBeingClicked }
    override func isAccessibilityEnabled() -> Bool { hasAccount }

    override func accessibilityPerformPress() -> Bool {
        guard isButton else { return false }
        onPress?()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        (isHovered, isPressed) = (false, false)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        guard isButton else { return super.mouseDown(with: event) }
        isPressed = true
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }

    override func keyDown(with event: NSEvent) {
        if isButton, [49, 36, 76, 125].contains(event.keyCode) { onPress?() } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isButton, isHovered || isPressed || isOpen {
            KeelDrawing.fillRoundedRect(bounds, radius: 6, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        let ink = theme.muted.withAlphaComponent(theme.muted.alphaComponent * (theme.isWindowInactive ? 0.5 : 1))
        KeelTypography.drawSingleLine(
            numberText, in: CGRect(x: Self.inset, y: 2, width: numberWidth, height: 16), font: font, color: ink, alignment: .left
        )
        guard isButton else { return }
        KeelDrawing.drawChevron(
            direction: .down, in: CGRect(x: tagView.frame.maxX + Self.gap + 1, y: bounds.midY - 4, width: 8, height: 8),
            lineWidth: 1.2, color: ink.withAlphaComponent(ink.alphaComponent * 0.8)
        )
        if window?.firstResponder === self { KeelDrawing.drawFocusRing(bounds, radius: 6, color: theme.focusRing) }
    }
}
