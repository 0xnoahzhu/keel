import AppKit

/// One quiet line at the foot of a sheet or a popover: no box, no button, and it goes by itself (`PLAN.md` A124, point 4).
public final class KeelQuietLineView: KeelFlippedView, KeelThemeable {
    public let text: String
    public let tone: KeelNoteTone
    public var theme: KeelTheme { didSet { needsDisplay = true } }

    public init(text: String, tone: KeelNoteTone = .neutral, theme: KeelTheme = .default) {
        (self.text, self.tone, self.theme) = (text, tone, theme)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(text)
        setAccessibilityValue(text)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var font: NSFont { KeelTypography.font(.callout, tabularDigits: true) }
    private var symbolName: String? { tone == .neutral ? nil : tone == .warning ? "exclamationmark.triangle" : "xmark.octagon" }
    private var textX: CGFloat { symbolName == nil ? 0 : 20 }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let height = (text as NSString).boundingRect(
            with: CGSize(width: max(20, width - textX), height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
        ).height
        return max(22, ceil(height) + 4)
    }

    public override func draw(_ dirtyRect: NSRect) {
        if let symbolName {
            KeelDrawing.drawSymbol(
                named: symbolName, in: CGRect(x: 0, y: 4, width: 14, height: 14), pointSize: 12, color: tone == .warning ? theme.warning : theme.danger
            )
        }
        (text as NSString).draw(
            with: CGRect(x: textX, y: 3, width: bounds.width - textX, height: bounds.height - 3), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .foregroundColor: tone == .neutral ? theme.muted : theme.text]
        )
    }

    /// Puts the line of `text` into `host`, or takes the one that is there away. The same words keep their view.
    @discardableResult
    public static func sync(_ line: inout KeelQuietLineView?, text: String?, tone: KeelNoteTone = .neutral, in host: NSView, theme: KeelTheme) -> KeelQuietLineView? {
        if let old = line, old.text == text, old.tone == tone {
            old.theme = theme
            return old
        }
        line?.removeFromSuperview()
        line = text.map { KeelQuietLineView(text: $0, tone: tone, theme: theme) }
        if let line { host.addSubview(line) }
        return line
    }
}
