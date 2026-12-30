import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Compatibility alias matching `A03`'s secondary file listing while preserving the canonical surface table name `ListPaneView`.
public typealias WatchlistPaneView = ListPaneView

/// Shared Watchlist view displayed in the `296 pt` Liquid Glass sidebar (`244...380 pt`) and, when the sidebar is hidden,
/// in the `300 pt` leading column of the `Trade` page (`ANSWERS.md`, `PLAN.md` A01 & A03, `watchlist.html`, `watchlist.css`, `watchlist.js`).
@MainActor
public final class ListPaneView: NSView, KeelThemeable, KeelKeyStopping, KeelAccessibilityHitContainer {
    public static let rowHeight: CGFloat = KeelMetrics.sidebarRowHeight
    public var keyStop: KeelKeyStop { .itselfAndContents }

    public enum SortColumn: String, Sendable, Hashable, CaseIterable {
        case symbol
        case last
        case change
        case changePercent

        public var columnId: WatchlistColumnId {
            switch self {
            case .symbol: return .symbol
            case .last: return .last
            case .change: return .change
            case .changePercent: return .changePercent
            }
        }

        public init(_ columnId: WatchlistColumnId) {
            switch columnId {
            case .symbol: self = .symbol
            case .last: self = .last
            case .change: self = .change
            case .changePercent: self = .changePercent
            }
        }
    }

    public enum SortOrder: Sendable, Hashable {
        case ascending
        case descending
    }

    public struct ListSortState: Sendable, Hashable {
        public var column: SortColumn
        public var order: SortOrder

        public init(column: SortColumn, order: SortOrder) {
            self.column = column
            self.order = order
        }
    }

    public let store: KeelStore

    public var isEmbeddedInSidebar: Bool {
        didSet {
            if isEmbeddedInSidebar != oldValue {
                rowsView.isEmbeddedInSidebar = isEmbeddedInSidebar
                for btn in headerButtons { btn.isEmbeddedInSidebar = isEmbeddedInSidebar }
                syncTitleGlassBody()
                needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            plusButton.theme = theme
            tilesButton.theme = theme
            titleRenameField?.theme = theme
            addSymbolField?.theme = theme
            scrollView.applyKeelTheme(theme)
            rowsView.theme = theme
            heldOrderPill.theme = theme
            stateLine.theme = theme
            for btn in headerButtons { btn.theme = theme }
            syncTitleGlassBody()
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Per-list remembered sort states (`ANSWERS.md`: "Every list remembers its own sorting").
    public private(set) var sortStateByListId: [String: ListSortState] = [:]

    /// Current column layout synchronized with `WatchlistStore`.
    public private(set) var columnLayout: WatchlistColumnLayout = WatchlistColumnLayout()

    /// Symbol whose row context menu is currently open (highlights row in active blue `--sel-row` per `sidebar-row-menu-dark.png`).
    public var contextMenuHighlightedSymbol: String? {
        didSet {
            rowsView.contextMenuHighlightedSymbol = contextMenuHighlightedSymbol
            needsDisplay = true
        }
    }

    let plusButton: KeelIconButton
    /// Shows the symbols of this list as tiles in the place of the chart, and the chart again.
    let tilesButton: KeelIconButton
    let titleGlassBody: KeelGlassBody
    private struct TitleGlassState: Equatable {
        let isShown: Bool
        let frame: CGRect
        let displayName: String
        let isPickerOpen: Bool
        let isHovered: Bool
        let isEmbeddedInSidebar: Bool
        let theme: KeelTheme
    }
    private var titleGlassState: TitleGlassState?
    private var titleRenameField: KeelTextField?
    private var pooledTitleRenameField: KeelTextField?
    private var activeRenameListId: String?
    private var addSymbolField: KeelSearchField?
    private var pooledAddSymbolField: KeelSearchField?
    private var headerButtons: [WatchlistColumnHeaderButtonView] = []
    let scrollView = KeelScrollView()
    private let rowsView: ListRowsContentView
    /// Whether the row of the selected symbol is marked because the preview panel shows it.
    var marksPreviewedRow: Bool { rowsView.isSelectionPreviewed }
    var shownRows: [ListRowDisplayItem] { rowsView.rows }

    private var cachedSnapshot: WatchlistWorkspaceSnapshot?
    private var cachedViewModel: WatchlistViewModel?
    private var observerToken: UUID?
    private var scrollObserver: (any NSObjectProtocol)?
    private var asyncRefreshTask: Task<Void, Never>?
    private var isPointerInsideList = false
    /// The order that stands still while the pointer is on the list. It belongs to one list and one sorting: another head that is
    /// pressed sorts at once.
    private struct HeldOrder {
        let listId: String
        /// Nil in IBKR's own ranks.
        let sort: ListSortState?
        let symbols: [String]
    }
    private var heldOrderWhilePointing: HeldOrder?
    /// How often a head was pressed, and how many of these presses the disk does not have yet. An answer of the disk that was asked
    /// for before the last press was written knows nothing of it: it must not take the sorting back.
    private var sortPresses = 0
    private var sortsNotWritten = 0
    let heldOrderPill = HeldOrderPill()
    /// "Frozen since 1:52 PM ET" without a connection, "As of Dec 3, 1:52 PM ET" in a replay; above the rows.
    let stateLine = ListStateLine()
    private var isTitlePointedAt = false
    private let gestures = OrderedWork()
    private var trackingAreaRef: NSTrackingArea?
    private var lastRenderedPricesBySymbol: [String: Double] = [:]
    private var pricesListId: String?
    /// Prices that moved since the rows were shown last, and whether up: their cells light up once.
    private var movedPrices: [String: Bool] = [:]
    private var lastSeenStoreVersion: UInt64 = 0
    private var lastAsyncStructureKey: AsyncStructureKey?

    private struct AsyncStructureKey: Equatable {
        let watchlists: [WatchlistSet]
        let selectedWatchlistId: String
        let uiState: WatchlistUIState
        let heldSymbols: [String]
        let containerWidth: Int
        let localizer: Localizer
        let arrangement: WatchlistArrangement
    }

    public var onArrowInAddField: ((Int) -> Bool)?
    public var onCommitInAddField: (() -> Void)?

    public init(
        store: KeelStore,
        isEmbeddedInSidebar: Bool = true,
        theme: KeelTheme = .default
    ) {
        self.store = store
        self.isEmbeddedInSidebar = isEmbeddedInSidebar
        self.theme = theme
        self.plusButton = KeelIconButton(
            icon: .plus,
            accessibilityTitle: store.localizer.string("menu.item.addSymbol"),
            sizeStyle: .medium26,
            theme: theme
        )
        self.tilesButton = KeelIconButton(
            icon: .grid,
            accessibilityTitle: store.localizer.string("watchlist.asTiles"),
            sizeStyle: .medium26,
            theme: theme
        )
        self.titleGlassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        self.rowsView = ListRowsContentView(theme: theme)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        titleGlassBody.onDraw = { [weak self] rect in self?.drawTitleGlassContent(in: rect) }
        addSubview(titleGlassBody)

        plusButton.onAction = { [weak self] in
            self?.handlePlusButtonPressed()
        }
        tilesButton.onAction = { [weak self] in
            guard let self else { return }
            let command: CommandId = self.store.navigation.tradeDisplayMode == .gallery ? .asList : .asGallery
            Task { @MainActor in _ = await self.store.dispatchCommand(command) }
        }
        addSubview(tilesButton)
        addSubview(plusButton)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = rowsView
        addSubview(scrollView)
        addSubview(heldOrderPill)
        addSubview(stateLine)
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportRowsInSight() }
        }

        rowsView.onPressStart = { [weak self] rowIndex, y in
            guard let self else { return }
            self.takeKeyboard()
            self.gestures.add {
                await self.store.beginWatchlistSymbolPress(atRowIndex: rowIndex, startY: Double(y))
                await self.refreshAsyncState()
            }
        }
        rowsView.onPressDrag = { [weak self] y in
            guard let self else { return }
            self.gestures.add {
                await self.store.updateWatchlistReorderDrag(currentY: Double(y))
                await self.refreshAsyncState()
            }
        }
        rowsView.onPressEnd = { [weak self] rowIndex, didMove, doubleClick, cancelled in
            guard let self else { return }
            if !didMove && !cancelled && doubleClick, self.rowsView.rows.indices.contains(rowIndex) {
                let sym = self.rowsView.rows[rowIndex].symbol
                self.gestures.add {
                    await self.store.endWatchlistReorderDrag(cancelled: true)
                    self.store.setDisplayMode(.list, for: .trade)
                    await self.store.selectSymbol(sym, page: .trade, tradeSubView: .chart)
                    await self.refreshAsyncState()
                }
                return
            }
            if !didMove && !cancelled, self.rowsView.rows.indices.contains(rowIndex) {
                let sym = self.rowsView.rows[rowIndex].symbol
                self.gestures.add {
                    await self.store.endWatchlistReorderDrag(cancelled: true)
                    await self.choose(sym)
                }
                return
            }
            self.gestures.add {
                await self.store.endWatchlistReorderDrag(cancelled: cancelled)
                await self.refreshAsyncState()
            }
        }
        rowsView.onContextMenu = { [weak self] rowIndex, ptInRows in
            guard let self, self.rowsView.rows.indices.contains(rowIndex) else { return }
            let sym = self.rowsView.rows[rowIndex].symbol
            let ptInSelf = self.rowsView.convert(ptInRows, to: self)
            self.presentSymbolRowContextMenu(symbol: sym, atPointInSelf: ptInSelf)
        }

        rowsView.onChoose = { [weak self] symbol in
            guard let self else { return }
            self.takeKeyboard()
            self.gestures.add { await self.choose(symbol) }
        }
        rowsView.markTip = { [weak self] in self?.tip(of: $0, for: $1) ?? "" }
        rowsView.spokenValue = { [weak self] row in self?.spokenValue(of: row) ?? "" }

        observerToken = store.addObserver(isVisible: { [weak store, isEmbeddedInSidebar] in
            guard let store, !store.isLocked else { return false }
            if isEmbeddedInSidebar {
                return store.isSidebarVisible
            } else {
                return !store.settings.showSidebar && !store.isSidebarCrowdedOut
                    && store.navigation.page == .trade
                    && store.navigation.tradeSubView == .chart
                    && store.navigation.tradeDisplayMode == .list
            }
        }) { [weak self] in
            guard let self else { return }
            self.reloadFromStore()
            self.scheduleAsyncRefreshIfStarted()
        }
        reloadFromStore()
        scheduleAsyncRefreshIfStarted()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    /// The marked row is blue while the list has the keyboard, and grey while it does not.
    override public func becomeFirstResponder() -> Bool {
        rowsView.isListFocused = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        rowsView.isListFocused = contextMenuHighlightedSymbol != nil
        return super.resignFirstResponder()
    }

    /// What a click on a row does: Trade shows the symbol, the other pages mark it.
    private func choose(_ symbol: String) async {
        if store.navigation.page == .trade && !store.overlays.isPeekOpen {
            await store.selectSymbol(symbol, page: .trade, tradeSubView: nil)
        } else {
            store.setSelection(.symbol(symbol))
        }
        await refreshAsyncState()
    }

    // MARK: - VoiceOver

    /// The name of the list is drawn, and opens the lists.
    override public func accessibilityChildren() -> [Any]? {
        let children = (super.accessibilityChildren() ?? []).filter { !($0 is KeelGlassBody) }
        guard titleRenameField == nil, addSymbolField == nil else { return children }
        let title = PageAccessibilityElement.make(
            label: activeList.localizedDisplayName(using: store.localizer),
            rect: titleButtonRect,
            in: self,
            onPress: { [weak self] in self?.togglePicker() }
        )
        title.setAccessibilityRole(.popUpButton)
        return [title] + children
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? ListPaneView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard titleRenameField == nil, addSymbolField == nil else { return nil }
        let title = PageAccessibilityElement.make(
            label: activeList.localizedDisplayName(using: store.localizer),
            rect: titleButtonRect,
            in: self,
            onPress: { [weak self] in self?.togglePicker() }
        )
        title.setAccessibilityRole(.popUpButton)
        return title.accessibilityFrame().contains(screenPoint) ? title : nil
    }

    /// `184.44, +6.05, +3.39%, held`: what the row shows beside its symbol.
    private func spokenValue(of row: ListRowDisplayItem) -> String {
        var parts = [row.formattedLast]
        for column in visibleColumns {
            if column == .change { parts.append(row.formattedThird) }
            if column == .changePercent { parts.append(row.formattedChangePercent) }
        }
        let marks: [(Bool, String)] = [
            (row.isHeld, "watchlist.a11y.held"), (row.isHalted, "trade.halted"), (row.hasActiveAlert, "watchlist.a11y.alert"),
            (row.hasParkedDraft, "watchlist.a11y.draft"), (row.isDelayed, "watchlist.a11y.delayed")
        ]
        parts += marks.filter(\.0).map { store.localizer.string($0.1) }
        if let refusal = row.refusal { parts.append(refusal) } else if let standing = row.standing { parts.append(standing) }
        return parts.spokenList()
    }

    private func tip(of mark: ListRowMark, for symbol: String) -> String {
        switch mark {
        case .held: store.localizer.format("watchlist.youHoldTip", symbol)
        case .halted: store.localizer.haltedHelp(symbol)
        case .alert: store.localizer.format("watchlist.alertSetTip", symbol)
        case .draft: store.localizer.string("watchlist.draftTip")
        case .delayed: store.localizer.string("watchlist.delayedTip")
        case .close: store.localizer.closeHelp(store.equityOrIndexQuote(forSymbol: symbol), symbol: symbol) ?? ""
        }
    }

    private func togglePicker() {
        let anchor = anchorRectInRoot(for: titleButtonRect)
        Task { @MainActor in
            await store.toggleWatchlistPickerPopover(anchor: anchor)
            await refreshAsyncState()
        }
    }

    /// Cancels any pending watchlist refresh task and unregisters the store observer on teardown.
    public func stop() {
        asyncRefreshTask?.cancel()
        asyncRefreshTask = nil
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
        }
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
    }

    private func scheduleAsyncRefreshIfStarted() {
        guard store.isStarted else { return }
        let key = AsyncStructureKey(
            watchlists: store.watchlists,
            selectedWatchlistId: store.selectedWatchlistId,
            uiState: store.watchlistUIState,
            heldSymbols: store.livePositions.map(\.contract.symbol),
            containerWidth: containerWidthInt,
            localizer: store.localizer,
            arrangement: store.watchlistArrangement
        )
        guard cachedSnapshot == nil || key != lastAsyncStructureKey else { return }
        lastAsyncStructureKey = key
        asyncRefreshTask?.cancel()
        asyncRefreshTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.store.isStarted else { return }
            await self.refreshAsyncState()
        }
    }

    private var containerWidthInt: Int {
        let raw = bounds.width > 1 ? Int(bounds.width.rounded()) : (isEmbeddedInSidebar ? store.watchlistUIState.sidebarWidth : 300)
        return WatchlistColumnLayout.clampSidebarWidth(raw)
    }

    /// Synchronizes asynchronously with `WatchlistStore` actor and `store.watchlistViewModel(containerWidth:)`.
    public func refreshAsyncState() async {
        guard !Task.isCancelled else { return }
        let presses = sortPresses
        let knowsEveryPress = sortsNotWritten == 0
        let snap = await store.log.attempt("read the lists") { try await store.watchlistStore.snapshot() }
        guard !Task.isCancelled else { return }
        if let snap {
            cachedSnapshot = snap
            columnLayout = snap.columnLayout
            if knowsEveryPress, presses == sortPresses { syncLocalSortMap(from: snap) }
        }
        let vm = await store.watchlistViewModel(containerWidth: containerWidthInt)
        guard !Task.isCancelled else { return }
        cachedViewModel = vm
        applySyncedState()
    }

    private func syncLocalSortMap(from snapshot: WatchlistWorkspaceSnapshot) {
        var mapped: [String: ListSortState] = [:]
        for (listId, state) in snapshot.sortByListId where state.field != .myOrder {
            let col: SortColumn
            switch state.field {
            case .symbol: col = .symbol
            case .last: col = .last
            case .change, .scannerFigure: col = .change
            case .changePercent: col = .changePercent
            case .myOrder: continue
            }
            mapped[listId] = ListSortState(
                column: col,
                order: state.ascending ? .ascending : .descending
            )
        }
        sortStateByListId = mapped
    }

    /// Active visible watchlist resolved from `KeelStore`.
    public var activeList: WatchlistSet {
        let lists = cachedSnapshot?.lists ?? store.watchlists
        let visible = lists.filter { !$0.isHidden }
        let selId = cachedSnapshot?.selectedListId ?? store.selectedWatchlistId
        if let match = visible.first(where: { $0.id == selId }) {
            return match
        }
        if let first = visible.first {
            return first
        }
        return WatchlistSet.firstStart.first { $0.id == WatchlistSet.defaultSelectedId }
            ?? WatchlistSet(id: WatchlistSet.defaultSelectedId, name: "Mine", symbols: [])
    }

    private var activeWatchlistSortField: WatchlistSortField {
        let list = activeList
        guard let sort = sortStateByListId[list.id] else { return .myOrder }
        switch sort.column {
        case .symbol: return .symbol
        case .last: return .last
        case .change:
            return (list.scannerPreset?.usesScannerFigureColumn == true) ? .scannerFigure : .change
        case .changePercent:
            return .changePercent
        }
    }

    /// What a scroll bar that is always there leaves of the pane's width for the rows and the heads.
    private var rowsWidth: CGFloat {
        let free = scrollView.contentSize.width
        return free > 1 && free < bounds.width ? free : bounds.width
    }

    /// Resolved column layout for the current width (`ANSWERS.md`: `< 248 pt` omits `Chg`, or omits `Chg %` when `Chg`/scanner figure sorts).
    public var resolvedColumnLayout: WatchlistResolvedColumnLayout {
        if let resize = store.watchlistUIState.columnResize {
            return resolved(resize.previousLayout.settingWidth(resize.currentWidth, for: resize.column))
        }
        return resolved(columnLayout)
    }

    private func resolved(_ layout: WatchlistColumnLayout) -> WatchlistResolvedColumnLayout {
        let (widths, symbolRoom) = rowsView.neededRoom()
        let fixed = Set(layout.customWidths.keys)
        func fitted(_ width: Int) -> WatchlistResolvedColumnLayout {
            layout.resolved(forContainerWidth: width, activeSortField: activeWatchlistSortField)
                .fitting(widths, fixed: fixed)
                .giving(
                    symbol: symbolRoom, within: Int(rowsWidth) - WatchlistColumnLayout.horizontalPadding,
                    needed: widths, fixed: fixed
                )
        }
        let all = fitted(containerWidthInt)
        let numbers = all.widthsByColumn.filter { $0.key != .symbol }.values.reduce(0, +)
        let needed = CGFloat(numbers + WatchlistColumnLayout.horizontalPadding + symbolRoom)
        guard bounds.width > 0, needed > rowsWidth else { return all }
        return fitted(min(containerWidthInt, WatchlistColumnLayout.narrowOmitThreshold - 1))
    }

    /// Visible columns for the current pane width (`ANSWERS.md`).
    public var visibleColumns: [SortColumn] {
        resolvedColumnLayout.visibleColumns.map { SortColumn($0) }
    }

    public struct ColumnHeaderItem: Sendable, Hashable, Identifiable {
        public let id: WatchlistColumnId
        public let label: String
        public let width: Int
        public let effectiveSortField: WatchlistSortField
        public let isSorting: Bool
        public let isBold: Bool
        public let sortArrowDirection: SortDirection?
        public let isNumeric: Bool
        public let hasLeftResizeGrip: Bool
        public let isResizeActive: Bool
        public let resizeBadgeText: String?
        public let isDragMoveSource: Bool
        public let tooltip: String
        public let accessibilityLabel: String
    }

    /// Accessible column header items currently displayed.
    public var columnHeaderModels: [ColumnHeaderItem] {
        buildEffectiveHeaderModels(for: activeList)
    }

    /// Cycles the 3-state sort on `column` (`ANSWERS.md`: numbers from largest first, `Symbol` from `A` first, third click returns to My Order / IB's Rank).
    public func cycleSort(on column: SortColumn) {
        let list = activeList
        let listId = list.id
        let firstOrder: SortOrder = (column == .symbol) ? .ascending : .descending
        let nextLocal: ListSortState?
        if let current = sortStateByListId[listId], current.column == column {
            if current.order == firstOrder {
                nextLocal = ListSortState(
                    column: column,
                    order: firstOrder == .ascending ? .descending : .ascending
                )
            } else {
                nextLocal = nil
            }
        } else {
            nextLocal = ListSortState(column: column, order: firstOrder)
        }
        if let nextLocal {
            sortStateByListId[listId] = nextLocal
        } else {
            sortStateByListId.removeValue(forKey: listId)
        }
        sortPresses += 1
        sortsNotWritten += 1
        applySyncedState()

        Task { @MainActor in
            let nextStoreSort: WatchlistSortState
            if let nextLocal {
                let field: WatchlistSortField
                switch nextLocal.column {
                case .symbol: field = .symbol
                case .last: field = .last
                case .change:
                    field = (list.scannerPreset?.usesScannerFigureColumn == true) ? .scannerFigure : .change
                case .changePercent: field = .changePercent
                }
                nextStoreSort = WatchlistSortState(field: field, ascending: nextLocal.order == .ascending)
            } else {
                nextStoreSort = WatchlistSortState(field: .myOrder)
            }
            await store.sortWatchlist(nextStoreSort, forListId: listId)
            sortsNotWritten -= 1
            await refreshAsyncState()
        }
    }

    // MARK: - Anchors in Root Workspace Coordinates (For Popovers & Context Menus)

    public func titleAnchorInRoot(_ rootView: NSView) -> CGRect {
        convert(titleButtonRect, to: rootView)
    }

    public func addFieldAnchorInRoot(_ rootView: NSView) -> CGRect {
        let rect = addSymbolField?.frame ?? CGRect(x: 10, y: 5, width: max(120, bounds.width - 66), height: KeelMetrics.searchFieldSidebarHeight)
        return convert(rect, to: rootView)
    }

    private func anchorRectInRoot(for localRect: CGRect) -> OverlayAnchorRect? {
        PageOverlaySupport.anchor(for: localRect, of: self)
    }

    // MARK: - Programmatic Interaction Helpers for Deterministic Unit Tests

    public func simulateColumnResize(
        column: WatchlistColumnId,
        deltaX: Double,
        cancelWithEscape: Bool = false
    ) async {
        store.setWatchlistSidebarWidth(containerWidthInt)
        await store.beginWatchlistColumnResize(column: column, startX: 100.0)
        store.updateWatchlistColumnResize(currentX: 100.0 + deltaX)
        await store.endWatchlistColumnResize(cancelled: cancelWithEscape)
        await refreshAsyncState()
    }

    public func simulateColumnDoubleClickReset(column: WatchlistColumnId) async {
        await store.resetWatchlistColumnWidth(column)
        await refreshAsyncState()
    }

    public func simulateColumnMove(
        column: WatchlistColumnId,
        toVisibleIndex: Int,
        cancelWithEscape: Bool = false
    ) async {
        store.setWatchlistSidebarWidth(containerWidthInt)
        let frames = columnFrames(in: headerRowRect.width)
        guard frames.indices.contains(toVisibleIndex) else { return }
        let mids = frames.map { Double($0.rect.midX) }
        let startIdx = frames.firstIndex(where: { $0.column.columnId == column }) ?? 1
        let startX = mids[startIdx]
        let targetX = mids[toVisibleIndex] + (toVisibleIndex >= startIdx ? 12.0 : -12.0)
        await store.beginWatchlistColumnMoveOrSort(column: column, startX: startX)
        store.updateWatchlistColumnMoveDrag(currentX: targetX, headerMidpoints: mids)
        await store.endWatchlistColumnMoveOrSort(cancelled: cancelWithEscape)
        await refreshAsyncState()
    }

    public func simulateSymbolRowDrag(
        fromIndex: Int,
        toIndex: Int,
        cancelWithEscape: Bool = false
    ) async {
        let pitch = Double(Self.rowHeight)
        let startY = Double(fromIndex) * pitch + pitch * 0.5
        let endY = Double(toIndex) * pitch + pitch * 0.5
        await store.beginWatchlistSymbolPress(atRowIndex: fromIndex, startY: startY)
        await store.updateWatchlistReorderDrag(currentY: endY)
        await store.endWatchlistReorderDrag(cancelled: cancelWithEscape)
        await refreshAsyncState()
    }

    // MARK: - Store Reload & UI Synchronization

    public func reloadFromStore() {
        store.viewModelBuildCount &+= 1
        if store.overlays.contextMenu == nil && contextMenuHighlightedSymbol != nil {
            contextMenuHighlightedSymbol = nil
        }
        applySyncedState()
    }

    private var lastSyncedLayoutSignature: (
        listId: String,
        listDisplayName: String,
        language: SupportedLanguage,
        isRenaming: Bool,
        isAdding: Bool,
        isGallery: Bool,
        tilesHidden: Bool,
        stateLineHidden: Bool,
        stateLineText: String,
        isHoldingOrder: Bool,
        headerCount: Int,
        rowCount: Int,
        widths: [WatchlistColumnId: Int]
    )?
    private var lastStateLineText: String = ""

    private func applySyncedState() {
        let list = activeList
        let loc = store.localizer
        let ui = store.watchlistUIState

        let isRenaming = (ui.renamingTitleListId == list.id)
        let isAdding = (!isRenaming && ui.isAddFieldActive && list.canEditSymbols)

        let listDisplayName = list.localizedDisplayName(using: loc)
        plusButton.accessibilityTitle = loc.string("menu.item.addSymbol")
        plusButton.isEnabled = list.canEditSymbols
        let plusTip = list.canEditSymbols
            ? loc.format("watchlist.addSymbolToTip", listDisplayName)
            : (list.fillReason.map(store.explained) ?? loc.string("menu.item.addSymbol"))
        if plusButton.toolTip != plusTip { plusButton.toolTip = plusTip }

        let isGallery = store.navigation.tradeDisplayMode == .gallery
        let tilesHidden = store.navigation.page != .trade || store.navigation.tradeSubView != .chart
        if tilesButton.isHidden != tilesHidden { tilesButton.isHidden = tilesHidden }
        tilesButton.isToggled = isGallery
        tilesButton.accessibilityTitle = loc.string("watchlist.asTiles")
        let tilesTip = loc.string(isGallery ? "watchlist.backToOneSymbol" : "watchlist.asTiles")
        if tilesButton.toolTip != tilesTip { tilesButton.toolTip = tilesTip }

        syncTitleFields(list: list, listDisplayName: listDisplayName, isRenaming: isRenaming, isAdding: isAdding)

        // The rows first: the heads are as wide as what stands below them.
        let rows = buildDisplayRows(for: list)
        rowsView.rows = rows
        syncStateLine()
        rowsView.lightUp(movedPrices)
        movedPrices = [:]
        let headers = buildEffectiveHeaderModels(for: list)
        syncHeaderButtons(with: headers)
        rowsView.columnFramesProvider = { [weak self] width in
            self?.columnFrames(in: max(0, width - 12)) ?? []
        }
        rowsView.isEmbeddedInSidebar = isEmbeddedInSidebar
        rowsView.isListFocused = (window?.firstResponder === self) || (contextMenuHighlightedSymbol != nil)
        rowsView.isSelectionPreviewed = isEmbeddedInSidebar && store.overlays.isPeekOpen
        rowsView.isFrozen = !store.connectionState.isConnected && !store.replayEngine.isReplaying
        rowsView.emptyText = store.emptyText(of: list)

        if accessibilityLabel() != listDisplayName { setAccessibilityLabel(listDisplayName) }
        if rowsView.accessibilityLabel() != listDisplayName { rowsView.setAccessibilityLabel(listDisplayName) }
        syncTitleGlassBody()

        let nextSig = (
            listId: list.id,
            listDisplayName: listDisplayName,
            language: loc.language,
            isRenaming: isRenaming,
            isAdding: isAdding,
            isGallery: isGallery,
            tilesHidden: tilesHidden,
            stateLineHidden: stateLine.isHidden,
            stateLineText: lastStateLineText,
            isHoldingOrder: isHoldingOrderOverlayVisible,
            headerCount: headers.count,
            rowCount: rows.count,
            widths: Dictionary(uniqueKeysWithValues: headers.map { ($0.id, $0.width) })
        )
        let structureChanged: Bool
        if let prev = lastSyncedLayoutSignature {
            structureChanged = prev.listId != nextSig.listId
                || prev.listDisplayName != nextSig.listDisplayName
                || prev.language != nextSig.language
                || prev.isRenaming != nextSig.isRenaming
                || prev.isAdding != nextSig.isAdding
                || prev.isGallery != nextSig.isGallery
                || prev.tilesHidden != nextSig.tilesHidden
                || prev.stateLineHidden != nextSig.stateLineHidden
                || prev.stateLineText != nextSig.stateLineText
                || prev.isHoldingOrder != nextSig.isHoldingOrder
                || prev.headerCount != nextSig.headerCount
                || prev.rowCount != nextSig.rowCount
                || prev.widths != nextSig.widths
        } else {
            structureChanged = true
        }
        lastSyncedLayoutSignature = nextSig
        if structureChanged {
            needsLayout = true
            needsDisplay = true
        }
    }

    private func syncStateLine() {
        let loc = store.localizer
        stateLine.isHidden = !isShowingFrozenLine && !isShowingReplayLine
        if isShowingFrozenLine {
            let text = store.frozenLine()
            lastStateLineText = text
            stateLine.show(text, isWarning: true, tip: loc.string("watchlist.frozenTip"))
        } else if isShowingReplayLine {
            let moment = store.replayEngine.moment
            let text: String
            if loc.clock.isDefault {
                let day = WorkspaceDayNames(language: loc.language).translated(moment.calendarDate.shortLabel)
                text = loc.format("watchlist.replayAsOf", day, loc.clock.time(minute: moment.calendarMinuteET))
            } else {
                let localWall = loc.clock.wallTime(of: moment.timestamp)
                let day = WorkspaceDayNames(language: loc.language).date(localWall.date)
                text = loc.format("time.watchlist.replayAsOf", day, loc.formattedTimeWithZone(of: moment.timestamp))
            }
            lastStateLineText = text
            stateLine.show(text, isWarning: false, tip: nil)
        } else {
            lastStateLineText = ""
        }
    }

    private func handlePlusButtonPressed() {
        let list = activeList
        guard list.canEditSymbols else { return }
        if store.watchlistUIState.isAddFieldActive {
            store.closeWatchlistAddSymbolField()
            applySyncedState()
        } else {
            Task { @MainActor in
                _ = await store.openWatchlistAddSymbolField()
                await refreshAsyncState()
            }
        }
    }

    private func syncTitleFields(list: WatchlistSet, listDisplayName: String, isRenaming: Bool, isAdding: Bool) {
        let loc = store.localizer
        if isRenaming {
            addSymbolField?.removeFromSuperview()
            addSymbolField = nil
            if activeRenameListId != list.id || titleRenameField == nil {
                titleRenameField?.removeFromSuperview()
                let field: KeelTextField
                if let reused = pooledTitleRenameField {
                    reused.theme = theme
                    reused.text = store.watchlistUIState.titleRenameText
                    reused.setAccessibilityLabel(loc.string("watchlist.listNameA11y"))
                    field = reused
                } else {
                    let created = KeelTextField(
                        text: store.watchlistUIState.titleRenameText,
                        accessibilityLabel: loc.string("watchlist.listNameA11y"),
                        size: .small,
                        theme: theme,
                        onTextChanged: { [weak self] txt in
                            self?.store.updateWatchlistTitleRenameText(txt)
                        },
                        onCommit: { [weak self] _ in
                            guard let self else { return }
                            Task { @MainActor in
                                await self.store.commitWatchlistTitleRename()
                                await self.refreshAsyncState()
                            }
                        },
                        onCancel: { [weak self] in
                            self?.store.cancelWatchlistTitleRename()
                            self?.applySyncedState()
                        }
                    )
                    created.onLeave = { [weak self] _ in
                        Task { @MainActor in
                            await self?.store.commitWatchlistTitleRename(goesOnToAdd: false)
                            await self?.refreshAsyncState()
                        }
                    }
                    created.takesKeyboardInPlace()
                    pooledTitleRenameField = created
                    field = created
                }
                addSubview(field)
                titleRenameField = field
                activeRenameListId = list.id
            } else if let titleRenameField, titleRenameField.text != store.watchlistUIState.titleRenameText {
                titleRenameField.text = store.watchlistUIState.titleRenameText
            }
        } else {
            titleRenameField?.removeFromSuperview()
            titleRenameField = nil
            activeRenameListId = nil

            if isAdding {
                let placeholder = loc.format("watchlist.addHint", listDisplayName)
                if let existing = addSymbolField {
                    existing.placeholder = placeholder
                    if existing.text != store.watchlistUIState.addQuery {
                        existing.text = store.watchlistUIState.addQuery
                    }
                } else {
                    let field: KeelSearchField
                    if let reused = pooledAddSymbolField {
                        reused.theme = theme
                        reused.text = store.watchlistUIState.addQuery
                        reused.placeholder = placeholder
                        reused.setAccessibilityLabel(placeholder)
                        field = reused
                    } else {
                        let created = KeelSearchField(
                            text: store.watchlistUIState.addQuery,
                            placeholder: placeholder,
                            accessibilityLabel: placeholder,
                            theme: theme,
                            onTextChanged: { [weak self] txt in
                                guard let self else { return }
                                let anchor = self.anchorRectInRoot(for: self.addSymbolField?.frame ?? self.titleButtonRect)
                                self.store.updateWatchlistAddQuery(txt, anchor: anchor)
                            },
                            onSubmit: { [weak self] _ in
                                guard let self else { return }
                                if let onCommitInAddField = self.onCommitInAddField {
                                    onCommitInAddField()
                                } else {
                                    self.store.pressReturnInAddField(pointedAt: nil) { await self.refreshAsyncState() }
                                }
                            },
                            onCancel: { [weak self] in
                                self?.store.closeWatchlistAddSymbolField()
                                self?.applySyncedState()
                            }
                        )
                        created.cancelsAtOnce = true
                        created.hasSmallIcon = true
                        created.onLeave = { [weak self] _ in
                            Task { @MainActor in
                                self?.store.closeWatchlistAddSymbolField()
                                self?.applySyncedState()
                            }
                        }
                        created.onMoveInResults = { [weak self] step in self?.onArrowInAddField?(step) ?? false }
                        created.takesKeyboardInPlace(partners: { [weak self] in [self?.plusButton].compactMap(\.self) })
                        pooledAddSymbolField = created
                        field = created
                    }
                    addSubview(field)
                    addSymbolField = field
                }
            } else {
                addSymbolField?.removeFromSuperview()
                addSymbolField = nil
            }
        }
    }

    private func buildEffectiveHeaderModels(for list: WatchlistSet) -> [ColumnHeaderItem] {
        let resolved = resolvedColumnLayout
        let loc = store.localizer
        let activeSort = sortStateByListId[list.id]
        let resize = store.watchlistUIState.columnResize
        let moveDrag = store.watchlistUIState.columnMoveDrag

        return resolved.visibleColumns.enumerated().map { idx, colId in
            let sortCol = SortColumn(colId)
            let isSorted = (activeSort?.column == sortCol)
            let arrowDir: SortDirection? = isSorted ? (activeSort?.order == .ascending ? .ascending : .descending) : nil
            let label: String
            switch sortCol {
            case .symbol: label = loc.string("shell.col.symbol")
            case .last: label = loc.string("shell.col.last")
            case .change: label = thirdColumnHeaderTitle(scannerCode: list.scannerCode)
            case .changePercent: label = loc.string("shell.col.changePercent")
            }

            let effectiveField: WatchlistSortField
            switch sortCol {
            case .symbol: effectiveField = .symbol
            case .last: effectiveField = .last
            case .change:
                effectiveField = (list.scannerPreset?.usesScannerFigureColumn == true) ? .scannerFigure : .change
            case .changePercent: effectiveField = .changePercent
            }

            let spokenName = effectiveField.localizedDisplayName(scannerPreset: list.scannerPreset, isScannerList: list.isScanner, using: loc)
            let resetName = WatchlistSortField.myOrder.localizedDisplayName(scannerPreset: list.scannerPreset, isScannerList: list.isScanner, using: loc)
            let tip: String
            if resize != nil || moveDrag?.hasExceededThreshold == true {
                tip = ""
            } else if isSorted {
                let firstOrder: SortOrder = (sortCol == .symbol) ? .ascending : .descending
                tip = (activeSort?.order == firstOrder)
                    ? loc.string("watchlist.turnOrderRoundTip")
                    : loc.format("watchlist.backToOrderTip", resetName)
            } else {
                tip = loc.format("watchlist.sortByFieldTip", spokenName)
            }

            let a11y: String
            if isSorted {
                if sortCol == .symbol {
                    a11y = loc.format(activeSort?.order == .ascending ? "watchlist.a11ySortAToZ" : "watchlist.a11ySortZToA", spokenName)
                } else {
                    a11y = loc.format(activeSort?.order == .ascending ? "watchlist.a11ySortSmallestFirst" : "watchlist.a11ySortLargestFirst", spokenName)
                }
            } else {
                a11y = spokenName
            }

            return ColumnHeaderItem(
                id: colId,
                label: label,
                width: resolved.widthsByColumn[colId] ?? colId.defaultWidth,
                effectiveSortField: effectiveField,
                isSorting: isSorted,
                isBold: isSorted,
                sortArrowDirection: arrowDir,
                isNumeric: idx > 0,
                hasLeftResizeGrip: idx > 0,
                isResizeActive: resize?.column == colId,
                resizeBadgeText: resize?.column == colId ? resize?.badgeText : nil,
                isDragMoveSource: moveDrag?.hasExceededThreshold == true && moveDrag?.column == colId,
                tooltip: tip,
                accessibilityLabel: a11y
            )
        }
    }

    private func syncHeaderButtons(with models: [ColumnHeaderItem]) {
        let gripTip = store.localizer.string("watchlist.resizeGripTip")
        if headerButtons.count != models.count {
            for b in headerButtons { b.removeFromSuperview() }
            headerButtons.removeAll()
            for model in models {
                let btn = WatchlistColumnHeaderButtonView(
                    model: model,
                    isEmbeddedInSidebar: isEmbeddedInSidebar,
                    resizeGripToolTip: gripTip,
                    clock: store.clock,
                    theme: theme
                )
                wireHeaderButtonCallbacks(btn)
                addSubview(btn)
                headerButtons.append(btn)
            }
        } else {
            for (idx, model) in models.enumerated() {
                headerButtons[idx].model = model
                headerButtons[idx].isEmbeddedInSidebar = isEmbeddedInSidebar
                headerButtons[idx].resizeGripToolTip = gripTip
            }
        }
    }

    private func wireHeaderButtonCallbacks(_ button: WatchlistColumnHeaderButtonView) {
        button.onSortClicked = { [weak self] colId in
            self?.cycleSort(on: SortColumn(colId))
        }
        button.onColumnMoveStart = { [weak self] colId, xInHeader in
            guard let self else { return }
            self.store.setWatchlistSidebarWidth(self.containerWidthInt)
            self.gestures.add {
                await self.store.beginWatchlistColumnMoveOrSort(column: colId, startX: Double(xInHeader))
                self.applySyncedState()
            }
        }
        button.onColumnMoveUpdate = { [weak self] xInHeader in
            guard let self else { return }
            self.gestures.add {
                let mids = self.columnFrames(in: self.headerRowRect.width).map { Double($0.rect.midX) }
                self.store.updateWatchlistColumnMoveDrag(currentX: Double(xInHeader), headerMidpoints: mids)
                self.applySyncedState()
            }
        }
        button.onColumnMoveEnd = { [weak self] colId, end in
            guard let self else { return }
            // Pressed and released in its place, a head sorts at once: the store asks the disk before it moves a column.
            if end == .inItsPlace { self.cycleSort(on: SortColumn(colId)) }
            self.gestures.add {
                await self.store.endWatchlistColumnMoveOrSort(cancelled: end != .moved)
                await self.refreshAsyncState()
            }
        }
        button.onResizeStart = { [weak self] colId, xInSelf in
            guard let self else { return }
            self.store.setWatchlistSidebarWidth(self.containerWidthInt)
            let current = self.resolvedColumnLayout
            let shown = current.widthsByColumn[colId]
            let (_, symNeed) = self.rowsView.neededRoom()
            let otherSum = current.widthsByColumn.filter { $0.key != .symbol }.values.reduce(0, +)
            let minSym = max(WatchlistColumnId.symbol.minWidth, symNeed)
            let availRoom = max(0, Int(self.rowsWidth) - WatchlistColumnLayout.horizontalPadding - otherSum - minSym)
            self.gestures.add {
                await self.store.beginWatchlistColumnResize(
                    column: colId,
                    startX: Double(xInSelf),
                    shownWidth: shown,
                    maxAvailableRoom: availRoom
                )
                self.applySyncedState()
            }
        }
        button.onResizeUpdate = { [weak self] xInSelf in
            guard let self else { return }
            self.gestures.add {
                self.store.updateWatchlistColumnResize(currentX: Double(xInSelf))
                self.applySyncedState()
            }
        }
        button.onResizeEnd = { [weak self] cancelled in
            guard let self else { return }
            self.gestures.add {
                await self.store.endWatchlistColumnResize(cancelled: cancelled)
                await self.refreshAsyncState()
            }
        }
        button.onResizeDoubleClickReset = { [weak self] colId in
            guard let self else { return }
            self.gestures.add {
                await self.store.resetWatchlistColumnWidth(colId)
                await self.refreshAsyncState()
            }
        }
        button.onRightClick = { [weak self] ptInSelf in
            self?.presentColumnHeaderContextMenu(atPointInSelf: ptInSelf)
        }
    }

    // MARK: - Context Menu Presentation (`ANSWERS.md`, `watchlist.js`)

    public func presentTitleContextMenu(atPointInSelf explicitPt: CGPoint? = nil) {
        let list = activeList
        let loc = store.localizer
        let items: [ContextMenuItemSpec]
        if list.isAutomatic {
            items = [
                ContextMenuItemSpec(id: "wl-hide:\(list.id)", title: loc.string("watchlist.hideList"))
            ]
        } else {
            items = [
                ContextMenuItemSpec(id: "wl-ren:\(list.id)", title: loc.string("watchlist.rename")),
                ContextMenuItemSpec(id: "wl-del:\(list.id)", title: loc.string("watchlist.deleteList"), isDestructive: true)
            ]
        }
        let localPt = explicitPt ?? CGPoint(x: titleButtonRect.minX, y: titleButtonRect.maxY + 4)
        let rootPt = convert(localPt, to: PageOverlaySupport.rootView(of: self))
        store.presentContextMenu(ContextMenuOverlay(x: Double(rootPt.x), y: Double(rootPt.y), items: items))
    }

    public func presentColumnHeaderContextMenu(atPointInSelf localPt: CGPoint) {
        let loc = store.localizer
        let isCustomized = !columnLayout.isDefault
        let item = ContextMenuItemSpec(
            id: "wl-resetCols",
            title: loc.string("watchlist.resetColumns"),
            isEnabled: isCustomized,
            disabledReason: isCustomized ? nil : loc.string("watchlist.columnsDefaultReason")
        )
        let rootPt = convert(localPt, to: PageOverlaySupport.rootView(of: self))
        store.presentContextMenu(ContextMenuOverlay(x: Double(rootPt.x), y: Double(rootPt.y), items: [item]))
    }

    public func presentSymbolRowContextMenu(symbol: String, atPointInSelf localPt: CGPoint) {
        store.setSelection(.symbol(symbol))
        contextMenuHighlightedSymbol = symbol

        let list = activeList
        let loc = store.localizer
        let pb = store.phraseBook
        let contract = store.knownContract(forSymbol: symbol)
        let isIndex = (contract?.kind == .index)
        let idxWhy = pb.indexNotTradable
        let gate = store.currentTradeGate(forSymbol: symbol)
        let isFixed = !list.canEditSymbols
        let allLists = cachedSnapshot?.lists ?? store.watchlists
        let otherUserLists = allLists.filter { $0.canEditSymbols && $0.id != list.id }
        let moveLabel = isFixed ? loc.string("watchlist.addToList") : loc.string("watchlist.moveToList")

        let items: [ContextMenuItemSpec] = [
            TradeMenuSpecCodec.withShortcut(
                actionId: "wl-ql:\(symbol)",
                title: loc.string("a11y.quickLook"),
                shortcutText: loc.string("shortcuts.key.space"),
                commandId: .quickLook
            ),
            TradeMenuSpecCodec.separator(1),
            ContextMenuItemSpec(id: "wl-openCharts:\(symbol)", title: loc.string("watchlist.openInCharts")),
            ContextMenuItemSpec(
                id: "wl-chain:\(symbol)",
                title: loc.string("watchlist.optionChain"),
                isEnabled: !isIndex,
                disabledReason: isIndex ? pb.indexHasNoChain(of: contract?.proxyETFSymbol) : nil
            ),
            TradeMenuSpecCodec.separator(2),
            ContextMenuItemSpec(
                id: "wl-buy:\(symbol)",
                title: loc.string("watchlist.buyEllipsis"),
                isEnabled: !isIndex && gate.isAllowed,
                disabledReason: isIndex ? idxWhy : (gate.isAllowed ? nil : gate.reason)
            ),
            ContextMenuItemSpec(
                id: "wl-sell:\(symbol)",
                title: loc.string("watchlist.sellEllipsis"),
                isEnabled: !isIndex && gate.isAllowed,
                disabledReason: isIndex ? idxWhy : (gate.isAllowed ? nil : gate.reason)
            ),
            ContextMenuItemSpec(
                id: "wl-alert:\(symbol)",
                title: loc.string("watchlist.addAlertEllipsis"),
                isEnabled: !isIndex || store.settings.alertConfiguration.allowIndexAlerts,
                disabledReason: isIndex ? pb.indexNoAlerts : nil
            ),
            TradeMenuSpecCodec.separator(3),
            TradeMenuSpecCodec.submenuParent(
                actionId: "wl-moveMenu:\(list.id):\(symbol)",
                title: moveLabel,
                isEnabled: !otherUserLists.isEmpty,
                disabledReason: otherUserLists.isEmpty ? loc.string("watchlist.makeOwnListFirst") : nil
            ),
            ContextMenuItemSpec(
                id: "wl-remove:\(list.id):\(symbol)",
                title: loc.string("watchlist.removeFromList"),
                isEnabled: !isFixed,
                disabledReason: isFixed ? list.fillReason.map(store.explained) : nil
            )
        ]

        let rootPt = convert(localPt, to: PageOverlaySupport.rootView(of: self))
        store.presentContextMenu(ContextMenuOverlay(x: Double(rootPt.x), y: Double(rootPt.y), items: items))
    }

    // MARK: - Row Building, Live Flash, & Sorting

    private func buildDisplayRows(for list: WatchlistSet) -> [ListRowDisplayItem] {
        if pricesListId != list.id { (pricesListId, lastRenderedPricesBySymbol) = (list.id, [:]) }
        let heldSymbols = store.effectivePositions
            .filter { $0.quantity != 0 }
            .map { $0.contract.symbol }
        let heldSet = Set(heldSymbols)
        let alertSymbols = Set(
            store.alertEngineState.rules
                .filter { $0.isEnabled }
                .compactMap { $0.subject.underlyingSymbol }
        )

        let baseSymbols: [String]
        let snap = cachedSnapshot ?? WatchlistWorkspaceSnapshot(lists: store.watchlists, selectedListId: store.selectedWatchlistId)
        let resolvedList = snap.resolvedLists(
            heldSymbols: heldSymbols,
            activeAlertSymbols: Array(alertSymbols)
        ).first(where: { $0.id == list.id })
        baseSymbols = resolvedList?.symbols ?? list.symbols

        let selectedSym = store.markedSymbol

        let scannerRows: [String: ScannerRow]
        if let code = list.scannerCode {
            let rows = store.watchlistUIState.scannerRowsByCode[code] ?? []
            scannerRows = Dictionary(rows.map { ($0.symbol, $0) }) { first, _ in first }
        } else {
            scannerRows = [:]
        }

        let isLiveConnected = store.connectionState.isConnected && !store.replayEngine.isReplaying
        let versionChanged = store.stateVersion != lastSeenStoreVersion
        if versionChanged {
            lastSeenStoreVersion = store.stateVersion
        }

        let columns = visibleColumns
        var items: [ListRowDisplayItem] = baseSymbols.enumerated().map { rawIndex, sym in
            let quote = store.equityOrIndexQuote(forSymbol: sym)
            let cid = store.equityAndIndexContractIdsBySymbol[sym]
            let hasParked = cid.map { store.parkedOrderDraftsByKey[$0] != nil } ?? false
            let last = quote?.shownPrice
            let decimals = store.knownContract(forSymbol: sym)?.kind == .index ? 2 : KeelFormat.priceDecimals(last)
            let chg = quote?.change
            let chgPct = quote?.changePercent

            if let last = quote?.last {
                if let prevPrice = lastRenderedPricesBySymbol[sym],
                   abs(prevPrice - last) > 1e-6,
                   isLiveConnected,
                   !theme.reduceMotion {
                    movedPrices[sym] = last > prevPrice
                }
                lastRenderedPricesBySymbol[sym] = last
            }
            let scannerRow = scannerRows[sym]
            // IBKR sends ranks only: the figure is worked out of the quote of the row (`A92`).
            let scannerFigure = WatchlistScannerPreset.preset(forScannerCode: list.scannerCode)?
                .figure(of: quote, fallback: scannerRow?.metricValue)
            let changeColText = formatThirdColumn(
                scannerCode: list.scannerCode,
                scannerMetricValue: scannerFigure,
                change: chg,
                decimals: decimals
            )
            let thirdSortValue = thirdColumnNumericValue(
                scannerCode: list.scannerCode,
                scannerMetricValue: scannerFigure,
                change: chg
            )

            // The name of the close stands where the change would, "Close —" across the two columns (`A116`): beside the symbol of a
            // narrow list there is no room for it. A list that shows no change has it there all the same.
            let closeWord = quote?.closeWithoutTrade == nil ? nil : store.localizer.string("quote.close")
            let isScannerColumn = isCustomScannerFigure(scannerCode: list.scannerCode)
            let namesCloseInChange = closeWord != nil && !isScannerColumn && columns.contains(.change)
            let namesCloseInPercent = closeWord != nil && !namesCloseInChange && columns.contains(.changePercent)

            return ListRowDisplayItem(
                symbol: sym,
                originalIndex: rawIndex,
                lastPrice: last,
                thirdValue: thirdSortValue,
                changePercent: chgPct,
                formattedLast: KeelFormat.price(last, upTo: decimals),
                formattedThird: namesCloseInChange ? closeWord ?? "" : changeColText,
                formattedChangePercent: (namesCloseInPercent ? store.localizer.closeInPlaceOfChange(quote) : nil) ?? KeelFormat.percent(chgPct, decimals: 2),
                isScannerFigureColumn: isScannerColumn,
                changeTone: .forChange(chgPct, ofSymbol: sym),
                isHeld: heldSet.contains(sym),
                hasActiveAlert: alertSymbols.contains(sym),
                hasParkedDraft: hasParked,
                isDelayed: quote?.feedKind.isDelayed == true,
                standing: store.localizer.closeHelp(quote, symbol: sym) ?? store.standingHelp(quote),
                closeTag: namesCloseInChange || namesCloseInPercent ? nil : closeWord,
                isHalted: isLiveConnected && quote?.isHaltedNow == true,
                refusal: store.refusal(ofSymbol: sym),
                isSelected: selectedSym == sym,
                isLiftedForDrag: false,
                dragTranslationY: 0
            )
        }

        let sortState = sortStateByListId[list.id]
        let storeHeld = store.watchlistUIState.heldSymbolOrderByListId[list.id]
        let ownHeld = heldOrderWhilePointing.flatMap { $0.listId == list.id && $0.sort == sortState ? $0.symbols : nil }
        if isPointerInsideList || store.watchlistUIState.isPointerOverRows,
           movesByItself(list),
           let frozenOrder = ownHeld ?? storeHeld,
           !frozenOrder.isEmpty {
            let bySym = Dictionary(items.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })
            var ordered: [ListRowDisplayItem] = frozenOrder.compactMap { bySym[$0] }
            let included = Set(ordered.map(\.symbol))
            for extra in items where !included.contains(extra.symbol) {
                ordered.append(extra)
            }
            items = ordered
        } else {
            if let sortState {
                items.sort { lhs, rhs in
                    let asc = sortState.order == .ascending
                    let values: (Double?, Double?)
                    switch sortState.column {
                    case .symbol: return asc ? (lhs.symbol < rhs.symbol) : (lhs.symbol > rhs.symbol)
                    case .last: values = (lhs.lastPrice, rhs.lastPrice)
                    case .change: values = (lhs.thirdValue, rhs.thirdValue)
                    case .changePercent: values = (lhs.changePercent, rhs.changePercent)
                    }
                    switch values {
                    case (let left?, let right?) where left != right: return asc ? left < right : left > right
                    // What is not known yet stands at the end, whichever way the column is sorted.
                    case (.some, nil): return true
                    case (nil, .some): return false
                    default: return lhs.originalIndex < rhs.originalIndex
                    }
                }
            }
            if isPointerInsideList, movesByItself(list) {
                heldOrderWhilePointing = HeldOrder(listId: list.id, sort: sortState, symbols: items.map(\.symbol))
            }
        }

        // Apply active press-and-drag lift & sibling room-making (`sidebar-drag-symbol-dark.png`)
        if let drag = store.watchlistUIState.reorderDrag,
           drag.kind == .symbolRow,
           drag.listId == list.id,
           drag.hasExceededThreshold {
            items = items.enumerated().map { idx, item in
                var copy = item
                copy.isLiftedForDrag = (idx == drag.fromIndex)
                copy.dragTranslationY = CGFloat(drag.translationY(forRowAt: idx))
                return copy
            }
        }

        return items
    }

    private func isCustomScannerFigure(scannerCode: String?) -> Bool {
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code) else {
            return false
        }
        return preset.usesScannerFigureColumn
    }

    private func thirdColumnHeaderTitle(scannerCode: String?) -> String {
        let loc = store.localizer
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code) else {
            return loc.string("shell.col.change")
        }
        return preset.localizedFigureHeader(using: loc) ?? loc.string("shell.col.change")
    }

    private func formatThirdColumn(
        scannerCode: String?,
        scannerMetricValue: Double?,
        change: Double?,
        decimals: Int
    ) -> String {
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code), preset.usesScannerFigureColumn else {
            return KeelFormat.signed(change, decimals: KeelFormat.decimals(of: change, upTo: decimals))
        }
        // Until the quote of the row has come there is no figure.
        guard let metric = scannerMetricValue, metric.isFinite else { return KeelFormat.emDash }
        switch preset {
        case .mostActive:
            return Self.compactWatchlistVolume(metric)
        case .hotByVolume:
            return "\(KeelFormat.decimal(metric, decimals: 1))\u{00D7}"
        case .gapUpAtOpen:
            return KeelFormat.percent(metric, decimals: 2)
        case .highestOptionIV:
            let pct = metric <= 3.0 ? (metric * 100.0).rounded() : metric.rounded()
            return "\(Int(pct))%"
        case .topPercentGainers, .topPercentLosers:
            return KeelFormat.signed(change, decimals: KeelFormat.decimals(of: change, upTo: decimals))
        }
    }

    private static func compactWatchlistVolume(_ raw: Double) -> String {
        guard raw.isFinite, raw >= 0 else { return KeelFormat.emDash }
        func fmt(_ scaled: Double, suffix: String) -> String {
            let dp = scaled >= 100.0 ? 0 : (scaled >= 10.0 ? 1 : 2)
            return "\(KeelFormat.decimal(scaled, decimals: dp))\(suffix)"
        }
        if raw >= 1_000_000_000.0 {
            return fmt(raw / 1_000_000_000.0, suffix: "B")
        }
        if raw >= 1_000_000.0 {
            return fmt(raw / 1_000_000.0, suffix: "M")
        }
        if raw >= 1_000.0 {
            return fmt(raw / 1_000.0, suffix: "K")
        }
        return KeelFormat.integer(Int(raw.rounded()))
    }

    private func thirdColumnNumericValue(
        scannerCode: String?,
        scannerMetricValue: Double?,
        change: Double?
    ) -> Double? {
        isCustomScannerFigure(scannerCode: scannerCode) ? scannerMetricValue : change
    }

    // MARK: - Layout & Geometry

    public var titleButtonRect: CGRect {
        let font = KeelTypography.systemFont(ofSize: 14, weight: .bold, tabularDigits: false)
        let listName = activeList.localizedDisplayName(using: store.localizer)
        let nameW = KeelTypography.measureSingleLine(listName, font: font).width
        let ibExtra: CGFloat = activeList.isScanner ? 4 + Self.ibTagSize.width : 0
        let maxW = max(64, buttonsMinX - 2 - 8 - ibExtra)
        return CGRect(x: 8, y: 8, width: min(maxW, ceil(nameW) + 34), height: 26)
    }

    private var ibTagRect: CGRect {
        let size = Self.ibTagSize
        return CGRect(x: titleButtonRect.maxX + 4, y: titleButtonRect.midY - size.height * 0.5, width: size.width, height: size.height)
    }

    private static let ibTag = KeelTagModel(text: "IB", tone: .scannerIB, isCompact: true)
    private static var ibTagSize: CGSize { KeelTagView.measuredSize(for: ibTag) }

    /// Where the buttons at the right of the name begin.
    private var buttonsMinX: CGFloat { bounds.width - 36 - (tilesButton.isHidden ? 0 : 30) }

    private var headerRowRect: CGRect {
        CGRect(x: 6, y: 39, width: max(0, rowsWidth - 12), height: 23)
    }

    private var isShowingFrozenLine: Bool {
        // Before the first connection there is nothing that could stand still, and nothing in a list without a row (A117).
        !rowsView.rows.isEmpty && !store.connectionState.isConnected && !store.isAwaitingFirstConnection && !store.replayEngine.isReplaying
    }

    private var isShowingReplayLine: Bool {
        store.replayEngine.isReplaying
    }

    private var isHoldingOrderOverlayVisible: Bool {
        let hovering = isPointerInsideList || store.watchlistUIState.isPointerOverRows
        return hovering && movesByItself(activeList)
    }

    /// An order that changes with the market: a live number, or IBKR's ranks, which are asked for every minute.
    private func movesByItself(_ list: WatchlistSet) -> Bool {
        sortStateByListId[list.id].map { $0.column != .symbol } ?? list.isScanner
    }

    fileprivate func columnFrames(in headerInnerWidth: CGFloat) -> [(column: SortColumn, rect: CGRect)] {
        let resolved = resolvedColumnLayout
        let innerPad: CGFloat = 6
        let usable = max(120, headerInnerWidth - innerPad * 2)
        var fixedSum: CGFloat = 0
        for colId in resolved.visibleColumns where colId != .symbol {
            fixedSum += CGFloat(resolved.widthsByColumn[colId] ?? colId.defaultWidth)
        }
        let symW = max(CGFloat(min(rowsView.neededRoom().symbol, resolved.symbolWidth)), usable - fixedSum)
        var x = innerPad
        var out: [(SortColumn, CGRect)] = []
        for colId in resolved.visibleColumns {
            let w: CGFloat = (colId == .symbol)
                ? symW
                : CGFloat(resolved.widthsByColumn[colId] ?? colId.defaultWidth)
            out.append((SortColumn(colId), CGRect(x: x, y: 0, width: w, height: 20)))
            x += w
        }
        return out
    }

    override public func layout() {
        super.layout()
        let btnH = KeelMetrics.controlHeightMedium
        plusButton.frame = CGRect(x: bounds.width - 8 - btnH, y: 8, width: btnH, height: btnH)
        tilesButton.frame = CGRect(x: plusButton.frame.minX - 4 - btnH, y: 8, width: btnH, height: btnH)
        syncTitleGlassBody()
        heldOrderPill.isHidden = !isHoldingOrderOverlayVisible
        heldOrderPill.text = store.localizer.string("watchlist.orderHeldOverlay")
        heldOrderPill.frame = CGRect(x: 10, y: max(64, bounds.height - 27), width: max(0, bounds.width - 20), height: 21)

        for field in ([titleRenameField, addSymbolField] as [NSView?]).compactMap(\.self) {
            let height = field.intrinsicContentSize.height
            field.frame = CGRect(x: 10, y: 21 - height * 0.5, width: max(40, buttonsMinX - 6 - 10), height: height)
        }

        var yCursor: CGFloat = 64
        if isShowingFrozenLine || isShowingReplayLine {
            stateLine.frame = CGRect(x: 10, y: yCursor + 2, width: max(0, bounds.width - 20), height: 21)
            yCursor += 25
        }

        let listHeight = max(0, bounds.height - yCursor)
        scrollView.frame = CGRect(x: 0, y: yCursor, width: bounds.width, height: listHeight)

        let headsBefore = visibleColumns
        scrollView.fitDocument { _ in CGFloat(rowsView.rows.count) * Self.rowHeight + 12.0 }
        if visibleColumns != headsBefore { syncHeaderButtons(with: columnHeaderModels) }
        layOutHeaderButtons()
        reportRowsInSight()
    }

    /// Where the heads stand in this view.
    var columnHeaderFrames: [CGRect] { headerButtons.map(\.frame) }

    private func layOutHeaderButtons() {
        let headBox = headerRowRect
        let frames = columnFrames(in: headBox.width)
        for (idx, btn) in headerButtons.enumerated() where idx < frames.count {
            btn.frame = frames[idx].rect.offsetBy(dx: headBox.minX, dy: headBox.minY)
        }
    }

    /// What the marks beside a symbol say under the pointer, from left to right.
    func markTips(ofSymbol symbol: String) -> [String] { rowsView.markTips(ofSymbol: symbol) }

    /// The symbols whose rows can be seen, whole or in part: a replay asks for their past prices only.
    var symbolsInSight: [String] {
        let shown = scrollView.contentView.bounds
        let first = max(0, Int((shown.minY / Self.rowHeight).rounded(.down)))
        let last = min(rowsView.rows.count, Int((shown.maxY / Self.rowHeight).rounded(.up)))
        return first < last ? rowsView.rows[first..<last].map(\.symbol) : []
    }

    private func reportRowsInSight() {
        // One list is on screen: this one, or the list beside the sidebar's place.
        guard isEmbeddedInSidebar == (store.isSidebarVisible || store.isSidebarCrowdedOut) else { return }
        store.setListRowsInSight(symbolsInSight)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    /// The name of the list and the tag beside it are drawn: the pointer is followed for them.
    override public func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let showsName = titleRenameField == nil && addSymbolField == nil
        pointAtTitle(showsName && titleButtonRect.contains(point))
        let isOnTag = showsName && activeList.isScanner && ibTagRect.contains(point)
        let tip = isOnTag ? cachedViewModel?.ibScannerTagTooltip : isTitlePointedAt ? cachedViewModel?.titlePullDownTooltip : nil
        if toolTip != tip { toolTip = tip }
    }

    private func pointAtTitle(_ isPointedAt: Bool) {
        guard isPointedAt != isTitlePointedAt else { return }
        isTitlePointedAt = isPointedAt
        syncTitleGlassBody()
    }

    private func syncTitleGlassBody() {
        let isShown = (titleRenameField == nil && addSymbolField == nil) && bounds.width > 0
        let rect = isShown ? titleButtonRect : .zero
        let name = activeList.localizedDisplayName(using: store.localizer)
        let isOpen = store.overlays.popover?.id == WatchlistPickerPopoverViewModel.popoverId
        let next = TitleGlassState(
            isShown: isShown,
            frame: rect,
            displayName: name,
            isPickerOpen: isOpen,
            isHovered: isTitlePointedAt,
            isEmbeddedInSidebar: isEmbeddedInSidebar,
            theme: theme
        )
        guard next != titleGlassState else { return }
        let prev = titleGlassState
        titleGlassState = next

        titleGlassBody.isHidden = !isShown
        guard isShown else { return }
        if prev?.frame != rect || titleGlassBody.frame != rect {
            titleGlassBody.frame = rect
        }
        let faceChanged = prev == nil
            || prev?.isShown != true
            || prev?.displayName != name
            || prev?.isPickerOpen != isOpen
            || prev?.isHovered != isTitlePointedAt
            || prev?.isEmbeddedInSidebar != isEmbeddedInSidebar
            || prev?.theme != theme
        if faceChanged {
            titleGlassBody.theme = theme
            titleGlassBody.needsDisplay = true
        }
    }

    private func drawTitleGlassContent(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let state = titleGlassState, state.isShown else { return }
        let radius = rect.height * 0.5
        if state.isPickerOpen {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: state.theme.glassSelectedPill)
        } else if state.isHovered, !state.theme.isWindowInactive {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: state.theme.glassGlow)
        }
        let titleFont = KeelTypography.systemFont(ofSize: 14, weight: .bold, tabularDigits: false)
        let nameRect = CGRect(x: rect.minX + 10, y: rect.minY, width: max(0, rect.width - 32), height: rect.height)
        KeelTypography.drawSingleLine(state.displayName, in: nameRect, font: titleFont, color: state.theme.glassInk, alignment: .left)
        let chevRect = CGRect(x: nameRect.maxX + 2, y: rect.midY - 6.5, width: 13, height: 13)
        KeelDrawing.drawIcon(.chevronDown, box: 13, in: chevRect, color: state.theme.glassSecondaryInk)
    }

    override public func mouseEntered(with event: NSEvent) {
        isPointerInsideList = true
        if movesByItself(activeList) {
            heldOrderWhilePointing = HeldOrder(listId: activeList.id, sort: sortStateByListId[activeList.id], symbols: rowsView.rows.map(\.symbol))
            Task { @MainActor in
                await store.setWatchlistRowsPointerHovered(true)
            }
            needsLayout = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        isPointerInsideList = false
        pointAtTitle(false)
        toolTip = nil
        if heldOrderWhilePointing != nil || store.watchlistUIState.isPointerOverRows {
            heldOrderWhilePointing = nil
            Task { @MainActor in
                await store.setWatchlistRowsPointerHovered(false)
            }
            reloadFromStore()
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let showingTitle = (titleRenameField == nil && addSymbolField == nil)
        if showingTitle && titleButtonRect.contains(pt) {
            if event.modifierFlags.contains(.control) {
                presentTitleContextMenu(atPointInSelf: pt)
            } else {
                togglePicker()
            }
            return
        }
        super.mouseDown(with: event)
    }

    override public func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let showingTitle = (titleRenameField == nil && addSymbolField == nil)
        if showingTitle && titleButtonRect.contains(pt) {
            presentTitleContextMenu(atPointInSelf: pt)
            return
        }
        if headerRowRect.contains(pt) {
            presentColumnHeaderContextMenu(atPointInSelf: pt)
            return
        }
        super.rightMouseDown(with: event)
    }

    override public func keyDown(with event: NSEvent) {
        // Return opens what the panel shows and closes the panel; that is the panel's to do (`PANEL.md` R4).
        guard let keyInput = MainWindowController.convertKeyEvent(event, in: window),
              !(keyInput.key == .return && store.overlays.isPeekOpen),
              !changesMarkedRow(keyInput) || window == nil || window?.firstResponder === self else {
            super.keyDown(with: event)
            return
        }
        answer(event, in: store.keyAnswers) { [weak self] in
            guard let self, await self.store.handleWatchlistKeyEvent(keyInput) else { return false }
            await self.refreshAsyncState()
            if let row = self.rowsView.rows.firstIndex(where: \.isSelected) {
                self.rowsView.scrollToVisible(CGRect(x: 0, y: CGFloat(row) * Self.rowHeight, width: 1, height: Self.rowHeight))
            }
            return true
        }
    }

    /// Delete, and Option with Up or Down. A head or a button of the list passes on what it has no use for; these keys are meant for
    /// the marked row, and only while the rows have the keyboard.
    private func changesMarkedRow(_ key: KeyInputEvent) -> Bool {
        switch key.key {
        case .delete, .forwardDelete: true
        case .arrowUp, .arrowDown: key.modifiers.contains(.option)
        default: false
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        if !isEmbeddedInSidebar {
            theme.background.setFill()
            bounds.fill()
            theme.separator.setFill()
            CGRect(x: bounds.maxX - 0.5, y: 0, width: 0.5, height: bounds.height).fill()
        }

        let list = activeList
        let loc = store.localizer

        // 1. Title pull-down draws on `titleGlassBody`; optional `IB` tag stays beside it.
        if titleRenameField == nil && addSymbolField == nil {
            if list.isScanner { KeelTagView.draw(model: Self.ibTag, in: ibTagRect, theme: theme) }
        }

        // 2. Column header bottom divider, drop indicator, resize width badge, & floating column-move chip
        let headBox = headerRowRect
        let headDivider = NSBezierPath()
        headDivider.lineWidth = 1.0
        headDivider.move(to: CGPoint(x: headBox.minX, y: headBox.maxY + 0.5))
        headDivider.line(to: CGPoint(x: headBox.maxX, y: headBox.maxY + 0.5))
        theme.separator.setStroke()
        headDivider.stroke()

        if let moveDrag = store.watchlistUIState.columnMoveDrag, moveDrag.hasExceededThreshold {
            let frames = columnFrames(in: headBox.width)
            let srcIdx = frames.firstIndex(where: { $0.column.columnId == moveDrag.column }) ?? 1
            if frames.indices.contains(moveDrag.destinationVisibleIndex), moveDrag.destinationVisibleIndex != srcIdx {
                let targetFrame = frames[moveDrag.destinationVisibleIndex].rect.offsetBy(dx: headBox.minX, dy: headBox.minY)
                let barX = (moveDrag.destinationVisibleIndex < srcIdx) ? targetFrame.minX : (targetFrame.maxX - 2)
                KeelDrawing.fillRoundedRect(CGRect(x: barX, y: targetFrame.minY, width: 2, height: 20), radius: 1, color: theme.accent)
            }
            let chipText = moveDrag.column.localizedLabel(using: loc)
            let chipFont = KeelTypography.systemFont(ofSize: 11, weight: .medium, tabularDigits: false)
            let chipW = ceil(KeelTypography.measureSingleLine(chipText, font: chipFont).width) + 20
            let chipX = min(max(headBox.minX, headBox.minX + CGFloat(moveDrag.currentX) - 26), max(headBox.minX, headBox.maxX - chipW))
            let chipRect = CGRect(x: chipX, y: headBox.minY, width: chipW, height: 22)
            PageLift.draw(chipRect, radius: 6, drop: 2, blur: 8, dark: 0.3, light: 0.3, theme: theme)
            KeelTypography.drawSingleLine(chipText, in: chipRect, font: chipFont, color: theme.text, alignment: .center)
        }

        if let resize = store.watchlistUIState.columnResize {
            let frames = columnFrames(in: headBox.width)
            if let hit = frames.first(where: { $0.column.columnId == resize.column }) {
                let hRect = hit.rect.offsetBy(dx: headBox.minX, dy: headBox.minY)
                let bFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: true)
                let bW = ceil(KeelTypography.measureSingleLine(resize.badgeText, font: bFont).width) + 10
                let badgeRect = CGRect(x: hRect.maxX - bW, y: headBox.maxY + 2, width: bW, height: 18)
                KeelDrawing.fillRoundedRect(badgeRect, radius: 4, color: theme.accent)
                KeelTypography.drawSingleLine(resize.badgeText, in: badgeRect, font: bFont, color: theme.onTint, alignment: .center)
            }
        }
    }
}

/// The line above the rows that says of which moment the prices are.
@MainActor
final class ListStateLine: KeelFlippedView {
    private(set) var text = ""
    private var isWarning = false
    var theme: KeelTheme = .default { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Programmatic AppKit only") }

    func show(_ text: String, isWarning: Bool, tip: String?) {
        if toolTip != tip { toolTip = tip }
        guard text != self.text || isWarning != self.isWarning else { return }
        self.text = text
        self.isWarning = isWarning
        setAccessibilityLabel(text)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: isWarning ? theme.warningSoft : theme.sunk)
        KeelTypography.drawSingleLine(
            text, in: bounds.insetBy(dx: 8, dy: 0), font: KeelTypography.font(.callout), color: isWarning ? theme.warning : theme.muted,
            alignment: .left
        )
    }
}

/// "Order held while you point" over the last row (`ANSWERS.md`, `watchlist.css` `.wl-heldl`). The mouse goes through it.
@MainActor
final class HeldOrderPill: KeelFlippedView {
    var text = "" { didSet { if text != oldValue { needsDisplay = true } } }
    var theme: KeelTheme = .default { didSet { needsDisplay = true } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        PageLift.draw(bounds, radius: 6, drop: 4, blur: 12, dark: 0.28, light: 0.14, theme: theme)
        KeelDrawing.strokeRoundedRect(bounds.insetBy(dx: -0.25, dy: -0.25), radius: 6, lineWidth: 0.5, color: theme.line)
        KeelTypography.drawSingleLine(
            text, in: bounds.insetBy(dx: 8, dy: 0), font: KeelTypography.font(.callout), color: theme.text, alignment: .center
        )
    }
}

// MARK: - Accessible Column Header Button With Left-Edge Resize & Horizontal Move

@MainActor
final class WatchlistColumnHeaderButtonView: KeelFlippedView, KeelThemeable {
    var model: ListPaneView.ColumnHeaderItem {
        didSet {
            guard model != oldValue else { return }
            setAccessibilityLabel(model.accessibilityLabel)
            toolTip = model.tooltip
            needsDisplay = true
        }
    }

    var isEmbeddedInSidebar: Bool {
        didSet { if isEmbeddedInSidebar != oldValue { needsDisplay = true } }
    }

    var resizeGripToolTip: String = ""

    var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    var onSortClicked: ((WatchlistColumnId) -> Void)?
    var onColumnMoveStart: ((WatchlistColumnId, CGFloat) -> Void)?
    var onColumnMoveUpdate: ((CGFloat) -> Void)?
    /// How a press on a head ends: released where it was pressed, moved to another place, or taken back with Esc.
    enum PressEnd { case inItsPlace, moved, takenBack }
    var onColumnMoveEnd: ((WatchlistColumnId, PressEnd) -> Void)?
    var onResizeStart: ((WatchlistColumnId, CGFloat) -> Void)?
    var onResizeUpdate: ((CGFloat) -> Void)?
    var onResizeEnd: ((Bool) -> Void)?
    var onResizeDoubleClickReset: ((WatchlistColumnId) -> Void)?
    var onRightClick: ((CGPoint) -> Void)?

    private enum DragMode {
        case none
        case resizing
        case movingOrClicking
    }

    private static let resizeThresholdPoints: CGFloat = 2.0
    private let clock: any KeelClock
    private var dragMode: DragMode = .none
    /// Where the head was pressed, and whether the pointer has gone far enough since to move or resize the column.
    private var pressedX: CGFloat = 0
    private var movesColumn = false
    private var hasExceededResizeThreshold = false
    private var pendingEdgeSortTask: Task<Void, Never>?
    private var isHovered = false
    private var isGripHovered = false
    private var trackingAreaRef: NSTrackingArea?

    init(
        model: ListPaneView.ColumnHeaderItem,
        isEmbeddedInSidebar: Bool,
        resizeGripToolTip: String,
        clock: any KeelClock = SystemClock(),
        theme: KeelTheme
    ) {
        self.model = model
        self.isEmbeddedInSidebar = isEmbeddedInSidebar
        self.resizeGripToolTip = resizeGripToolTip
        self.clock = clock
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(model.accessibilityLabel)
        toolTip = model.tooltip
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pendingEdgeSortTask?.cancel()
            pendingEdgeSortTask = nil
        }
    }

    private func cancelPendingEdgeSort() {
        pendingEdgeSortTask?.cancel()
        pendingEdgeSortTask = nil
    }

    private func scheduleEdgeSort(column: WatchlistColumnId) {
        cancelPendingEdgeSort()
        let clock = self.clock
        pendingEdgeSortTask = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.pendingEdgeSortTask = nil
            self.onSortClicked?(column)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { !isBeingClicked }

    private var leftGripRect: CGRect {
        CGRect(x: 0, y: 1, width: 7, height: max(0, bounds.height - 2))
    }

    override func accessibilityPerformPress() -> Bool {
        onSortClicked?(model.id)
        return true
    }

    override func resetCursorRects() {
        if model.hasLeftResizeGrip {
            addCursorRect(leftGripRect, cursor: .resizeLeftRight)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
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

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let inGrip = model.hasLeftResizeGrip && leftGripRect.contains(pt)
        if inGrip != isGripHovered {
            isGripHovered = inGrip
            toolTip = inGrip ? resizeGripToolTip : model.tooltip
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isGripHovered = false
        toolTip = model.tooltip
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        cancelPendingEdgeSort()
        let pt = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.control), let parent = superview {
            onRightClick?( convert(pt, to: parent) )
            return
        }
        if model.hasLeftResizeGrip && leftGripRect.contains(pt) {
            if event.clickCount >= 2 {
                onResizeDoubleClickReset?(model.id)
                return
            }
            // Press moves nothing (`A241` P1): wait for > 2 pt movement before starting resize.
            dragMode = .resizing
            hasExceededResizeThreshold = false
            letsEscTakeItBack()
            if let parent = superview {
                pressedX = convert(pt, to: parent).x
            }
            return
        }
        dragMode = .movingOrClicking
        letsEscTakeItBack()
        if let parent = superview {
            let xInHeader = convert(pt, to: parent).x - 6
            pressedX = xInHeader
            movesColumn = false
            onColumnMoveStart?(model.id, xInHeader)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let parent = superview else { return }
        let ptInParent = parent.convert(event.locationInWindow, from: nil)
        switch dragMode {
        case .none:
            break
        case .resizing:
            if !hasExceededResizeThreshold {
                guard abs(ptInParent.x - pressedX) > Self.resizeThresholdPoints else { return }
                hasExceededResizeThreshold = true
                onResizeStart?(model.id, pressedX)
            }
            onResizeUpdate?(ptInParent.x)
        case .movingOrClicking:
            if abs(ptInParent.x - 6 - pressedX) > WatchlistColumnMoveDragSession.dragThresholdPoints { movesColumn = true }
            onColumnMoveUpdate?(ptInParent.x - 6)
        }
    }

    override func mouseUp(with event: NSEvent) {
        KeelPointer.cancelDrag = nil
        endPress(takenBack: false)
    }

    private func letsEscTakeItBack() {
        KeelPointer.cancelDrag = { [weak self] in self?.endPress(takenBack: true) ?? false }
    }

    /// True when the head was pressed, moved or made wider at this moment.
    @discardableResult
    private func endPress(takenBack: Bool) -> Bool {
        let mode = dragMode
        dragMode = .none
        let didResize = hasExceededResizeThreshold
        hasExceededResizeThreshold = false
        switch mode {
        case .none:
            return false
        case .resizing:
            if didResize {
                onResizeEnd?(takenBack)
            } else if !takenBack {
                scheduleEdgeSort(column: model.id)
            }
        case .movingOrClicking:
            onColumnMoveEnd?(model.id, takenBack ? .takenBack : movesColumn ? .moved : .inItsPlace)
        }
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let parent = superview else { return }
        let pt = convert(event.locationInWindow, from: nil)
        onRightClick?(convert(pt, to: parent))
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 {
            onSortClicked?(model.id)
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let alpha: CGFloat = model.isDragMoveSource ? 0.40 : 1.0
        let primaryInk = (isEmbeddedInSidebar ? theme.glassInk : theme.text).withAlphaComponent(alpha)
        let secondaryInk = (isEmbeddedInSidebar ? theme.glassLabel : theme.muted).withAlphaComponent(alpha)
        let fg = (model.isSorting || isHovered) ? primaryInk : secondaryInk
        let font = KeelTypography.systemFont(
            ofSize: 11,
            weight: model.isBold ? .bold : .medium,
            tabularDigits: false
        )

        if model.hasLeftResizeGrip && (isGripHovered || model.isResizeActive) {
            KeelDrawing.fillRoundedRect(CGRect(x: 0, y: 2, width: 1.5, height: max(0, rect.height - 4)), radius: 0.75, color: theme.accent)
        }

        if window?.firstResponder === self {
            KeelDrawing.drawInnerFocusRing(rect, radius: 5, color: theme.focusRing)
        }

        if !model.isNumeric {
            let textRect = CGRect(x: 10, y: 0, width: max(0, rect.width - 12), height: rect.height)
            KeelTypography.drawSingleLine(model.label, in: textRect, font: font, color: fg, alignment: .left)
            if let dir = model.sortArrowDirection {
                let labelW = KeelTypography.measureSingleLine(model.label, font: font).width
                let arrX = min(rect.maxX - 10, textRect.minX + labelW + 2)
                drawSortArrow(dir, in: CGRect(x: arrX, y: rect.midY - 4, width: 8, height: 8), color: fg)
            }
        } else {
            let arrowReserve: CGFloat = model.sortArrowDirection != nil ? 10 : 2
            let textRect = CGRect(x: 2, y: 0, width: max(0, rect.width - 2 - arrowReserve), height: rect.height)
            KeelTypography.drawSingleLine(model.label, in: textRect, font: font, color: fg, alignment: .right)
            if let dir = model.sortArrowDirection {
                drawSortArrow(dir, in: CGRect(x: rect.maxX - 8, y: rect.midY - 4, width: 8, height: 8), color: fg)
            }
        }
    }

    private func drawSortArrow(_ direction: SortDirection, in box: CGRect, color: NSColor) {
        KeelDrawing.drawIcon(.disclosure, box: 8, in: box, color: color, quarterTurns: direction == .ascending ? -1 : 1)
    }
}

// MARK: - Internal Watchlist Rows Document View

/// The small marks beside a symbol, in their order.
enum ListRowMark { case held, halted, alert, draft, delayed, close }

struct ListRowDisplayItem: Sendable, Hashable {
    let symbol: String
    let originalIndex: Int
    /// `nil` until IB has sent a quote; the cell shows a dash.
    let lastPrice: Double?
    let thirdValue: Double?
    let changePercent: Double?
    let formattedLast: String
    let formattedThird: String
    let formattedChangePercent: String
    let isScannerFigureColumn: Bool
    /// `nil` while no change is known.
    let changeTone: SemanticValueTone
    let isHeld: Bool
    let hasActiveAlert: Bool
    let hasParkedDraft: Bool
    let isDelayed: Bool
    /// Since when and why the price stands still; `nil` for a live one.
    var standing: String?
    /// The word for the close where nothing has traded today and no column of the change says it (`A116`).
    var closeTag: String?
    /// IBKR has halted trading in it (A122).
    var isHalted = false
    /// One sentence when IB Gateway refuses the symbol or its quotes.
    let refusal: String?
    let isSelected: Bool
    var isLiftedForDrag: Bool
    var dragTranslationY: CGFloat
}

@MainActor
private final class ListRowsContentView: NSView, KeelThemeable {
    var rows: [ListRowDisplayItem] = [] {
        didSet {
            guard rows != oldValue else { return }
            if rows.count == oldValue.count && !rows.isEmpty {
                let rowH = Self.rowHeight
                for (idx, (old, new)) in zip(oldValue, rows).enumerated() where old != new {
                    setNeedsDisplay(CGRect(x: 0, y: CGFloat(idx) * rowH, width: bounds.width, height: rowH))
                }
            } else {
                needsDisplay = true
            }
            updateTips()
        }
    }

    var columnFramesProvider: ((CGFloat) -> [(column: ListPaneView.SortColumn, rect: CGRect)])?

    var isEmbeddedInSidebar: Bool = true {
        didSet { if isEmbeddedInSidebar != oldValue { needsDisplay = true } }
    }

    private static var rowHeight: CGFloat { ListPaneView.rowHeight }
    private static var symbolFont: NSFont { KeelTypography.systemFont(ofSize: 14, weight: .semibold, tabularDigits: false) }
    private static var lastFont: NSFont { KeelTypography.figures(ofSize: 14, weight: .regular) }
    private static var changeFont: NSFont { KeelTypography.figures(ofSize: 12, weight: .regular) }

    private struct ColumnTexts: Equatable {
        let texts: [[String]]
    }

    private var measuredTexts: ColumnTexts?
    private var measuredWidths: [WatchlistColumnId: Int] = [:]
    private var measuredSymbolRoom = 72

    /// What the texts of the rows need, with 4 points of air, and the width in which a symbol of up to five letters stands whole, and a
    /// bell beside one of up to four. Measured again only when a text changes.
    func neededRoom() -> (columns: [WatchlistColumnId: Int], symbol: Int) {
        let texts = ColumnTexts(
            texts: [
                rows.map(\.symbol), rows.map(\.formattedLast), rows.map(\.formattedThird), rows.map(\.formattedChangePercent),
                rows.filter { $0.hasActiveAlert && $0.symbol.count <= 4 }.map(\.symbol) + ["AAPL"]
            ]
        )
        if texts != measuredTexts {
            measuredTexts = texts
            let columns: [(WatchlistColumnId, NSFont, CGFloat)] = [
                (.symbol, Self.symbolFont, 16), (.last, Self.lastFont, 4), (.change, Self.changeFont, 4), (.changePercent, Self.changeFont, 4)
            ]
            measuredWidths = [:]
            for ((column, font, air), texts) in zip(columns, texts.texts) {
                measuredWidths[column] = texts.map { Int(KeelTypography.measureSingleLine($0, font: font).width + air) }.max()
            }
            func width(_ symbol: String) -> CGFloat { ceil(KeelTypography.measureSingleLine(symbol, font: Self.symbolFont).width) + 2 }
            let whole = (texts.texts[0].filter { $0.count <= 5 } + ["GOOGL"]).map { 10 + width($0) + 4 }
            let withBell = texts.texts[4].map { 10 + width($0) + 3 + 12 }
            measuredSymbolRoom = Int(ceil((whole + withBell).max() ?? 72))
        }
        return (measuredWidths, measuredSymbolRoom)
    }

    /// The preview panel shows the selected symbol: its row is marked although the list has no keyboard.
    var isSelectionPreviewed: Bool = false {
        didSet { if oldValue != isSelectionPreviewed { needsDisplay = true } }
    }
    var isListFocused: Bool = false {
        didSet { if isListFocused != oldValue { needsDisplay = true } }
    }

    var contextMenuHighlightedSymbol: String? {
        didSet { if contextMenuHighlightedSymbol != oldValue { needsDisplay = true } }
    }

    var isFrozen: Bool = false {
        didSet { if isFrozen != oldValue { needsDisplay = true } }
    }

    var emptyText: String = "" {
        didSet { if emptyText != oldValue { needsDisplay = true } }
    }

    var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    var onPressStart: ((Int, CGFloat) -> Void)?
    var onPressDrag: ((CGFloat) -> Void)?
    var onPressEnd: ((_ rowIndex: Int, _ didMove: Bool, _ doubleClick: Bool, _ cancelled: Bool) -> Void)?
    var onContextMenu: ((Int, CGPoint) -> Void)?
    var onChoose: ((String) -> Void)?
    var spokenValue: ((ListRowDisplayItem) -> String)?
    var markTip: ((ListRowMark, String) -> String)?

    private var pressedIndex: Int?
    private var pressStartY: CGFloat = 0
    private var pressDidExceedThreshold = false
    private let scroller = ListDragScroller()

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }

    override func accessibilityChildren() -> [Any]? {
        rows.enumerated().map { index, row in
            PageAccessibilityElement.make(
                label: row.symbol,
                value: spokenValue?(row),
                rect: CGRect(x: 0, y: CGFloat(index) * Self.rowHeight, width: bounds.width, height: Self.rowHeight),
                in: self,
                isSelected: row.isSelected,
                onPress: { [weak self] in self?.onChoose?(row.symbol) }
            )
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / Self.rowHeight)
        guard rows.indices.contains(idx) else { return }
        if event.modifierFlags.contains(.control) {
            onContextMenu?(idx, pt)
            return
        }
        pressedIndex = idx
        pressStartY = pt.y
        pressDidExceedThreshold = false
        onPressStart?(idx, pt.y)
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressedIndex != nil else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if abs(pt.y - pressStartY) >= 4.0 {
            pressDidExceedThreshold = true
        }
        onPressDrag?(pt.y)
        scroller.pointerMoved(
            to: event.locationInWindow, over: self, isLifted: { [weak self] in self?.rows.contains(where: \.isLiftedForDrag) ?? false },
            onMove: { [weak self] in self?.onPressDrag?($0) }
        )
    }

    override func mouseUp(with event: NSEvent) {
        scroller.stop()
        guard let idx = pressedIndex else { return }
        let moved = pressDidExceedThreshold
        pressedIndex = nil
        pressDidExceedThreshold = false
        onPressEnd?(idx, moved, event.clickCount >= 2, false)
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / Self.rowHeight)
        guard rows.indices.contains(idx) else { return }
        onContextMenu?(idx, pt)
    }

    private struct Tip: Equatable {
        let rect: CGRect
        let symbol: String
        let mark: ListRowMark?
        let refusal: String?
    }

    private var tips: [Tip] = []

    /// Each mark says what it means under the pointer, and a row whose symbol IB refuses says so anywhere.
    private func updateTips() {
        var tips: [Tip] = []
        let symbolFrame = columnFramesProvider?(bounds.width).first { $0.column == .symbol }?.rect
        for (index, row) in rows.enumerated() {
            let y = CGFloat(index) * Self.rowHeight
            if let refusal = row.refusal {
                tips.append(Tip(rect: CGRect(x: 0, y: y, width: 10_000, height: Self.rowHeight), symbol: row.symbol, mark: nil, refusal: refusal))
            } else if let symbolFrame {
                let cell = CGRect(x: 6 + symbolFrame.minX, y: y, width: symbolFrame.width, height: Self.rowHeight)
                tips += marks(of: row, in: cell).map { Tip(rect: $0.rect.insetBy(dx: -1, dy: -4), symbol: row.symbol, mark: $0.mark, refusal: nil) }
                if let standing = row.standing {
                    // Over the figures it is about; the marks beside the symbol keep their own.
                    tips.append(Tip(rect: CGRect(x: cell.maxX, y: y, width: 10_000, height: Self.rowHeight), symbol: row.symbol, mark: nil, refusal: standing))
                }
            }
        }
        guard tips != self.tips else { return }
        self.tips = tips
        removeAllToolTips()
        for tip in tips { addToolTip(tip.rect, owner: self, userData: nil) }
    }

    /// The blue row: selected, with the keyboard in the list or its menu open.
    private func isStrong(_ row: ListRowDisplayItem) -> Bool {
        !row.isLiftedForDrag && (
            contextMenuHighlightedSymbol == row.symbol
                || (row.isSelected && isListFocused)
        )
    }

    /// A price that moved lights up in its colour and fades. The light lies in layers of its own over the drawn rows, so that no row is
    /// drawn again for it: its colour is one that the price can be read through.
    func lightUp(_ moved: [String: Bool]) {
        guard !moved.isEmpty, window?.occlusionState.contains(.visible) == true, !isHiddenOrHasHiddenAncestor,
              let column = columnFramesProvider?(bounds.width).first(where: { $0.column == .last })?.rect else { return }
        wantsLayer = true
        let shown = visibleRect
        var colors = (up: theme.riseLight.cgColor, down: theme.fallLight.cgColor)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            colors = (theme.riseLight.cgColor, theme.fallLight.cgColor)
        }
        for (index, row) in rows.enumerated() {
            let cell = CGRect(x: 6 + column.minX, y: CGFloat(index) * Self.rowHeight + 8, width: column.width + 1, height: 20)
            guard let isUp = moved[row.symbol], !row.isLiftedForDrag, !isStrong(row), shown.intersects(cell) else { continue }
            let light = CALayer()
            light.frame = cell
            light.cornerRadius = 4
            light.backgroundColor = isUp ? colors.up : colors.down
            light.opacity = 0
            layer?.addSublayer(light)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.9
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            CATransaction.begin()
            CATransaction.setCompletionBlock { light.removeFromSuperlayer() }
            light.add(fade, forKey: "fade")
            CATransaction.commit()
        }
    }

    func markTips(ofSymbol symbol: String) -> [String] {
        tips.filter { $0.symbol == symbol && $0.mark != nil }.map { view(self, stringForToolTip: 0, point: CGPoint(x: $0.rect.midX, y: $0.rect.midY), userData: nil) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let isOtherWidth = newSize.width != frame.width
        super.setFrameSize(newSize)
        if isOtherWidth { updateTips() }
    }

    @objc func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        guard let tip = tips.first(where: { $0.rect.contains(point) }) else { return "" }
        return tip.refusal ?? tip.mark.flatMap { markTip?($0, tip.symbol) } ?? ""
    }

    private static let haltedTag = KeelTagModel(text: "H", tone: .danger, isCompact: true)
    private static let delayedTag = KeelTagModel(text: "D", tone: .warning, isCompact: true)
    private static func closeTag(_ word: String) -> KeelTagModel { KeelTagModel(text: word, tone: .neutral, isCompact: true) }

    private func symbolRect(of row: ListRowDisplayItem, in cell: CGRect) -> CGRect {
        let x = cell.minX + 10
        let width = min(max(24, cell.maxX - x), KeelTypography.measureSingleLine(row.symbol, font: Self.symbolFont).width)
        return CGRect(x: x, y: cell.minY, width: width, height: cell.height)
    }

    /// The marks that have room beside the symbol, with their places.
    private func marks(of row: ListRowDisplayItem, in cell: CGRect) -> [(mark: ListRowMark, rect: CGRect)] {
        var marks: [(ListRowMark, CGRect)] = []
        if row.isHeld { marks.append((.held, CGRect(x: cell.minX, y: cell.midY - 3, width: 6, height: 6))) }
        var x = symbolRect(of: row, in: cell).maxX + 4
        func add(_ mark: ListRowMark, _ size: CGSize) {
            guard x + size.width <= cell.maxX + 1 else { return }
            marks.append((mark, CGRect(x: x, y: cell.midY - size.height * 0.5, width: size.width, height: size.height)))
            x += size.width + 3
        }
        if row.isHalted { add(.halted, KeelTagView.measuredSize(for: Self.haltedTag)) }
        if row.hasActiveAlert { add(.alert, CGSize(width: 12, height: 12)) }
        if row.hasParkedDraft { add(.draft, CGSize(width: 12, height: 12)) }
        if row.isDelayed { add(.delayed, KeelTagView.measuredSize(for: Self.delayedTag)) }
        if let word = row.closeTag { add(.close, KeelTagView.measuredSize(for: Self.closeTag(word))) }
        return marks
    }

    /// An icon is one point wider than its place, so that no tag behind it moves; it begins where the place begins.
    private static func markBox(_ place: CGRect) -> CGRect { CGRect(x: place.minX, y: place.midY - 6.5, width: 13, height: 13) }

    private func changeInk(_ row: ListRowDisplayItem, none: NSColor) -> NSColor {
        switch row.changeTone {
        case .positive: theme.rise
        case .negative: theme.fall
        default: none
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let primaryInk = isEmbeddedInSidebar ? theme.glassInk : theme.text
        let secondaryInk = isEmbeddedInSidebar ? theme.glassLabel : theme.muted

        guard !rows.isEmpty else {
            let emptyRect = CGRect(x: 16, y: 10, width: max(0, bounds.width - 32), height: 80)
            KeelTypography.drawWrapped(
                emptyText,
                in: emptyRect,
                style: .callout,
                color: secondaryInk,
                alignment: .left
            )
            return
        }

        let colFrames = columnFramesProvider?(bounds.width) ?? []
        let symFont = Self.symbolFont
        let lastFont = Self.lastFont
        let chgFont = Self.changeFont

        // Pass 0 draws stationary/shifted rows; Pass 1 draws any lifted dragged row on top with card elevation.
        for pass in 0...1 {
            for (idx, row) in rows.enumerated() {
                if (pass == 0 && row.isLiftedForDrag) || (pass == 1 && !row.isLiftedForDrag) {
                    continue
                }
                let numAlpha: CGFloat = isFrozen || row.standing != nil ? 0.55 : 1.0
                let y = CGFloat(idx) * Self.rowHeight + row.dragTranslationY
                let rowBox = CGRect(x: 6, y: y, width: max(0, bounds.width - 12), height: Self.rowHeight)

                let showStrongSelection = isStrong(row)

                if row.isLiftedForDrag {
                    KeelDrawing.drawLifted(rowBox, radius: 7.5, theme: theme)
                } else if showStrongSelection {
                    KeelDrawing.fillRoundedRect(rowBox, radius: 7.5, color: theme.selectedRowFocused)
                } else if row.isSelected {
                    KeelDrawing.fillRoundedRect(rowBox, radius: 7.5, color: theme.selectedRowOverlay)
                }

                let rowPrimary = showStrongSelection ? NSColor.white : primaryInk
                let rowSecondary = showStrongSelection ? NSColor.white.withAlphaComponent(0.85) : secondaryInk

                for (col, localFrame) in colFrames {
                    let cellRect = CGRect(
                        x: rowBox.minX + localFrame.minX,
                        y: rowBox.minY,
                        width: localFrame.width,
                        height: rowBox.height
                    )

                    switch col {
                    case .symbol:
                        KeelTypography.drawSingleLine(
                            row.symbol, in: symbolRect(of: row, in: cellRect), font: symFont, color: rowPrimary, alignment: .left
                        )
                        for (mark, rect) in marks(of: row, in: cellRect) {
                            switch mark {
                            case .held:
                                KeelDrawing.fillRoundedRect(rect, radius: 3, color: secondaryInk)
                            case .alert:
                                KeelDrawing.drawIcon(.bell, box: 13, in: Self.markBox(rect), color: rowSecondary)
                            case .draft:
                                KeelDrawing.drawIcon(.pencil, box: 13, in: Self.markBox(rect), color: rowSecondary)
                            case .halted:
                                KeelTagView.draw(model: Self.haltedTag, in: rect, theme: theme, isOnFocusedSelectedRow: showStrongSelection)
                            case .delayed:
                                KeelTagView.draw(model: Self.delayedTag, in: rect, theme: theme, isOnFocusedSelectedRow: showStrongSelection)
                            case .close:
                                KeelTagView.draw(model: Self.closeTag(row.closeTag ?? ""), in: rect, theme: theme, isOnFocusedSelectedRow: showStrongSelection)
                            }
                        }

                    case .last:
                        KeelTypography.drawSingleLine(
                            row.formattedLast,
                            in: cellRect,
                            font: lastFont,
                            color: rowPrimary.withAlphaComponent(numAlpha),
                            alignment: .right
                        )

                    case .change:
                        let fg: NSColor
                        if showStrongSelection {
                            fg = NSColor.white
                        } else if row.isScannerFigureColumn {
                            fg = rowSecondary.withAlphaComponent(numAlpha)
                        } else {
                            fg = changeInk(row, none: rowSecondary).withAlphaComponent(numAlpha)
                        }
                        KeelTypography.drawSingleLine(row.formattedThird, in: cellRect, font: chgFont, color: fg, alignment: .right)

                    case .changePercent:
                        let fg = showStrongSelection
                            ? NSColor.white
                            : changeInk(row, none: rowSecondary).withAlphaComponent(numAlpha)
                        KeelTypography.drawSingleLine(row.formattedChangePercent, in: cellRect, font: chgFont, color: fg, alignment: .right)
                    }
                }
            }
        }
    }
}
