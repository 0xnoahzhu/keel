import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The masked number, PAPER or LIVE and a chevron under the title: a button that opens the popover with the accounts
/// (`FEATURE-SPEC.md` 9.8, `account-popover.png`).
@MainActor
final class AccountTitleButton: KeelFlippedView, KeelThemeable {
    let tagView: KeelTagView
    var onPress: (() -> Void)?

    var theme: KeelTheme {
        didSet {
            tagView.theme = theme
            needsDisplay = true
        }
    }

    private(set) var numberText = "\u{2014}"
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
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Before the first connection there is no account and nothing to press.
    var isEnabled: Bool { !tagView.isHidden }

    func show(_ status: ToolbarStatusSnapshot, isOpen: Bool, localizer: Localizer) {
        numberText = status.account?.masked ?? localizer.string("toolbar.notConnected")
        self.isOpen = isOpen
        tagView.model = KeelTagModel(
            text: status.accountModeBadgeText, tone: status.account?.mode == .live ? .danger : .warning, isCompact: true
        )
        tagView.isHidden = status.account == nil
        tagView.setAccessibilityElement(false)
        setAccessibilityLabel(localizer.format("account.button.label", isEnabled ? "\(status.accountModeBadgeText) \(numberText)" : numberText))
        setAccessibilityExpanded(isOpen)
        toolTip = isEnabled ? localizer.string("account.button.help") : nil
        needsLayout = true
        needsDisplay = true
    }

    private var numberWidth: CGFloat { KeelTypography.measureSingleLine(numberText, font: font).width + 2 }

    /// With the room around the text that lights up under the pointer.
    override var intrinsicContentSize: NSSize {
        let tag = isEnabled ? Self.gap + tagView.intrinsicContentSize.width + Self.gap + Self.chevronWidth : 0
        return NSSize(width: Self.inset * 2 + numberWidth + tag, height: Self.height)
    }

    override func layout() {
        super.layout()
        let size = tagView.intrinsicContentSize
        tagView.frame = CGRect(x: Self.inset + numberWidth + Self.gap, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isEnabled, let superview else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override func isAccessibilityEnabled() -> Bool { isEnabled }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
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
        guard isEnabled else { return }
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
        if isEnabled, [49, 36, 76, 125].contains(event.keyCode) { onPress?() } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isEnabled, isHovered || isPressed || isOpen {
            KeelDrawing.fillRoundedRect(bounds, radius: 6, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        let ink = theme.muted.withAlphaComponent(theme.muted.alphaComponent * (theme.isWindowInactive ? 0.5 : 1))
        KeelTypography.drawSingleLine(
            numberText, in: CGRect(x: Self.inset, y: 2, width: numberWidth, height: 16), font: font, color: ink, alignment: .left
        )
        guard isEnabled else { return }
        KeelDrawing.drawChevron(
            direction: .down, in: CGRect(x: tagView.frame.maxX + Self.gap + 1, y: bounds.midY - 4, width: 8, height: 8),
            lineWidth: 1.2, color: ink.withAlphaComponent(ink.alphaComponent * 0.8)
        )
        if window?.firstResponder === self { KeelDrawing.drawFocusRing(bounds, radius: 6, color: theme.focusRing) }
    }
}

/// One account: PAPER or LIVE with the masked number, and where its IB Gateway is.
@MainActor
final class AccountRowView: KeelFlippedView, KeelThemeable {
    static let height: CGFloat = 44

    private(set) var choice: AccountChoice
    var onPress: (() -> Void)?
    /// The arrow keys: to the row before or after this one.
    var onMove: ((Int) -> Void)?

    var theme: KeelTheme {
        didSet {
            tagView.theme = theme
            needsDisplay = true
        }
    }

    private let tagView: KeelTagView
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    init(choice: AccountChoice, theme: KeelTheme) {
        self.choice = choice
        self.theme = theme
        tagView = KeelTagView(text: choice.modeText, tone: .warning, isCompact: true, theme: theme)
        super.init(frame: .zero)
        addSubview(tagView)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        show(choice)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ next: AccountChoice) {
        choice = next
        tagView.model = KeelTagModel(text: next.modeText, tone: next.number.mode == .live ? .danger : .warning, isCompact: true)
        tagView.setAccessibilityElement(false)
        setAccessibilityLabel(next.menuTitle)
        setAccessibilityHelp(next.placeText)
        setAccessibilityValue(next.isShown ? 1 : 0)
        setAccessibilitySelected(next.isShown)
        needsLayout = true
        needsDisplay = true
    }

    override var acceptsFirstResponder: Bool { !isBeingClicked }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return nil }
        return bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func accessibilityPerformPress() -> Bool {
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
        switch event.keyCode {
        case 49, 36, 76: onPress?()
        case 125: onMove?(1)
        case 126: onMove?(-1)
        default: super.keyDown(with: event)
        }
    }

    override func layout() {
        super.layout()
        let size = tagView.intrinsicContentSize
        tagView.frame = CGRect(x: 32, y: 15 - size.height / 2, width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isPressed || isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: 8, color: isPressed ? theme.pressOverlay : theme.hoverOverlay)
        }
        if choice.isShown {
            KeelDrawing.drawSymbol(named: "checkmark", in: CGRect(x: 8, y: 13, width: 14, height: 14), pointSize: 12, color: theme.accent)
        }
        KeelTypography.drawSingleLine(
            choice.number.masked, in: CGRect(x: tagView.frame.maxX + 7, y: 6, width: bounds.width - tagView.frame.maxX - 13, height: 18),
            font: KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true), color: theme.glassInk, alignment: .left
        )
        KeelTypography.drawSingleLine(
            choice.placeText, in: CGRect(x: 32, y: 23, width: bounds.width - 38, height: 15),
            font: KeelTypography.font(.subheadline), color: theme.glassSecondaryInk, alignment: .left
        )
        if window?.firstResponder === self { KeelDrawing.drawFocusRing(bounds, radius: 8, color: theme.focusRing) }
    }
}

/// The accounts Keel knows, and what belongs to one of them.
@MainActor
final class AccountPopover: KeelFlippedView, KeelThemeable {
    static let bodyWidth: CGFloat = 330

    var theme: KeelTheme {
        didSet {
            popoverView.theme = theme
            body.theme = theme
        }
    }

    private let store: KeelStore
    private let body: AccountPopoverBody
    private let popoverView: KeelPopoverView

    var rows: [AccountRowView] { body.rows }

    init(store: KeelStore, theme: KeelTheme) {
        self.store = store
        self.theme = theme
        body = AccountPopoverBody(theme: theme)
        popoverView = KeelPopoverView(
            contentView: body, contentInsets: NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12), theme: theme
        )
        super.init(frame: .zero)
        addSubview(popoverView)
        popoverView.onCancel = { [weak store] in store?.closePopover() }
        body.onChoose = { [weak store] in store?.chooseAccount($0) }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func reload() {
        popoverView.setAccessibilityLabel(store.localizer.string("account.title"))
        body.show(store.accountChoices, localizer: store.localizer)
    }

    func place(at anchor: CGRect, within bounds: CGRect) {
        frame = bounds
        popoverView.place(
            at: anchor, bodySize: CGSize(width: Self.bodyWidth, height: body.height(forWidth: Self.bodyWidth - 24) + 24),
            preferredSide: .bottom, alignment: .start, bounds: bounds.insetBy(dx: 8, dy: 8)
        )
        popoverView.layoutSubtreeIfNeeded()
    }

    override func mouseDown(with event: NSEvent) {
        if !popoverView.frame.contains(convert(event.locationInWindow, from: nil)) { store.closePopover() }
    }
}

@MainActor
private final class AccountPopoverBody: KeelFlippedView, KeelThemeable, KeelKeyboardFirst {
    var theme: KeelTheme {
        didSet {
            for row in rows { row.theme = theme }
            needsDisplay = true
        }
    }

    var onChoose: ((AccountNumber) -> Void)?
    private(set) var rows: [AccountRowView] = []
    private var localizer = Localizer.english

    private static let headHeight: CGFloat = 16

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var firstForKeyboard: NSView? { rows.first { $0.choice.isShown } ?? rows.first }

    func show(_ choices: [AccountChoice], localizer: Localizer) {
        self.localizer = localizer
        if choices.map(\.number) != rows.map(\.choice.number) {
            rows.forEach { $0.removeFromSuperview() }
            rows = choices.enumerated().map { place, choice in
                let row = AccountRowView(choice: choice, theme: theme)
                row.onPress = { [weak self] in self?.onChoose?(choice.number) }
                row.onMove = { [weak self] step in
                    guard let self, rows.indices.contains(place + step) else { return }
                    window?.makeFirstResponder(rows[place + step])
                }
                addSubview(row)
                return row
            }
        }
        for (row, choice) in zip(rows, choices) where row.choice != choice { row.show(choice) }
        needsLayout = true
        needsDisplay = true
    }

    private var rowsEnd: CGFloat { Self.headHeight + CGFloat(rows.count) * AccountRowView.height }
    func height(forWidth width: CGFloat) -> CGFloat {
        let text = (localizer.string("account.foot") as NSString).boundingRect(
            with: CGSize(width: width, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .callout, color: theme.glassSecondaryInk, alignment: .left, lineBreakMode: .byWordWrapping)
        )
        return rowsEnd + 14 + ceil(text.height)
    }

    override func layout() {
        super.layout()
        for (place, row) in rows.enumerated() {
            row.frame = CGRect(
                x: -6, y: Self.headHeight + CGFloat(place) * AccountRowView.height, width: bounds.width + 12, height: AccountRowView.height
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            localizer.string("account.title"), in: CGRect(x: 0, y: 0, width: bounds.width, height: 17),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false), color: theme.glassInk, alignment: .left
        )
        theme.line.setFill()
        CGRect(x: 0, y: rowsEnd + 6, width: bounds.width, height: 1).fill()
        KeelTypography.drawWrapped(
            localizer.string("account.foot"),
            in: CGRect(x: 0, y: rowsEnd + 14, width: bounds.width, height: bounds.height - rowsEnd - 14),
            style: .callout, color: theme.glassSecondaryInk
        )
    }
}
