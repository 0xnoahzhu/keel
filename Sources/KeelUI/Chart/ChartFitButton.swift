import AppKit

/// `Auto`, under the axis of the prices: it stands there only while the prices are not fitted to the candles in view (`PLAN.md` A119).
@MainActor
final class ChartFitButton: NSButton {
    var onPress: (() -> Void)?
    private var shownTheme: KeelTheme?

    init() {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        focusRingType = .exterior
        refusesFirstResponder = false
        target = self
        action = #selector(pressed)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Programmatic AppKit only") }

    private static let font = KeelTypography.systemFont(ofSize: 11, weight: .medium)

    var widthNeeded: CGFloat { ceil(KeelTypography.measureSingleLine(title, font: Self.font).width) + 12 }

    func show(title: String, toolTip: String?, theme: KeelTheme) {
        if self.toolTip != toolTip { self.toolTip = toolTip }
        guard self.title != title || shownTheme != theme else { return }
        shownTheme = theme
        attributedTitle = NSAttributedString(string: title, attributes: [.font: Self.font, .foregroundColor: theme.text])
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = theme.panel.cgColor
            layer?.borderColor = theme.separator.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shownTheme = nil
        superview?.needsDisplay = true
    }

    @objc private func pressed() { onPress?() }
}
