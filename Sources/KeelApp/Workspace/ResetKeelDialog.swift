import AppKit
import KeelCore
import KeelUI

/// `Forgot PIN?` -> `Reset Keel?` confirmation dialog requiring exact `RESET` entry
/// (`PLAN.md` A09, `LOCK-SPEC.md` §5, `lock.html` `.lk-alert`, `LockResetForm`).
@MainActor
public final class ResetKeelDialog: KeelFlippedView, KeelThemeable {
    public let viewModel: LockScreenViewModel

    public var form: LockResetForm {
        didSet {
            syncFromForm()
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            confirmationField.theme = theme
            cancelButton.theme = theme
            resetButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public let confirmationField: KeelTextField
    public let cancelButton: KeelButton
    public let resetButton: KeelButton

    public init(viewModel: LockScreenViewModel, form: LockResetForm, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.form = form
        self.theme = theme
        self.confirmationField = KeelTextField(
            text: form.typedText,
            placeholder: form.fieldLabel,
            accessibilityLabel: form.fieldLabel,
            size: .medium,
            alignment: .center,
            theme: theme
        )
        self.cancelButton = KeelButton(
            title: form.cancelTitle,
            role: .standard,
            size: .largeCapsule,
            theme: theme
        )
        self.resetButton = KeelButton(
            title: form.submitTitle,
            role: .destructive,
            size: .largeCapsule,
            isEnabled: form.canSubmit,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(form.title)

        confirmationField.onTextChanged = { [weak self] typed in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.typeResetText(typed)
            }
        }
        confirmationField.onCommit = { [weak self] _ in
            guard let self, self.form.canSubmit else { return }
            Task { @MainActor in
                _ = await self.viewModel.confirmReset()
            }
        }
        confirmationField.onCancel = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.cancelReset()
            }
        }

        cancelButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.cancelReset()
            }
        }
        resetButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.viewModel.confirmReset()
            }
        }

        addSubview(confirmationField)
        addSubview(cancelButton)
        addSubview(resetButton)
        syncFromForm()
        takesKeyboard()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    private func syncFromForm() {
        setAccessibilityLabel(form.title)
        if confirmationField.text != form.typedText {
            confirmationField.text = form.typedText
        }
        confirmationField.placeholder = form.fieldLabel
        cancelButton.title = form.cancelTitle
        resetButton.title = form.submitTitle
        resetButton.isEnabled = form.canSubmit
        needsLayout = true
        needsDisplay = true
    }

    public var cardFrame: CGRect {
        let cardW: CGFloat = min(328, max(260, bounds.width - 36))
        let innerW = cardW - 36
        let bodyH = measureAttributed(
            NSAttributedString(string: form.text, attributes: paragraphAttributes(color: theme.glassSecondaryInk, bold: false)),
            width: innerW
        )
        let clearsKeeps = buildClearsAndKeepsAttributedString()
        let detailsH = measureAttributed(clearsKeeps, width: innerW)
        let cardH = 20 + 18 + 8 + bodyH + 10 + detailsH + 12 + 26 + 14 + KeelControlSize.largeCapsule.height + 16
        return CGRect(
            x: ((bounds.width - cardW) * 0.5).rounded(),
            y: ((bounds.height - cardH) * 0.5).rounded(),
            width: cardW,
            height: ceil(cardH)
        )
    }

    override public func layout() {
        super.layout()
        let card = cardFrame
        let btnH = KeelControlSize.largeCapsule.height
        let btnY = card.maxY - 16 - btnH
        let fieldY = btnY - 14 - 26

        confirmationField.frame = CGRect(x: card.minX + 18, y: fieldY, width: card.width - 36, height: 26)

        let gap: CGFloat = 8
        let btnW = floor((card.width - 36 - gap) * 0.5)
        if theme.layoutDirection == .rightToLeft {
            resetButton.frame = CGRect(x: card.minX + 18, y: btnY, width: btnW, height: btnH)
            cancelButton.frame = CGRect(x: card.minX + 18 + btnW + gap, y: btnY, width: btnW, height: btnH)
        } else {
            cancelButton.frame = CGRect(x: card.minX + 18, y: btnY, width: btnW, height: btnH)
            resetButton.frame = CGRect(x: card.minX + 18 + btnW + gap, y: btnY, width: btnW, height: btnH)
        }
    }

    /// What the reset clears and keeps is drawn; VoiceOver reads it here, before the field.
    override public func accessibilityChildren() -> [Any]? {
        let card = cardFrame
        let text = CGRect(x: card.minX + 18, y: card.minY + 44, width: card.width - 36, height: max(0, confirmationField.frame.minY - card.minY - 56))
        let spoken = [form.text, form.clears, form.keeps].map { $0.replacingOccurrences(of: "**", with: "") }.joined(separator: " ")
        return [KeelChoiceElement.text(spoken, rect: text, in: self)] + (super.accessibilityChildren() ?? [])
    }

    override public func mouseDown(with event: NSEvent) {
        // Intercepts clicks behind the Reset Keel dialog.
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            Task { @MainActor in
                await viewModel.cancelReset()
            }
            return
        }
        super.keyDown(with: event)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.scrim.setFill()
        bounds.fill()

        let card = cardFrame
        let r = KeelMetrics.alertCornerRadius
        let fill = theme.glassFill(
            for: .alert,
            isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
        )
        KeelDrawing.fillRoundedRect(card, radius: r, color: fill)
        KeelDrawing.strokeRoundedRect(card, radius: r, lineWidth: 1.0, color: theme.glassBorderRing)

        let innerX = card.minX + 18
        let innerW = max(0, card.width - 36)
        var y = card.minY + 18

        KeelTypography.drawSingleLine(
            form.title,
            in: CGRect(x: innerX, y: y, width: innerW, height: 18),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false),
            color: theme.glassInk,
            alignment: .center
        )
        y += 26

        let bodyAttr = NSAttributedString(
            string: form.text,
            attributes: paragraphAttributes(color: theme.glassSecondaryInk, bold: false)
        )
        let bodyH = measureAttributed(bodyAttr, width: innerW)
        bodyAttr.draw(with: CGRect(x: innerX, y: y, width: innerW, height: bodyH + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
        y += bodyH + 10

        let detailsAttr = buildClearsAndKeepsAttributedString()
        let detailsH = measureAttributed(detailsAttr, width: innerW)
        detailsAttr.draw(with: CGRect(x: innerX, y: y, width: innerW, height: detailsH + 4), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private func paragraphAttributes(color: NSColor, bold: Bool) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byWordWrapping
        p.minimumLineHeight = 16
        p.maximumLineHeight = 16
        return [
            .font: KeelTypography.systemFont(ofSize: 12, weight: bold ? .semibold : .regular, tabularDigits: false),
            .foregroundColor: color,
            .paragraphStyle: p
        ]
    }

    /// Formats `**Clears** ...` and `**Keeps** ...` markdown bold markers into an `NSAttributedString`.
    private func buildClearsAndKeepsAttributedString() -> NSAttributedString {
        let combined = "\(form.clears)\n\(form.keeps)"
        let result = NSMutableAttributedString()
        let normalAttrs = paragraphAttributes(color: theme.glassSecondaryInk, bold: false)
        let boldAttrs = paragraphAttributes(color: theme.glassInk, bold: true)

        let parts = combined.components(separatedBy: "**")
        for (idx, part) in parts.enumerated() where !part.isEmpty {
            let isBold = (idx % 2 == 1)
            result.append(NSAttributedString(string: part, attributes: isBold ? boldAttrs : normalAttrs))
        }
        return result
    }

    private func measureAttributed(_ attr: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attr.length > 0, width > 0 else { return 0 }
        let box = attr.boundingRect(
            with: CGSize(width: width, height: 300),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return ceil(box.height)
    }
}
