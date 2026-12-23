import AppKit
import KeelCore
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
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateFieldAppearance()
            cancelButton.theme = theme
            submitButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onUserActivity: (() -> Void)?

    public let currentPinField = NSSecureTextField()
    public let newPinField = NSSecureTextField()
    public let repeatPinField = NSSecureTextField()
    public let cancelButton: KeelButton
    public let submitButton: KeelButton

    public init(viewModel: SettingsViewModel, form: PINChangeForm, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.form = form
        self.theme = theme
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
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(form.title)

        for field in [currentPinField, newPinField, repeatPinField] {
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.usesSingleLineMode = true
            field.delegate = self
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

    private func syncFromForm() {
        setAccessibilityLabel(form.title)
        currentPinField.isHidden = !form.asksCurrentPIN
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
            field.applyLook(
                font: font,
                color: theme.text,
                alignment: (theme.layoutDirection == .rightToLeft) ? .right : .left,
                placeholder: "",
                placeholderColor: theme.muted
            )
        }
    }

    public var cardFrame: CGRect {
        let cardW: CGFloat = min(380, max(280, bounds.width - 40))
        let rowsCount = form.asksCurrentPIN ? 3 : 2
        let msgH: CGFloat = (form.message?.isEmpty == false) ? 22 : 0
        let cardH: CGFloat = 112 + CGFloat(rowsCount) * 38 + msgH + 54
        return CGRect(
            x: ((bounds.width - cardW) * 0.5).rounded(),
            y: ((bounds.height - cardH) * 0.5).rounded(),
            width: cardW,
            height: cardH
        )
    }

    private func fieldBoxRect(rowIndex: Int, in card: CGRect) -> CGRect {
        let y = card.minY + 104 + CGFloat(rowIndex) * 38
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let x = isRTL ? (card.minX + 18) : (card.maxX - 18 - 140)
        return CGRect(x: x, y: y, width: 140, height: 26)
    }

    override public func layout() {
        super.layout()
        let card = cardFrame
        var rowIdx = 0
        if form.asksCurrentPIN {
            let box = fieldBoxRect(rowIndex: rowIdx, in: card)
            currentPinField.frame = box.insetBy(dx: 7, dy: 4)
            rowIdx += 1
        }
        let newBox = fieldBoxRect(rowIndex: rowIdx, in: card)
        newPinField.frame = newBox.insetBy(dx: 7, dy: 4)
        rowIdx += 1

        let repBox = fieldBoxRect(rowIndex: rowIdx, in: card)
        repeatPinField.frame = repBox.insetBy(dx: 7, dy: 4)

        let footY = card.maxY - 14 - KeelControlSize.largeCapsule.height
        let subSize = submitButton.intrinsicContentSize
        let canSize = cancelButton.intrinsicContentSize
        if theme.layoutDirection == .rightToLeft {
            submitButton.frame = CGRect(x: card.minX + 18, y: footY, width: subSize.width, height: subSize.height)
            cancelButton.frame = CGRect(x: submitButton.frame.maxX + 8, y: footY, width: canSize.width, height: canSize.height)
        } else {
            submitButton.frame = CGRect(x: card.maxX - 18 - subSize.width, y: footY, width: subSize.width, height: subSize.height)
            cancelButton.frame = CGRect(x: submitButton.frame.minX - 8 - canSize.width, y: footY, width: canSize.width, height: canSize.height)
        }
    }

    /// The explanation and the reason why a PIN was refused are drawn; VoiceOver reads them here.
    override public func accessibilityChildren() -> [Any]? {
        let card = cardFrame
        let explanation = CGRect(x: card.minX + 18, y: card.minY + 42, width: card.width - 36, height: 52)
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
        CGRect(x: card.minX + 18, y: card.minY + 104 + CGFloat(form.asksCurrentPIN ? 3 : 2) * 38, width: card.width - 36, height: 18)
    }

    /// The whole box of a field takes the click, not only the line of text in it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), hit === self else { return super.hitTest(point) }
        let own = convert(point, from: superview)
        return [currentPinField, newPinField, repeatPinField].first {
            !$0.isHidden && $0.frame.insetBy(dx: -7, dy: -4).contains(own)
        } ?? hit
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
        let r = KeelMetrics.sheetCornerRadius
        KeelDrawing.fillRoundedRect(card, radius: r, color: theme.panel)
        KeelDrawing.strokeRoundedRect(card, radius: r, lineWidth: 1.0, color: theme.line)

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left

        KeelTypography.drawSingleLine(
            form.title,
            in: CGRect(x: card.minX + 18, y: card.minY + 16, width: card.width - 36, height: 22),
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.text,
            alignment: align
        )

        KeelTypography.drawWrapped(
            form.explanation,
            in: CGRect(x: card.minX + 18, y: card.minY + 42, width: card.width - 36, height: 52),
            style: .callout,
            color: theme.muted,
            alignment: align
        )

        let labels: [(String, NSSecureTextField)] = (form.asksCurrentPIN
            ? [(form.currentTitle, currentPinField)]
            : []) + [(form.newTitle, newPinField), (form.repeatTitle, repeatPinField)]

        for (idx, pair) in labels.enumerated() {
            let box = fieldBoxRect(rowIndex: idx, in: card)
            let labelRect: CGRect = isRTL
                ? CGRect(x: box.maxX + 10, y: box.minY, width: max(0, card.maxX - 18 - (box.maxX + 10)), height: box.height)
                : CGRect(x: card.minX + 18, y: box.minY, width: max(0, box.minX - 10 - (card.minX + 18)), height: box.height)
            KeelTypography.drawSingleLine(
                pair.0,
                in: labelRect,
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.text,
                alignment: align
            )
            KeelDrawing.fillRoundedRect(box, radius: 6, color: theme.sunk)
            KeelDrawing.strokeRoundedRect(box, radius: 6, lineWidth: 1.0, color: theme.line)
            if let editor = pair.1.currentEditor(), window?.firstResponder === editor {
                KeelDrawing.drawFocusRing(box, radius: 6, color: theme.focusRing)
            }
        }

        if let msg = form.message, !msg.isEmpty {
            KeelTypography.drawSingleLine(
                msg,
                in: messageRect(in: card),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.danger,
                alignment: align
            )
        }
    }
}
