import AppKit
import KeelCore

// MARK: - Centered Opaque Window Sheet Over Dimmed Ground (`scrim` > `sheet`, `GLASS-KIT.md` R4)

/// Modal sheet presentation container drawing a dimmed backdrop scrim and centering an **opaque** Graphite sheet card (`A13` item 5, `GLASS-KIT.md` §1 & R4, `Q-Peek.src.html`).
///
/// Clicking the scrim deliberately does nothing (`APP-KIT.md` §8); `Escape` invokes `onCancel` and `Return` invokes `onConfirm` when armed.
public final class KeelSheetOverlayView: KeelGroundView, KeelThemeable, KeelChoiceSurface {
    public let contentView: NSView

    public var sheetTitle: String? {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var cardSize: CGSize {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var cancelButtonTitle: String? {
        didSet { rebuildFooterButtons() }
    }

    public var confirmButtonTitle: String? {
        didSet { rebuildFooterButtons() }
    }

    public var isConfirmEnabled: Bool {
        didSet { confirmButton?.isEnabled = isConfirmEnabled }
    }

    public var theme: KeelTheme {
        didSet {
            contentView.applyKeelTheme(theme.onChoiceSurface)
            cancelButton?.theme = theme
            confirmButton?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onCancel: (() -> Void)?
    public var onConfirm: (() -> Void)?

    private var cancelButton: KeelButton?
    private var confirmButton: KeelButton?
    private let surface: KeelLayerSurfaceView
    private let headPaint = KeelPaintView()
    private var hasToOpen = false

    /// A sheet with a title or buttons of its own: title centered in a 52 pt head, 20 around the buttons, no lines.
    private static let headHeight: CGFloat = KeelPanelCloseButton.headHeight
    private static let footHeight: CGFloat = 20 + KeelMetrics.controlHeightMedium + 20

    public init(
        sheetTitle: String? = nil,
        cardSize: CGSize = CGSize(width: 480, height: 360),
        contentView: NSView,
        cancelButtonTitle: String? = nil,
        confirmButtonTitle: String? = nil,
        isConfirmEnabled: Bool = true,
        theme: KeelTheme = .default,
        onCancel: (() -> Void)? = nil,
        onConfirm: (() -> Void)? = nil
    ) {
        self.sheetTitle = sheetTitle
        self.cardSize = cardSize
        self.contentView = contentView
        self.cancelButtonTitle = cancelButtonTitle
        self.confirmButtonTitle = confirmButtonTitle
        self.isConfirmEnabled = isConfirmEnabled
        self.theme = theme
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.surface = KeelLayerSurfaceView(kind: nil, theme: theme)
        super.init(frame: .zero)
        addSubview(surface)
        addSubview(headPaint)
        headPaint.onDraw = { [weak self] _ in self?.drawTitle() }
        contentView.applyKeelTheme(theme.onChoiceSurface)
        addSubview(contentView)
        rebuildFooterButtons()
        takesKeyboard()
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        if let sheetTitle {
            setAccessibilityLabel(sheetTitle)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }
    override public var acceptsFirstResponder: Bool { true }

    public var sheetCardFrame: CGRect {
        let w = min(max(120, bounds.width - 24), cardSize.width)
        let h = min(max(100, bounds.height - 24), cardSize.height)
        return CGRect(
            x: ((bounds.width - w) * 0.5).rounded(),
            y: ((bounds.height - h) * 0.5).rounded(),
            width: w,
            height: h
        )
    }

    /// A button that stays keeps its view and changes its title: a press survives whatever else changes meanwhile.
    private func rebuildFooterButtons() {
        needsLayout = true
        needsDisplay = true
        if let cancelButton, let confirmButton, let cancelButtonTitle, let confirmButtonTitle,
           !cancelButtonTitle.isEmpty, !confirmButtonTitle.isEmpty {
            cancelButton.title = cancelButtonTitle
            confirmButton.title = confirmButtonTitle
            return
        }
        cancelButton?.removeFromSuperview()
        confirmButton?.removeFromSuperview()
        cancelButton = nil
        confirmButton = nil

        if let cancelTitle = cancelButtonTitle, !cancelTitle.isEmpty {
            let btn = KeelButton(
                title: cancelTitle,
                role: .standard,
                size: .medium,
                theme: theme,
                onAction: { [weak self] in self?.onCancel?() }
            )
            addSubview(btn)
            cancelButton = btn
        }
        if let confirmTitle = confirmButtonTitle, !confirmTitle.isEmpty {
            let btn = KeelButton(
                title: confirmTitle,
                role: .primary,
                size: .medium,
                isEnabled: isConfirmEnabled,
                theme: theme,
                onAction: { [weak self] in self?.onConfirm?() }
            )
            addSubview(btn)
            confirmButton = btn
        }
    }

    override public func layout() {
        super.layout()
        let card = sheetCardFrame
        let headerH: CGFloat = (sheetTitle?.isEmpty == false) ? Self.headHeight : 0
        let hasFooter = (cancelButton != nil || confirmButton != nil)
        let footerH: CGFloat = hasFooter ? Self.footHeight : 0

        contentView.frame = CGRect(
            x: card.minX,
            y: card.minY + headerH,
            width: card.width,
            height: max(0, card.height - headerH - footerH)
        )

        if hasFooter {
            var cursorX = card.maxX - 20
            let centerY = card.maxY - footerH * 0.5
            if let confirmButton {
                let s = confirmButton.intrinsicContentSize
                cursorX -= s.width
                confirmButton.frame = CGRect(x: cursorX, y: centerY - s.height * 0.5, width: s.width, height: s.height)
                cursorX -= 8
            }
            if let cancelButton {
                let s = cancelButton.intrinsicContentSize
                cursorX -= s.width
                cancelButton.frame = CGRect(x: cursorX, y: centerY - s.height * 0.5, width: s.width, height: s.height)
            }
        }
        surface.place(in: bounds, card: card, radius: KeelMetrics.sheetCornerRadius, theme: theme)
        headPaint.frame = CGRect(x: card.minX, y: card.minY, width: card.width, height: headerH)
        headPaint.needsDisplay = true
        if hasToOpen, bounds.width > 0 {
            hasToOpen = false
            KeelLayerMotion.comeDown(self, card: card, theme: theme)
        }
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            KeelLayerMotion.noteLeaving(self)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hasToOpen = KeelLayerMotion.opensNow(self, theme: theme)
        needsLayout = true
    }

    override public func mouseDown(with event: NSEvent) {
        // Intercepts clicks so nothing underneath the scrim receives pointer events (`APP-KIT.md` §8).
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            // Asked after the store, which hears the key too: Esc closes one thing.
            Task { @MainActor in onCancel?() }
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76), isConfirmEnabled, confirmButton != nil {
            onConfirm?()
            return
        }
        super.keyDown(with: event)
    }

    /// The window behind the card is dimmed.
    override public var ground: NSColor { theme.scrim }

    private func drawTitle() {
        guard let sheetTitle, !sheetTitle.isEmpty else { return }
        let titleH = KeelTextStyle.title2.lineHeight
        KeelTypography.drawSingleLine(
            sheetTitle,
            in: CGRect(x: 20, y: (Self.headHeight - titleH) * 0.5, width: max(0, headPaint.bounds.width - 40), height: titleH),
            font: KeelTypography.font(.title2, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )
    }
}

// MARK: - Confirmation Alert View (`ConfirmationAlertOverlay`, `GLASS-KIT.md` R5)

/// Modal confirmation alert built directly from `KeelCore`'s `ConfirmationAlertOverlay` (`portfolio-cancel-order-dark.png`,
/// `LIQUID-GLASS-RULES.md` §9, `A13` item 5, `A154`: unified macOS 27 alert layout — `.alert` glass card, 300 wide, 20 corners,
/// left-aligned 13 bold on 16 title, 12 on 16 body 8 below, optional field or tick box 12 below, 30-high buttons 16 below).
///
/// Safety rule (`GLASS-KIT.md` R5):
/// - `Return` activates ONLY a button whose `AlertButtonRole` is `.default`.
/// - Irreversible order-cancel alerts carry no `.default` button, so pressing `Return` cancels nothing!
/// - `Escape` (or `⌘.`) triggers the `.cancel` button.
public final class KeelConfirmationAlertView: KeelGroundView, KeelThemeable, KeelGlassGround {
    public var overlay: ConfirmationAlertOverlay {
        didSet {
            guard overlay != oldValue else { return }
            setAccessibilityLabel(overlay.title)
            setAccessibilityValue(spokenMessage)
            if asksTheSame(as: oldValue) {
                suppressionCheckbox?.state = overlay.isSuppressionChecked ? .on : .off
                needsLayout = true
                words.needsDisplay = true
            } else {
                rebuildAlertControls()
            }
        }
    }

    /// Optional styled message body (e.g. `Reset Keel` with bold "Clears" and "Keeps") rendered in the same 12 on 16 left-aligned slot.
    public var attributedMessage: NSAttributedString? {
        didSet {
            guard attributedMessage != oldValue else { return }
            setAccessibilityValue(spokenMessage)
            needsLayout = true
            words.needsDisplay = true
        }
    }

    /// Optional confirmation text field mounted 12 pt below the message and 16 pt above the buttons (used by `Reset Keel`).
    public let accessoryField: KeelTextField?

    public var theme: KeelTheme {
        didSet {
            suppressionCheckbox?.theme = theme.onGlass
            accessoryField?.theme = theme.onGlass
            for btn in buttonViews { btn.theme = theme.onGlass }
            needsLayout = true
            needsDisplay = true
            words.needsDisplay = true
        }
    }

    public var onSelectButton: ((_ buttonId: String, _ isSuppressionChecked: Bool) -> Void)?
    public var onToggleSuppression: ((Bool) -> Void)?
    /// The identity of the alert whose title and message this view has really drawn (`A188`).
    public private(set) var drawnAlertId: UUID?

    private var suppressionCheckbox: KeelCheckbox?
    private var buttonViews: [KeelButton] = []
    private var buttonById: [String: KeelButton] = [:]
    private let surface: KeelLayerSurfaceView
    private let words = KeelPaintView()
    private var hasToOpen = false

    // Exact macOS 27 alert card geometry (`A154` point 14).
    private static let topInset: CGFloat = 20
    private static let sideInset: CGFloat = 18
    private static let bottomInset: CGFloat = 16
    private static let titleMessageGap: CGFloat = 8
    private static let accessoryGap: CGFloat = 12
    private static let buttonsGap: CGFloat = 16
    private static let buttonGap: CGFloat = 8
    private static let checkboxHeight: CGFloat = 20
    private static let fieldHeight: CGFloat = KeelControlSize.medium.height

    public init(
        overlay: ConfirmationAlertOverlay,
        attributedMessage: NSAttributedString? = nil,
        accessoryField: KeelTextField? = nil,
        theme: KeelTheme = .default,
        onSelectButton: ((_ buttonId: String, _ isSuppressionChecked: Bool) -> Void)? = nil,
        onToggleSuppression: ((Bool) -> Void)? = nil
    ) {
        self.overlay = overlay
        self.attributedMessage = attributedMessage
        self.accessoryField = accessoryField
        self.theme = theme
        self.onSelectButton = onSelectButton
        self.onToggleSuppression = onToggleSuppression
        self.surface = KeelLayerSurfaceView(kind: .alert, theme: theme)
        super.init(frame: .zero)
        words.wantsLayer = true
        words.onDraw = { [weak self] _ in self?.drawWords() }
        addSubview(surface)
        addSubview(words)
        if let accessoryField {
            accessoryField.theme = theme.onGlass
            addSubview(accessoryField)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(overlay.title)
        // Read together with the title when the question opens: which order it is about stands in the message.
        setAccessibilityValue(spokenMessage)
        rebuildAlertControls()
        // Without a field, `self` takes keys so Return/Esc answer it; with an `accessoryField`, `KeelKeyboard` focuses the field immediately.
        takesKeyboard(first: { [weak self] in self?.accessoryField == nil ? self : nil })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }
    override public var acceptsFirstResponder: Bool { true }

    public var hasDefaultReturnButton: Bool {
        overlay.buttons.contains(where: { $0.role == .default })
    }

    /// Returns the button view for `id`, or `nil` if absent.
    public func buttonView(forId id: String) -> KeelButton? {
        buttonById[id]
    }

    /// Updates the enabled state of the button with `id` without rebuilding controls.
    public func setButtonEnabled(_ isEnabled: Bool, forId id: String) {
        buttonById[id]?.isEnabled = isEnabled
    }

    /// Standard left-aligned 12 on 16 attributes for confirmation alert body copy (used directly and by `ResetKeelDialog`).
    public static func messageAttributes(
        color: NSColor,
        bold: Bool = false,
        paragraphSpacing: CGFloat = 0
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = 16
        paragraph.maximumLineHeight = 16
        paragraph.paragraphSpacing = paragraphSpacing
        return [
            .font: KeelTypography.systemFont(ofSize: 12, weight: bold ? .bold : .regular, tabularDigits: false),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ]
    }

    private var spokenMessage: String {
        attributedMessage?.string ?? overlay.message
    }

    private var resolvedMessageAttributed: NSAttributedString? {
        if let attributedMessage, attributedMessage.length > 0 {
            return attributedMessage
        }
        guard !overlay.message.isEmpty else { return nil }
        return NSAttributedString(
            string: KeelTypography.withoutHidden(Localizer.nonBreakingClock(overlay.message)),
            attributes: Self.messageAttributes(color: theme.glassInk)
        )
    }

    /// The same question with the same answers: its buttons stay, so that a press and its release meet the same view whatever
    /// changes in between. Another question gets buttons of its own, and a press on the old ones answers nothing.
    private func asksTheSame(as old: ConfirmationAlertOverlay) -> Bool {
        overlay.id == old.id && overlay.kind == old.kind && overlay.buttons == old.buttons && overlay.suppressionLabel == old.suppressionLabel
            && (overlay.kind != .informational || overlay.title == old.title)
    }

    private func rebuildAlertControls() {
        suppressionCheckbox?.removeFromSuperview()
        suppressionCheckbox = nil
        for b in buttonViews { b.removeFromSuperview() }
        buttonViews.removeAll()
        buttonById.removeAll()

        if let supLabel = overlay.suppressionLabel, !supLabel.isEmpty {
            let chk = KeelCheckbox(
                state: overlay.isSuppressionChecked ? .on : .off,
                labelText: supLabel,
                theme: theme.onGlass,
                onChange: { [weak self] newState in
                    guard let self else { return }
                    let checked = (newState == .on)
                    self.overlay.isSuppressionChecked = checked
                    self.onToggleSuppression?(checked)
                }
            )
            addSubview(chk)
            suppressionCheckbox = chk
        }

        for spec in overlay.buttons {
            let role: KeelButtonRole
            switch spec.role {
            case .default:
                role = .primary
            case .destructive:
                role = .destructive
            case .cancel, nil:
                role = .standard
            }
            let buttonId = spec.id
            let btn = KeelButton(
                title: spec.title,
                role: role,
                size: .largeCapsule,
                theme: theme.onGlass,
                onAction: { [weak self] in
                    guard let self else { return }
                    self.onSelectButton?(buttonId, self.overlay.isSuppressionChecked)
                }
            )
            addSubview(btn)
            buttonViews.append(btn)
            buttonById[buttonId] = btn
        }

        needsLayout = true
        needsDisplay = true
        words.needsDisplay = true
    }

    private var resolvedCardWidth: CGFloat {
        min(max(240, bounds.width - 32), KeelMetrics.alertDefaultWidth)
    }

    public var alertCardFrame: CGRect {
        let cardW = resolvedCardWidth
        let innerW = max(1, cardW - Self.sideInset * 2)
        var cardH = Self.topInset + height(ofTitle: overlay.title, width: innerW)
        if let attr = resolvedMessageAttributed {
            cardH += Self.titleMessageGap + height(ofAttributed: attr, width: innerW)
        }
        if accessoryField != nil {
            cardH += Self.accessoryGap + Self.fieldHeight
        } else if suppressionCheckbox != nil {
            cardH += Self.accessoryGap + Self.checkboxHeight
        }
        let rows = buttonRows(forInnerWidth: innerW)
        cardH += Self.buttonsGap + CGFloat(rows) * KeelMetrics.controlHeightLarge + CGFloat(max(0, rows - 1)) * Self.buttonGap + Self.bottomInset
        return CGRect(
            x: ((bounds.width - cardW) * 0.5).rounded(),
            y: ((bounds.height - cardH) * 0.5).rounded(),
            width: cardW,
            height: ceil(cardH)
        )
    }

    private func height(ofTitle text: String, width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .headline, color: theme.glassInk, lineBreakMode: .byWordWrapping)
        ).height)
    }

    private func height(ofAttributed attr: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attr.length > 0, width > 0 else { return 0 }
        let box = attr.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return max(16, ceil(box.height))
    }

    /// Two buttons stand side by side and equally wide when both fit in the 300 pt card with 8 pt between them;
    /// where they do not fit (or with three or more) they stack one above the other.
    private func buttonRows(forInnerWidth innerW: CGFloat) -> Int {
        guard buttonViews.count > 1 else { return 1 }
        guard buttonViews.count == 2 else { return buttonViews.count }
        let widest = buttonViews.map(\.intrinsicContentSize.width).max() ?? 0
        let sideBySideMax = (innerW - Self.buttonGap) * 0.5
        return widest <= sideBySideMax ? 1 : 2
    }

    override public func layout() {
        super.layout()
        let card = alertCardFrame
        let innerW = max(1, card.width - Self.sideInset * 2)
        let high = KeelMetrics.controlHeightLarge
        let rows = buttonRows(forInnerWidth: innerW)
        let firstY = card.maxY - Self.bottomInset - CGFloat(rows) * high - CGFloat(max(0, rows - 1)) * Self.buttonGap

        if let field = accessoryField {
            field.frame = CGRect(x: card.minX + Self.sideInset, y: firstY - Self.buttonsGap - Self.fieldHeight, width: innerW, height: Self.fieldHeight)
        } else if let chk = suppressionCheckbox {
            chk.frame = CGRect(x: card.minX + Self.sideInset, y: firstY - Self.buttonsGap - Self.checkboxHeight, width: innerW, height: Self.checkboxHeight)
        }
        for (index, button) in buttonViews.enumerated() {
            if rows == 1 {
                let count = CGFloat(buttonViews.count)
                let width = (innerW - Self.buttonGap * (count - 1)) / count
                button.frame = CGRect(x: card.minX + Self.sideInset + CGFloat(index) * (width + Self.buttonGap), y: firstY, width: width, height: high)
            } else {
                // Below one another the answer that does something stands on top, as in the questions of macOS.
                let row = CGFloat(buttonViews.count - 1 - index)
                button.frame = CGRect(x: card.minX + Self.sideInset, y: firstY + row * (high + Self.buttonGap), width: innerW, height: high)
            }
        }
        surface.place(in: bounds, card: card, radius: KeelMetrics.alertCornerRadius, theme: theme)
        words.frame = card
        words.needsDisplay = true
        if hasToOpen, bounds.width > 0 {
            hasToOpen = false
            for view in subviews {
                KeelLayerMotion.grow(view, from: CGPoint(x: card.midX - view.frame.minX, y: card.midY - view.frame.minY), theme: theme)
            }
        }
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            KeelLayerMotion.noteLeaving(self)
            drawnAlertId = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hasToOpen = KeelLayerMotion.opensNow(self, theme: theme)
        needsLayout = true
    }

    /// The title is the name of the sheet; what the question says besides is drawn, and read here.
    override public func accessibilityChildren() -> [Any]? {
        let card = alertCardFrame
        let text = CGRect(x: card.minX + Self.sideInset, y: card.minY + Self.topInset, width: max(0, card.width - Self.sideInset * 2), height: max(0, card.height - 72))
        let spoken = spokenMessage
        let message = spoken.isEmpty ? [] : [KeelChoiceElement.text(spoken, rect: text, in: self)]
        return message + (super.accessibilityChildren() ?? [])
    }

    override public func mouseDown(with event: NSEvent) {
        // Intercepts scrim clicks.
    }

    // The sheet below a question has fields and lists of its own.
    override public func rightMouseDown(with event: NSEvent) {}
    override public func otherMouseDown(with event: NSEvent) {}
    override public func scrollWheel(with event: NSEvent) {}

    override public func keyDown(with event: NSEvent) {
        if handleKeyEvent(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            characters: event.charactersIgnoringModifiers,
            isRepeat: event.isARepeat
        ) {
            return
        }
        super.keyDown(with: event)
    }

    /// Deterministic keyboard handler enforcing R5 (`Return` only triggers `.default`, `Escape` / `⌘.` triggers `.cancel`).
    @discardableResult
    public func handleKeyEvent(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        characters: String? = nil,
        isRepeat: Bool = false
    ) -> Bool {
        // Escape or Command-Period cancels (`LIQUID-GLASS-RULES.md` §9)
        if keyCode == 53 || (modifiers.contains(.command) && characters == ".") {
            if let cancelSpec = overlay.buttons.first(where: { $0.role == .cancel }) ?? (overlay.buttons.count == 1 ? overlay.buttons.first : nil) {
                onSelectButton?(cancelSpec.id, overlay.isSuppressionChecked)
                return true
            }
            return true
        }
        // Return / Enter triggers ONLY `.default` (`GLASS-KIT.md` R5: irreversible order actions have no default button)
        if keyCode == 36 || keyCode == 76 {
            if !isRepeat, let defaultSpec = overlay.buttons.first(where: { $0.role == .default }) {
                onSelectButton?(defaultSpec.id, overlay.isSuppressionChecked)
            }
            return true
        }
        return false
    }

    override public var ground: NSColor { theme.scrim }

    /// Synchronously draws the alert words in the current turn so `drawnAlertId` matches immediately (`A188`).
    public func displayWordsNowIfNeeded() {
        layoutSubtreeIfNeeded()
        if words.needsDisplay || drawnAlertId != overlay.id {
            words.display()
        }
    }

    private func drawWords() {
        let width = max(0, words.bounds.width - Self.sideInset * 2)
        guard width > 0 else { return }
        let titleH = height(ofTitle: overlay.title, width: width)
        let titleRect = CGRect(x: Self.sideInset, y: Self.topInset, width: width, height: titleH)
        KeelTypography.drawWrapped(overlay.title, in: titleRect, style: .headline, color: theme.glassInk, alignment: .left)
        if let attr = resolvedMessageAttributed {
            let messageH = height(ofAttributed: attr, width: width)
            let messageRect = CGRect(x: Self.sideInset, y: titleRect.maxY + Self.titleMessageGap, width: width, height: messageH)
            DrawnTextRecorder.note(DrawnText(
                text: attr.string,
                availableSize: messageRect.size,
                neededSize: CGSize(width: width, height: messageH),
                isWrapped: true
            ))
            attr.draw(with: messageRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        if let window {
            if !isHiddenOrHasHiddenAncestor, window.isVisible, !window.isMiniaturized {
                drawnAlertId = overlay.id
            }
        } else if !isHiddenOrHasHiddenAncestor {
            drawnAlertId = overlay.id
        }
    }
}
