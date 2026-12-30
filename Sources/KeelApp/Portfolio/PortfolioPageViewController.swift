import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// `Portfolio` page view controller (`⌘1`, default launch page; `PLAN.md` A02, `FEATURE-SPEC.md` §2, `Q-Peek.src.html`).
///
/// Coordinates:
/// - `AccountSummaryView` (6 hero tiles, 25%/10% cushion bar, 3-minute `asOf` stamp, 7 collapsible detail figures)
/// - `MarginOutlookPopover` (`320 pt` Liquid Glass popover anchored below `Excess liquidity` or `Buying power`)
/// - `WhatIfStressView` (`−20%..+20%` beta-weighted & Black-Scholes P&L stress curve + top contributors + margin after)
/// - `PortfolioTableView` (`Positions`, `Orders`, `Filled`, `Cancelled` `NSTableView`s with `> 4 pt` column drag, `<= 640 pt` resize, hover row freeze, cell pencil-edit, two-step `Cancel All`)
/// - `PortfolioGalleryView` (4-tab multi-column tile gallery with day sparklines, level strips, and Finder-order keyboard walk)
/// - `ColumnChooserPopover` (`600 pt` two-column chooser with `KeelReorderController` drag + `⌥↑`/`⌥↓`)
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
            messageView.theme = theme
            tools.theme = theme
            marginOutlookPopover.theme = theme
            columnChooserPopover.theme = theme
            modifyOrderPopover.theme = theme
        }
    }

    public private(set) var viewModel: PortfolioViewModel

    public let accountSummaryView: AccountSummaryView
    public let whatIfStressView: WhatIfStressView
    public let tableView: PortfolioTableView
    public let galleryView: PortfolioGalleryView
    /// List or gallery, and the eye (A60).
    let tools: PortfolioPageTools
    var mainView: NSView { !messageView.isHidden ? messageView.tabBar : galleryView.isHidden ? tableView.activeNSTableView : galleryView }
    public let marginOutlookPopover: MarginOutlookPopover
    public let columnChooserPopover: ColumnChooserPopover
    public let modifyOrderPopover: ModifyOrderPopover

    /// The sentence of the tabs on an earlier day (A42), and before a connection (G05).
    let messageView: PortfolioMessageView

    private let surfaceView: PortfolioSurfaceView
    private let headerScrollView: KeelScrollView
    private let headerDocumentView: KeelFlippedView
    private var wasWhatIfOpen: Bool = false
    private var observerToken: UUID?
    private var isSyncingStore: Bool = false
    private var marginOutlookTileId: AccountFigureId = .excessLiquidity

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme

        let initialVM = store.portfolioViewModelImmediate()
        self.viewModel = initialVM
        let loc = store.localizer

        self.accountSummaryView = AccountSummaryView(
            viewModel: initialVM.accountHeader,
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
            theme: theme,
            clock: store.clock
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
        self.messageView = PortfolioMessageView(theme: theme)
        self.tools = PortfolioPageTools(store: store, theme: theme)
        self.surfaceView = PortfolioSurfaceView(accessibilityTitle: loc.string("page.portfolio"), theme: theme)
        self.headerScrollView = KeelScrollView()
        self.headerDocumentView = KeelFlippedView()

        super.init(nibName: nil, bundle: nil)

        headerScrollView.drawsBackground = false
        headerScrollView.borderType = .noBorder
        headerScrollView.hasVerticalScroller = true
        headerScrollView.hasHorizontalScroller = false
        headerScrollView.autohidesScrollers = true
        headerScrollView.documentView = headerDocumentView
        headerDocumentView.addSubview(accountSummaryView)
        headerDocumentView.addSubview(whatIfStressView)
        surfaceView.addSubview(headerScrollView)
        surfaceView.addSubview(tableView)
        surfaceView.addSubview(galleryView)
        surfaceView.addSubview(messageView)
        messageView.onSelectTab = { [store] in store.selectPortfolioTab($0) }
        tableView.onToolsBarYChanged = { [weak self] in self?.placeTools() }
        galleryView.onToolsBarYChanged = { [weak self] in self?.placeTools() }
        messageView.onToolsBarYChanged = { [weak self] in self?.placeTools() }
        surfaceView.addSubview(tools)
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = surfaceView
    }

    // MARK: - Store Synchronization

    public func syncFromStore() {
        guard !isSyncingStore else { return }
        isSyncingStore = true
        defer { isSyncingStore = false }

        let loc = store.localizer
        let previousVM = viewModel
        let nextVM = store.portfolioViewModelImmediate()
        viewModel = nextVM

        let pageLabel = loc.string("page.portfolio")
        if surfaceView.accessibilityLabel() != pageLabel { surfaceView.setAccessibilityLabel(pageLabel) }
        accountSummaryView.summaryAccessibilityLabel = loc.string("account.a11ySummary")
        offerCardOfToday(loc.string("cards.day.button"))
        accountSummaryView.viewModel = nextVM.accountHeader

        let whatIfHidden = !nextVM.accountHeader.whatIf.isOpen
        let wasWhatIfHidden = whatIfStressView.isHidden
        if wasWhatIfHidden != whatIfHidden { whatIfStressView.isHidden = whatIfHidden }
        if nextVM.accountHeader.whatIf.isOpen {
            whatIfStressView.localizer = loc
            whatIfStressView.viewModel = nextVM.accountHeader.whatIf
        }

        let hasMessage = messageView.sync(nextVM, localizer: loc)
        let wasAccountHidden = accountSummaryView.isHidden
        if accountSummaryView.isHidden != !nextVM.isAccountKnown { accountSummaryView.isHidden = !nextVM.isAccountKnown }
        tools.syncFromStore(isAccountKnown: nextVM.isAccountKnown)
        let tableHidden = hasMessage || nextVM.displayMode == .gallery
        let galleryHidden = hasMessage || nextVM.displayMode != .gallery
        let modeChanged = tableView.isHidden != tableHidden || galleryView.isHidden != galleryHidden
        tableView.hide(tableHidden)
        galleryView.hide(galleryHidden)
        if hasMessage {
            // The other two keep what they showed last, but never what an account had that is gone after Reset Keel.
            if nextVM.isNotConnectedYet {
                galleryView.portfolioViewModel = nextVM
                tableView.portfolioViewModel = nextVM
            }
        } else if nextVM.displayMode == .gallery {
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
        let pageW = surfaceView.bounds.width
        let summaryHeightChanged = !accountSummaryView.isHidden && pageW > 0
            && abs(accountSummaryView.preferredHeight(forWidth: pageW) - accountSummaryView.frame.height) > 0.5
        let whatIfHeightChanged = !whatIfHidden && pageW > 0
            && abs(whatIfStressView.preferredHeight(forWidth: Self.whatIfWidth(inPage: pageW)) - whatIfStressView.frame.height) > 0.5
        let hasMenuOrPopover = store.overlays.popover != nil
            || store.overlays.contextMenu != nil
            || store.overlays.openMenuId != nil
        tableView.isOverlayMenuOrPopoverOpen = hasMenuOrPopover
        let toolsRoomChanged = tableView.roomForTools != tools.room || tableView.toolsWidth != tools.toolsWidth
        let structureChanged = wasWhatIfHidden != whatIfHidden
            || wasAccountHidden != accountSummaryView.isHidden
            || summaryHeightChanged
            || whatIfHeightChanged
            || toolsRoomChanged
            || modeChanged
            || hasMessage
            || previousVM.accountHeader.isDetailsExpanded != nextVM.accountHeader.isDetailsExpanded
            || previousVM.accountHeader.whatIf.isOpen != nextVM.accountHeader.whatIf.isOpen
            || previousVM.accountHeader.marginOutlook.isOpen != nextVM.accountHeader.marginOutlook.isOpen
            || previousVM.columnChooser != nextVM.columnChooser
            || previousVM.modifyPopover.isOpen != nextVM.modifyPopover.isOpen
            || previousVM.activeTab != nextVM.activeTab
            || nextVM.accountHeader.marginOutlook.isOpen
            || nextVM.modifyPopover.isOpen
        if structureChanged {
            surfaceView.needsLayout = true
            surfaceView.needsDisplay = true
            // The new height of the head at once, not one frame later (A150).
            if surfaceView.bounds.width > 0, surfaceView.bounds.height > 0,
               summaryHeightChanged || wasAccountHidden != accountSummaryView.isHidden || nextVM.accountHeader.whatIf.isOpen != wasWhatIfOpen {
                layoutPortfolioSurface()
            }
        }
    }

    /// Unregisters the store observer on teardown.
    public func stop() {
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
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

    /// Presents the rich row context menu for a held `Position` at `rootPoint` in the window/workspace root container.
    @discardableResult
    public func presentContextMenuForPosition(id positionId: String, atRootPoint rootPoint: CGPoint) -> Bool {
        store.setSelection(.position(id: positionId))
        syncFromStore()
        guard let position = store.effectivePositions.first(where: { $0.id == positionId }) else { return false }
        let menu = PortfolioItemMenu(items: tableView.contextMenu(forPositionId: positionId), symbol: position.contract.symbol, target: .position(positionId))
        guard !menu.items.isEmpty else { return false }
        let host = resolveOverlayHostView()
        let ptInTable = tableView.convert(rootPoint, from: host)
        present(menu, at: ptInTable, in: tableView)
        return true
    }

    /// Presents the rich row context menu for a working `Order` at `rootPoint` in the window/workspace root container.
    @discardableResult
    public func presentContextMenuForOrder(id orderId: String, atRootPoint rootPoint: CGPoint) -> Bool {
        store.setSelection(.order(id: orderId))
        syncFromStore()
        guard let order = store.effectiveOpenOrders.first(where: { $0.id == orderId }) else { return false }
        let menu = PortfolioItemMenu(items: tableView.contextMenu(forWorkingOrderId: orderId), symbol: order.contract.symbol, target: .workingOrder(orderId))
        guard !menu.items.isEmpty else { return false }
        let host = resolveOverlayHostView()
        let ptInTable = tableView.convert(rootPoint, from: host)
        present(menu, at: ptInTable, in: tableView)
        return true
    }

    // MARK: - Callback Wiring

    private func wireCallbacks() {
        // 1. AccountSummaryView
        accountSummaryView.onToggleMarginOutlook = { [weak self] tileId, rectInSummary in
            guard let self else { return }
            self.marginOutlookTileId = tileId
            let anchor = self.makeOverlayAnchor(from: rectInSummary, in: self.accountSummaryView)
            self.store.toggleMarginOutlookPopover(anchor: anchor)
        }
        accountSummaryView.onToggleDetailsExpanded = { [weak self] expanded in
            self?.store.setAccountDetailsExpanded(expanded)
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
        tableView.onClearOrderSymbolFilter = { [weak self] in
            self?.store.setPortfolioOrderSymbolFilter(nil)
        }
        tableView.onToggleColumnsPopover = { [weak self] rectInTable in
            guard let self else { return }
            let anchor = self.makeOverlayAnchor(from: rectInTable, in: self.tableView)
            self.store.togglePortfolioColumnChooser(anchor: anchor)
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
        tableView.onCommitColumnWidths = { [weak self] col, widths, displayedWidth, leavesRoom in
            guard let self, let staged = self.store.stagePortfolioColumnWidths(widths, leavesRoom: leavesRoom) else { return }
            Task { @MainActor in
                await self.store.persistPortfolioColumnWidths(
                    column: col,
                    previousLayout: staged.previous,
                    nextLayout: staged.next,
                    displayedWidth: displayedWidth
                )
            }
        }
        tableView.onSortColumn = { [weak self] col in
            self?.store.togglePortfolioSort(column: col)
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
            self.store.keyAnswers.answer {
                self.store.setDisplayMode(.list, for: .trade)
                await self.store.selectSymbol(
                    sym,
                    page: .trade,
                    tradeSubView: openChain ? .optionChain : .chart
                )
            }
        }
        tableView.onWalkToWorkspaceItem = { [weak self] selection in self?.store.walkPortfolioList(to: selection) }
        tableView.onStepMultiSelection = { [weak self] step in self?.store.stepMultiSelectedPositions(direction: step) ?? false }
        tableView.isPreviewOpen = { [weak self] in self?.store.overlays.isPeekOpen ?? false }
        galleryView.isPreviewOpen = { [weak self] in self?.store.overlays.isPeekOpen ?? false }
        tableView.onQuickLookRequested = { [weak self] in
            self?.store.toggleQuickLook()
        }

        tableView.onPositionRowAction = { [weak self] pid, kind in
            self?.handlePositionAction(positionId: pid, kind: kind)
        }
        tableView.onJumpToSymbolOrders = { [weak self] sym, primaryOrderId in
            self?.showOrders(of: sym, selecting: primaryOrderId)
        }
        tableView.onOpenModifyOrderPopover = { [weak self] oid, rectInTable in
            guard let self else { return }
            let anchor = self.makeOverlayAnchor(from: rectInTable, in: self.tableView)
            _ = self.store.openModifyOrderPopover(orderId: oid, anchor: anchor)
        }
        tableView.onAskCancelOrder = { [weak self] oid in
            _ = self?.store.askCancelOrder(id: oid, mayRest: true)
        }
        tableView.onAskCancelAll = { [weak self] in _ = self?.store.askCancelAllOrders() }
        tableView.onReviewPendingOrderModification = { [weak self] oid in
            _ = self?.store.openModifyOrderReview(orderId: oid)
        }
        tableView.onDropPendingOrderModification = { [weak self] oid in
            guard let store = self?.store else { return }
            // A key that comes at once, such as ⌘Z, waits until it stands on the list for Undo.
            store.keyAnswers.answer { await store.discardChange(ofOrder: oid) }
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
        tableView.onReplayMoment = { [weak self] symbol, happenedAt in
            self?.replay(symbol, at: happenedAt)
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

        // Context Menu
        tableView.onRowMenu = { [weak self] menu, point in
            self?.present(menu, at: point, in: self?.tableView)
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
        galleryView.onClearOrderSymbolFilter = { [weak self] in
            self?.store.setPortfolioOrderSymbolFilter(nil)
        }
        galleryView.onSelectTile = { [weak self] tile in
            self?.store.setSelection(tile.selectionTarget)
        }
        galleryView.onActivateTile = { [weak self] tile in
            guard let self, !tile.underlyingSymbol.isEmpty else { return }
            let sym = tile.underlyingSymbol
            self.store.keyAnswers.answer {
                self.store.setDisplayMode(.list, for: .trade)
                await self.store.selectSymbol(sym, page: .trade, tradeSubView: .chart)
            }
        }
        galleryView.onSelectFillLine = { [weak self] fillId in
            self?.store.setSelection(.fill(id: fillId))
        }
        galleryView.onQuickLookRequested = { [weak self] in
            self?.store.toggleQuickLook()
        }
        galleryView.onItemMenu = { [weak self] menu, point in
            self?.present(menu, at: point, in: self?.galleryView)
        }
        galleryView.onWalkDirection = { [weak self] dir, cols in
            guard let self else { return }
            self.store.keyAnswers.answer {
                _ = await self.store.walkPortfolioGallery(direction: dir, columnsCount: cols)
            }
        }
    }

    /// The small button beside Day P&L. In a replay that figure is of another moment, and there is none.
    private func offerCardOfToday(_ title: String) {
        let button = accountSummaryView.makeCardButton
        if button.accessibilityTitle != title { (button.accessibilityTitle, button.toolTip) = (title, title) }
        let isOffered = !store.replayEngine.isReplaying
        guard isOffered != (accountSummaryView.onMakeCard != nil) else { return }
        accountSummaryView.onMakeCard = isOffered ? { [store] in store.cards.open(about: .today) } : nil
    }

    // MARK: - Position & Gallery Menu Action Execution

    private func handlePositionAction(positionId: String, kind: PortfolioTableView.PositionActionKind) {
        guard let pos = store.effectivePositions.first(where: { $0.id == positionId }) else { return }
        let isLong = pos.quantity >= 0
        let isOption = pos.contract.kind == .option

        switch kind {
        case .add:
            let side: OrderSide = isLong ? .buy : .sell
            _ = store.openPortfolioContractOrderTicket(contract: pos.contract, side: side, draftHandling: .keepDraft)
        case .reduce:
            let side: OrderSide = isLong ? .sell : .buy
            let qty = isOption ? 1 : max(1, min(100, abs(pos.quantity.wholeShares)))
            _ = store.openPortfolioContractOrderTicket(contract: pos.contract, side: side, draftHandling: .keepDraftOrSuggest(quantity: qty))
        case .close:
            // The contract of this row, never the shares or another option of the same underlying (A87).
            Task { @MainActor [store] in _ = await store.openClosingReview(contractId: pos.contract.id) }
        case .options:
            Task { @MainActor [weak self] in
                await self?.store.openOptionChain(of: pos.contract.symbol, at: pos.contract)
            }
        case .exercise:
            guard isOption, pos.quantity > 0 else { return }
            let gate = store.currentTradeGate(forSymbol: pos.contract.symbol)
            if gate.isAllowed {
                // A21: the review of the exercise is the sheet for it.
                Task { @MainActor [store] in await store.askToExercise(pos.contract, action: .exercise) }
            } else {
                _ = store.openPortfolioContractOrderTicket(contract: pos.contract, side: .buy, draftHandling: .keepDraft)
            }
        case .lapse:
            guard isOption, pos.quantity > 0 else { return }
            Task { @MainActor [store] in await store.askToExercise(pos.contract, action: .lapse) }
        case .addAlert:
            store.openAlertWindow(isOption ? .option(contractId: pos.contract.id) : .position(id: positionId))
        }
    }

    private func replay(_ symbol: String, at happenedAt: Date) {
        store.keyAnswers.answer { [store] in await store.replayMoment(of: symbol, at: happenedAt) }
    }

    private func showOrders(of symbol: String, selecting orderId: String?) {
        store.selectPortfolioTab(.orders, symbolFilter: symbol)
        if let orderId { store.setSelection(.order(id: orderId)) }
    }

    /// Beside the row or the tile that shows the order.
    private func modifyAnchorRect(forOrderId orderId: String, in host: NSView) -> CGRect? {
        viewModel.displayMode == .gallery
            ? galleryView.visibleTileRect(for: .order(id: orderId), in: host)
            : tableView.modifyAnchorRect(forOrderId: orderId, in: host)
    }

    private func present(_ menu: PortfolioItemMenu, at point: CGPoint, in sourceView: NSView?) {
        let items = menu.items.map { PortfolioTableView.PortfolioMenuActionItem(spec: $0, handler: handler(for: $0, in: menu)) }
        presentMenuActionItems(items, at: point, in: sourceView)
    }

    private func isMenuTargetPresent(_ target: PortfolioItemMenu.Target?) -> Bool {
        guard let target else { return true }
        switch target {
        case .position(let pid):
            return viewModel.positionsTab.rows.contains { $0.kind == .position && $0.positionId == pid }
                || viewModel.gallery.tiles.contains { $0.selectionTarget == .position(id: pid) }
        case .draft(let key):
            return viewModel.positionsTab.rows.contains { $0.kind == .draft && $0.draftKey == key }
        case .workingOrder(let oid):
            return viewModel.ordersTab.workingRows.contains { $0.orderId == oid }
                || viewModel.positionsTab.rows.contains {
                    $0.orderId == oid && ($0.kind == .loneWorkingOrder || $0.kind == .orderSentenceSubrow)
                }
                || viewModel.gallery.tiles.contains { $0.selectionTarget == .order(id: oid) }
        case .doneToday(let kind, let eid):
            return viewModel.ordersTab.doneTodayRows.contains { $0.kind == kind && $0.entityId == eid }
        case .fill(let eid):
            return viewModel.filledTab.daySections.contains { $0.rows.contains { $0.executionId == eid } }
                || viewModel.gallery.tiles.contains { $0.selectionTarget == .fill(id: eid) }
        case .cancelledOrder(let oid):
            return viewModel.cancelledTab.rows.contains { $0.orderId == oid }
                || viewModel.gallery.tiles.contains { $0.selectionTarget == .cancelledOrder(id: oid) }
        }
    }

    private func workspaceSelection(for target: PortfolioItemMenu.Target) -> WorkspaceSelection? {
        switch target {
        case .position(let pid): return .position(id: pid)
        case .workingOrder(let oid): return .order(id: oid)
        case .doneToday(let kind, let eid):
            return kind == .fill ? .fill(id: eid) : .cancelledOrder(id: eid)
        case .fill(let eid): return .fill(id: eid)
        case .cancelledOrder(let oid): return .cancelledOrder(id: oid)
        case .draft: return nil
        }
    }

    /// What an item of a row's or a tile's menu does: the part of its id before the first dash is the action, the rest is the thing.
    func handler(for item: ContextMenuItemSpec, in menu: PortfolioItemMenu) -> (@MainActor () -> Void)? {
        let parts = TradeMenuSpecCodec.actionIdentifier(from: item.id).split(separator: "-", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        let id = parts[1], symbol = menu.symbol, target = menu.target
        func guarded(_ run: @escaping @MainActor (PortfolioPageViewController) -> Void) -> @MainActor () -> Void {
            { [weak self] in
                guard let self, self.isMenuTargetPresent(target) else { return }
                run(self)
            }
        }
        func position(_ kind: PortfolioTableView.PositionActionKind) -> @MainActor () -> Void {
            guarded { $0.handlePositionAction(positionId: id, kind: kind) }
        }
        switch parts[0] {
        case "ql":
            return guarded { page in
                if let target, let sel = page.workspaceSelection(for: target), page.store.selection != sel {
                    page.store.setSelection(sel)
                }
                page.store.toggleQuickLook()
            }
        case "add": return position(.add)
        case "reduce": return position(.reduce)
        case "close": return position(.close)
        case "exercise": return position(.exercise)
        case "lapse": return position(.lapse)
        case "chain": return position(.options)
        case "alert":
            return guarded { page in
                if page.store.effectivePositions.contains(where: { $0.id == id }) {
                    page.handlePositionAction(positionId: id, kind: .addAlert)
                } else {
                    page.store.openAlertWindow(forOrder: id)
                }
            }
        case "card":
            return guarded { page in
                if page.store.livePositions.contains(where: { $0.id == id }) {
                    page.store.cards.open(about: .position(id))
                } else {
                    page.store.cards.openForFill(id)
                }
            }
        case "chart":
            return guarded { page in
                page.store.keyAnswers.answer {
                    page.store.setDisplayMode(.list, for: .trade)
                    await page.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
                }
            }
        case "orders":
            return guarded { page in
                let row = page.viewModel.positionsTab.rows.first { $0.kind == .position && $0.positionId == id }
                page.showOrders(of: symbol, selecting: row?.primaryWorkingOrderId)
            }
        case "filter":
            return guarded { $0.showOrders(of: symbol, selecting: id) }
        case "mod":
            return guarded { page in
                let host = page.resolveOverlayHostView()
                let anchor = page.modifyAnchorRect(forOrderId: id, in: host).map { page.makeOverlayAnchor(from: $0, in: host) }
                _ = page.store.openModifyOrderPopover(orderId: id, anchor: anchor)
            }
        case "cancel":
            return guarded { _ = $0.store.askCancelOrder(id: id, mayRest: menu.mayCancelUnasked) }
        case "replay":
            guard let happenedAt = menu.happenedAt else { return nil }
            return guarded { $0.replay(symbol, at: happenedAt) }
        case "again":
            return guarded { page in
                guard let order = page.store.endedOrder(id: id) else { return }
                Task { @MainActor in await page.store.openOrderTicket(correcting: order) }
            }
        case "clear":
            return guarded { $0.store.clearRejectedOrder(id: id) }
        case "resume":
            return guarded { _ = $0.store.resumeParkedDraft(key: id) }
        case "discard":
            return guarded { page in
                let store = page.store
                Task { @MainActor in _ = await store.discardOrderDraft(key: id) }
            }
        default: return nil
        }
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
        store.presentContextMenu(
            ContextMenuOverlay(
                x: Double(rootPoint.x),
                y: Double(rootPoint.y),
                items: specs
            ),
            onSelect: { [weak store, handlers] spec in
                guard let store, let handler = handlers[spec.id] else { return false }
                store.presentContextMenu(nil)
                handler()
                return true
            }
        )
    }

    // MARK: - Surface & Root-Overlay Layout

    /// The panel What If, 14 points from both edges of the page.
    private static func whatIfWidth(inPage width: CGFloat) -> CGFloat { max(240, width - 28) }

    private func layoutPortfolioSurface() {
        let bounds = surfaceView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        var upperHeight: CGFloat = 0
        let summaryH = viewModel.isAccountKnown ? accountSummaryView.preferredHeight(forWidth: bounds.width) : 0
        accountSummaryView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: summaryH)
        upperHeight += summaryH

        let isWhatIfOpen = viewModel.accountHeader.whatIf.isOpen
        if isWhatIfOpen {
            whatIfStressView.isHidden = false
            let wiW = Self.whatIfWidth(inPage: bounds.width)
            let wiH = whatIfStressView.preferredHeight(forWidth: wiW)
            whatIfStressView.frame = CGRect(
                x: 14,
                y: upperHeight + 4,
                width: wiW,
                height: wiH
            )
            whatIfStressView.layoutSubtreeIfNeeded()
            upperHeight += wiH + 4 // the panel ends at the line above the tabs
        } else {
            whatIfStressView.isHidden = true
        }

        // In short narrow windows (e.g. 960x600 beside docked Preview), cap the upper header+WhatIf scroll band so
        // the positions table always keeps tabs, column header, and at least two full rows in sight.
        let minTableRoom: CGFloat = isWhatIfOpen ? min(176, floor(bounds.height * 0.45)) : 80
        let shownUpperH: CGFloat = isWhatIfOpen
            ? min(upperHeight, max(140, bounds.height - minTableRoom - 1))
            : upperHeight
        headerScrollView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: shownUpperH)
        headerDocumentView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(shownUpperH, upperHeight))
        if isWhatIfOpen && !wasWhatIfOpen && upperHeight > shownUpperH {
            whatIfStressView.scrollToVisible(CGRect(x: 0, y: 0, width: whatIfStressView.bounds.width, height: min(whatIfStressView.bounds.height, shownUpperH)))
        } else if !isWhatIfOpen {
            headerScrollView.contentView.scroll(to: .zero)
        }
        wasWhatIfOpen = isWhatIfOpen

        var yCursor: CGFloat = shownUpperH
        // A hairline closes the figures of the account.
        surfaceView.lineTop = viewModel.isAccountKnown ? yCursor : nil
        yCursor += 1
        let contentRect = CGRect(
            x: 0,
            y: yCursor,
            width: bounds.width,
            height: max(80, bounds.height - yCursor)
        )
        tableView.roomForTools = tools.room
        tableView.toolsWidth = tools.toolsWidth
        galleryView.roomForTools = tools.room
        messageView.roomForTools = tools.room
        tableView.frame = contentRect
        galleryView.frame = contentRect
        messageView.frame = contentRect
        tableView.layoutSubtreeIfNeeded()
        galleryView.layoutSubtreeIfNeeded()
        messageView.layoutSubtreeIfNeeded()
        placeTools()
        accountSummaryView.layoutSubtreeIfNeeded()

        syncPopoverAndMenuOverlays()
    }

    private func placeTools() {
        let bounds = surfaceView.bounds
        guard bounds.width > 0 else { return }
        let activeBarY: CGFloat
        let activeRightInset: CGFloat
        if !messageView.isHidden {
            activeBarY = messageView.toolsBarY
            activeRightInset = 24
        } else if !galleryView.isHidden {
            activeBarY = galleryView.toolsBarY
            activeRightInset = 24
        } else {
            activeBarY = tableView.toolsBarY
            activeRightInset = tableView.toolsRightInset
        }
        tools.place(endingAt: bounds.width - activeRightInset, y: tableView.frame.minY + activeBarY)
    }

    public static func overlayHostView(for view: NSView, windowContentView: NSView? = nil) -> NSView {
        if let windowContentView, view.isDescendant(of: windowContentView) {
            return windowContentView
        }
        return PageOverlaySupport.rootView(of: view)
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
                accountSummaryView.layoutSubtreeIfNeeded()
                let liveTile = (accountSummaryView.tileFrame(for: marginOutlookTileId)
                    ?? accountSummaryView.tileFrame(for: .excessLiquidity))
                    .map { host.convert($0, from: accountSummaryView) }
                let anchor = liveTile.flatMap { $0.isEmpty ? nil : $0 }
                    ?? resolvedAnchorRect(from: pop?.anchor, in: host)
                    ?? CGRect(x: 920, y: 100, width: 140, height: 64)
                _ = marginOutlookPopover.place(at: anchor, within: hostBounds)
            } else if isColumnsPop {
                // It opens without the word that was looked for the last time.
                if columnChooserPopover.superview == nil { columnChooserPopover.searchText = "" }
                attach(columnChooserPopover)
                tableView.layoutSubtreeIfNeeded()
                // Where the button stands now: a note above the table that goes away moves it (A123).
                let button = tableView.columnsButtonAnchorRect(in: host)
                let anchor = button.isEmpty ? resolvedAnchorRect(from: pop?.anchor, in: host) ?? button : button
                _ = columnChooserPopover.place(at: anchor, within: hostBounds)
            } else if isModifyPop {
                attach(modifyOrderPopover)
                tableView.layoutSubtreeIfNeeded()
                galleryView.layoutSubtreeIfNeeded()
                let targetOid = pop?.argument ?? viewModel.modifyPopover.orderId ?? ""
                let liveModify = modifyAnchorRect(forOrderId: targetOid, in: host)
                let anchor = liveModify.flatMap { $0.isEmpty ? nil : $0 }
                    ?? resolvedAnchorRect(from: pop?.anchor, in: host)
                    ?? CGRect(x: hostBounds.width - 200, y: 260, width: 64, height: 22)
                _ = modifyOrderPopover.place(at: anchor, within: hostBounds)
            }
        }
    }

    private func resolvedAnchorRect(from stored: OverlayAnchorRect?, in host: NSView) -> CGRect? {
        guard let stored, stored.width > 0, stored.height > 0 else { return nil }
        return CGRect(x: stored.x, y: stored.y, width: stored.width, height: stored.height)
    }
}

@MainActor
private final class PortfolioSurfaceView: KeelGroundView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?
    /// Where the line between the figures of the account and the tabs stands.
    var lineTop: CGFloat? {
        didSet { if oldValue != lineTop { needsDisplay = true } }
    }

    init(accessibilityTitle: String, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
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

    override var ground: NSColor { theme.background }

    override var lines: [KeelGroundLine] {
        lineTop.map { [KeelGroundLine(CGRect(x: 14, y: $0, width: max(0, bounds.width - 28), height: 1), theme.line)] } ?? []
    }
}
