import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// The `Charts` page (`⌘3`, `FEATURE-SPEC.md` §5, `grid.html`): the sets as tabs, the tools and 1 to 16 charts. A set can
/// also have a window of its own.
@MainActor
public final class ChartsPageViewController: NSViewController {
    public static let syncMenuId = "grid.sync"
    public static let arrangeMenuId = "grid.arrange"
    public static let moreSetsMenuId = "grid.more"
    public static let setMenuId = "grid.set"
    public static let tileMenuId = "grid.tile"
    /// Two-part Range + Interval menu opened by clicking a tile's single interval button (`A186`).
    public static let tileIntervalMenuId = "grid.tileInterval"
    /// The menu of the candles of a tile, the same one as on the chart of the Trade page.
    public static let chartMenuId = "grid.chart"
    /// Marks of this page on the store's Escape ladder.
    static let lensToolId = "charts.lens"
    static let tabDragToolId = "charts.tabDrag"
    static let pinnedBarToolId = "charts.pinnedBar"

    static let toolsHeight: CGFloat = 46
    /// Second row height when the five glass groups wrap as whole groups (`CHART-BAR.md` §4).
    static let secondRowHeight: CGFloat = 38
    static let barEdgeInset: CGFloat = 10
    static let barGroupGap: CGFloat = 16
    private static let margin: CGFloat = 8

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
            let themed: [any KeelThemeable] = [
                setTabs, rangeButton, intervalSegments, toolsGroupView, endGroupView,
                replayTag, gridView, addPopover, rangePopover, menuOverlay
            ]
            for control in themed { control.theme = theme }
            let onGlass = theme.onGlass
            syncButton.theme = onGlass
            lensSwitch.theme = onGlass
            unpinButton.theme = onGlass
            arrangeButton.theme = onGlass
            addButton.theme = onGlass
            popOutButton.theme = onGlass
            popOutPanes.values.forEach { $0.theme = theme }
            surfaceView.needsLayout = true
        }
    }

    public private(set) var viewModel: ChartsGridViewModel
    /// Counters for speed tests: a price tick lays no bar out anew and builds no menu (`A186`).
    public private(set) var barLayoutCount = 0
    public private(set) var menuBuildCount = 0

    let setTabs: ChartsSetTabsView
    public let rangeButton: CompactToolbarPullDownButton
    public let intervalSegments: KeelSegmentedControl
    public let toolsGroupView: ChartsCompoundGlassGroupView
    public let endGroupView: ChartsCompoundGlassGroupView
    public let syncButton: KeelPullDownButton
    public let lensSwitch: KeelSwitch
    public let unpinButton: KeelButton
    public let arrangeButton: KeelPullDownButton
    let addButton: ChartsAddSymbolButton
    let popOutButton: ChartsPopOutButton
    let replayTag: KeelTagView
    public let gridView: MultiChartGridView
    let addPopover: ChartsAddSymbolPopover
    public let rangePopover: ChartRangePopover
    let menuOverlay: PageMenuOverlayView

    /// The five isolated 30 pt glass groups of the Charts bar, in order (`CHART-BAR.md` §4).
    public var barGroupViews: [NSView] {
        [setTabs, rangeButton, intervalSegments, toolsGroupView, endGroupView]
    }
    /// What the sets in windows of their own show, by the id of the set; the windows exist only in the running app.
    public private(set) var popOutPanes: [String: ChartPopoutContentView] = [:]
    public private(set) var popOutWindows: [String: ChartPopoutWindowController] = [:]
    /// Somebody works in one of these windows; the lock counts from there.
    var onWindowActivity: (() -> Void)?
    /// A key that the tiles of such a window have no use for.
    var onWindowKey: ((_ event: NSEvent, _ window: NSWindow) -> Void)?
    var menuBarForKeys: (@MainActor () -> NSMenu?)?
    /// Window ordering bridge (live AppKit by default; injected in tests to observe window order without showing on screen).
    var windowOrder = WindowOrderSystem.live()
    /// Shared lock-order coordinator owned by `MainWindowController`.
    weak var lockCoordinator: LockWindowCoordinator?

    private let surfaceView: ChartsSurfaceView
    /// Windows that are open but not on the screen: Keel is locked, or its main window has not come up yet.
    private var popOutsToShow: Set<String> = []
    /// The windows that still have to come on the screen (for tests).
    var waitingPopOuts: Set<String> { popOutsToShow }
    func markPopOutWaitingForUnlock(_ setId: String) { popOutsToShow.insert(setId) }
    func markPopOutRestoredAfterUnlock(_ setId: String) { popOutsToShow.remove(setId) }
    /// The main window has come up; what was open beside it when Keel was quit may follow.
    var isMainWindowShown = false {
        didSet { syncFromStore() }
    }
    private var windowsWithNeeds: Set<String> = []
    private var answeredPopOutRequests = 0
    private var toolsWidth: CGFloat = 566
    private var builtSize: CGSize = .zero
    private var holdsLensMark = false
    private var holdsPinnedBarMark = false
    /// Where the bar is pinned that the mark stands for.
    private weak var pinnedGrid: MultiChartGridView?
    /// The price under the pointer when the menu of the candles opened.
    private var chartMenuPrice = 0.0
    private var isSyncing = false
    private var lastAppliedLanguage: SupportedLanguage?
    private var cachedSessionLabels: (language: SupportedLanguage, labels: [SessionKind: String])?
    private var observerToken: UUID?
    private var chartsWindowSeenObserverToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let loc = store.localizer
        let startSize = CGSize(width: 1178, height: 796)
        let startModel = store.chartsGridViewModelImmediate(
            box: ChartBox(x: 0, y: 0, width: Double(startSize.width), height: Double(startSize.height))
        )
        self.viewModel = startModel
        self.surfaceView = ChartsSurfaceView(theme: theme)
        self.setTabs = ChartsSetTabsView(theme: theme)
        self.setTabs.setAccessibilityLabel(loc.string("chartsPage.sets"))
        self.rangeButton = CompactToolbarPullDownButton(title: startModel.rangeButtonLabel, theme: theme)
        if let activeRange = startModel.activeToolbarRange {
            let spec = ChartRangeCatalog.spec(for: activeRange)
            self.rangeButton.setAccessibilityLabel("\(spec.localizedLongLabel(using: loc)), \(loc.string("a11y.group.range"))")
        } else {
            self.rangeButton.setAccessibilityLabel(loc.string("trade.rangeLabel"))
        }
        self.rangeButton.capsuleHeight = KeelMetrics.controlHeightLarge
        self.rangeButton.usesOwnGlass = true
        self.intervalSegments = KeelSegmentedControl(
            segments: startModel.toolbarIntervals.map { KeelSegmentItem(id: $0.id, title: $0.label, toolTip: $0.tooltip) },
            selectedId: startModel.toolbarIntervals.contains(where: { $0.interval == startModel.activeToolbarInterval })
                ? startModel.activeToolbarInterval.rawValue
                : nil,
            visualStyle: .content,
            size: .largeCapsule,
            accessibilityLabel: loc.string("charts.syncInterval"),
            theme: theme
        )
        let onGlass = theme.onGlass
        self.toolsGroupView = ChartsCompoundGlassGroupView(accessibilityLabel: loc.string("a11y.group.tools"), theme: theme)
        self.endGroupView = ChartsCompoundGlassGroupView(accessibilityLabel: loc.string("chartsPage.addSymbol"), theme: theme)
        self.syncButton = KeelPullDownButton(title: loc.string("charts.sync"), style: .plain, size: .largeCapsule, theme: onGlass, glass: .none)
        self.syncButton.isTight = true
        self.lensSwitch = KeelSwitch(isOn: false, labelText: loc.string("charts.lens"), theme: onGlass)
        self.unpinButton = KeelButton(title: loc.string("chartsPage.unpin"), role: .plain, size: .largeCapsule, theme: onGlass, glass: .none)
        self.arrangeButton = KeelPullDownButton(title: startModel.arrangeButtonLabel, style: .plain, size: .largeCapsule, theme: onGlass, glass: .none)
        self.arrangeButton.isTight = true
        self.addButton = ChartsAddSymbolButton(title: loc.string("chartsPage.addSymbol"), usesOwnGlass: false, theme: onGlass)
        self.popOutButton = ChartsPopOutButton(title: loc.string("charts.popOut"), usesOwnGlass: false, theme: onGlass)
        self.replayTag = KeelTagView(text: "", tone: .warning, theme: theme)
        self.gridView = MultiChartGridView(localizer: loc, theme: theme)
        self.addPopover = ChartsAddSymbolPopover(viewModel: startModel.addPopover, localizer: loc, theme: theme)
        self.rangePopover = ChartRangePopover(
            store: store,
            itemsProvider: { Self.buildRangeItems(from: $0) },
            theme: theme,
            onSelectRange: { [weak store] rangeId in store?.selectChartsToolbarRange(rangeId) }
        )
        self.menuOverlay = PageMenuOverlayView(theme: theme)
        super.init(nibName: nil, bundle: nil)

        for child in [syncButton, lensSwitch, unpinButton, arrangeButton] as [NSView] {
            toolsGroupView.addSubview(child)
        }
        for child in [addButton, popOutButton] as [NSView] {
            endGroupView.addSubview(child)
        }
        let parts: [NSView] = [
            setTabs, rangeButton, intervalSegments, toolsGroupView, endGroupView, replayTag, gridView
        ]
        parts.forEach(surfaceView.addSubview)
        surfaceView.onLayout = { [weak self] in self?.layoutSurface() }
        surfaceView.onShown = { [weak self] in
            if let self { PageOverlaySupport.offerKeyboard(to: self.gridView) }
        }
        wireTools()
        wireTabs()
        wireGrid()
        wireOverlays()
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let isPageSeen = store.isMainWindowSeen && store.navigation.page == .charts
            let hasSeenPopOut = store.hasAnySeenPopOutChartsWindow
            let hasHiddenPopOutToReveal = !store.isLocked && (self?.popOutWindows.values.contains {
                $0.window?.contentView?.isHidden == true || $0.window?.contentView?.isAccessibilityHidden() == true
            } == true)
            let needsPopOutLifecycle = (self?.popOutPanes.count ?? 0) != store.chartsGridState.poppedOutWindows.count
                || Set(self?.popOutPanes.keys.map { $0 } ?? []) != Set(store.chartsGridState.poppedOutWindows.map(\.setId))
                || (store.isLocked && (self?.windowsWithNeeds.isEmpty == false || self?.popOutWindows.values.contains {
                    guard let win = $0.window, let self else { return false }
                    return (self.windowOrder.isVisible(win) && !self.windowOrder.isMiniaturized(win))
                        || win.contentView?.isHidden == false
                } == true))
                || (!store.isLocked && (self?.popOutsToShow.isEmpty == false || hasHiddenPopOutToReveal))
                || store.chartsGridState.popOutRequestCount != (self?.answeredPopOutRequests ?? 0)
            if !store.isLocked && (isPageSeen || hasSeenPopOut) {
                return true
            }
            return needsPopOutLifecycle || self?.holdsLensMark == true || self?.holdsPinnedBarMark == true
        }, restsWithMainWindow: false) { [weak self] in self?.syncFromStore() }
        chartsWindowSeenObserverToken = store.addChartsWindowSeenObserver { [weak self] _, isSeen in
            guard isSeen else { return }
            self?.syncFromStore()
        }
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

    private func perform(_ action: @escaping @MainActor (KeelStore) async -> Void) {
        store.keyAnswers.answer { [store] in await action(store) }
    }

    private func wireTools() {
        rangeButton.onPress = { [weak self] in
            self?.toggleRangePopover()
        }
        intervalSegments.onSelect = { [weak self] id in
            if let interval = ChartsGridInterval(rawValue: id) { self?.store.setChartsToolbarInterval(interval) }
        }
        syncButton.onPress = { [weak self] rect in
            guard let self else { return }
            self.openMenu(Self.syncMenuId, at: rect, of: self.syncButton)
        }
        arrangeButton.onPress = { [weak self] rect in
            guard let self else { return }
            self.openMenu(Self.arrangeMenuId, at: rect, of: self.arrangeButton)
        }
        lensSwitch.onToggle = { [weak self] _ in self?.perform { _ = await $0.toggleChartsLens() } }
        unpinButton.onAction = { [weak self] in self?.store.unpinChartsLens() }
        addButton.onAction = { [weak self] in self?.toggleAddPopover() }
        popOutButton.onAction = { [weak self] in self?.perform { _ = await $0.popOutChartsSet() } }
    }

    public func toggleRangePopover() {
        store.togglePopover(
            ChartsGridViewModel.rangePopoverId,
            anchor: PageOverlaySupport.anchor(for: rangeButton.bounds, of: rangeButton)
        )
    }

    public static func buildRangeItems(from store: KeelStore) -> [ChartRangeChipDisplayItem] {
        let loc = store.localizer
        let activeRange = store.chartsGridState.toolbarRange
        return ChartRangeCatalog.all.map { spec in
            let longLabel = spec.localizedLongLabel(using: loc)
            return ChartRangeChipDisplayItem(
                id: spec.id,
                shortLabel: spec.localizedShortLabel(using: loc),
                longLabel: longLabel,
                tooltip: longLabel,
                isSelected: activeRange == spec.id,
                isAvailable: true,
                unavailableReason: nil
            )
        }
    }

    private func wireTabs() {
        setTabs.onSelect = { [weak self] id in self?.store.selectChartsGridSet(id: id) }
        setTabs.onBeginRename = { [weak self] id in self?.perform { await $0.beginChartsSetRename(id: id) } }
        setTabs.onRenameText = { [weak self] text in self?.store.updateChartsSetRenameText(text) }
        setTabs.onCancelRename = { [weak self] in self?.store.cancelChartsSetRename() }
        setTabs.onCommitRename = { [weak self] in self?.perform { await $0.commitChartsSetRename() } }
        setTabs.onMenu = { [weak self] id, rect in
            guard let self else { return }
            self.openMenu(Self.setMenuId, at: rect, of: self.setTabs, argument: id)
        }
        setTabs.onOverflow = { [weak self] rect in
            guard let self else { return }
            self.openMenu(Self.moreSetsMenuId, at: rect, of: self.setTabs)
        }
        setTabs.onMove = { [weak self] from, to in
            guard let self else { return }
            let shown = self.viewModel.visibleTabSets.map(\.setId)
            self.perform { await $0.moveChartsSetTab(shownIds: shown, from: from, to: to) }
        }
        setTabs.onDragActive = { [weak self] isActive in self?.markTabDrag(isActive) }
    }

    private func wireGrid() {
        gridView.onSelect = { [weak self] tile in self?.perform { await $0.clickChartsTile(at: tile.tileIndex) } }
        gridView.onOpen = { [weak self] tile in self?.open(tile.symbol) }
        gridView.onMenu = { [weak self] tile, rect in
            guard let self else { return }
            self.openMenu(Self.tileMenuId, at: rect, of: self.gridView, argument: tile.symbol)
        }
        gridView.onChartMenu = { [weak self] tile, alertPrice, rect in
            guard let self else { return }
            self.chartMenuPrice = alertPrice
            self.openMenu(Self.chartMenuId, at: rect, of: self.gridView, argument: tile.symbol)
        }
        gridView.onPinChange = { [weak self] in self?.markPinnedBar() }
        gridView.onRemove = { [weak self] tile in
            self?.perform { _ = await $0.removeSymbolFromActiveChartsSet(tile.symbol) }
        }
        gridView.onOpenIntervalMenu = { [weak self] tile, rect in
            guard let self else { return }
            self.openMenu(Self.tileIntervalMenuId, at: rect, of: self.gridView, argument: tile.symbol)
        }
        gridView.onViewportChange = { [weak self] tile, viewport in
            guard let self else { return }
            self.store.viewChartsTile(
                viewport.part,
                of: tile.bars,
                tile: tile,
                isAtRest: viewport.isAtRest,
                needsOlder: viewport.needsOlder,
                clearsRange: viewport.changedTime
            )
        }
        gridView.onHoverBar = { [weak self] tile, bar in self?.pointerIsOn(bar, of: tile) }
        gridView.onReachOldest = { [weak self] tile in self?.store.showOlderChartsTileBars(for: tile) }
        gridView.onRest = { [weak self] index in self?.store.hoverChartsLensTile(at: index) }
        gridView.isPreviewOpen = { [weak self] in self?.store.overlays.isPeekOpen ?? false }
        gridView.onWalk = { [weak self] direction in self?.perform { _ = await $0.walkChartsGrid(direction: direction) } }
        gridView.onEmptyAction = { [weak self] in self?.toggleAddPopover() }
    }

    private func wireOverlays() {
        addPopover.onQuery = { [weak self] text in self?.store.updateChartsAddSymbolQuery(text) }
        addPopover.onAdd = { [weak self] symbol in self?.perform { _ = await $0.commitChartsAddSymbol(symbol) } }
        addPopover.onHighlight = { [weak self] symbol in self?.store.highlightChartsAddSymbol(symbol) }
        addPopover.onMoveHighlight = { [weak self] step in self?.perform { await $0.moveChartsAddSymbolHighlight(by: step) } }
        addPopover.onClose = { [weak self] in self?.store.closePopover() }
        menuOverlay.onDismiss = { [weak self] in self?.store.closePopover() }
        menuOverlay.onSelect = { [weak self] id in self?.runMenuItem(id) }
    }

    private func select(_ tile: ChartsGridTileViewModel) {
        store.setSelection(tile.isReadOnlyIndex ? .index(tile.symbol) : .symbol(tile.symbol))
    }

    func open(_ symbol: String) {
        store.unpinChartsLens()
        store.setDisplayMode(.list, for: .trade)
        perform { await $0.selectSymbol(symbol, page: .trade, tradeSubView: .chart) }
    }

    public func toggleAddPopover() {
        if store.overlays.popover?.id == ChartsAddSymbolPopoverViewModel.popoverId {
            store.closePopover()
        } else {
            let anchor = PageOverlaySupport.anchor(for: addButton.bounds, of: addButton)
            perform { _ = await $0.openChartsAddSymbolPopover(anchor: anchor) }
        }
    }

    /// The other tiles, here and in the windows, mark the moment under the pointer (`Sync`, `Crosshair`).
    private func pointerIsOn(_ bar: Bar?, of tile: ChartsGridTileViewModel) {
        guard store.setChartsCrosshairBar(symbol: tile.symbol, bar: bar) else { return }
        gridView.updateLinkedBars(store.chartsLinkedBarIndex)
        popOutPanes.values.forEach { $0.gridView.updateLinkedBars(store.chartsLinkedBarIndex) }
    }

    /// While a tab is lifted, Escape puts it back and does nothing else.
    private func markTabDrag(_ isActive: Bool) {
        if isActive {
            if store.overlays.activeTransientToolId != Self.tabDragToolId { store.setActiveTransientTool(Self.tabDragToolId) }
        } else if store.overlays.activeTransientToolId == Self.tabDragToolId {
            store.setActiveTransientTool(viewModel.isLensPinned ? Self.lensToolId : nil)
        }
    }

    // MARK: - Menus

    private func openMenu(_ id: String, at rect: CGRect, of view: NSView, argument: String? = nil) {
        store.togglePopover(id, anchor: PageOverlaySupport.anchor(for: rect, of: view), argument: argument)
    }

    /// Rows of the menu that is open, or none for a popover of another kind.
    public func openMenuRows() -> [KeelMenuView.Row] {
        guard let popover = store.overlays.popover else { return [] }
        menuBuildCount += 1
        let loc = store.localizer
        switch popover.id {
        case Self.syncMenuId:
            return [
                .header(loc.string("chartsPage.linkTiles")),
                .item(.init(id: "interval", title: loc.string("charts.syncInterval"), isChecked: viewModel.isIntervalSynced)),
                .item(.init(id: "crosshair", title: loc.string("charts.syncCrosshair"), isChecked: viewModel.isCrosshairSynced))
            ]
        case Self.arrangeMenuId:
            return [.header(loc.string("chartsPage.arrangeTiles"))] + viewModel.availableArrangeModes.map {
                .item(.init(id: $0.rawValue, title: $0.localizedLabel(using: loc), isChecked: $0 == viewModel.arrangeMode))
            }
        case Self.moreSetsMenuId:
            return viewModel.overflowSets.map { .item(.init(id: $0.setId, title: $0.displayLabel)) }
        case Self.setMenuId:
            return setMenuRows(setId: popover.argument ?? "")
        case Self.tileMenuId:
            guard let tile = viewModel.tiles.first(where: { $0.symbol == popover.argument }) else { return [] }
            return tileMenuRows(of: tile, setName: viewModel.activeSetName)
        case Self.tileIntervalMenuId:
            guard let tile = viewModel.tiles.first(where: { $0.symbol == popover.argument }) else { return [] }
            return tileIntervalMenuRows(of: tile)
        case Self.chartMenuId:
            guard let tile = viewModel.tiles.first(where: { $0.symbol == popover.argument }) else { return [] }
            return chartMenuRows(of: tile, alertPrice: chartMenuPrice, in: gridView)
        default:
            return []
        }
    }

    /// Two-part Range + Interval menu for a tile's single compact button (`A186`).
    func tileIntervalMenuRows(of tile: ChartsGridTileViewModel) -> [KeelMenuView.Row] {
        let contract = store.chartContract(forSymbol: tile.symbol)
        return ChartRangeAndIntervalMenu.combinedRows(
            activeInterval: tile.interval,
            activeRangeId: tile.rangeId,
            contract: contract,
            store: store
        )
    }

    private func setMenuRows(setId: String) -> [KeelMenuView.Row] {
        guard let tab = viewModel.visibleTabSets.first(where: { $0.setId == setId }) else { return [] }
        let loc = store.localizer
        let popOut = KeelMenuView.Row.item(.init(
            id: "popOut",
            title: loc.string(tab.isPoppedOut ? "charts.bringToFront" : "charts.popOut")
        ))
        if tab.kind == .automatic {
            return [popOut, .item(.init(id: "hide", title: loc.string("charts.hideSet")))]
        }
        return [
            .item(.init(id: "rename", title: loc.string("watchlist.rename"))),
            .separator,
            popOut,
            .separator,
            .item(.init(id: "delete", title: loc.string("charts.deleteSet"), isDestructive: true))
        ]
    }

    /// `setName` is the set the tile belongs to: the one on the page, or the one in a window of its own.
    /// Offers the exact same two parts (Range and Interval) as the tile button and no third way beside them (`A186`).
    func tileMenuRows(of tile: ChartsGridTileViewModel, setName: String) -> [KeelMenuView.Row] {
        let loc = store.localizer
        let contract = store.chartContract(forSymbol: tile.symbol)
        let rangeItems = ChartRangeAndIntervalMenu.rangeRows(activeRangeId: tile.rangeId, contract: contract, store: store)
        let intervalItems = ChartRangeAndIntervalMenu.intervalRows(activeInterval: tile.interval, contract: contract, store: store)
        var rows: [KeelMenuView.Row] = [
            .item(.init(id: "open", title: loc.format("portfolio.menu.openSymbolOnTrade", tile.symbol))),
            .item(.init(id: "look", title: loc.string("portfolio.menu.quickLook"))),
            .separator,
            .item(.init(id: "range-sub", title: loc.string("trade.rangeLabel"), submenuRows: rangeItems)),
            .item(.init(id: "interval-sub", title: loc.string("charts.syncInterval"), submenuRows: intervalItems))
        ]
        if tile.hostId == Self.mainHostId, viewModel.isLensEnabled, viewModel.isLensAvailable {
            rows += [
                .item(.init(id: "lens", title: loc.string(tile.isLensPinned ? "chartsPage.unpinLens" : "chartsPage.pinLens")))
            ]
        }
        rows += [
            .separator,
            .item(.init(
                id: "remove",
                title: tile.canRemoveFromSet ? loc.format("chartsPage.removeFrom", setName) : loc.string("chartsPage.removeFromSet"),
                isEnabled: tile.canRemoveFromSet,
                disabledReason: tile.canRemoveFromSet ? nil : tile.removeTooltip
            ))
        ]
        return rows
    }

    /// The commands of the candles (`chart.js` `chartMenu`); those of the tile are in the menu of its head.
    private func chartMenuRows(of tile: ChartsGridTileViewModel, alertPrice: Double, in grid: MultiChartGridView) -> [KeelMenuView.Row] {
        let loc = store.localizer
        let isIndex = tile.isReadOnlyIndex
        let gate = store.currentTradeGate(forSymbol: tile.symbol)
        let canCarryAlert = !isIndex || store.settings.alertConfiguration.allowIndexAlerts
        let tileView = grid.tileView(of: tile.symbol)
        let extContract = store.chartContract(forSymbol: tile.symbol)
        let extAvailable = store.isChartExtendedHoursAvailable(for: extContract)
        var rows: [KeelMenuView.Row] = []
        if !isIndex {
            for (id, title) in [("buy", "trade.buySymbolEllipsis"), ("sell", "trade.sellSymbolEllipsis")] {
                rows.append(.item(.init(
                    id: id,
                    title: loc.format(title, tile.symbol),
                    isEnabled: gate.isAllowed,
                    disabledReason: gate.isAllowed ? nil : gate.reason
                )))
            }
            rows.append(.separator)
        }
        if canCarryAlert, alertPrice > 0 {
            let price = KeelFormat.price(alertPrice, upTo: tile.frame.decimals)
            rows.append(.item(.init(id: "alertAt", title: loc.format("trade.alertAtPrice", price))))
        }
        rows += [
            .item(.init(
                id: "addAlert",
                title: loc.string("watchlist.addAlertEllipsis"),
                isEnabled: canCarryAlert,
                disabledReason: canCarryAlert ? nil : store.phraseBook.indexNoAlerts
            )),
            .item(.init(
                id: "chain",
                title: loc.string("trade.showOptionChain"),
                isEnabled: !isIndex,
                disabledReason: isIndex ? store.phraseBook.indexNotTradable : nil
            )),
            .separator,
            .item(.init(id: "zoomIn", title: loc.string("trade.zoomIn"), isEnabled: tileView?.canZoom(isIn: true) == true)),
            .item(.init(id: "zoomOut", title: loc.string("trade.zoomOut"), isEnabled: tileView?.canZoom(isIn: false) == true)),
            .item(.init(
                id: "extendedHours",
                title: loc.string("trade.extendedHours"),
                isChecked: store.effectiveChartExtendedHours(for: extContract),
                isEnabled: extAvailable,
                disabledReason: extAvailable ? nil : store.chartExtendedHoursTooltip(for: extContract)
            )),
            .item(.init(id: "unpinBar", title: loc.string("trade.unpinBar"), isEnabled: tileView?.pinnedBar != nil))
        ]
        return rows
    }

    private func runChartMenuItem(_ id: String, tile: ChartsGridTileViewModel, alertPrice: Double, in grid: MultiChartGridView) {
        let symbol = tile.symbol
        switch id {
        case "buy": _ = store.openOrderTicket(symbol: symbol, side: .buy)
        case "sell": _ = store.openOrderTicket(symbol: symbol, side: .sell)
        case "alertAt":
            perform { _ = await $0.createInstantPriceAlert(symbol: symbol, atRawPrice: alertPrice) }
        case "addAlert": store.openSheet("alertwin", argument: symbol)
        case "chain": perform { await $0.selectSymbol(symbol, page: .trade, tradeSubView: .optionChain) }
        case "zoomIn": grid.tileView(of: symbol)?.zoom(isIn: true)
        case "zoomOut": grid.tileView(of: symbol)?.zoom(isIn: false)
        case "extendedHours": store.setTradeChartExtendedHours(!store.tradeChartState.showExtendedHours)
        case "unpinBar": grid.tileView(of: symbol)?.unpinBar()
        default: break
        }
    }

    static let mainHostId = "main"

    public func runMenuItem(_ id: String) {
        guard let popover = store.overlays.popover else { return }
        store.closePopover()
        switch popover.id {
        case Self.syncMenuId:
            if id == "interval" {
                store.setChartsIntervalSync(!viewModel.isIntervalSynced)
            } else {
                store.setChartsCrosshairSync(!viewModel.isCrosshairSynced)
            }
        case Self.arrangeMenuId:
            if let mode = GridArrangeMode(rawValue: id) { store.setChartsArrangeMode(mode) }
        case Self.moreSetsMenuId:
            store.selectChartsGridSet(id: id)
        case Self.setMenuId:
            if let setId = popover.argument { runSetMenuItem(id, setId: setId) }
        case Self.tileMenuId:
            if let tile = viewModel.tiles.first(where: { $0.symbol == popover.argument }), let setId = viewModel.activeSetId {
                runTileMenuItem(id, tile: tile, setId: setId)
            }
        case Self.tileIntervalMenuId:
            if let tile = viewModel.tiles.first(where: { $0.symbol == popover.argument }) {
                runTileIntervalMenuItem(id, tile: tile)
            }
        case Self.chartMenuId:
            if let tile = viewModel.tiles.first(where: { $0.symbol == popover.argument }) {
                runChartMenuItem(id, tile: tile, alertPrice: chartMenuPrice, in: gridView)
            }
        default:
            break
        }
    }

    private func runSetMenuItem(_ id: String, setId: String) {
        switch id {
        case "rename": perform { await $0.beginChartsSetRename(id: setId) }
        case "popOut": perform { _ = await $0.popOutChartsSet(id: setId) }
        case "hide": perform { await $0.setWatchlistHidden(id: setId, isHidden: true) }
        case "delete": perform { _ = await $0.requestDeleteChartsSet(id: setId) }
        default: break
        }
    }

    func runTileIntervalMenuItem(_ id: String, tile: ChartsGridTileViewModel) {
        guard let action = ChartRangeAndIntervalMenu.parseAction(id) else { return }
        switch action {
        case .range(let rangeId):
            store.selectChartsTileRange(symbol: tile.symbol, rangeId: rangeId, hostId: tile.hostId)
        case .interval(let interval):
            store.setChartsTileInterval(symbol: tile.symbol, interval: interval, hostId: tile.hostId)
        }
    }

    func runTileMenuItem(_ id: String, tile: ChartsGridTileViewModel, setId: String) {
        switch id {
        case "open": open(tile.symbol)
        case "look":
            select(tile)
            if !store.overlays.isPeekOpen { store.toggleQuickLook() }
        case "lens":
            if tile.isLensPinned {
                store.unpinChartsLens()
            } else {
                store.pinChartsLens(at: tile.tileIndex)
            }
        case "remove": perform { await $0.removeChartsSymbol(tile.symbol, fromSetId: setId) }
        default:
            runTileIntervalMenuItem(id, tile: tile)
        }
    }

    // MARK: - Store

    private var isOnShow: Bool { store.navigation.page == .charts }

    /// Popped-out windows already mounted whose tiles should be skipped while covered, minimized, or locked (`A138`, `A167`).
    /// While locked, no quotes draw into hidden pop-out content; on unlocking, both returning and minimized windows are filled once.
    private var skippedUnseenPopOutSetIds: Set<String> {
        if store.isLocked {
            return Set(popOutPanes.keys)
        }
        let comingBack = isMainWindowShown ? popOutsToShow : []
        let revealingFromLock = Set(popOutWindows.compactMap { id, ctrl in
            ctrl.window?.contentView?.isHidden == true ? id : nil
        })
        return Set(popOutPanes.keys.filter {
            !store.isChartsWindowSeen(setId: $0) && !comingBack.contains($0) && !revealingFromLock.contains($0)
        })
    }

    private var lastPlacedPopover: PopoverOverlay?

    public func syncFromStore() {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        followEscape()
        let showMain = isOnShow && store.isMainWindowSeen
        let hasPopOuts = !store.chartsGridState.poppedOutWindows.isEmpty
        let skippedPopOuts = skippedUnseenPopOutSetIds
        if showMain {
            store.alignChartsTileWithSelection()
            let layoutChanged = rebuild(skipPopOutSetIds: skippedPopOuts)
            let popoverChanged = store.overlays.popover != lastPlacedPopover
            if layoutChanged || popoverChanged {
                surfaceView.needsLayout = true
            }
        } else if hasPopOuts {
            viewModel = store.chartsGridViewModelImmediate(
                box: ChartBox(x: 0, y: 0, width: 200, height: 160),
                includeMainPage: false,
                skipPopOutSetIds: skippedPopOuts
            )
        }
        syncPopOuts(skipPopOutSetIds: skippedPopOuts)
        needVisibleTiles(skipPopOutSetIds: skippedPopOuts)
        markPinnedBar()
    }

    /// Rebuilds the main window's Charts page once while the main window remains minimized (for example right
    /// after unlocking so its backing store shows fresh prices without waking ongoing quote draws, `A173`).
    func refreshMainPageOnce() {
        guard isOnShow, !store.isLocked, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        store.alignChartsTileWithSelection()
        _ = rebuild(skipPopOutSetIds: skippedUnseenPopOutSetIds)
        surfaceView.needsLayout = true
    }

    /// The tiles on screen ask for their quotes and bars, here and in the windows of their own; hidden ones give them back.
    private func needVisibleTiles(skipPopOutSetIds: Set<String> = []) {
        let isPageVisible = isOnShow && !store.isLocked
        // When the main window is only covered while staying on Charts (with pop-outs open),
        // keep the main page's existing MarketHub tile needs intact while skipping main-page tile builds (`A138`).
        if !isPageVisible {
            store.setChartsTilesVisible([], setId: nil)
        } else if store.isMainWindowSeen {
            store.setChartsTilesVisible(viewModel.tiles, setId: viewModel.activeSetId)
        }
        let windows = store.isLocked || store.chartsGridState.poppedOutWindows.isEmpty ? [] : viewModel.poppedOutWindows
        for gone in windowsWithNeeds.subtracting(windows.map(\.setId)) { store.releaseChartsWindow(setId: gone) }
        for window in windows {
            // Keep existing MarketHub needs intact while a mounted pop-out window is covered/minimized so
            // returning from occlusion catches up cleanly on its first frame (`A138`).
            if skipPopOutSetIds.contains(window.setId), windowsWithNeeds.contains(window.setId) { continue }
            store.setChartsTilesVisible(window.tiles, setId: nil, windowSetId: window.setId)
        }
        windowsWithNeeds = Set(windows.map(\.setId))
    }

    /// Escape takes the mark of this page off the store's ladder; the page then ends what the mark stood for.
    private func followEscape() {
        let mark = store.overlays.activeTransientToolId
        if holdsLensMark, store.chartsGridState.pinnedLensIndex != nil, mark != Self.lensToolId, mark != Self.tabDragToolId {
            store.unpinChartsLens()
        }
        if setTabs.reorderController.isDragging, mark != Self.tabDragToolId {
            setTabs.reorderController.cancelActiveDrag()
        }
        if holdsPinnedBarMark {
            if mark == nil { pinnedGrid?.unpinBars() }
            holdsPinnedBarMark = mark == Self.pinnedBarToolId
        }
        if store.chartsGridState.renamingSetId != nil, !store.overlays.isTextInputFocused {
            store.cancelChartsSetRename()
        }
    }

    /// The tiles that Escape means: those of the window in front, else those of the page while it shows.
    private var frontGrid: MultiChartGridView? {
        if let setId = store.frontPopOutSetId { return popOutPanes[setId]?.gridView }
        return isOnShow ? gridView : nil
    }

    /// A pinned bar has a mark on the store's Escape ladder, below everything else that is open, and only while its tiles are
    /// in front.
    private func markPinnedBar() {
        let mark = store.overlays.activeTransientToolId
        if let grid = frontGrid, grid.hasPinnedBar {
            guard mark == nil || (holdsPinnedBarMark && mark == Self.pinnedBarToolId) else { return }
            pinnedGrid = grid
            holdsPinnedBarMark = true
            guard mark == nil else { return }
            store.setActiveTransientTool(Self.pinnedBarToolId)
        } else if holdsPinnedBarMark {
            holdsPinnedBarMark = false
            if mark == Self.pinnedBarToolId { store.setActiveTransientTool(nil) }
        }
    }

    private var lastToolsLanguage: SupportedLanguage?

    @discardableResult
    private func rebuild(skipPopOutSetIds: Set<String> = []) -> Bool {
        let prevVM = viewModel
        let size = surfaceView.bounds.width > 0 ? surfaceView.bounds.size : CGSize(width: 1178, height: 796)
        let sizeChanged = builtSize != size
        builtSize = size
        let lang = store.localizer.language
        let languageChanged = lastToolsLanguage != lang
        lastToolsLanguage = lang
        applyTexts()
        // The tools take the room they need (`Unpin`, the replay tag, a longer word), and a note its lines: then it is counted again.
        for _ in 0..<2 {
            let countedWith = (toolsWidth, moreLines(inPageOfWidth: size.width))
            viewModel = store.chartsGridViewModelImmediate(
                box: ChartBox(x: 0, y: 0, width: Double(size.width), height: Double(size.height - countedWith.1)),
                availableTabsWidth: tabsWidth(inPageOfWidth: size.width),
                skipPopOutSetIds: skipPopOutSetIds
            )
            let toolsChanged = languageChanged
                || prevVM.visibleTabSets != viewModel.visibleTabSets
                || prevVM.overflowButtonLabel != viewModel.overflowButtonLabel
                || prevVM.toolbarIntervals != viewModel.toolbarIntervals
                || prevVM.activeToolbarInterval != viewModel.activeToolbarInterval
                || prevVM.activeToolbarRange != viewModel.activeToolbarRange
                || prevVM.rangeButtonLabel != viewModel.rangeButtonLabel
                || prevVM.isLensEnabled != viewModel.isLensEnabled
                || prevVM.isLensAvailable != viewModel.isLensAvailable
                || prevVM.isLensPinned != viewModel.isLensPinned
                || prevVM.arrangeButtonLabel != viewModel.arrangeButtonLabel
                || prevVM.tileCounterText != viewModel.tileCounterText
                || prevVM.canAddSymbol != viewModel.canAddSymbol
                || prevVM.canPopOutActiveSet != viewModel.canPopOutActiveSet
                || prevVM.replayBannerText != viewModel.replayBannerText
            let rangeOpen = store.overlays.popover?.id == ChartsGridViewModel.rangePopoverId
            if rangeButton.isShowingOpen != rangeOpen { rangeButton.isShowingOpen = rangeOpen }
            if toolsChanged || sizeChanged || prevVM.tiles.isEmpty {
                applyTools()
                layoutTools()
            }
            if countedWith == (toolsWidth, moreLines(inPageOfWidth: size.width)) { break }
        }
        holdsLensMark = viewModel.isLensPinned && store.overlays.activeTransientToolId == Self.lensToolId
        applyGrid()
        return sizeChanged
            || languageChanged
            || prevVM.visibleTabSets != viewModel.visibleTabSets
            || prevVM.overflowButtonLabel != viewModel.overflowButtonLabel
            || prevVM.activeToolbarRange != viewModel.activeToolbarRange
            || prevVM.activeToolbarInterval != viewModel.activeToolbarInterval
            || prevVM.isIntervalSynced != viewModel.isIntervalSynced
            || prevVM.isCrosshairSynced != viewModel.isCrosshairSynced
            || prevVM.arrangeMode != viewModel.arrangeMode
            || prevVM.isLensPinned != viewModel.isLensPinned
            || prevVM.arrangeButtonLabel != viewModel.arrangeButtonLabel
            || prevVM.tileCounterText != viewModel.tileCounterText
            || prevVM.replayBannerText != viewModel.replayBannerText
            || prevVM.isEmpty != viewModel.isEmpty
            || prevVM.addPopover.isOpen != viewModel.addPopover.isOpen
            || prevVM.tiles.isEmpty
    }

    /// Extra wrapped rows of the tools bar are taken from the tiles.
    private func moreLines(inPageOfWidth width: CGFloat) -> CGFloat {
        CGFloat(computeBarLayout(inPageOfWidth: width).extraRowCount) * Self.secondRowHeight
    }

    /// The view model counts seven points for a letter; names in other scripts are wider, so the drawn widths decide.
    private func tabsWidth(inPageOfWidth pageWidth: CGFloat) -> Double {
        let sets = store.watchlists.filter { !$0.isHidden }
        let popped = Set(store.chartsGridState.poppedOutWindows.map(\.setId))
        let plan = computeBarLayout(inPageOfWidth: pageWidth)
        let room = max(60, plan.tabsRoom)
        var width = room
        while width > 60 {
            let fitted = ChartsGridViewModel.fitTabs(
                sets: sets,
                activeSetId: store.chartsGridState.activeSetId,
                poppedOutSetIds: popped,
                availableWidth: Double(width),
                localizer: store.localizer
            )
            let needed = ChartsSetTabsView.width(
                of: fitted.shown.map { ($0.localizedDisplayName(using: store.localizer), popped.contains($0.id)) },
                overflowLabel: fitted.overflowing.isEmpty ? nil : "+\(fitted.overflowing.count)"
            )
            if needed <= room { break }
            width -= 12
        }
        return Double(width)
    }

    private func applyTexts() {
        let loc = store.localizer
        guard loc.language != lastAppliedLanguage else { return }
        lastAppliedLanguage = loc.language
        gridView.localizer = loc
        addPopover.localizer = loc
        setTabs.overflowToolTip = loc.string("chartsPage.moreSets")
        setTabs.renameLabel = loc.string("chartsPage.setName")
        setTabs.setAccessibilityLabel(loc.string("chartsPage.sets"))
        intervalSegments.setAccessibilityLabel(loc.string("charts.syncInterval"))
        toolsGroupView.setAccessibilityLabel(loc.string("a11y.group.tools"))
        endGroupView.setAccessibilityLabel(loc.string("chartsPage.addSymbol"))
        popOutButton.title = loc.string("charts.popOut")
        syncButton.title = loc.string("charts.sync")
        syncButton.toolTip = loc.string("chartsPage.syncTip")
        lensSwitch.setAccessibilityLabel(loc.string("charts.lens"))
        unpinButton.title = loc.string("chartsPage.unpin")
        unpinButton.customToolTip = loc.string("chartsPage.unpinTip")
        arrangeButton.toolTip = loc.string("chartsPage.arrangeTip")
        addButton.title = loc.string("chartsPage.addSymbol")
        replayTag.toolTip = loc.string("chartsPage.replayTip")
    }

    private func applyTools() {
        let vm = viewModel
        let loc = store.localizer
        setTabs.tabs = vm.visibleTabSets
        setTabs.overflowLabel = vm.overflowButtonLabel
        rangeButton.title = vm.rangeButtonLabel
        rangeButton.isTintedActive = (vm.activeToolbarRange != nil)
        rangeButton.isShowingOpen = (store.overlays.popover?.id == ChartsGridViewModel.rangePopoverId)
        rangeButton.toolTip = vm.rangeButtonTooltip
        if let activeRange = vm.activeToolbarRange {
            let spec = ChartRangeCatalog.spec(for: activeRange)
            rangeButton.setAccessibilityLabel("\(spec.localizedLongLabel(using: loc)), \(loc.string("a11y.group.range"))")
        } else {
            rangeButton.setAccessibilityLabel(loc.string("trade.rangeLabel"))
        }
        intervalSegments.segments = vm.toolbarIntervals.map { KeelSegmentItem(id: $0.id, title: $0.label, toolTip: $0.tooltip) }
        intervalSegments.selectedId = vm.toolbarIntervals.contains(where: { $0.interval == vm.activeToolbarInterval })
            ? vm.activeToolbarInterval.rawValue
            : nil
        lensSwitch.isOn = vm.isLensEnabled
        lensSwitch.isEnabled = vm.isLensAvailable
        lensSwitch.toolTip = vm.lensTooltip
        arrangeButton.title = vm.arrangeButtonLabel
        arrangeButton.setAccessibilityLabel(vm.arrangeButtonLabel)
        addButton.countText = vm.tileCounterText
        addButton.isEnabled = vm.canAddSymbol
        addButton.toolTip = vm.addSymbolTooltip
        popOutButton.isEnabled = vm.canPopOutActiveSet
        popOutButton.toolTip = vm.popOutButtonTooltip
        replayTag.model = KeelTagModel(text: vm.replayBannerText ?? "", tone: .warning)
    }

    private func applyGrid() {
        let vm = viewModel
        addPopover.viewModel = vm.addPopover
        gridView.show(vm.tiles.map(content), linkedBar: store.chartsLinkedBarIndex)
        gridView.showEmptyState(
            title: store.localizer.string("chartsPage.noCharts"),
            message: vm.isEmpty ? vm.emptyMessage : nil,
            action: vm.isEmpty && vm.canAddSymbol ? store.localizer.string("chartsPage.emptyAdd") : nil
        )
    }

    private func sessionLabelsForCurrentLanguage() -> [SessionKind: String] {
        let lang = store.localizer.language
        if let cached = cachedSessionLabels, cached.language == lang { return cached.labels }
        let labels = Dictionary(uniqueKeysWithValues: SessionKind.allCases.map { ($0, store.phraseBook.sessionName($0)) })
        cachedSessionLabels = (lang, labels)
        return labels
    }

    private func content(of tile: ChartsGridTileViewModel) -> ChartTileContent {
        ChartTileContent(
            tile: tile,
            context: store.chartTileContext(for: tile),
            averages: store.settings.showMovingAverages ? store.tradeChartState.enabledMovingAverages : [],
            showsVolume: store.tradeChartState.showVolume,
            extendedHours: store.effectiveChartExtendedHours(forSymbol: tile.symbol),
            isHollowRising: store.settings.candleStyle == .hollowRising,
            isReplaying: viewModel.isReplaying,
            sessionLabels: sessionLabelsForCurrentLanguage()
        )
    }

    // MARK: - Windows of Their Own

    private func syncPopOuts(skipPopOutSetIds: Set<String> = []) {
        if store.isLocked {
            lockCoordinator?.handleLockIfNeeded()
        }
        let shown = store.chartsGridState.poppedOutWindows.isEmpty ? [] : viewModel.poppedOutWindows
        for id in popOutPanes.keys where !shown.contains(where: { $0.setId == id }) {
            popOutPanes[id] = nil
            popOutsToShow.remove(id)
            popOutWindows.removeValue(forKey: id)?.closeFromStore()
        }
        let requests = store.chartsGridState.popOutRequestCount
        let requestedFrontSetId: String? = (requests != answeredPopOutRequests && !store.isLocked) ? shown.last?.setId : nil
        for item in shown {
            if skipPopOutSetIds.contains(item.setId), let existingPane = popOutPanes[item.setId] {
                showPopOutWindow(for: item, pane: existingPane, willBringToFront: item.setId == requestedFrontSetId)
                continue
            }
            let pane = popOutPanes[item.setId] ?? makePopOutPane(setId: item.setId)
            popOutPanes[item.setId] = pane
            pane.localizer = store.localizer
            pane.show(item, tiles: item.tiles.map(content), linkedBar: store.chartsLinkedBarIndex)
            showPopOutWindow(for: item, pane: pane, willBringToFront: item.setId == requestedFrontSetId)
        }
        if let requestedFrontSetId, windowOrder.canOrderWindows(),
           let win = popOutWindows[requestedFrontSetId]?.window {
            popOutsToShow.remove(requestedFrontSetId)
            if windowOrder.isMiniaturized(win) { windowOrder.deminiaturize(win) }
            windowOrder.makeKeyAndOrderFront(win)
        }
        answeredPopOutRequests = requests
    }

    private func makePopOutPane(setId: String) -> ChartPopoutContentView {
        let pane = ChartPopoutContentView(localizer: store.localizer, theme: theme)
        pane.keepOnTopButton.onAction = { [weak self] in self?.store.toggleChartsPopOutKeepOnTop(setId: setId) }
        pane.backButton.onAction = { [weak self] in
            self?.view.window?.makeKeyAndOrderFront(nil)
            self?.perform { await $0.returnChartsPopOutToMainWindow(setId: setId) }
        }
        pane.gridView.onSelect = { [weak self] tile in
            self?.select(tile)
        }
        pane.gridView.onOpen = { [weak self] tile in
            self?.view.window?.makeKeyAndOrderFront(nil)
            self?.open(tile.symbol)
        }
        pane.gridView.onHoverBar = { [weak self] tile, bar in self?.pointerIsOn(bar, of: tile) }
        pane.gridView.onReachOldest = { [weak self] tile in self?.store.showOlderChartsTileBars(for: tile) }
        pane.gridView.onWalk = { [weak self] direction in
            self?.perform { _ = await $0.walkChartsWindow(setId: setId, direction: direction) }
        }
        pane.gridView.onRemove = { [weak self] tile in self?.runTileMenuItem("remove", tile: tile, setId: setId) }
        pane.gridView.onViewportChange = { [weak self] tile, viewport in
            guard let self else { return }
            self.store.viewChartsTile(
                viewport.part,
                of: tile.bars,
                tile: tile,
                isAtRest: viewport.isAtRest,
                needsOlder: viewport.needsOlder,
                clearsRange: viewport.changedTime
            )
        }
        pane.menuRows = { [weak self] tile in
            guard let self, let item = self.viewModel.poppedOutWindows.first(where: { $0.setId == setId }) else { return [] }
            return self.tileMenuRows(of: tile, setName: item.setName)
        }
        pane.intervalMenuRows = { [weak self] tile in
            guard let self else { return [] }
            return self.tileIntervalMenuRows(of: tile)
        }
        pane.onMenuItem = { [weak self] id, tile in self?.runTileMenuItem(id, tile: tile, setId: setId) }
        pane.onIntervalMenuItem = { [weak self] id, tile in self?.runTileIntervalMenuItem(id, tile: tile) }
        pane.gridView.onPinChange = { [weak self] in self?.markPinnedBar() }
        pane.chartMenuRows = { [weak self, weak pane] tile, price in
            guard let self, let pane else { return [] }
            return self.chartMenuRows(of: tile, alertPrice: price, in: pane.gridView)
        }
        pane.onChartMenuItem = { [weak self, weak pane] id, tile, price in
            guard let self, let pane else { return }
            self.runChartMenuItem(id, tile: tile, alertPrice: price, in: pane.gridView)
        }
        return pane
    }

    /// Opens the window beside the main one. Snapshots and tests have no main window and get only the pane.
    private func showPopOutWindow(for item: ChartsPopOutWindowViewModel, pane: ChartPopoutContentView, willBringToFront: Bool = false) {
        guard let mainWindow = surfaceView.window else { return }
        let controller: ChartPopoutWindowController
        var isNew = false
        if let existing = popOutWindows[item.setId] {
            controller = existing
        } else {
            let wanted = store.chartsGridState.popOutScreenFrames[item.setId].map(NSRect.init) ?? NSRect(
                x: mainWindow.frame.minX + CGFloat(item.frame.x),
                y: mainWindow.frame.maxY - CGFloat(item.frame.y) - CGFloat(item.frame.height),
                width: CGFloat(item.frame.width),
                height: CGFloat(item.frame.height)
            )
            let frame = ChartPopoutWindowController.placement(
                of: wanted,
                visibleFrames: NSScreen.screens.map(\.visibleFrame),
                home: mainWindow.screen?.visibleFrame ?? mainWindow.frame
            )
            controller = ChartPopoutWindowController(setId: item.setId, pane: pane, frame: frame)
            controller.onClose = { [weak self] id in self?.store.closeChartsPopOutWindow(setId: id) }
            controller.onMove = { [weak self] id, frame in self?.popOutWindowMoved(id, to: frame) }
            controller.onSeen = { [weak self] id, isSeen in self?.store.setChartsWindowSeen(isSeen, setId: id) }
            controller.onMiniaturize = { [weak self] id in
                guard let self, self.store.isLocked, let win = self.popOutWindows[id]?.window else { return }
                LockWindowCoordinator.applyLockedPrivacy(to: win, isLocked: true, windowOrder: self.windowOrder)
            }
            controller.onDeminiaturize = { [weak self] id in
                guard let self, let win = self.popOutWindows[id]?.window else { return false }
                if let coordinator = self.lockCoordinator {
                    return coordinator.handleDeminiaturizedIfLocked(id: .chart(id), window: win, isLocked: self.store.isLocked)
                }
                LockWindowCoordinator.applyLockedPrivacy(to: win, isLocked: self.store.isLocked, windowOrder: self.windowOrder)
                guard self.store.isLocked else { return false }
                self.popOutsToShow.insert(id)
                self.windowOrder.orderOut(win)
                return true
            }
            let window = controller.window as? ChartsWindow
            window?.keyAnswers = store.keyAnswers
            window?.postPinKeyGuard = store.postPinKeyGuard
            window?.menuBarForKeys = { [weak self] in self?.menuBarForKeys?() }
            window?.onUserActivity = { [weak self] in self?.onWindowActivity?() }
            window?.onUnusedKey = { [weak self, weak window] event in
                if let window { self?.onWindowKey?(event, window) }
            }
            window?.onWillDeminiaturize = { [weak self, weak window] in
                guard let self, let window else { return }
                if let coordinator = self.lockCoordinator {
                    coordinator.handleWillDeminiaturize(window: window, isLocked: self.store.isLocked)
                } else {
                    LockWindowCoordinator.applyLockedPrivacy(to: window, isLocked: self.store.isLocked, windowOrder: self.windowOrder)
                }
            }
            popOutWindows[item.setId] = controller
            store.rememberChartsWindow(setId: item.setId, frame: OverlayAnchorRect(frame))
            isNew = true
        }
        controller.update(title: item.windowTitle, isOnTop: item.keepOnTop)
        let nextAppearance = AppearanceAndAccessibilityApplier.resolveAppearance(
            for: store.settings.theme,
            increaseContrast: theme.increaseContrast
        )
        if controller.window?.appearance?.name != nextAppearance?.name {
            controller.window?.appearance = nextAppearance
        }
        if let win = controller.window, store.isLocked || lockCoordinator?.isLockedCycleActive != true {
            LockWindowCoordinator.applyLockedPrivacy(to: win, isLocked: store.isLocked, windowOrder: windowOrder)
        }
        // A set can show what is held: the lock hides its window and brings it back in its remembered place once per lock.
        // A minimized window stays minimized and is never ordered out or opened by the lock.
        if store.isLocked {
            if isNew {
                popOutsToShow.insert(item.setId)
            } else if let win = controller.window, windowOrder.isVisible(win), !windowOrder.isMiniaturized(win) {
                popOutsToShow.insert(item.setId)
                windowOrder.orderOut(win)
            }
            return
        }
        if isNew { popOutsToShow.insert(item.setId) }
        if lockCoordinator?.isLockedCycleActive == true {
            // `LockWindowCoordinator` restores all chart and auxiliary windows together once after unlock.
            return
        }
        if isMainWindowShown, !willBringToFront, popOutsToShow.remove(item.setId) != nil,
           windowOrder.canOrderWindows(), let win = controller.window, !windowOrder.isMiniaturized(win) {
            if win.level.rawValue > NSWindow.Level.normal.rawValue {
                windowOrder.orderFront(win)
            } else if windowOrder.isVisible(mainWindow), windowOrder.windowNumber(mainWindow) > 0 {
                windowOrder.order(win, .below, windowOrder.windowNumber(mainWindow))
            } else {
                windowOrder.orderFront(win)
            }
        }
    }

    private func popOutWindowMoved(_ setId: String, to frame: NSRect) {
        store.rememberChartsWindow(setId: setId, frame: OverlayAnchorRect(frame))
        guard let mainWindow = surfaceView.window,
              let state = store.chartsGridState.poppedOutWindows.first(where: { $0.setId == setId }),
              CGFloat(state.width) != frame.width || CGFloat(state.height) != frame.height else { return }
        store.moveChartsPopOutWindow(
            setId: setId,
            x: Double(frame.minX - mainWindow.frame.minX),
            y: Double(mainWindow.frame.maxY - frame.maxY),
            width: Double(frame.width),
            height: Double(frame.height)
        )
    }

    // MARK: - Layout

    private func layoutSurface() {
        if isOnShow, surfaceView.bounds.width > 0, surfaceView.bounds.size != builtSize {
            isSyncing = true
            let skippedPopOuts = skippedUnseenPopOutSetIds
            rebuild(skipPopOutSetIds: skippedPopOuts)
            needVisibleTiles(skipPopOutSetIds: skippedPopOuts)
            isSyncing = false
        } else {
            layoutTools()
        }
        let width = surfaceView.bounds.width - 2 * Self.margin
        let top = Self.toolsHeight + CGFloat(computeBarLayout(inPageOfWidth: surfaceView.bounds.width).extraRowCount) * Self.secondRowHeight
        let area = CGRect(
            x: Self.margin,
            y: top,
            width: max(0, width),
            height: max(0, surfaceView.bounds.height - top - Self.margin)
        ).insetBy(dx: -MultiChartGridView.margin, dy: -MultiChartGridView.margin)
        if gridView.frame != area {
            gridView.frame = area
            gridView.placeTilesNow()
        }
        placeOverlays()
    }

    /// Measured layout of the five whole 30 pt glass groups of the Charts bar (`CHART-BAR.md` §4):
    /// Group 0 (Sets), Group 1 (Range), Group 2 (Intervals), Group 3 (Tools), Group 4 (End).
    /// Wraps cleanly into additional rows as whole groups only when too narrow for one row.
    private struct BarLayout: Equatable {
        /// Ordered rows of whole group indices (`0...4`), e.g. `[[0, 1, 2, 3, 4]]` on one row or `[[0, 1, 2], [3, 4]]` on two.
        var rows: [[Int]]
        var rowGaps: [CGFloat]
        var tabsRoom: CGFloat
        var toolsWidth: CGFloat
        var endWidth: CGFloat
        var isAddCompact: Bool
        var showsLensWord: Bool
        var showsUnpin: Bool

        var extraRowCount: Int { max(0, rows.count - 1) }
    }

    private func toolsCapsuleWidth(showsLensWord: Bool, showsUnpin: Bool) -> CGFloat {
        let syncW = syncButton.intrinsicContentSize.width
        let lensWordW = showsLensWord
            ? ceil(KeelTypography.measureSingleLine(store.localizer.string("charts.lens"), font: KeelTypography.font(.callout)).width)
            : 0
        let lensW = 6 + KeelMetrics.switchSize.width + (showsLensWord ? ceil(KeelSwitch.labelGap + lensWordW) : 0) + 6
        let unpinW = showsUnpin ? unpinButton.intrinsicContentSize.width : 0
        let arrangeW = arrangeButton.intrinsicContentSize.width
        return syncW + lensW + unpinW + arrangeW
    }

    private func endCapsuleWidth(isAddCompact: Bool) -> CGFloat {
        addButton.size(isCompact: isAddCompact).width + popOutButton.intrinsicContentSize.width
    }

    private func computeBarLayout(inPageOfWidth pageWidth: CGFloat) -> BarLayout {
        let edge = Self.barEdgeInset
        let gap = Self.barGroupGap
        let usable = max(0, pageWidth - 2 * edge)

        let sets = store.watchlists.filter { !$0.isHidden }
        let active = sets.first { $0.id == store.chartsGridState.activeSetId } ?? sets.first
        let isPoppedOut = store.chartsGridState.poppedOutWindows.contains { $0.setId == active?.id }
        let smallestTabs = ChartsSetTabsView.width(
            of: active.map { [($0.localizedDisplayName(using: store.localizer), isPoppedOut)] } ?? [],
            overflowLabel: sets.count > 1 ? "+\(sets.count - 1)" : nil
        )

        let g2 = rangeButton.intrinsicContentSize.width
        let g3 = intervalSegments.intrinsicContentSize.width
        let fullUnpin = viewModel.isLensPinned
        let fullG4 = toolsCapsuleWidth(showsLensWord: true, showsUnpin: fullUnpin)
        let fullG5 = endCapsuleWidth(isAddCompact: false)

        // 1. One row: all five whole groups with 16 pt gaps (`CHART-BAR.md` §4).
        let replayExtra: CGFloat = viewModel.replayBannerText != nil ? replayTag.intrinsicContentSize.width + 12 : 0
        let rightFourFull = g2 + gap + g3 + gap + fullG4 + gap + fullG5
        if smallestTabs + gap + rightFourFull <= usable + 0.01 {
            let reserveReplay = smallestTabs + gap + rightFourFull + replayExtra <= usable + 0.01 ? replayExtra : 0
            return BarLayout(
                rows: [[0, 1, 2, 3, 4]],
                rowGaps: [gap],
                tabsRoom: max(60, usable - gap - rightFourFull - reserveReplay),
                toolsWidth: fullG4,
                endWidth: fullG5,
                isAddCompact: false,
                showsLensWord: true,
                showsUnpin: fullUnpin
            )
        }

        // 2a. Two rows 4+1 with ALL full labels (`[Sets, Range, Intervals, Tools]` / `[End]`).
        let row1FourFull = g2 + gap + g3 + gap + fullG4
        if smallestTabs + gap + row1FourFull <= usable + 0.01, fullG5 <= usable + 0.01 {
            return BarLayout(
                rows: [[0, 1, 2, 3], [4]],
                rowGaps: [gap, gap],
                tabsRoom: max(60, usable - gap - row1FourFull),
                toolsWidth: fullG4,
                endWidth: fullG5,
                isAddCompact: false,
                showsLensWord: true,
                showsUnpin: fullUnpin
            )
        }

        // 2b. Two rows 3+2 (`[Sets, Range, Intervals]` / `[Tools, End]`): keep full labels before compacting anything.
        let variantSteps: [(compactAdd: Bool, lensWord: Bool, unpin: Bool)] = [
            (false, true, fullUnpin),
            (true, true, fullUnpin),
            (true, false, fullUnpin),
            (true, false, false)
        ]
        let row1Three = g2 + gap + g3
        if smallestTabs + gap + row1Three <= usable + 0.01 {
            for variant in variantSteps {
                let g4 = toolsCapsuleWidth(showsLensWord: variant.lensWord, showsUnpin: variant.unpin)
                let g5 = endCapsuleWidth(isAddCompact: variant.compactAdd)
                if g4 + gap + g5 <= usable + 0.01 {
                    return BarLayout(
                        rows: [[0, 1, 2], [3, 4]],
                        rowGaps: [gap, gap],
                        tabsRoom: max(60, usable - gap - row1Three),
                        toolsWidth: g4,
                        endWidth: g5,
                        isAddCompact: variant.compactAdd,
                        showsLensWord: variant.lensWord,
                        showsUnpin: variant.unpin
                    )
                }
            }
            let compactG4 = toolsCapsuleWidth(showsLensWord: false, showsUnpin: false)
            let compactG5 = endCapsuleWidth(isAddCompact: true)
            if compactG4 + 4 + compactG5 <= usable + 0.01 {
                let row2Gap = min(gap, max(4, floor(usable - compactG4 - compactG5)))
                return BarLayout(
                    rows: [[0, 1, 2], [3, 4]],
                    rowGaps: [gap, row2Gap],
                    tabsRoom: max(60, usable - gap - row1Three),
                    toolsWidth: compactG4,
                    endWidth: compactG5,
                    isAddCompact: true,
                    showsLensWord: false,
                    showsUnpin: false
                )
            }
        }

        // 3. Narrower than `[Sets, Range, Intervals]` (e.g. 960 px window with docked Quick Look): whole groups in 3 (or 4) rows, never clipping right edge.
        let row1Gap = min(gap, max(4, floor(usable - smallestTabs - g2)))
        let tabsRoom = max(60, usable - row1Gap - g2)
        for variant in variantSteps {
            let g4 = toolsCapsuleWidth(showsLensWord: variant.lensWord, showsUnpin: variant.unpin)
            let g5 = endCapsuleWidth(isAddCompact: variant.compactAdd)
            if g4 + gap + g5 <= usable + 0.01 {
                return BarLayout(
                    rows: [[0, 1], [2], [3, 4]],
                    rowGaps: [row1Gap, gap, gap],
                    tabsRoom: tabsRoom,
                    toolsWidth: g4,
                    endWidth: g5,
                    isAddCompact: variant.compactAdd,
                    showsLensWord: variant.lensWord,
                    showsUnpin: variant.unpin
                )
            }
            if g4 + 4 + g5 <= usable + 0.01 {
                let row3Gap = min(gap, max(4, floor(usable - g4 - g5)))
                return BarLayout(
                    rows: [[0, 1], [2], [3, 4]],
                    rowGaps: [row1Gap, gap, row3Gap],
                    tabsRoom: tabsRoom,
                    toolsWidth: g4,
                    endWidth: g5,
                    isAddCompact: variant.compactAdd,
                    showsLensWord: variant.lensWord,
                    showsUnpin: variant.unpin
                )
            }
        }
        let minG4 = toolsCapsuleWidth(showsLensWord: false, showsUnpin: false)
        let minG5 = endCapsuleWidth(isAddCompact: true)
        return BarLayout(
            rows: [[0, 1], [2], [3], [4]],
            rowGaps: [row1Gap, gap, gap, gap],
            tabsRoom: tabsRoom,
            toolsWidth: minG4,
            endWidth: minG5,
            isAddCompact: true,
            showsLensWord: false,
            showsUnpin: false
        )
    }

    private struct BarLayoutCacheKey: Equatable {
        let width: CGFloat
        let plan: BarLayout
        let tabsPreferredWidth: CGFloat
        let rangeTitle: String
        let replayText: String?
        let language: SupportedLanguage
    }

    private var lastBarLayoutKey: BarLayoutCacheKey?

    /// Lays out the five 30 pt glass groups left-to-right with 16 pt gaps (or in wrapped rows of whole groups when narrow).
    private func layoutTools() {
        let bounds = surfaceView.bounds
        guard bounds.width > 0 else { return }
        let plan = computeBarLayout(inPageOfWidth: bounds.width)
        setTabs.availableWidth = plan.tabsRoom
        let tabsW = min(plan.tabsRoom, setTabs.preferredWidth)
        let cacheKey = BarLayoutCacheKey(
            width: bounds.width,
            plan: plan,
            tabsPreferredWidth: tabsW,
            rangeTitle: rangeButton.title,
            replayText: viewModel.replayBannerText,
            language: store.localizer.language
        )
        guard cacheKey != lastBarLayoutKey else { return }
        lastBarLayoutKey = cacheKey
        barLayoutCount += 1

        toolsWidth = bounds.width - 2 * Self.barEdgeInset - plan.tabsRoom
        addButton.isCompact = plan.isAddCompact
        if unpinButton.isHidden == plan.showsUnpin { unpinButton.isHidden.toggle() }
        let lensWord = plan.showsLensWord ? store.localizer.string("charts.lens") : nil
        if lensSwitch.labelText != lensWord { lensSwitch.labelText = lensWord }

        let h = KeelMetrics.controlHeightLarge
        let row1Y = ((Self.toolsHeight - h) * 0.5).rounded()

        // Layout children inside Group 4 (Tools compound glass capsule)
        var tx: CGFloat = 0
        let syncW = syncButton.intrinsicContentSize.width
        syncButton.frame = CGRect(x: tx, y: 0, width: syncW, height: h)
        tx += syncW
        let lensW = (plan.showsLensWord
            ? KeelMetrics.switchSize.width + ceil(KeelSwitch.labelGap + KeelTypography.measureSingleLine(store.localizer.string("charts.lens"), font: KeelTypography.font(.callout)).width)
            : KeelMetrics.switchSize.width)
        let lensH = lensSwitch.intrinsicContentSize.height
        lensSwitch.frame = CGRect(x: tx + 6, y: ((h - lensH) * 0.5).rounded(), width: lensW, height: lensH)
        tx += 6 + lensW + 6
        if plan.showsUnpin {
            let unpinW = unpinButton.intrinsicContentSize.width
            unpinButton.frame = CGRect(x: tx, y: 0, width: unpinW, height: h)
            tx += unpinW
        }
        let arrangeW = arrangeButton.intrinsicContentSize.width
        arrangeButton.frame = CGRect(x: tx, y: 0, width: arrangeW, height: h)
        tx += arrangeW

        // Layout children inside Group 5 (End compound glass capsule)
        let addW = addButton.size(isCompact: plan.isAddCompact).width
        let popW = popOutButton.intrinsicContentSize.width
        addButton.frame = CGRect(x: 0, y: 0, width: addW, height: h)
        popOutButton.frame = CGRect(x: addW, y: 0, width: popW, height: h)

        let groupSizes: [(NSView, CGFloat)] = [
            (setTabs, tabsW),
            (rangeButton, rangeButton.intrinsicContentSize.width),
            (intervalSegments, intervalSegments.intrinsicContentSize.width),
            (toolsGroupView, tx),
            (endGroupView, addW + popW)
        ]

        var tailEnd = Self.barEdgeInset
        var tailY = row1Y
        for (rowIdx, groupIndices) in plan.rows.enumerated() {
            let rowY = row1Y + CGFloat(rowIdx) * Self.secondRowHeight
            let rowGap = plan.rowGaps.indices.contains(rowIdx) ? plan.rowGaps[rowIdx] : Self.barGroupGap
            var x = Self.barEdgeInset
            for (pos, groupIdx) in groupIndices.enumerated() {
                if pos > 0 { x += rowGap }
                let item = groupSizes[groupIdx]
                item.0.frame = CGRect(x: x, y: rowY, width: item.1, height: h)
                x += item.1
            }
            tailEnd = x
            tailY = rowY
        }

        // Place replay tag in trailing leftover space without disturbing the five glass groups.
        if viewModel.replayBannerText != nil {
            let tagSize = replayTag.intrinsicContentSize
            let fitsTrailing = tailEnd + 12 + tagSize.width <= bounds.width - Self.barEdgeInset + 0.01
            replayTag.isHidden = !fitsTrailing
            if fitsTrailing {
                replayTag.frame = CGRect(
                    x: tailEnd + 12,
                    y: tailY + ((h - tagSize.height) * 0.5).rounded(),
                    width: tagSize.width,
                    height: tagSize.height
                )
            }
        } else {
            replayTag.isHidden = true
        }
    }

    private func placeOverlays() {
        let root = PageOverlaySupport.rootView(of: surfaceView)
        guard isOnShow, let popover = store.overlays.popover else {
            lastPlacedPopover = nil
            menuOverlay.hide()
            closeAddPopover()
            closeRangePopover()
            return
        }
        lastPlacedPopover = popover
        if popover.id == ChartsAddSymbolPopoverViewModel.popoverId {
            menuOverlay.hide()
            closeRangePopover()
            PageOverlaySupport.attach(addPopover, to: root)
            // Always prefer the live button frame so resizing the window moves the popover along with it.
            let live = (!addButton.isHidden && addButton.bounds.width > 0) ? root.convert(addButton.bounds, from: addButton) : nil
            let anchor = live ?? PageOverlaySupport.rect(of: popover.anchor) ?? root.convert(addButton.bounds, from: addButton)
            addPopover.place(at: anchor, within: root.bounds)
            return
        }
        if popover.id == ChartsGridViewModel.rangePopoverId {
            menuOverlay.hide()
            closeAddPopover()
            menuBuildCount += 1
            rangePopover.reloadFromStore()
            PageOverlaySupport.attach(rangePopover, to: root)
            let live = (!rangeButton.isHidden && rangeButton.bounds.width > 0) ? root.convert(rangeButton.bounds, from: rangeButton) : nil
            let anchor = live ?? PageOverlaySupport.rect(of: popover.anchor) ?? root.convert(rangeButton.bounds, from: rangeButton)
            rangePopover.place(at: anchor, within: root.bounds)
            return
        }
        closeAddPopover()
        closeRangePopover()
        let rows = openMenuRows()
        guard !rows.isEmpty, let anchor = PageOverlaySupport.rect(of: popover.anchor) else {
            menuOverlay.hide()
            return
        }
        menuOverlay.show(rows: rows, at: anchor, in: root)
    }

    private func closeAddPopover() {
        addPopover.removeFromSuperview()
    }

    private func closeRangePopover() {
        rangePopover.removeFromSuperview()
    }
}

/// The ground of the page; it tells the controller about its size and about being shown.
@MainActor
private final class ChartsSurfaceView: KeelGroundView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?
    var onShown: (() -> Void)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        onShown?()
    }

    override var ground: NSColor { theme.background }
}

extension NSRect {
    /// A frame that the store has kept.
    init(_ kept: OverlayAnchorRect) {
        self.init(x: kept.x, y: kept.y, width: kept.width, height: kept.height)
    }
}

extension OverlayAnchorRect {
    init(_ frame: NSRect) {
        self.init(x: Double(frame.minX), y: Double(frame.minY), width: Double(frame.width), height: Double(frame.height))
    }
}
