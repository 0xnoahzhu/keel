import AppKit
import KeelCore
import KeelUI

/// What the upper edge of the window says while the toolbar is hidden: the page, and the account with its PAPER or LIVE (`PLAN.md` A94).
/// It stands in the middle, as macOS shows the title of a window; the window can be moved by it.
@MainActor
final class HiddenToolbarTitleView: KeelFlippedView, KeelThemeable {
    /// Matches the 52 pt head so the page title sits on one line with the standard window buttons at 19 / 19.
    static let height: CGFloat = KeelMetrics.toolbarHeight

    let accountTitle: AccountTitleView
    private(set) var titleText = ""
    private static let font = KeelTypography.font(.title2, tabularDigits: false)
    /// The close button and its neighbors, when the sidebar is hidden.
    var leadingRoom: CGFloat = 0 { didSet { if leadingRoom != oldValue { needsLayout = true } } }
    private var titleRect: CGRect = .zero

    var theme: KeelTheme {
        didSet {
            accountTitle.theme = theme
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        accountTitle = AccountTitleView(theme: theme)
        super.init(frame: .zero)
        addSubview(accountTitle)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var mouseDownCanMoveWindow: Bool { true }

    func show(_ status: ToolbarStatusSnapshot, isAccountOpen: Bool, localizer: Localizer) {
        titleText = status.pageTitle
        accountTitle.show(status, isOpen: isAccountOpen, localizer: localizer)
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let account = accountTitle.intrinsicContentSize
        let titleWidth = KeelTypography.measureSingleLine(titleText, font: Self.font).width.rounded(.up) + 2
        let gap: CGFloat = account.width > 0 ? 3 : 0
        let total = titleWidth + gap + account.width
        let x = max(leadingRoom, ((bounds.width - total) / 2).rounded())
        let titleH = KeelTextStyle.title2.lineHeight
        titleRect = CGRect(x: x, y: ((bounds.height - titleH) / 2).rounded(), width: titleWidth, height: titleH)
        accountTitle.frame = CGRect(
            x: titleRect.maxX + gap, y: ((bounds.height - account.height) / 2).rounded(), width: account.width, height: account.height
        )
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let ink = theme.text.withAlphaComponent(theme.text.alphaComponent * (theme.isWindowInactive ? 0.5 : 1))
        KeelTypography.drawSingleLine(titleText, in: titleRect, font: Self.font, color: ink, alignment: .left)
    }
}
