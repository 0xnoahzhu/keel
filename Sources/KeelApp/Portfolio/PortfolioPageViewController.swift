import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// `Portfolio` page view controller (`⌘1`, default launch page; `PLAN.md` A02, `FEATURE-SPEC.md` §2, `Q-Peek.src.html`).
///
/// Coordinates:
/// - `AccountSummaryView` (6 hero tiles, 25%/10% cushion bar, 3-minute `asOf` stamp, 7 collapsible detail figures, first-visit Quick Look hint)
/// - `MarginOutlookPopover` (`320 pt` Liquid Glass popover anchored below `Excess liquidity` or `Buying power`)
/// - `WhatIfStressView` (`−20%..+20%` beta-weighted & Black-Scholes P&L stress curve + top contributors + margin after)
/// - `PortfolioTableView` (`Positions`, `Orders`, `Filled`, `Cancelled` `NSTableView`s with `> 4 pt` column drag, `<= 640 pt` resize, hover row freeze, cell pencil-edit, two-step `Cancel All`)
/// - `PortfolioGalleryView` (4-tab multi-column tile gallery with day sparklines, level strips, and Finder-order keyboard walk)
/// - `ColumnChooserPopover` (`520 pt` two-column chooser with `KeelReorderController` drag + `⌥↑`/`⌥↓` + Undo)
/// - `ModifyOrderPopover` (`280 pt` `MODK`-driven inline popover handing off to Order Review)
/// - `CancelOrderAlert` (zero default Return button per `LIQUID-GLASS-RULES.md` R5)
@MainActor
public final class PortfolioPageViewController: NSViewController {
    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
            accountSummaryView.theme = theme
            whatIfStressView.theme = theme
            tableView.theme = theme
            galleryView.theme = theme
            marginOutlookPopover.theme = theme
            columnChooserPopover.theme = theme
            modifyOrderPopover.theme = theme
        }
    }

    /// Controls visibility of the dismissible first-visit Quick Look hint bar (`shell-portfolio-light.png`).
    public var isQuickLookHintVisible: Bool = true {
        didSet {
            accountSummaryView.isQuickLookHintVisible = isQuickLookHintVisible
            surfaceView.needsLayout = true
            surfaceView.needsDisplay = true
        }
    }

    public private(set) var viewModel: PortfolioViewModel

    public let accountSummaryView: AccountSummaryView
    public let whatIfStressView: WhatIfStressView
    public let tableView: PortfolioTableView
    public let galleryView: PortfolioGalleryView
    public let marginOutlookPopover: MarginOutlookPopover
    public let columnChooserPopover: ColumnChooserPopover
    public let modifyOrderPopover: ModifyOrderPopover

    private let surfaceView: PortfolioSurfaceView
    private var observerToken: UUID?
    private var ledgerRefreshTask: Task<Void, Never>?
    private var cachedLedgerGroups: [TradeDayFillGroup]?
    private var lastSyncedLedgerKey: String = ""
    private var isSyncingStore: Bool = false
    private var activeContextMenuHandlers: [String: @MainActor () -> Void] = [:]

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme

        let initialVM = store.portfolioViewModelImmediate(cachedLedgerGroups: nil)
        self.viewModel = initialVM
        let loc = store.localizer

        self.accountSummaryView = AccountSummaryView(
            viewModel: initialVM.accountHeader,
            isQuickLookHintVisible: true,
            quickLookHintText: loc.string("portfolio.quickLookHint"),
            hideHintAccessibilityLabel: loc.string("portfolio.hideQuickLookHint"),
            summaryAccessibilityLabel: loc.string("account.a11ySummary"),
            theme: theme
        )
        self.whatIfStressView = WhatIfStressView(
            viewModel: initialVM.accountHeader.whatIf,
            localizer: loc,
            theme: theme
        )
        self.tableView = PortfolioTableView(
            portfolioViewModel: initialVM,
            localizer: loc,
            theme: theme
        )
        self.galleryView = PortfolioGalleryView(
            portfolioViewModel: initialVM,
            localizer: loc,
            theme: theme
        )
        self.marginOutlookPopover = MarginOutlookPopover(
            viewModel: initialVM.accountHeader.marginOutlook,
            localizer: loc,
            theme: theme
        )
        self.columnChooserPopover = ColumnChooserPopover(
            viewModel: initialVM.columnChooser,
            localizer: loc,
            theme: theme
        )
        self.modifyOrderPopover = ModifyOrderPopover(
            viewModel: initialVM.modifyPopover,
            localizer: loc,
            theme: theme
        )
        self.surfaceView = PortfolioSurfaceView(accessibilityTitle: loc.string("page.portfolio"), theme: theme)

        super.init(nibName: nil, bundle: nil)

        surfaceView.addSubview(accountSummaryView)
        surfaceView.addSubview(whatIfStressView)
        surfaceView.addSubview(tableView)
        surfaceView.addSubview(galleryView)
        surfaceView.onLayout = { [weak self] in
            self?.layoutPortfolioSurface()
        }

        wireCallbacks()
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.navigation.page == .portfolio
        }) { [weak self] in
            self?.syncFromStore()
        }
        syncFromStore()
        scheduleLedgerRefreshIfNeeded(force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = surfaceView
    }

    // MARK: - Store & OrderLedger Synchronization

    public func syncFromStore() {
        guard !isSyncingStore else { return }
        isSyncingStore = true
        defer { isSyncingStore = false }

        let loc = store.localizer
        let nextVM = store.portfolioViewModelImmediate(cachedLedgerGroups: cachedLedgerGroups)
        viewModel = nextVM

        surfaceView.setAccessibilityLabel(loc.string("page.portfolio"))
        accountSummaryView.summaryAccessibilityLabel = loc.string("account.a11ySummary")
        accountSummaryView.quickLookHintText = loc.string("portfolio.quickLookHint")
        accountSummaryView.hideHintAccessibilityLabel = loc.string("portfolio.hideQuickLookHint")
        accountSummaryView.isQuickLookHintVisible = isQuickLookHintVisible
        accountSummaryView.viewModel = nextVM.accountHeader

        whatIfStressView.isHidden = !nextVM.accountHeader.whatIf.isOpen
        if nextVM.accountHeader.whatIf.isOpen {
            whatIfStressView.localizer = loc
            whatIfStressView.viewModel = nextVM.accountHeader.whatIf
        }

        tableView.isHidden = (nextVM.displayMode == .gallery)
        galleryView.isHidden = (nextVM.displayMode != .gallery)
        if nextVM.displayMode == .gallery {
            galleryView.localizer = loc
            galleryView.portfolioViewModel = nextVM
        } else {
            tableView.localizer = loc
            tableView.portfolioViewModel = nextVM
        }

        if nextVM.accountHeader.marginOutlook.isOpen {
            marginOutlookPopover.localizer = loc
            marginOutlookPopover.viewModel = nextVM.accountHeader.marginOutlook
        }
        if nextVM.columnChooser.isOpen {
            columnChooserPopover.localizer = loc
            columnChooserPopover.viewModel = nextVM.columnChooser
        }
        if nextVM.modifyPopover.isOpen {
            modifyOrderPopover.localizer = loc
            modifyOrderPopover.viewModel = nextVM.modifyPopover
        }

        syncPopoverAndMenuOverlays()
        surfaceView.needsLayout = true
        surfaceView.needsDisplay = true

        scheduleLedgerRefreshIfNeeded(force: false)
    }

    /// Cancels any pending ledger refresh task and unregisters the store observer on teardown.
    public func stop() {
        ledgerRefreshTask?.cancel()
        ledgerRefreshTask = nil
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
        }
    }

    /// Refreshes multi-day fill history from `OrderLedger` (merging any persisted or imported Flex Statement rows) and re-syncs views.
    public func refreshFromLedger() async {
        guard !Task.isCancelled else { return }
        let refTD = SessionSchedule.usEquities.tradeDate(
            at: store.replayEngine.isReplaying ? store.replayEngine.moment.timestamp : store.clock.now
        )
        if let groups = try? await store.orderLedger.fillGroups(range: .all, currentTradeDate: refTD) {
            guard !Task.isCancelled else { return }
            cachedLedgerGroups = groups
        }
        guard !Task.isCancelled else { return }
        syncFromStore()
    }

    private func scheduleLedgerRefreshIfNeeded(force: Bool) {
        guard store.isStarted else { return }
        let key = "\(store.liveExecutions.count):\(store.portfolioState.fillRange.rawValue):\(store.replayEngine.isReplaying)"
        guard force || key != lastSyncedLedgerKey else { return }
        lastSyncedLedgerKey = key
        ledgerRefreshTask?.cancel()
        ledgerRefreshTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.store.isStarted else { return }
            await self.refreshFromLedger()
        }
    }

    // MARK: - Cell Pencil-Edit -> Order Window / Review Handoff (Zero 1-Click Send)

    /// Commits the active cell pencil-edit (`Qty`, `Entry`, `Stop`, or `Target`) and optionally transitions immediately
    /// into the `OrderWindowSheetController` or Order Review without ever transmitting a 1-click order (`FEATURE-SPEC.md` §2).
    @discardableResult
    public func commitCellEditAndHandoff(openOrderWindowAfterCommit: Bool = true) async -> Bool {
        let editingPositionId = store.portfolioState.activeCellEdit?.positionId
        let editingColumn = store.portfolioState.activeCellEdit?.column
        let ok = await store.commitPortfolioCellEdit()
        syncFromStore()
        guard ok, openOrderWindowAfterCommit, let pid = editingPositionId else {
            return ok
        }
        return handoffEditedPositionToOrderWindowOrReview(positionId: pid, column: editingColumn)
    }

    /// Opens the parked draft in `OrderWindowSheetController` or opens Order Review for a staged pending modification on `positionId`.
    @discardableResult
    public func handoffEditedPositionToOrderWindowOrReview(
        positionId: String,
        column: PortfolioEditableCellColumn? = nil
    ) -> Bool {
        guard let pos = store.effectivePositions.first(where: { $0.id == positionId }) else {
            return false
        }
        if store.parkedOrderDraftsByKey[pos.contract.id] != nil {
            return store.resumeParkedDraft(key: pos.contract.id)
        }
        if let col = column, col != .quantity {
            let matchingOrders = store.effectiveOpenOrders.filter {
                $0.contract.symbol == pos.contract.symbol && $0.status.isWorking
            }
            for ord in matchingOrders where store.portfolioState.pendingModificationsByOrderId[ord.id] != nil {
                return store.openModifyOrderReview(orderId: ord.id)
            }
        }
        for (oid, _) in store.portfolioState.pendingModificationsByOrderId {
            if store.effectiveOpenOrders.contains(where: { $0.id == oid && $0.contract.symbol == pos.contract.symbol }) {
                return store.openModifyOrderReview(orderId: oid)
            }
        }
        return false
    }

    /// Invokes a context-menu action registered by the most recent Portfolio row or tile right-click.
    @discardableResult
    public func invokeContextMenuItem(id: String) -> Bool {
        guard let handler = activeContextMenuHandlers[id] else {
            return false
        }
        store.presentContextMenu(nil)
        handler()
        return true
    }

    /// Presents the rich row context menu for a held `Position` at `rootPoint` in the window/workspace root container.
    @discardableResult
    public func presentContextMenuForPosition(id positionId: String, atRootPoint rootPoint: CGPoint) -> Bool {
        store.setSelection(.position(id: positionId))
        syncFromStore()
        let items = tableView.contextMenuActionItems(forPositionId: positionId)
        guard !items.isEmpty else { return false }
        let host = resolveOverlayHostView()
        let ptInTable = tableView.convert(rootPoint, from: host)
        presentMenuActionItems(items, at: ptInTable, in: tableView)
        return true
    }

    /// Presents the rich row context menu for a working `Order` at `rootPoint` in the window/workspace root container.
    @discardableResult
    public func presentContextMenuForOrder(id orderId: String, atRootPoint rootPoint: CGPoint) -> Bool {
        store.setSelection(.order(id: orderId))
        syncFromStore()
        let items = tableView.contextMenuActionItems(forWorkingOrderId: orderId)
        guard !items.isEmpty else { return false }
        let host = resolveOverlayHostView()
        let ptInTable = tableView.convert(rootPoint, from: host)
        presentMenuActionItems(items, at: ptInTable, in: tableView)
        return true
    }

    // MARK: - Callback Wiring

    private func wireCallbacks() {
        // 1. AccountSummaryView
        accountSummaryView.onToggleMarginOutlook = { [weak self] _, rectInSummary in
            guard let self else { return }
            let anchor = self.makeOverlayAnchor(from: rectInSummary, in: self.accountSummaryView)
            self.store.toggleMarginOutlookPopover(anchor: anchor)
        }
        accountSummaryView.onToggleDetailsExpanded = { [weak self] expanded in
            self?.store.setAccountDetailsExpanded(expanded)
        }
        accountSummaryView.onDismissQuickLookHint = { [weak self] in
            self?.isQuickLookHintVisible = false
        }

        // 2. MarginOutlookPopover
        marginOutlookPopover.onClose = { [weak self] in
            guard let self else { return }
            if self.store.overlays.popover?.id == AccountHeroTileViewModel.marginOutlookPopoverId {
                self.store.toggleMarginOutlookPopover(anchor: self.store.overlays.popover?.anchor)
            }
        }

        // 3. WhatIfStressView
        whatIfStressView.onChangeMovePercent = { [weak self] pct in
            self?.store.setWhatIfMovePercent(pct)
        }
        whatIfStressView.onTypeMoveText = { [weak self] txt in
            self?.store.setWhatIfMoveInputText(txt)
        }
        whatIfStressView.onCommitMoveText = { [weak self] in
            _ = self?.store.commitWhatIfMoveInputText()
        }
        whatIfStressView.onNudgeMove = { [weak self] dir, shift in
            self?.store.nudgeWhatIfMove(direction: dir, isShift: shift)
        }
        whatIfStressView.onResetMove = { [weak self] in
            self?.store.resetWhatIfMove()
        }
        whatIfStressView.onCloseWhatIf = { [weak self] in
            self?.store.setWhatIfOpen(false)
        }
        whatIfStressView.onSelectWholeAccount = { [weak self] in
            self?.store.clearWhatIfUnderlyingFocus()
        }
        whatIfStressView.onSelectContributorPosition = { [weak self] pid in
            self?.store.setSelection(.position(id: pid))
        }

        // 4. PortfolioTableView
        tableView.onSelectTab = { [weak self] tab in
            self?.store.selectPortfolioTab(tab)
        }
        tableView.onSelectAssetFilter = { [weak self] filter in
            self?.store.setPortfolioAssetFilter(filter)
        }
        tableView.onSelectFillRange = { [weak self] range in
            self?.store.setPortfolioFillRange(range)
        }
        tableView.onClearOrderSymbolFilter = { [weak self] in
            self?.store.setPortfolioOrderSymbolFilter(nil)
        }
        tableView.onToggleColumnsPopover = { [weak self] rectInTable in
            guard let self else { return }
            let anchor = self.makeOverlayAnchor(from: rectInTable, in: self.tableView)
            self.store.togglePortfolioColumnChooser(anchor: anchor)
        }
        tableView.onResetAllColumns = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.store.resetAllPortfolioColumns()
            }
        }

        tableView.onBeginColumnDrag = { [weak self] col, startX in
            self?.store.beginPortfolioColumnDrag(column: col, startX: startX)
        }
        tableView.onUpdateColumnDrag = { [weak self] curX, mids in
            self?.store.updatePortfolioColumnDrag(currentX: curX, columnMidpoints: mids)
        }
        tableView.onEndColumnDrag = { [weak self] cancelled in
            guard let self else { return }
            Task { @MainActor in
                await self.store.endPortfolioColumnDrag(cancelled: cancelled)
            }
        }
        tableView.onBeginColumnResize = { [weak self] col, startX in
            self?.store.beginPortfolioColumnResize(column: col, startX: startX)
        }
        tableView.onUpdateColumnResize = { [weak self] curX in
            self?.store.updatePortfolioColumnResize(currentX: curX)
        }
        tableView.onEndColumnResize = { [weak self] cancelled in
            guard let self else { return }
            Task { @MainActor in
                await self.store.endPortfolioColumnResize(cancelled: cancelled)
            }
        }
        tableView.onResetColumnWidth = { [weak self] col in
            guard let self else { return }
            Task { @MainActor in
                await self.store.resetPortfolioColumnWidth(col)
            }
        }

        tableView.onPositionsHoverChanged = { [weak self] hovered in
            self?.store.setPortfolioPositionsHovered(hovered)
        }
        tableView.onSelectWorkspaceItem = { [weak self] sel, _ in
            self?.store.setSelection(sel)
        }
        tableView.onOpenSymbolOnTrade = { [weak self] sym, openChain in
            guard let self else { return }
            Task { @MainActor in
                await self.store.selectSymbol(
                    sym,
                    page: .trade,
                    tradeSubView: openChain ? .optionChain : .chart
                )
            }
        }
        tableView.onQuickLookRequested = { [weak self] in
            self?.store.toggleQuickLook()
        }

        tableView.onPositionRowAction = { [weak self] pid, kind in
            self?.handlePositionAction(positionId: pid, kind: kind)
        }
        tableView.onJumpToSymbolOrders = { [weak self] sym, primaryOrderId in
            guard let self else { return }
            self.store.selectPortfolioTab(.orders, symbolFilter: sym)
            if let oid = primaryOrderId {
                self.store.setSelection(.order(id: oid))
            }
        }
        tableView.onOpenModifyOrderPopover = { [weak self] oid, rectInTable in
            guard let self else { return }
            let anchor = self.makeOverlayAnchor(from: rectInTable, in: self.tableView)
            _ = self.store.openModifyOrderPopover(orderId: oid, anchor: anchor)
        }
        tableView.onAskCancelOrder = { [weak self] oid in
            guard let self else { return }
            _ = CancelOrderAlert.presentSingleOrderCancel(orderId: oid, in: self.store)
        }
        tableView.onArmCancelAll = { [weak self] in
            _ = self?.store.armPortfolioCancelAll()
        }
        tableView.onDisarmCancelAll = { [weak self] in
            self?.store.disarmPortfolioCancelAll()
        }
        tableView.onConfirmArmedCancelAll = { [weak self] in
            guard let self else { return }
            let count = self.store.liveOpenOrders.filter { $0.status.isWorking }.count
            self.store.disarmPortfolioCancelAll()
            guard count > 0, self.store.tradeGate.isAllowed else {
                _ = self.store.askCancelAllOrders()
                return
            }
            let alert = CancelOrderAlert.makeCancelAllOverlay(
                workingCount: count,
                localizer: self.store.localizer
            )
            self.store.presentPortfolioConfirmationAlert(alert)
        }
        tableView.onReviewPendingOrderModification = { [weak self] oid in
            _ = self?.store.openModifyOrderReview(orderId: oid)
        }
        tableView.onDropPendingOrderModification = { [weak self] oid in
            self?.store.dropPendingOrderModification(orderId: oid)
        }
        tableView.onResumeDraft = { [weak self] key in
            _ = self?.store.resumeParkedDraft(key: key)
        }
        tableView.onDiscardDraft = { [weak self] key in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.discardOrderDraft(key: key)
            }
        }
        tableView.onClearRejectedOrder = { [weak self] oid in
            self?.store.clearRejectedOrder(id: oid)
        }
        tableView.onReplayMoment = { [weak self] dayOffset, minuteET in
            guard let self else { return }
            _ = self.store.enterReplay(dayOffset: dayOffset, relativeMinuteET: minuteET)
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.trade)
            }
        }
        tableView.onOpenStatementSettings = { [weak self] in
            self?.store.openSettings(pane: .connection, focusTarget: "flex")
        }

        // Cell pencil-edit
        tableView.onSelectEditableCell = { [weak self] pid, col in
            self?.store.selectPortfolioCell(positionId: pid, column: col)
        }
        tableView.onBeginCellEdit = { [weak self] pid, col in
            self?.store.beginPortfolioCellEdit(positionId: pid, column: col) ?? false
        }
        tableView.onUpdateCellEditText = { [weak self] txt in
            self?.store.updatePortfolioCellEditText(txt)
        }
        tableView.onStepCellEdit = { [weak self] dir, shift in
            self?.store.stepPortfolioCellEdit(direction: dir, isShift: shift)
        }
        tableView.onCommitCellEdit = { [weak self] openWindow in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.commitCellEditAndHandoff(openOrderWindowAfterCommit: openWindow)
            }
        }
        tableView.onCancelCellEdit = { [weak self] in
            self?.store.cancelPortfolioCellEdit()
        }

        // Inline feedback / Undo notes & Context Menu
        tableView.onUndoInlineNote = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.performUndo()
            }
        }
        tableView.onDismissInlineNote = { [weak self] area in
            guard let self else { return }
            Task { @MainActor in
                await self.store.dismissInlineNote(in: area)
            }
        }
        tableView.onPresentContextMenu = { [weak self] items, ptInTable in
            self?.presentMenuActionItems(items, at: ptInTable, in: self?.tableView)
        }

        // 5. ColumnChooserPopover
        columnChooserPopover.onMoveColumn = { [weak self] col, destIdx in
            guard let self else { return }
            Task { @MainActor in
                await self.store.movePortfolioColumn(col, toIndex: destIdx)
            }
        }
        columnChooserPopover.onHideColumn = { [weak self] col in
            guard let self else { return }
            Task { @MainActor in
                await self.store.setPortfolioColumnVisible(col, isVisible: false)
            }
        }
        columnChooserPopover.onShowColumn = { [weak self] col in
            guard let self else { return }
            Task { @MainActor in
                await self.store.setPortfolioColumnVisible(col, isVisible: true)
            }
        }
        columnChooserPopover.onResetToDefault = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.store.resetAllPortfolioColumns()
            }
        }
        columnChooserPopover.onUndoColumnChange = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.performUndo()
            }
        }
        columnChooserPopover.onDismissNote = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.store.dismissInlineNote(in: .columns)
            }
        }
        columnChooserPopover.onClose = { [weak self] in
            guard let self else { return }
            if self.store.overlays.popover?.id == PortfolioColumnChooserViewModel.popoverId {
                self.store.togglePortfolioColumnChooser(anchor: self.store.overlays.popover?.anchor)
            }
        }

        // 6. ModifyOrderPopover
        modifyOrderPopover.onPriceTextChanged = { [weak self] txt in
            self?.store.updateModifyPopoverPriceText(txt)
        }
        modifyOrderPopover.onQuantityTextChanged = { [weak self] txt in
            self?.store.updateModifyPopoverQuantityText(txt)
        }
        modifyOrderPopover.onNudgePrice = { [weak self] dir, shift in
            self?.store.nudgeModifyPopoverPrice(direction: dir, isShift: shift)
        }
        modifyOrderPopover.onNudgeQuantity = { [weak self] dir, shift in
            self?.store.nudgeModifyPopoverQuantity(direction: dir, isShift: shift)
        }
        modifyOrderPopover.onReview = { [weak self] in
            _ = self?.store.submitModifyPopoverToReview()
        }
        modifyOrderPopover.onCancel = { [weak self] in
            guard let self else { return }
            if self.store.overlays.popover?.id == PortfolioModifyPopoverViewModel.popoverId {
                self.store.togglePopover(
                    PortfolioModifyPopoverViewModel.popoverId,
                    anchor: self.store.overlays.popover?.anchor,
                    argument: self.store.overlays.popover?.argument
                )
            }
        }

        // 7. PortfolioGalleryView
        galleryView.onSelectTab = { [weak self] tab in
            self?.store.selectPortfolioTab(tab)
        }
        galleryView.onSelectAssetFilter = { [weak self] filter in
            self?.store.setPortfolioAssetFilter(filter)
        }
        galleryView.onSelectFillRange = { [weak self] range in
            self?.store.setPortfolioFillRange(range)
        }
        galleryView.onClearOrderSymbolFilter = { [weak self] in
            self?.store.setPortfolioOrderSymbolFilter(nil)
        }
        galleryView.onSelectTile = { [weak self] tile in
            self?.store.setSelection(tile.selectionTarget)
        }
        galleryView.onActivateTile = { [weak self] tile in
            guard let self, !tile.underlyingSymbol.isEmpty else { return }
            let sym = tile.underlyingSymbol
            Task { @MainActor in
                await self.store.selectSymbol(sym, page: .trade)
            }
        }
        galleryView.onSelectFillLine = { [weak self] fillId in
            self?.store.setSelection(.fill(id: fillId))
        }
        galleryView.onQuickLookRequested = { [weak self] in
            self?.store.toggleQuickLook()
        }
        galleryView.onTileContextMenu = { [weak self] tile, ptInGallery in
            guard let self else { return }
            let items = self.buildGalleryTileContextMenu(for: tile)
            self.presentMenuActionItems(items, at: ptInGallery, in: self.galleryView)
        }
        galleryView.onWalkDirection = { [weak self] dir, cols in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.walkPortfolioGallery(direction: dir, columnsCount: cols)
            }
        }
    }

    // MARK: - Position & Gallery Menu Action Execution

    private func handlePositionAction(positionId: String, kind: PortfolioTableView.PositionActionKind) {
        guard let pos = store.effectivePositions.first(where: { $0.id == positionId }) else { return }
        let isLong = pos.quantity >= 0
        let isOption = pos.contract.kind == .option

        switch kind {
        case .add:
            let side: OrderSide = isLong ? .buy : .sell
            let qty = isOption ? 1 : 100
            _ = store.openPortfolioContractOrderTicket(contract: pos.contract, side: side, quantity: qty)
        case .reduce:
            let side: OrderSide = isLong ? .sell : .buy
            let qty = isOption ? 1 : max(1, min(100, abs(pos.quantity)))
            _ = store.openPortfolioContractOrderTicket(contract: pos.contract, side: side, quantity: qty)
        case .close:
            _ = store.openClosePositionReview(symbol: pos.contract.symbol)
        case .options:
            let sym = pos.contract.symbol
            Task { @MainActor [weak self] in
                await self?.store.selectSymbol(sym, page: .trade, tradeSubView: .optionChain)
            }
        case .exercise:
            guard isOption, pos.quantity > 0 else { return }
            let gate = store.currentTradeGate(forSymbol: pos.contract.symbol)
            if gate.isAllowed {
                // A21: the review of the exercise is the sheet for it.
                Task { @MainActor [store] in _ = await store.openExerciseReview(pos.contract) }
            } else {
                _ = store.openPortfolioContractOrderTicket(contract: pos.contract, side: .buy, quantity: 1)
            }
        case .addAlert:
            store.setSelection(.position(id: positionId))
            Task { @MainActor [weak self] in
                _ = await self?.store.dispatchCommand(.alert)
            }
        }
    }

    private func buildGalleryTileContextMenu(
        for tile: PortfolioGalleryTileViewModel
    ) -> [PortfolioTableView.PortfolioMenuActionItem] {
        var result: [PortfolioTableView.PortfolioMenuActionItem] = []
        for spec in tile.contextMenuItems {
            if spec.title == "-" {
                result.append(.init(spec: spec))
                continue
            }
            let sym = tile.underlyingSymbol
            let handler: (@MainActor () -> Void)?
            if spec.id.hasPrefix("ql-") {
                handler = { [weak self] in self?.store.toggleQuickLook() }
            } else if spec.id.hasPrefix("trade-"), !sym.isEmpty {
                handler = { [weak self] in
                    Task { @MainActor in
                        await self?.store.selectSymbol(sym, page: .trade)
                    }
                }
            } else if spec.id.hasPrefix("add-"), case .position(let pid) = tile.selectionTarget {
                handler = { [weak self] in self?.handlePositionAction(positionId: pid, kind: .add) }
            } else if spec.id.hasPrefix("close-"), case .position(let pid) = tile.selectionTarget {
                handler = { [weak self] in self?.handlePositionAction(positionId: pid, kind: .close) }
            } else if spec.id.hasPrefix("mod-"), case .order(let oid) = tile.selectionTarget {
                handler = { [weak self] in
                    _ = self?.store.openModifyOrderPopover(orderId: oid, anchor: nil)
                }
            } else if spec.id.hasPrefix("cancel-"), case .order(let oid) = tile.selectionTarget {
                handler = { [weak self] in
                    guard let self else { return }
                    _ = CancelOrderAlert.presentSingleOrderCancel(orderId: oid, in: self.store)
                }
            } else if spec.id.hasPrefix("replay-") {
                handler = { [weak self] in
                    guard let self else { return }
                    _ = self.store.enterReplay(dayOffset: 0, relativeMinuteET: nil)
                    Task { @MainActor in _ = await self.store.dispatchCommand(.trade) }
                }
            } else if spec.id.hasPrefix("again-"), case .cancelledOrder(let oid) = tile.selectionTarget {
                handler = { [weak self] in
                    guard let store = self?.store,
                          let order = store.liveCompletedOrders.first(where: { $0.order.id == oid })?.order else { return }
                    store.openOrderTicket(correcting: order)
                }
            } else {
                handler = nil
            }
            result.append(.init(spec: spec, handler: handler))
        }
        return result
    }

    private func presentMenuActionItems(
        _ items: [PortfolioTableView.PortfolioMenuActionItem],
        at point: CGPoint,
        in sourceView: NSView?
    ) {
        guard let sourceView, !items.isEmpty else { return }
        let host = resolveOverlayHostView()
        let rootPoint = host.convert(point, from: sourceView)

        var handlers: [String: @MainActor () -> Void] = [:]
        var specs: [ContextMenuItemSpec] = []
        for entry in items {
            specs.append(entry.spec)
            if let h = entry.handler {
                handlers[entry.spec.id] = h
            }
        }
        activeContextMenuHandlers = handlers
        store.presentContextMenu(
            ContextMenuOverlay(
                x: Double(rootPoint.x),
                y: Double(rootPoint.y),
                items: specs
            )
        )
    }

    // MARK: - Surface & Root-Overlay Layout

    private func layoutPortfolioSurface() {
        let bounds = surfaceView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        var yCursor: CGFloat = 0
        let summaryH = accountSummaryView.preferredHeight(forWidth: bounds.width)
        accountSummaryView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: summaryH)
        yCursor += summaryH

        if viewModel.accountHeader.whatIf.isOpen {
            whatIfStressView.isHidden = false
            let wiH = WhatIfStressView.preferredBarHeight
            whatIfStressView.frame = CGRect(
                x: 14,
                y: yCursor + 4,
                width: max(240, bounds.width - 28),
                height: wiH
            )
            yCursor += wiH + 10
        } else {
            whatIfStressView.isHidden = true
        }

        let contentRect = CGRect(
            x: 0,
            y: yCursor,
            width: bounds.width,
            height: max(80, bounds.height - yCursor)
        )
        // Suppress duplicating store Undo notes inside `tableView` when `MainWindowController`'s `BannerAndNoteBarView` is mounted above us.
        let hasShellNoteBanner = surfaceView.superview?.superview?.subviews.contains(where: { $0 is BannerAndNoteBarView }) == true
        if tableView.showsStoreInlineNotes == hasShellNoteBanner {
            tableView.showsStoreInlineNotes = !hasShellNoteBanner
        }
        tableView.frame = contentRect
        galleryView.frame = contentRect
        tableView.layoutSubtreeIfNeeded()
        galleryView.layoutSubtreeIfNeeded()
        accountSummaryView.layoutSubtreeIfNeeded()

        syncPopoverAndMenuOverlays()
    }

    public static func overlayHostView(for view: NSView, windowContentView: NSView? = nil) -> NSView {
        if let content = windowContentView ?? view.window?.contentView,
           view === content || view.isDescendant(of: content) {
            return content
        }
        var cur: NSView = view
        while let parent = cur.superview {
            cur = parent
        }
        return cur
    }

    private func resolveOverlayHostView() -> NSView {
        Self.overlayHostView(for: surfaceView)
    }

    private func makeOverlayAnchor(from rect: CGRect, in sourceView: NSView) -> OverlayAnchorRect {
        let host = resolveOverlayHostView()
        let converted = host.convert(rect, from: sourceView)
        return OverlayAnchorRect(
            x: Double(converted.origin.x),
            y: Double(converted.origin.y),
            width: Double(converted.width),
            height: Double(converted.height)
        )
    }

    private func syncPopoverAndMenuOverlays() {
        let host = resolveOverlayHostView()
        let pop = (store.isLocked || store.navigation.page != .portfolio) ? nil : store.overlays.popover
        let popId = pop?.id

        let isMarginPop = (popId == AccountHeroTileViewModel.marginOutlookPopoverId)
        let isColumnsPop = (popId == PortfolioColumnChooserViewModel.popoverId)
        let isModifyPop = (popId == PortfolioModifyPopoverViewModel.popoverId && viewModel.modifyPopover.isOpen)
        let ownsActivePopover = isMarginPop || isColumnsPop || isModifyPop

        if !isMarginPop { marginOutlookPopover.removeFromSuperview() }
        if !isColumnsPop { columnChooserPopover.removeFromSuperview() }
        if !isModifyPop { modifyOrderPopover.removeFromSuperview() }

        if ownsActivePopover {
            let lockCover = host.subviews.first(where: { $0 is LockScreenCoverView })
            let attach: (NSView) -> Void = { popView in
                if popView.superview !== host {
                    popView.removeFromSuperview()
                    if let lockCover {
                        host.addSubview(popView, positioned: .below, relativeTo: lockCover)
                    } else {
                        host.addSubview(popView)
                    }
                }
            }

            let hostBounds = host.bounds.width > 0 ? host.bounds : CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            if isMarginPop {
                attach(marginOutlookPopover)
                let anchor = resolvedAnchorRect(from: pop?.anchor, in: host)
                    ?? accountSummaryView.tileFrame(for: .excessLiquidity).map { host.convert($0, from: accountSummaryView) }
                    ?? CGRect(x: 920, y: 100, width: 140, height: 64)
                _ = marginOutlookPopover.place(at: anchor, within: hostBounds)
            } else if isColumnsPop {
                attach(columnChooserPopover)
                let anchor = resolvedAnchorRect(from: pop?.anchor, in: host)
                    ?? tableView.columnsButtonAnchorRect(in: host)
                _ = columnChooserPopover.place(at: anchor, within: hostBounds)
            } else if isModifyPop {
                attach(modifyOrderPopover)
                let targetOid = pop?.argument ?? viewModel.modifyPopover.orderId ?? ""
                let anchor = resolvedAnchorRect(from: pop?.anchor, in: host)
                    ?? tableView.modifyAnchorRect(forOrderId: targetOid, in: host)
                    ?? CGRect(x: hostBounds.width - 200, y: 260, width: 64, height: 22)
                _ = modifyOrderPopover.place(at: anchor, within: hostBounds)
            }
        }

        // Wire live selection on `MainWindowController`'s `KeelMenuView` for custom row context menu actions
        if store.overlays.contextMenu != nil, !activeContextMenuHandlers.isEmpty {
            for sub in host.subviews {
                if let menuView = sub as? KeelMenuView {
                    menuView.onSelectItem = { [weak self] itemId in
                        guard let self else { return }
                        if !self.invokeContextMenuItem(id: itemId) {
                            let matchedSpec = self.store.overlays.contextMenu?.items.first(where: { $0.id == itemId })
                            self.store.presentContextMenu(nil)
                            if let cmdId = matchedSpec?.commandId {
                                Task { @MainActor in
                                    _ = await self.store.dispatchCommand(cmdId)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func resolvedAnchorRect(from stored: OverlayAnchorRect?, in host: NSView) -> CGRect? {
        guard let stored, stored.width > 0, stored.height > 0 else { return nil }
        return CGRect(x: stored.x, y: stored.y, width: stored.width, height: stored.height)
    }
}

@MainActor
private final class PortfolioSurfaceView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?

    init(accessibilityTitle: String, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(accessibilityTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}
