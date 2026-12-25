import AppKit
import KeelCore
import KeelUI

/// "Signed in to PAPER DU•••4821": what IB Gateway is signed in to, as one line of Settings, Connection (`PLAN.md` A62).
@MainActor
final class SettingsLoginView: KeelFlippedView, KeelThemeable {
    let tagView: KeelTagView
    private(set) var numbers = ""
    private var label = ""

    var theme: KeelTheme {
        didSet {
            tagView.theme = theme
            needsDisplay = true
        }
    }

    private static let gap: CGFloat = 6
    private var labelFont: NSFont { KeelTypography.font(.body, tabularDigits: false) }
    private var numbersFont: NSFont { KeelTypography.figures(.body) }

    init(theme: KeelTheme) {
        self.theme = theme
        tagView = KeelTagView(text: "", tone: .warning, isCompact: true, theme: theme)
        super.init(frame: .zero)
        addSubview(tagView)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ login: SettingsLogin, label: String) {
        (self.label, numbers) = (label, login.numbers)
        tagView.model = KeelTagModel(text: login.modeText, tone: login.isLive ? .danger : .warning, isCompact: true)
        tagView.setAccessibilityElement(false)
        let words = "\(label) \(login.modeText) \(login.numbers)"
        setAccessibilityLabel(words)
        setAccessibilityValue(words)
        needsLayout = true
        needsDisplay = true
    }

    private var labelWidth: CGFloat { ceil(KeelTypography.measureSingleLine(label, font: labelFont).width) + 1 }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: KeelTypography.lineHeight(16)) }

    override func layout() {
        super.layout()
        let size = tagView.intrinsicContentSize
        tagView.frame = CGRect(x: labelWidth + Self.gap, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        let isCut = numbersRect.width < KeelTypography.measureSingleLine(numbers, font: numbersFont).width
        toolTip = isCut ? numbers : nil
    }

    private var numbersRect: CGRect {
        CGRect(x: tagView.frame.maxX + Self.gap, y: 0, width: max(0, bounds.width - tagView.frame.maxX - Self.gap), height: bounds.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            label, in: CGRect(x: 0, y: 0, width: labelWidth, height: bounds.height), font: labelFont, color: theme.text, alignment: .left
        )
        KeelTypography.drawSingleLine(numbers, in: numbersRect, font: numbersFont, color: theme.text, alignment: .left)
    }
}
