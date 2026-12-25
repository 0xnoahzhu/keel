import AppKit
import KeelCore
import KeelUI

/// Portfolio when there is nothing to list: positions, orders and fills of an earlier day, which IB does not keep (A42), or the time
/// before Keel is connected (G05). The tabs stay.
@MainActor
final class PortfolioMessageView: KeelGroundView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            tabBar.theme = theme
            needsDisplay = true
        }
    }
    var onSelectTab: ((PortfolioTabId) -> Void)?
    /// What the page's own buttons take at the end of the row (A60).
    var roomForTools: CGFloat = 0 {
        didSet { if roomForTools != oldValue { needsLayout = true } }
    }
    private(set) var toolsBarY: CGFloat = 0
    var onToolsBarYChanged: (() -> Void)?
    let tabBar: KeelTabBar
    private var title = "", text = ""

    init(theme: KeelTheme) {
        self.theme = theme
        tabBar = KeelTabBar(tabs: [], theme: theme)
        tabBar.keepsRoomForCounts = true
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        addSubview(tabBar)
        tabBar.onSelectTab = { [weak self] id in PortfolioTabId(rawValue: id).map { self?.onSelectTab?($0) } }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// True when it stands in the place of the lists and tiles of the account.
    func sync(_ portfolio: PortfolioViewModel, localizer: Localizer) -> Bool {
        let isShown = !portfolio.isAccountKnown || portfolio.isNotConnectedYet
        hide(!isShown)
        guard isShown else { return false }
        setAccessibilityLabel(localizer.string("page.portfolio"))
        tabBar.setAccessibilityLabel(localizer.string("page.portfolio"))
        tabBar.tabs = portfolio.tabs.map { KeelTabItem(id: $0.id.rawValue, title: $0.title, countText: $0.countText) }
        tabBar.selectedTabId = portfolio.activeTab.rawValue
        let words = portfolio.isNotConnectedYet ? "start.portfolio" : "portfolio.past"
        (title, text) = (localizer.string("\(words).title"), localizer.string("\(words).text"))
        needsLayout = true
        needsDisplay = true
        return true
    }

    private var messageRect: CGRect {
        let top = toolsBarY + 36
        return CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }

    override func layout() {
        super.layout()
        let size = tabBar.intrinsicContentSize
        let barEnd = bounds.width - 24
        let toolsRightLimit = roomForTools > 0 ? barEnd - roomForTools : barEnd
        let fitsOneLine = roomForTools == 0 || 24 + size.width <= toolsRightLimit
        let nextToolsBarY: CGFloat = fitsOneLine ? 0 : 34
        let tabMaxWidth = fitsOneLine ? max(0, toolsRightLimit - 24) : max(0, barEnd - 24)
        tabBar.frame = CGRect(x: 24, y: (36 - size.height) / 2, width: min(size.width, tabMaxWidth), height: size.height)
        if nextToolsBarY != toolsBarY {
            toolsBarY = nextToolsBarY
            onToolsBarYChanged?()
            needsDisplay = true
        }
    }

    override var ground: NSColor { theme.background }
    override var paintedParts: [CGRect] { [PageMessage.words(in: messageRect, hasButton: false)] }

    override func paint(_ dirtyRect: CGRect) {
        PageMessage.draw(title: title, text: text, in: messageRect, hasButton: false, theme: theme)
    }

    override func accessibilityChildren() -> [Any]? {
        [PageAccessibilityElement.make(label: "\(title). \(text)", rect: messageRect, in: self)] + (super.accessibilityChildren() ?? [])
    }
}
