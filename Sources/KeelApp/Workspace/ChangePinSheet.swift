import AppKit
import KeelCore
import KeelStorage
import KeelUI

/// Modal `Change PIN…` / `Set PIN…` sheet inside `Settings › Privacy and Security`
/// (`PLAN.md` A09, `LOCK-SPEC.md` §3, `SettingsViewModel.pinForm`).
///
/// Uses `NSSecureTextField` inputs so PIN characters are masked and never displayed in plaintext.
@MainActor
public final class ChangePinSheet: KeelFlippedView, NSTextFieldDelegate, KeelThemeable {
    public let viewModel: SettingsViewModel

    public var form: PINChangeForm {
        didSet {
            syncFromForm()
            if form.message != oldValue.message { announce(form.message) }
        }
    }

    public var theme: KeelTheme {
        didSet {
            for glass in [currentPinGlass, newPinGlass, repeatPinGlass] { glass.theme = theme }
            updateFieldAppearance()
            cancelButton.theme = theme
            submitButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onUserActivity: (() -> Void)?

    public let currentPinField: NSSecureTextField
    public let newPinField: NSSecureTextField
    public let repeatPinField: NSSecureTextField
    let currentPinGlass: KeelFieldGlassView
    let newPinGlass: KeelFieldGlassView
    let repeatPinGlass: KeelFieldGlassView
    public let cancelButton: KeelButton
    public let submitButton: KeelButton

    public init(viewModel: SettingsViewModel, form: PINChangeForm, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.form = form
        self.theme = theme
        let currentInput = FocusReportingSecureTextField()
        let newInput = FocusReportingSecureTextField()
        let repeatInput = FocusReportingSecureTextField()
        self.currentPinField = currentInput
        self.newPinField = newInput
        self.repeatPinField = repeatInput
        self.currentPinGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, theme: theme)
        self.newPinGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, theme: theme)
        self.repeatPinGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, theme: theme)
        self.cancelButton = KeelButton(
            title: form.cancelTitle,
            role: .standard,
            size: .largeCapsule,
            theme: theme
        )
        self.submitButton = KeelButton(
            title: form.submitTitle,
            role: .primary,
            size: .largeCapsule,
            theme: theme
        )
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(form.title)

        for (field, glass) in [(currentInput, currentPinGlass), (newInput, newPinGlass), (repeatInput, repeatPinGlass)] {
            addSubview(glass)
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.usesSingleLineMode = true
            field.delegate = self
            field.onFocusChanged = { [weak glass] focused in
                glass?.isFocused = focused
            }
            addSubview(field)
        }

        cancelButton.onAction = { [weak self] in
            self?.onUserActivity?()
            self?.viewModel.cancelPINChange()
        }
        submitButton.onAction = { [weak self] in
            self?.submit()
        }

        addSubview(cancelButton)
        addSubview(submitButton)
        syncFromForm()
        takesKeyboard()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    public func submit() {
        Task { @MainActor in
            _ = await submitNow()
        }
    }

    @discardableResult
    public func submitNow() async -> Bool {
        onUserActivity?()
        let current = currentPinField.stringValue
        let next = newPinField.stringValue
        let confirm = repeatPinField.stringValue
        let isDone = await viewModel.submitPIN(current: current, new: next, confirmation: confirm)
        // What is typed next is the current PIN again, not more of the new one.
        if !isDone, viewModel.pinForm?.isCurrentPINWrong == true {
            currentPinField.stringValue = ""
            window?.makeFirstResponder(currentPinField)
            needsDisplay = true
        }
        return isDone
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            for glass in [currentPinGlass, newPinGlass, repeatPinGlass] { glass.isFocused = false }
        }
    }

    private func syncFromForm() {
        setAccessibilityLabel(form.title)
        currentPinField.isHidden = !form.asksCurrentPIN
        currentPinGlass.isHidden = !form.asksCurrentPIN
        if !form.asksCurrentPIN { currentPinGlass.isFocused = false }
        let hasMessage = form.message?.isEmpty == false
        currentPinGlass.hasError = form.asksCurrentPIN && form.isCurrentPINWrong
        let newHasError = hasMessage && !form.isCurrentPINWrong
        newPinGlass.hasError = newHasError
        repeatPinGlass.hasError = newHasError
        currentPinField.setSpokenName(form.currentTitle)
        newPinField.setSpokenName(form.newTitle)
        repeatPinField.setSpokenName(form.repeatTitle)
        cancelButton.title = form.cancelTitle
        submitButton.title = form.submitTitle
        updateFieldAppearance()
        needsLayout = true
        needsDisplay = true
    }

    private func updateFieldAppearance() {
        let font = KeelTypography.font(.body)
        for field in [currentPinField, newPinField, repeatPinField] {
            let apply = {
                field.applyLook(
                    font: font,
                    color: self.theme.glassInk,
                    alignment: .left,
                    placeholder: "",
                    placeholderColor: self.theme.glassSecondaryInk
                )
            }
            if let reporting = field as? FocusReportingSecureTextField {
                reporting.keepsEditing(during: apply)
            } else {
                apply()
            }
        }
    }

    private var fieldHeight: CGFloat { KeelMetrics.controlHeightMedium }
    private var rowPitch: CGFloat { fieldHeight + 12 }

    private func explanationHeight(forCardWidth cardW: CGFloat) -> CGFloat {
        let attrs = KeelTypography.attributes(style: .callout, color: theme.muted, tabularDigits: false, lineBreakMode: .byWordWrapping)
        return max(16, PanelLook.height(of: form.explanation, attributes: attrs, width: max(80, cardW - 40)))
    }

    private func rowsTopOffset(forCardWidth cardW: CGFloat) -> CGFloat {
        KeelPanelCloseButton.headHeight + explanationHeight(forCardWidth: cardW) + 14
    }

    private func messageHeight(forCardWidth cardW: CGFloat) -> CGFloat {
        guard let msg = form.message, !msg.isEmpty else { return 0 }
        let attrs = KeelTypography.attributes(style: .callout, color: theme.danger, tabularDigits: false, lineBreakMode: .byWordWrapping)
        return max(18, PanelLook.height(of: msg, attributes: attrs, width: max(80, cardW - 40))) + 4
    }

    public var cardFrame: CGRect {
        let cardW: CGFloat = min(380, max(280, bounds.width - 40))
        let rowsCount = form.asksCurrentPIN ? 3 : 2
        let rowsTop = rowsTopOffset(forCardWidth: cardW)
        let msgH = messageHeight(forCardWidth: cardW)
        // The 52 pt head, explanation, rows, optional message, and footer.
        let cardH: CGFloat = rowsTop + CGFloat(rowsCount) * rowPitch - 12 + msgH + 20 + KeelControlSize.largeCapsule.height + 20
        return CGRect(
            x: ((bounds.width - cardW) * 0.5).rounded(),
            y: ((bounds.height - cardH) * 0.5).rounded(),
            width: cardW,
            height: cardH
        )
    }

    private func fieldBoxRect(rowIndex: Int, in card: CGRect) -> CGRect {
        let y = card.minY + rowsTopOffset(forCardWidth: card.width) + CGFloat(rowIndex) * rowPitch
        let x = card.maxX - 20 - 140
        return CGRect(x: x, y: y, width: 140, height: fieldHeight)
    }

    override public func layout() {
        super.layout()
        let card = cardFrame
        let inset = KeelFieldGlassView.textFieldFrameInset(forHeight: fieldHeight)
        let textHeight = ceil(KeelTypography.font(.body).pointSize + 3)
        func placeField(_ field: NSSecureTextField, glass: KeelFieldGlassView, rowIndex: Int) {
            let box = fieldBoxRect(rowIndex: rowIndex, in: card)
            if glass.frame != box { glass.frame = box }
            let nextFrame = CGRect(
                x: box.minX + inset,
                y: box.minY + ((box.height - textHeight) * 0.5).rounded(),
                width: max(0, box.width - inset * 2),
                height: textHeight
            )
            if field.frame != nextFrame { field.frame = nextFrame }
        }
        var rowIdx = 0
        if form.asksCurrentPIN {
            placeField(currentPinField, glass: currentPinGlass, rowIndex: rowIdx)
            rowIdx += 1
        }
        placeField(newPinField, glass: newPinGlass, rowIndex: rowIdx)
        rowIdx += 1
        placeField(repeatPinField, glass: repeatPinGlass, rowIndex: rowIdx)

        let footY = card.maxY - 20 - KeelControlSize.largeCapsule.height
        let subSize = submitButton.intrinsicContentSize
        let canSize = cancelButton.intrinsicContentSize
        submitButton.frame = CGRect(x: card.maxX - 20 - subSize.width, y: footY, width: subSize.width, height: subSize.height)
        cancelButton.frame = CGRect(x: submitButton.frame.minX - 8 - canSize.width, y: footY, width: canSize.width, height: canSize.height)
    }

    /// The explanation and the reason why a PIN was refused are drawn; VoiceOver reads them here.
    override public func accessibilityChildren() -> [Any]? {
        let card = cardFrame
        let expH = explanationHeight(forCardWidth: card.width)
        let explanation = CGRect(x: card.minX + 20, y: card.minY + KeelPanelCloseButton.headHeight, width: card.width - 40, height: expH)
        let texts = [KeelChoiceElement.text(form.explanation, rect: explanation, in: self)]
            + (form.message.map { [KeelChoiceElement.text($0, rect: messageRect(in: card), in: self)] } ?? [])
        return texts + (super.accessibilityChildren() ?? [])
    }

    /// Says a new message aloud, as the lock screen does.
    private func announce(_ message: String?) {
        guard let message, let window else { return }
        NSAccessibility.post(
            element: window,
            notification: .announcementRequested,
            userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    private func messageRect(in card: CGRect) -> CGRect {
        let msgH = max(18, messageHeight(forCardWidth: card.width) - 4)
        let y = card.minY + rowsTopOffset(forCardWidth: card.width) + CGFloat(form.asksCurrentPIN ? 3 : 2) * rowPitch - 6
        return CGRect(x: card.minX + 20, y: y, width: card.width - 40, height: msgH)
    }

    /// The whole box of a field takes the click, not only the line of text in it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        let own = convert(point, from: superview)
        for (field, glass) in [(currentPinField, currentPinGlass), (newPinField, newPinGlass), (repeatPinField, repeatPinGlass)] {
            if !field.isHidden, glass.frame.contains(own) {
                return hit === self || hit.isDescendant(of: glass) ? field : hit
            }
        }
        return hit
    }

    override public func mouseDown(with event: NSEvent) {
        // Intercepts scrim clicks inside Settings.
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            viewModel.cancelPINChange()
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            submit()
            return
        }
        super.keyDown(with: event)
    }

    /// A PIN ends at six characters, as in the field of the lock screen: what comes after them is not taken.
    public func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSSecureTextField, field.stringValue.count > LockManager.pinLength else { return }
        field.stringValue = String(field.stringValue.prefix(LockManager.pinLength))
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            viewModel.cancelPINChange()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            submit()
            return true
        }
        return false
    }

    override public func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: KeelMetrics.windowCornerRadius, color: theme.scrim)

        let card = cardFrame
        KeelLayerCard.draw(card, radius: KeelMetrics.sheetCornerRadius, theme: theme)

        let titleH = KeelTextStyle.title2.lineHeight
        KeelTypography.drawSingleLine(
            form.title,
            in: CGRect(x: card.minX + 20, y: card.minY + (KeelPanelCloseButton.headHeight - titleH) * 0.5, width: card.width - 40, height: titleH),
            font: KeelTypography.font(.title2, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )

        let expH = explanationHeight(forCardWidth: card.width)
        KeelTypography.drawWrapped(
            form.explanation,
            in: CGRect(x: card.minX + 20, y: card.minY + KeelPanelCloseButton.headHeight, width: card.width - 40, height: expH),
            style: .callout,
            color: theme.muted,
            alignment: .left
        )

        let labels: [(String, NSSecureTextField)] = (form.asksCurrentPIN
            ? [(form.currentTitle, currentPinField)]
            : []) + [(form.newTitle, newPinField), (form.repeatTitle, repeatPinField)]

        for (idx, pair) in labels.enumerated() {
            let box = fieldBoxRect(rowIndex: idx, in: card)
            let labelRect = CGRect(x: card.minX + 20, y: box.minY, width: max(0, box.minX - 10 - (card.minX + 20)), height: box.height)
            KeelTypography.drawSingleLine(
                pair.0,
                in: labelRect,
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.text,
                alignment: .left
            )
        }

        if let msg = form.message, !msg.isEmpty {
            KeelTypography.drawWrapped(
                msg,
                in: messageRect(in: card),
                style: .callout,
                color: theme.danger,
                alignment: .left
            )
        }
    }
}

/// Secure field that reports focus changes to its `KeelFieldGlassView`, preserves editing across look/size changes, and never drags the window.
@MainActor
private final class FocusReportingSecureTextField: NSSecureTextField {
    var onFocusChanged: ((Bool) -> Void)?
    private(set) var isBegunAnew = false

    override var mouseDownCanMoveWindow: Bool { false }

    func keepsEditing(during change: () -> Void) {
        guard let editor = currentEditor(), !isBegunAnew else {
            change()
            return
        }
        let selection = editor.selectedRange
        isBegunAnew = true
        change()
        currentEditor()?.selectedRange = selection
        isBegunAnew = false
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        keepsEditing { super.setFrameSize(newSize) }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?(true) }
        return ok
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        if !isBegunAnew { onFocusChanged?(false) }
    }
}
