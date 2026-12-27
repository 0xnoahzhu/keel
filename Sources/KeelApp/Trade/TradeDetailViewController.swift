import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Lower half of the `Trade` page: `Book`, `News`, `Facts` and `Activity` of the symbol on show (`PLAN.md` A04,
/// `FEATURE-SPEC.md` §3, `detail.html`). `Hide Details` (`⇧⌘Y`) folds it away; the page then gives its room to the chart.
@MainActor
public final class TradeDetailViewController: NSViewController {
    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
            tabBar.theme = theme
            titleLabel.color = theme.muted
            titleLabel.alignment = .right
            bookAndTapeView.theme = theme
            newsView.theme = theme
            factsView.theme = theme
            activityView.theme = theme
            menuOverlay.theme = theme
            needsHeaderLayout = true
            surfaceView.needsLayout = true
        }
    }

    public private(set) var viewModel: TradeDetailViewModel

    public let tabBar: KeelTabBar
    public let bookAndTapeView: OrderBookAndTapeView
    public let newsView: NewsReaderView
    public let factsView: SymbolFactsAndHoursView
    public let activityView: SymbolActivityView

    static let topRowHeight = CGFloat(KeelStore.tradeDetailTabsHeight)

    private let surfaceView: TradeDetailSurfaceView
    private let titleLabel = PageLabelView(font: KeelTypography.font(.callout), alignment: .right)
    private let menuOverlay: PageMenuOverlayView
    private var builtSize: CGSize
    private var liveDragCeilingHeight: CGFloat?
    private var needsHeaderLayout = true
    private var isSyncing = false
    private var holdsReaderMarker = false
    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let loc = store.localizer
        let size = CGSize(width: 900, height: 312)
        self.builtSize = size
        self.viewModel = store.tradeDetailViewModelImmediate(
            box: ChartBox(x: 0, y: 0, width: Double(size.width), height: Double(size.height))
        )
        self.surfaceView = TradeDetailSurfaceView(theme: theme)
        self.tabBar = KeelTabBar(tabs: [], equalWidths: true, theme: theme)
        self.bookAndTapeView = OrderBookAndTapeView(localizer: loc, theme: theme)
        self.newsView = NewsReaderView(localizer: loc, theme: theme)
        self.factsView = SymbolFactsAndHoursView(localizer: loc, theme: theme)
        self.activityView = SymbolActivityView(localizer: loc, theme: theme)
        self.menuOverlay = PageMenuOverlayView(theme: theme)
        super.init(nibName: nil, bundle: nil)

        for sub in [tabBar, titleLabel, bookAndTapeView, newsView, factsView, activityView] as [NSView] {
            surfaceView.addSubview(sub)
        }
        titleLabel.color = theme.muted
        surfaceView.onLayout = { [weak self] in self?.layoutSurface() }
        wireActions()
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store, !store.isLocked else { return false }
            return Self.canBeSeen(in: store) || (self?.holdsReaderMarker == true) || (self?.menuOverlay.superview != nil)
        }) { [weak self] in self?.syncFromStore() }
        syncFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = surfaceView
    }

    // MARK: - Actions

    private func wireActions() {
        tabBar.onSelectTab = { [weak self] id in
            if let tab = TradeDetailTabId(rawValue: id) { self?.store.selectTradeDetailTab(tab) }
        }

        bookAndTapeView.bookPane.onPickLevel = { [weak self] row in
            guard let self else { return }
            self.store.clickOrderBookLevel(side: row.side, price: row.price, symbol: self.viewModel.underlyingSymbol)
        }
        bookAndTapeView.bookPane.onFlashEnded = { [weak self] in self?.store.clearFlashedOrderBookLevel() }
        bookAndTapeView.tapePane.onHoverChanged = { [weak self] isInside in
            guard let self else { return }
            self.store.setTapePointerHovered(isInside, symbol: self.viewModel.underlyingSymbol)
        }

        newsView.onOpenHeadline = { [weak self] id in
            Task { @MainActor in await self?.openArticle(id: id) }
        }
        newsView.onSelectHeadline = { [weak self] id in self?.store.selectNewsHeadline(id: id) }
        newsView.onCloseArticle = { [weak self] in self?.store.closeNewsArticle() }
        newsView.onMarkUnread = { [weak self] in self?.store.markOpenNewsArticleUnreadAndClose() }
        newsView.onReplayArticle = { [weak self] id in _ = self?.store.replayNewsArticleMoment(id: id) }
        newsView.onHeadlineMenu = { [weak self] id, anchor in
            guard let self else { return }
            self.store.selectNewsHeadline(id: id)
            self.openMenu(NewsReaderView.headlineMenuId, at: anchor, of: self.newsView, argument: id)
        }
        newsView.onProviderMenu = { [weak self] anchor in
            guard let self else { return }
            self.openMenu(NewsReaderView.providerMenuId, at: anchor, of: self.newsView, argument: nil)
        }

        factsView.onOpenSymbol = { [weak self] symbol in self?.openSymbol(symbol) }
        factsView.explained = { [weak self] english in self?.store.explained(english) ?? english }

        activityView.onSelectRow = { [weak self] row in self?.store.setSelection(row.selectionTarget) }
        activityView.onReplayRow = { [weak self] row in self?.replayMoment(of: row) }
        activityView.onOpenRow = { [weak self] row in self?.openActivityRow(row) }
        activityView.onRowMenu = { [weak self] row, anchor in
            guard let self else { return }
            self.store.setSelection(row.selectionTarget)
            guard !self.activityMenuRows(for: row).isEmpty else { return }
            self.openMenu(SymbolActivityView.rowMenuId, at: anchor, of: self.activityView, argument: row.id)
        }
        activityView.onEmptyAction = { [weak self] in self?.runEmptyAction() }

        menuOverlay.onDismiss = { [weak self] in self?.store.closePopover() }
        menuOverlay.onSelect = { [weak self] id in self?.runMenuItem(id) }
    }

    /// Opens a headline in the reader and gives the reader the keyboard, so that Up and Down go on to the next article.
    public func openArticle(id: String) async {
        guard await store.openNewsArticle(id: id) else { return }
        if store.tradeDetailState.openArticleId != nil { newsView.takeKeyboard() }
    }

    private func openSymbol(_ symbol: String) {
        Task { @MainActor [weak self] in
            await self?.store.selectSymbol(symbol, page: .trade)
        }
    }

    private func replayMoment(of row: TradeActivityRowViewModel) {
        guard row.canReplayMoment, let minute = row.minuteET else { return }
        store.replayActivityMoment(dayOffset: row.dayOffset, minuteET: minute)
    }

    private func openActivityRow(_ row: TradeActivityRowViewModel) {
        switch row.kind {
        case .notification:
            openNotification(id: row.referenceId)
        case .fill, .cancelled:
            replayMoment(of: row)
        case .order, .alert:
            break
        }
    }

    private func openNotification(id: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.store.setNotificationRead(id: id, true)
            await self.store.navigate(to: .notifications)
            self.store.setSelection(.notification(id: id))
        }
    }

    private func runEmptyAction() {
        guard let symbol = viewModel.activity.emptyActionSymbol else { return }
        if symbol == viewModel.underlyingSymbol {
            store.openOrderTicket(symbol: symbol, side: .buy)
        } else {
            openSymbol(symbol)
        }
    }

    // MARK: - Menus

    private func openMenu(_ id: String, at rect: CGRect, of view: NSView, argument: String?) {
        store.togglePopover(id, anchor: PageOverlaySupport.anchor(for: rect, of: view), argument: argument)
    }

    /// Rows of the menu that is open now, or nil when none of this pane's menus is.
    func openMenuRows() -> [KeelMenuView.Row]? {
        guard let popover = store.overlays.popover else { return nil }
        let loc = store.localizer
        switch popover.id {
        case NewsReaderView.providerMenuId:
            return viewModel.news.providerFilters.map { filter in
                .item(.init(
                    id: "provider:\(filter.providerCode ?? "")",
                    title: filter.providerCode == nil ? loc.string("tradeDetail.allProviders") : filter.title,
                    isChecked: filter.isSelected
                ))
            }
        case NewsReaderView.headlineMenuId:
            guard let headline = viewModel.news.headlines.first(where: { $0.id == popover.argument }) else { return nil }
            return [
                .item(.init(
                    id: headline.isRead ? "unread" : "read",
                    title: loc.string(headline.isRead ? "tradeDetail.markUnread" : "tradeDetail.markRead")
                )),
                .separator,
                .item(.init(id: "replay", title: loc.string("replayBar.replayThisMoment")))
            ]
        case SymbolActivityView.rowMenuId:
            guard let row = popover.argument.flatMap({ activityView.row(id: $0) }) else { return nil }
            return activityMenuRows(for: row)
        default:
            return nil
        }
    }

    private func activityMenuRows(for row: TradeActivityRowViewModel) -> [KeelMenuView.Row] {
        let loc = store.localizer
        var rows: [KeelMenuView.Row] = []
        if row.kind == .notification {
            rows.append(.item(.init(id: "openNotification", title: loc.string("tradeDetail.openNotification"))))
        }
        if row.kind == .order {
            let gate = store.currentTradeGate(forSymbol: viewModel.underlyingSymbol)
            let reason = gate.isAllowed ? store.reasonNotToCancel(orderId: row.referenceId) : gate.reason
            rows.append(.item(.init(
                id: "cancelOrder",
                title: loc.string("tradeDetail.cancelOrder"),
                isEnabled: reason == nil,
                disabledReason: reason
            )))
        }
        if row.canReplayMoment {
            if !rows.isEmpty { rows.append(.separator) }
            rows.append(.item(.init(id: "replay", title: loc.string("replayBar.replayThisMoment"))))
        }
        return rows
    }

    func runMenuItem(_ itemId: String) {
        guard let popover = store.overlays.popover else { return }
        store.closePopover()
        switch popover.id {
        case NewsReaderView.providerMenuId:
            let code = itemId.replacingOccurrences(of: "provider:", with: "")
            store.setTradeNewsProviderFilter(code.isEmpty ? nil : code)
        case NewsReaderView.headlineMenuId:
            guard let id = popover.argument else { return }
            if itemId == "replay" {
                store.replayNewsArticleMoment(id: id)
            } else {
                store.setNewsArticleRead(id: id, isRead: itemId == "read")
            }
        case SymbolActivityView.rowMenuId:
            guard let row = popover.argument.flatMap({ activityView.row(id: $0) }) else { return }
            switch itemId {
            case "openNotification": openNotification(id: row.referenceId)
            case "cancelOrder": _ = store.askCancelOrder(id: row.referenceId)
            default: replayMoment(of: row)
            }
        default:
            break
        }
    }

    // MARK: - Store

    /// The pane stands under the chart of the Trade page: not in the gallery, not beside the chain, not behind the lock.
    private static func canBeSeen(in store: KeelStore) -> Bool {
        !store.isLocked
            && store.navigation.page == .trade
            && store.navigation.tradeSubView == .chart
            && store.navigation.tradeDisplayMode == .list
            && store.settings.showTradeDetails
    }

    private var isOnShow: Bool {
        store.navigation.page == .trade && store.settings.showTradeDetails
    }

    private var lastSyncedLanguage: SupportedLanguage?

    public func syncFromStore() {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        // Only the open tab of a pane that can be seen asks IB for anything; every other state gives the lines back.
        store.syncTradeDetailNeeds(isVisible: Self.canBeSeen(in: store))
        syncReaderMarker()
        guard isOnShow || menuOverlay.superview != nil else { return }
        let prevVM = viewModel
        let lang = store.localizer.language
        let langChanged = lastSyncedLanguage != lang
        lastSyncedLanguage = lang
        rebuildViewModel()
        if langChanged || viewModel.activeTab != prevVM.activeTab || viewModel.tabs != prevVM.tabs || viewModel.title != prevVM.title || menuOverlay.superview != nil || openMenuRows() != nil {
            surfaceView.needsLayout = true
        }
    }

    /// Escape closes an open article before anything else (`detail.js` `esc`): while one is open it is the store's transient
    /// tool, and the article closes once Escape has cleared that.
    private func syncReaderMarker() {
        let isReading = isOnShow
            && store.tradeDetailState.activeTab == .news
            && store.tradeDetailState.openArticleId != nil
        let marker = store.overlays.activeTransientToolId
        if isReading {
            if marker == nil {
                if holdsReaderMarker {
                    holdsReaderMarker = false
                    store.closeNewsArticle()
                } else {
                    holdsReaderMarker = true
                    store.setActiveTransientTool(KeelStore.newsReaderToolId)
                }
            } else if marker != KeelStore.newsReaderToolId {
                holdsReaderMarker = false
            }
        } else {
            holdsReaderMarker = false
            if marker == KeelStore.newsReaderToolId {
                store.setActiveTransientTool(nil)
            }
        }
    }

    /// Pre-fills the Book/Tape model once for the maximum height reachable during a live drag or height animation,
    /// so dragging never rebuilds the model per pixel while steady-state updates only build visible rows.
    func setLiveDragCeilingHeight(_ ceiling: CGFloat?) {
        guard liveDragCeilingHeight != ceiling else { return }
        liveDragCeilingHeight = ceiling
        if surfaceView.bounds.width > 0, surfaceView.bounds.height > 0 {
            builtSize = surfaceView.bounds.size
            rebuildViewModel()
        }
    }

    private func rebuildViewModel() {
        let modelHeight = max(builtSize.height, liveDragCeilingHeight ?? 0)
        viewModel = store.tradeDetailViewModelImmediate(
            box: ChartBox(x: 0, y: 0, width: Double(builtSize.width), height: Double(modelHeight))
        )
        applyViewModel()
    }

    private func applyViewModel() {
        let loc = store.localizer
        tabBar.setAccessibilityLabel(viewModel.title)
        tabBar.tabs = viewModel.tabs.map { KeelTabItem(id: $0.id.rawValue, title: $0.title) }
        tabBar.selectedTabId = viewModel.activeTab.rawValue
        titleLabel.text = viewModel.title
        titleLabel.toolTip = viewModel.title

        switch viewModel.activeTab {
        case .book:
            bookAndTapeView.bookPane.localizer = loc
            bookAndTapeView.tapePane.localizer = loc
            bookAndTapeView.isSideBySide = viewModel.isSideBySideLayout
            bookAndTapeView.bookPane.symbol = viewModel.underlyingSymbol
            bookAndTapeView.bookPane.viewModel = viewModel.book
            bookAndTapeView.tapePane.viewModel = viewModel.tape
        case .news:
            newsView.localizer = loc
            newsView.viewModel = viewModel.news
        case .facts:
            factsView.localizer = loc
            factsView.viewModel = viewModel.facts
        case .activity:
            activityView.localizer = loc
            activityView.viewModel = viewModel.activity
        }

        bookAndTapeView.isHidden = viewModel.activeTab != .book
        newsView.isHidden = viewModel.activeTab != .news
        factsView.isHidden = viewModel.activeTab != .facts
        activityView.isHidden = viewModel.activeTab != .activity
        let size = surfaceView.bounds.size
        if size.width > 0, size.height > 0 {
            let body = CGRect(x: 0, y: Self.topRowHeight, width: size.width, height: max(0, size.height - Self.topRowHeight))
            for sub in [bookAndTapeView, newsView, factsView, activityView] as [NSView] where !sub.isHidden && sub.frame != body {
                sub.frame = body
            }
        }
        surfaceView.setAccessibilityLabel(viewModel.title)
        needsHeaderLayout = true
    }

    // MARK: - Layout

    private func layoutSurface() {
        let size = surfaceView.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let widthChanged = abs(size.width - builtSize.width) > 0.5
        let heightChanged = abs(size.height - builtSize.height) > 0.5
        if size != builtSize {
            builtSize = size
            if widthChanged || (heightChanged && liveDragCeilingHeight == nil) {
                rebuildViewModel()
            }
        }
        let top = Self.topRowHeight
        if widthChanged || needsHeaderLayout || tabBar.frame.isEmpty {
            let place = PageLeadingLayout(width: size.width)
            let tabsHeight = tabBar.intrinsicContentSize.height
            let tabsWidth = tabBar.intrinsicContentSize.width
            tabBar.frame = place.rect(x: 10, y: (top - tabsHeight) * 0.5, width: tabsWidth, height: tabsHeight)
            let titleX = 10 + tabsWidth + 10
            let titleWidth = max(0, size.width - titleX - 10)
            titleLabel.frame = place.rect(x: titleX, y: 0, width: titleWidth, height: top)
            let captionFont = titleLabel.fontSource()
            if KeelTypography.fits(viewModel.title, font: captionFont, width: titleWidth) {
                titleLabel.text = viewModel.title
            } else if KeelTypography.fits(viewModel.underlyingSymbol, font: captionFont, width: titleWidth) {
                titleLabel.text = viewModel.underlyingSymbol
            } else {
                titleLabel.text = ""
            }
            needsHeaderLayout = false
        }
        let body = CGRect(x: 0, y: top, width: size.width, height: max(0, size.height - top))
        for sub in [bookAndTapeView, newsView, factsView, activityView] as [NSView] where !sub.isHidden || sub.frame.isEmpty {
            if sub.frame != body {
                sub.frame = body
            }
        }
        if menuOverlay.superview != nil || store.overlays.popover != nil {
            syncMenuOverlay()
        }
    }

    private func syncMenuOverlay() {
        let root = PageOverlaySupport.rootView(of: surfaceView)
        if !store.isLocked, let rows = openMenuRows(), let anchor = PageOverlaySupport.rect(of: store.overlays.popover?.anchor) {
            menuOverlay.show(rows: rows, at: anchor, in: root)
        } else {
            menuOverlay.hide()
        }
    }
}

@MainActor
private final class TradeDetailSurfaceView: KeelGroundView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override var isOpaque: Bool { true }
    override var ground: NSColor { theme.background }
    override var lines: [KeelGroundLine] { [KeelGroundLine(CGRect(x: 0, y: 0, width: bounds.width, height: 1), theme.line)] }
}
