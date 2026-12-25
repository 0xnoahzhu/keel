import AppKit
import KeelCore
import KeelUI

/// `Contracts [ 60 ] of 60 held` in the review of an exercise (A87). All of them are proposed; the arrow keys step.
@MainActor
final class ExerciseContractsView: KeelFlippedView, KeelThemeable {
    static var height: CGFloat { KeelControlSize.medium.height }
    private static let fieldWidth: CGFloat = 96
    private static let gap: CGFloat = 8

    let field: KeelTextField
    var theme: KeelTheme {
        didSet {
            field.theme = theme
            needsDisplay = true
        }
    }

    private var labelText = ""
    private var ofText = ""
    private var hasProblem = false

    init(theme: KeelTheme) {
        self.theme = theme
        field = KeelTextField(size: .medium, alignment: .right, theme: theme)
        field.usesFiguresFont = true
        super.init(frame: .zero)
        // Return and Esc are those of the review.
        field.onCommit = { [weak field] _ in field?.passKeyOn() }
        addSubview(field)
        field.takesKeyboardInPlace()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ review: OrderReviewViewModel, text: String) {
        set(\.labelText, review.contractsLabel)
        set(\.ofText, review.contractsProblem ?? review.contractsOfText)
        if field.text != text { field.text = text }
        field.set(\.isEnabled, !review.arming.isSending && !review.isAnswerUnknown)
        // Only the red border: the sentence takes the place of `of 60 held`, so that nothing below the field moves.
        hasProblem = review.contractsProblem != nil
        field.set(\.errorText, hasProblem ? " " : nil)
        field.setAccessibilityLabel("\(review.contractsLabel), \(review.contractsOfText)")
        field.setAccessibilityHelp(review.contractsProblem)
        needsLayout = true
        needsDisplay = true
    }

    private var labelWidth: CGFloat { ceil(KeelTypography.measureSingleLine(labelText, font: KeelTypography.font(.body)).width) + 1 }

    override func layout() {
        super.layout()
        field.frame = CGRect(x: labelWidth + Self.gap, y: 0, width: Self.fieldWidth, height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = KeelTypography.font(.body)
        KeelTypography.drawSingleLine(
            labelText, in: CGRect(x: 0, y: 0, width: labelWidth, height: bounds.height), font: font, color: theme.text, alignment: .left
        )
        let ofX = labelWidth + Self.gap * 2 + Self.fieldWidth
        KeelTypography.drawSingleLine(
            ofText, in: CGRect(x: ofX, y: 0, width: max(0, bounds.width - ofX), height: bounds.height), font: font,
            color: hasProblem ? theme.danger : theme.muted, alignment: .left
        )
    }
}
