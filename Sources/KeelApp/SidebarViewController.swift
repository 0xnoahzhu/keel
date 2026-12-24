import AppKit
import KeelCore
import KeelStorage
import KeelUI

/// Edge-to-edge `264 pt` (`212...340 pt` resizable) Liquid Glass sidebar hosting the 4 top-level workspace destinations
/// (`Portfolio`, `Trade`, `Charts` with the live count of working orders) above `ListPaneView`
/// (`PLAN.md` A01, `LIQUID-GLASS-RULES.md` §4, `MACOS27-MEASURED.md` §3, `ANSWERS.md`).
@MainActor
public final class SidebarViewController: NSViewController {
    public let store: KeelStore
    public let listPaneView: ListPaneView

    public var topClearanceHeight: CGFloat = KeelMetrics.toolbarHeight {
        didSet {
            if topClearanceHeight != oldValue {
                sidebarView.topClearanceHeight = topClearanceHeight
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            sidebarView.theme = theme
            listPaneView.theme = theme
        }
    }

    private let sidebarView: SidebarContainerView
    private var observerToken: UUID?
    private var lastDestinationsKey: DestinationsKey?

    private struct DestinationsKey: Equatable {
        let page: WorkspacePageId
        let workingOrders: Int
        let unreadNotifs: Int
        let language: SupportedLanguage
    }

    /// The notifications have the bell of the toolbar, whose list opens their page, and a command in View (A60).
    static let places = WorkspacePageId.allCases.filter { $0 != .notifications }

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.listPaneView = ListPaneView(store: store, isEmbeddedInSidebar: true, theme: theme)
        self.sidebarView = SidebarContainerView(listPaneView: listPaneView, theme: theme)
        super.init(nibName: nil, bundle: nil)

        sidebarView.onSelectPage = { [weak self] page in
            guard let self else { return }
            let cmd: CommandId
            switch page {
            case .portfolio: cmd = .portfolio
            case .trade: cmd = .trade
            case .charts: cmd = .charts
            case .history: cmd = .history
            case .notifications: cmd = .notifications
            }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(cmd)
            }
        }

        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.isSidebarVisible
        }) { [weak self] in
            self?.reloadDestinationsFromStore(force: false)
        }
        reloadFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = sidebarView
    }

    public func reloadFromStore() {
        reloadDestinationsFromStore(force: true)
        listPaneView.reloadFromStore()
    }

    private func reloadDestinationsFromStore(force: Bool) {
        let loc = store.localizer
        // While the connection is lost nobody knows how many still work.
        let workingOrders = store.isPortfolioKnown && store.connectionState.isConnected ? store.liveOpenOrders.filter { $0.status.isWorking }.count : 0
        let unreadNotifs = store.shownNotificationBadge.unreadCount
        let key = DestinationsKey(
            page: store.navigation.page,
            workingOrders: workingOrders,
            unreadNotifs: unreadNotifs,
            language: loc.language
        )
        guard force || key != lastDestinationsKey else { return }
        lastDestinationsKey = key

        let pb = store.phraseBook
        let a11y = store.accessibilityLabels

        let items: [SidebarDestinationItem] = Self.places.map { page in
            let symbolName: String
            let badgeCount: Int
            let badgeTip: String?
            switch page {
            case .portfolio:
                symbolName = "briefcase"
                badgeCount = workingOrders
                badgeTip = workingOrders > 0
                    ? loc.format(workingOrders == 1 ? "toolbar.workingOrdersOne" : "toolbar.workingOrdersMany", workingOrders)
                    : nil
            case .trade:
                symbolName = KeelDrawing.candlesSymbolName
                badgeCount = 0
                badgeTip = nil
            case .charts:
                symbolName = "square.grid.2x2"
                badgeCount = 0
                badgeTip = nil
            case .history:
                symbolName = "clock"
                badgeCount = 0
                badgeTip = nil
            case .notifications:
                symbolName = "bell"
                badgeCount = unreadNotifs
                badgeTip = unreadNotifs > 0
                    ? loc.format(unreadNotifs == 1 ? "toolbar.unreadNotificationsOne" : "toolbar.unreadNotificationsMany", unreadNotifs)
                    : nil
            }
            return SidebarDestinationItem(
                page: page,
                title: pb.pageTitle(page),
                symbolName: symbolName,
                isSelected: store.navigation.page == page,
                badgeCount: badgeCount,
                badgeToolTip: badgeTip,
                accessibilityLabel: a11y.sidebarDestinationLabel(page: page, badgeCount: badgeCount)
            )
        }
        sidebarView.destinations = items
    }
}

struct SidebarDestinationItem: Sendable, Hashable {
    let page: WorkspacePageId
    let title: String
    let symbolName: String
    let isSelected: Bool
    let badgeCount: Int
    let badgeToolTip: String?
    let accessibilityLabel: String

    /// The symbols fill their square differently: with these sizes all four are about 15 high.
    var symbolPointSize: CGFloat {
        switch symbolName {
        case "square.grid.2x2": 16
        case "clock": 15
        default: 13.5
        }
    }
}

@MainActor
private final class SidebarContainerView: KeelFlippedView, KeelThemeable {
    let glassSurface: KeelGlassSurfaceView
    let listPaneView: ListPaneView

    var destinations: [SidebarDestinationItem] = [] {
        didSet {
            rebuildDestinationButtons()
            needsLayout = true
            needsDisplay = true
        }
    }

    var topClearanceHeight: CGFloat = KeelMetrics.toolbarHeight {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            glassSurface.theme = theme
            navBottomDivider.theme = theme
            trailingEdgeDivider.theme = theme
            for btn in rowButtons { btn.theme = theme }
            needsDisplay = true
        }
    }

    var onSelectPage: ((WorkspacePageId) -> Void)?

    private var rowButtons: [SidebarNavRowButton] = []
    private let navBottomDivider: SidebarHairlineView
    private let trailingEdgeDivider: SidebarHairlineView

    init(listPaneView: ListPaneView, theme: KeelTheme) {
        self.listPaneView = listPaneView
        self.theme = theme
        self.glassSurface = KeelGlassSurfaceView(
            kind: .sidebarPane,
            cornerRadius: 0,
            drawsRimAndBorder: false,
            theme: theme
        )
        self.navBottomDivider = SidebarHairlineView(isTrailingEdge: false, theme: theme)
        self.trailingEdgeDivider = SidebarHairlineView(isTrailingEdge: true, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(glassSurface)
        addSubview(listPaneView)
        addSubview(navBottomDivider)
        addSubview(trailingEdgeDivider)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func rebuildDestinationButtons() {
        if rowButtons.count != destinations.count {
            for b in rowButtons { b.removeFromSuperview() }
            rowButtons.removeAll()
            for item in destinations {
                let page = item.page
                let btn = SidebarNavRowButton(item: item, theme: theme) { [weak self] in
                    self?.onSelectPage?(page)
                }
                addSubview(btn, positioned: .below, relativeTo: trailingEdgeDivider)
                rowButtons.append(btn)
            }
        } else {
            for (idx, item) in destinations.enumerated() {
                rowButtons[idx].item = item
            }
        }
    }

    /// The line between the side bar and the page.
    private static let edgeWidth: CGFloat = 0.5

    private var navSectionBottomY: CGFloat {
        topClearanceHeight + CGFloat(destinations.count) * KeelMetrics.sidebarRowHeight + 5
    }

    override func layout() {
        super.layout()
        glassSurface.frame = bounds

        var y = topClearanceHeight
        let rowW = max(0, bounds.width - 20)
        for btn in rowButtons {
            btn.frame = CGRect(x: 10, y: y, width: rowW, height: KeelMetrics.sidebarRowHeight)
            y += KeelMetrics.sidebarRowHeight
        }

        let divY = navSectionBottomY
        navBottomDivider.frame = CGRect(x: 0, y: divY, width: bounds.width, height: 1)

        let listTop = divY + 1
        listPaneView.frame = CGRect(
            x: 0,
            y: listTop,
            width: max(0, bounds.width - Self.edgeWidth),
            height: max(0, bounds.height - listTop)
        )

        let edgeX = theme.layoutDirection == .rightToLeft ? 0 : max(0, bounds.width - Self.edgeWidth)
        trailingEdgeDivider.frame = CGRect(x: edgeX, y: 0, width: Self.edgeWidth, height: bounds.height)
    }
}

@MainActor
private final class SidebarHairlineView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    private let isTrailingEdge: Bool

    init(isTrailingEdge: Bool, theme: KeelTheme) {
        self.isTrailingEdge = isTrailingEdge
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        // With more contrast the pane has the ring of the glass at its edge, as a popover has.
        (isTrailingEdge && theme.increaseContrast ? theme.glassBorderRing : theme.glassDivider).setFill()
        bounds.fill()
    }
}

@MainActor
private final class SidebarNavRowButton: KeelFlippedView, KeelThemeable {
    var item: SidebarDestinationItem {
        didSet {
            setAccessibilityLabel(item.accessibilityLabel)
            toolTip = item.badgeToolTip
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    let onSelect: () -> Void
    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(item: SidebarDestinationItem, theme: KeelTheme, onSelect: @escaping () -> Void) {
        self.item = item
        self.theme = theme
        self.onSelect = onSelect
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.accessibilityLabel)
        toolTip = item.badgeToolTip
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        onSelect()
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        if item.isSelected {
            KeelDrawing.fillRoundedRect(rect, radius: 7.5, color: theme.selectedRowOverlay)
        } else if isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: 7.5, color: theme.hoverOverlay)
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let iconX = isRTL ? (rect.maxX - 29.5) : 9.5
        let iconBox = CGRect(x: iconX, y: rect.midY - 7.5, width: 20, height: 15)
        KeelDrawing.drawSymbol(
            named: item.symbolName,
            in: iconBox,
            pointSize: item.symbolPointSize,
            weight: .medium,
            color: theme.accent
        )

        var badgeReserve: CGFloat = 10
        if item.badgeCount > 0 {
            let countText = "\(item.badgeCount)"
            let bFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: true)
            let bW = max(16, ceil(KeelTypography.measureSingleLine(countText, font: bFont).width + 10))
            let bH: CGFloat = 16
            let bX = isRTL ? 10 : (rect.maxX - 10 - bW)
            let bRect = CGRect(x: bX, y: rect.midY - bH * 0.5, width: bW, height: bH)
            KeelDrawing.fillRoundedRect(bRect, radius: bH * 0.5, color: theme.controlFill)
            KeelTypography.drawSingleLine(countText, in: bRect, font: bFont, color: theme.text, alignment: .center)
            badgeReserve = 10 + bW + 8
        }

        let titleFont = KeelTypography.systemFont(
            ofSize: 13,
            weight: item.isSelected ? .semibold : .regular,
            tabularDigits: false
        )
        let titleX = isRTL ? badgeReserve : 36.5
        let titleW = max(0, rect.width - 36.5 - badgeReserve)
        let titleRect = CGRect(x: titleX, y: 0, width: titleW, height: rect.height)
        KeelTypography.drawSingleLine(
            item.title,
            in: titleRect,
            font: titleFont,
            color: theme.glassInk,
            alignment: isRTL ? .right : .left
        )
    }
}
