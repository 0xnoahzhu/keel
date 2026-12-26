import AppKit
import KeelCore
import KeelUI

/// `Forgot PIN?` -> `Reset Keel?` confirmation dialog requiring exact `RESET` entry (`A09`, `A154`).
/// Wraps `KeelConfirmationAlertView` so Reset Keel shares the single macOS 27 glass alert layout with every other question.
@MainActor
public final class ResetKeelDialog: KeelFlippedView, KeelThemeable {
    private static let cancelButtonId = "cancel"
    private static let resetButtonId = "reset"
    private let alertId = UUID()

    public let viewModel: LockScreenViewModel

    public var form: LockResetForm {
        didSet {
            syncFromForm()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            alertView.theme = theme
            alertView.attributedMessage = Self.buildAttributedMessage(form: form, theme: theme.onGlass)
            needsLayout = true
        }
    }

    public let alertView: KeelConfirmationAlertView
    public let confirmationField: KeelTextField
    public var cancelButton: KeelButton { alertView.buttonView(forId: Self.cancelButtonId)! }
    public var resetButton: KeelButton { alertView.buttonView(forId: Self.resetButtonId)! }

    public var cardFrame: CGRect { alertView.alertCardFrame }

    public init(viewModel: LockScreenViewModel, form: LockResetForm, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.form = form
        self.theme = theme
        let field = KeelTextField(
            text: form.typedText,
            placeholder: form.fieldLabel,
            accessibilityLabel: form.fieldLabel,
            size: .medium,
            alignment: .left,
            theme: theme.onGlass
        )
        self.confirmationField = field
        self.alertView = KeelConfirmationAlertView(
            overlay: Self.makeOverlay(for: form, id: alertId),
            attributedMessage: Self.buildAttributedMessage(form: form, theme: theme.onGlass),
            accessoryField: field,
            theme: theme
        )
        super.init(frame: .zero)

        field.onTextChanged = { [weak self] typed in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.typeResetText(typed)
            }
        }
        field.onCommit = { [weak self] _ in
            guard let self, self.form.canSubmit else { return }
            Task { @MainActor in
                _ = await self.viewModel.confirmReset()
            }
        }
        field.onCancel = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.cancelReset()
            }
        }

        alertView.onSelectButton = { [weak self] buttonId, _ in
            guard let self else { return }
            Task { @MainActor in
                if buttonId == Self.resetButtonId {
                    _ = await self.viewModel.confirmReset()
                } else {
                    await self.viewModel.cancelReset()
                }
            }
        }

        addSubview(alertView)
        syncFromForm()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func layout() {
        super.layout()
        alertView.frame = bounds
    }

    private func syncFromForm() {
        let nextOverlay = Self.makeOverlay(for: form, id: alertId)
        if alertView.overlay != nextOverlay {
            alertView.overlay = nextOverlay
        }
        alertView.attributedMessage = Self.buildAttributedMessage(form: form, theme: theme.onGlass)
        if confirmationField.text != form.typedText {
            confirmationField.text = form.typedText
        }
        confirmationField.placeholder = form.fieldLabel
        confirmationField.setAccessibilityLabel(form.fieldLabel)
        alertView.setButtonEnabled(form.canSubmit, forId: Self.resetButtonId)
        needsLayout = true
    }

    private static func makeOverlay(for form: LockResetForm, id: UUID) -> ConfirmationAlertOverlay {
        let plainMessage = [form.text, form.clears, form.keeps]
            .map { $0.replacingOccurrences(of: "**", with: "") }
            .joined(separator: "\n")
        return ConfirmationAlertOverlay(
            id: id,
            kind: .informational,
            title: form.title,
            message: plainMessage,
            buttons: [
                AlertButtonSpec(id: Self.cancelButtonId, title: form.cancelTitle, role: .cancel),
                AlertButtonSpec(id: Self.resetButtonId, title: form.submitTitle, role: .destructive)
            ]
        )
    }

    /// Formats the intro paragraph plus `**Clears** ...` and `**Keeps** ...` left-aligned in the shared 12 on 16 alert body style.
    private static func buildAttributedMessage(form: LockResetForm, theme: KeelTheme) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let introAttrs = KeelConfirmationAlertView.messageAttributes(color: theme.glassInk, bold: false, paragraphSpacing: 8)
        let normalAttrs = KeelConfirmationAlertView.messageAttributes(color: theme.glassInk, bold: false)
        let boldAttrs = KeelConfirmationAlertView.messageAttributes(color: theme.glassInk, bold: true)

        result.append(NSAttributedString(string: "\(form.text)\n", attributes: introAttrs))
        let combined = "\(form.clears)\n\(form.keeps)"
        let parts = combined.components(separatedBy: "**")
        for (idx, part) in parts.enumerated() where !part.isEmpty {
            let isBold = (idx % 2 == 1)
            result.append(NSAttributedString(string: part, attributes: isBold ? boldAttrs : normalAttrs))
        }
        return result
    }
}
