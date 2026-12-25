import AppKit
import KeelCore
import KeelUI

/// The line of the connection in Settings, Connection (`PLAN.md` A120): at its left what IB Gateway is signed in to, or a sentence, and what
/// belongs to it below; at its right `Connect`, or the green dot. It is one view in every state, so that nothing around it is built anew.
@MainActor
final class SettingsConnectionView: KeelFlippedView, KeelThemeable, KeelPrivateParts {
    let loginView: SettingsLoginView
    let connectButton: KeelButton
    private var connection: SettingsConnection?
    private var label = ""
    private var help = ""

    var theme: KeelTheme {
        didSet {
            loginView.theme = theme
            connectButton.theme = theme
            needsDisplay = true
        }
    }

    private static let gap: CGFloat = 10
    private static let dot: CGFloat = 8

    init(theme: KeelTheme, onConnect: @escaping () -> Void) {
        self.theme = theme
        loginView = SettingsLoginView(theme: theme)
        connectButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme, onAction: onConnect)
        super.init(frame: .zero)
        addSubview(loginView)
        addSubview(connectButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ connection: SettingsConnection, row: SettingsRow) {
        self.connection = connection
        (label, help) = (row.label, row.help ?? "")
        if let login = connection.login { loginView.show(login, label: row.label) }
        loginView.isHidden = connection.login == nil
        connectButton.isHidden = connection.connectedText != nil
        connectButton.title = connection.connectTitle
        connectButton.isEnabled = connection.offReason == nil
        connectButton.disabledReason = connection.offReason
        connectButton.setAccessibilityHelp([label, help].filter { !$0.isEmpty }.joined(separator: " "))
        needsLayout = true
        needsDisplay = true
    }

    private var font: NSFont { KeelTypography.font(.body) }

    /// What the texts leave free at the right.
    var trailingWidth: CGFloat {
        guard let text = connection?.connectedText else { return connectButton.intrinsicContentSize.width }
        return Self.dot + 6 + ceil(KeelTypography.measureSingleLine(text, font: font).width) + 1
    }

    private var textWidth: CGFloat { max(0, bounds.width - trailingWidth - Self.gap) }
    private var labelRect: CGRect { CGRect(x: 0, y: 8, width: textWidth, height: KeelTypography.lineHeight(16)) }
    private var helpRect: CGRect {
        CGRect(x: 0, y: labelRect.maxY + 1, width: textWidth, height: max(14, bounds.height - labelRect.maxY - 5))
    }

    var privateParts: [CGRect] { connection?.isHelpPrivate == true ? [helpRect] : [] }
    var coverColor: NSColor { theme.muted }

    override func layout() {
        super.layout()
        loginView.frame = labelRect
        let size = CGSize(width: connectButton.intrinsicContentSize.width, height: KeelControlSize.medium.height)
        connectButton.frame = CGRect(x: bounds.width - size.width, y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override func accessibilityChildren() -> [Any]? {
        guard let connection else { return [] }
        let state: Any = connection.login != nil ? loginView : KeelChoiceElement.text(label, value: help, rect: labelRect.union(helpRect), in: self)
        let trailing: Any = connection.connectedText.map {
            KeelChoiceElement.text($0, rect: CGRect(x: bounds.width - trailingWidth, y: 0, width: trailingWidth, height: bounds.height), in: self)
        } ?? connectButton
        return [state, trailing]
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let connection else { return }
        if connection.login == nil {
            KeelTypography.drawSingleLine(label, in: labelRect, font: font, color: theme.text, alignment: .left)
        }
        KeelTypography.drawWrapped(help, in: helpRect, style: .subheadline, color: theme.muted, alignment: .left)
        guard let text = connection.connectedText else { return }
        let x = bounds.width - trailingWidth
        KeelDrawing.fillRoundedRect(
            CGRect(x: x, y: (bounds.height - Self.dot) / 2, width: Self.dot, height: Self.dot), radius: Self.dot / 2, color: theme.baseGreen
        )
        KeelTypography.drawSingleLine(
            text, in: CGRect(x: x + Self.dot + 6, y: 0, width: trailingWidth - Self.dot - 6, height: bounds.height), font: font, color: theme.text,
            alignment: .left
        )
    }
}
