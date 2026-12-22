import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelUI

/// `Trade › Option Chain` & Multi-Leg Strategy Builder view controller (`⌘O`; `PLAN.md` A07 & "Working at the same time",
/// `FEATURE-SPEC.md` §6, `options.html` / `options.css` / `options.js`).
///
/// Coordinates:
/// - Underlying quote, `Buy Shares` / `Sell Shares`, IV / IV rank (`56 × 6 pt` bar) / HV / expected move / volume / `Greeks: IB model`
/// - `OptionExpiryStripView` (`←` / `→` stepping, DTE, `±$` expected move, earnings badge)
/// - `Calls | <expiryLine> | Puts | Columns` group header & `OptionColumnChooserPopover` (`220 pt` glass popover)
/// - `OptionChainTableView` (ITM shading, dashed `±1σ` lines & yellow strike bars, spot `Buy 100 sh` / `Sell 100 sh` row,
///   held `+5`/`−2P`, working `W`, and `Adj` tags, Ask/Bid leg badges, right-click contract menu, single-leg Option Ticket & `Exercise Option` review)
/// - Right-split `340 pt` `StrategyBuilderView` + `StrategyPayoffCanvasView` handing off combinations to Order Window Combo Review
@MainActor
public final class OptionChainViewController: NSViewController {
    public static let splitWidthThreshold: CGFloat = 980

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            surfaceView.theme = theme
            headerView.theme = theme
            groupBarView.theme = theme
            expiryStripView.theme = theme
            chainTableView.theme = theme
            columnChooserPopover.theme = theme
            strategyBuilderView.theme = theme
            indexEmptyStateView.theme = theme
            statusMessageView.theme = theme
        }
    }

    public private(set) var viewModel: OptionChainViewModel

    public let expiryStripView: OptionExpiryStripView
    public let chainTableView: OptionChainTableView
    public let columnChooserPopover: OptionColumnChooserPopover
    public let strategyBuilderView: StrategyBuilderView

    private let surfaceView: OptionChainSurfaceView
    private let headerView: OptionUnderlyingHeaderView
    private let groupBarView: OptionGroupBarView
    private let indexEmptyStateView: KeelEmptyStateView
    private let statusMessageView: OptionStatusMessageView

    private var observerToken: UUID?
    private var isSyncingStore = false
    private var activeLoadKey: String?
    private var activePreviewKey: String?
    private var chainLoadTask: Task<Void, Never>?
    private var comboPreviewTask: Task<Void, Never>?
    private var activeContractMenuState: (strike: Double, right: OptionRight, items: [OptionContractMenuItem])?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme

        let initialEnv = Self.makeEnvironment(from: store)
        let initialVM = OptionChainViewModel(environment: initialEnv)
        self.viewModel = initialVM
        let loc = store.localizer

        self.surfaceView = OptionChainSurfaceView(accessibilityTitle: loc.string("trade.options"), theme: theme)
        self.headerView = OptionUnderlyingHeaderView(
            header: initialVM.header,
            isTradable: initialEnv.underlying.isTradable,
            isFrozen: initialEnv.frozenSince != nil,
            isLiveChain: initialVM.phase == .chain,
            buySharesHelp: loc.format("options.ui.buySharesHelp", initialEnv.underlying.symbol),
            sellSharesHelp: loc.format("options.ui.sellSharesHelp", initialEnv.underlying.symbol),
            theme: theme
        )
        self.expiryStripView = OptionExpiryStripView(
            strip: initialVM.expiryStrip(width: 835),
            earningsBadgeText: loc.string("options.ui.earningsBadge"),
            earlierExpiriesHelp: loc.string("options.ui.earlierExpiries"),
            laterExpiriesHelp: loc.string("options.ui.laterExpiries"),
            theme: theme
        )
        self.groupBarView = OptionGroupBarView(
            callsTitle: loc.string("options.ui.calls"),
            expiryLine: initialVM.expiryLine ?? "",
            putsTitle: loc.string("options.ui.puts"),
            columnsTitle: loc.string("options.ui.columns"),
            columnsHelp: loc.string("options.ui.columnsHelp"),
            theme: theme
        )
        self.chainTableView = OptionChainTableView(
            columnHeads: initialVM.columnHeads(width: 835),
            rows: initialVM.rows(width: 835),
            theme: theme
        )
        self.columnChooserPopover = OptionColumnChooserPopover(
            title: loc.string("options.ui.columns"),
            choices: initialVM.columnChoices,
            droppedColumnsText: initialVM.droppedColumnsText(width: 835),
            theme: theme
        )
        self.strategyBuilderView = StrategyBuilderView(
            builder: initialVM.builder,
            localizer: loc,
            undoButtonTitle: store.phraseBook.undo,
            dismissAccessibilityLabel: store.accessibilityLabels.dismissButtonLabel(),
            theme: theme
        )
        self.indexEmptyStateView = KeelEmptyStateView(
            symbolName: nil,
            title: loc.string("options.ui.noOptionChain"),
            subtitle: "",
            actionTitle: nil,
            theme: theme
        )
        self.statusMessageView = OptionStatusMessageView(text: "", theme: theme)

        super.init(nibName: nil, bundle: nil)

        surfaceView.addSubview(headerView)
        surfaceView.addSubview(expiryStripView)
        surfaceView.addSubview(groupBarView)
        surfaceView.addSubview(chainTableView)
        surfaceView.addSubview(indexEmptyStateView)
        surfaceView.addSubview(statusMessageView)
        surfaceView.addSubview(strategyBuilderView)
        surfaceView.onLayout = { [weak self] in
            self?.layoutOptionsSurface()
        }

        wireCallbacks()
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store, !store.isLocked else { return false }
            return store.navigation.page == .trade && store.navigation.tradeSubView == .optionChain
        }) { [weak self] in
            self?.syncFromStore()
        }
        syncViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = surfaceView
    }

    /// Cancels in-flight option chain and combo preview tasks and unregisters the store observer on teardown.
    public func stop() {
        chainLoadTask?.cancel()
        chainLoadTask = nil
        comboPreviewTask?.cancel()
        comboPreviewTask = nil
        activeLoadKey = nil
        activePreviewKey = nil
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
        }
    }

    // MARK: - Store & Broker Chain Synchronization

    private static func makeEnvironment(from store: KeelStore) -> OptionChainEnvironment {
        let sym = store.navigation.activeSymbol
        let contract = store.equityOrIndexContract(forSymbol: sym)
            ?? CanonicalMarket.contract(for: "NVDA")
            ?? (try? Contract.stock("NVDA", name: "NVIDIA Corporation"))
        if let contract, let env = store.optionChainEnvironment(for: contract) {
            return env
        }
        let fallbackContract = contract ?? Contract.fallbackNVDA
        let fallbackAccount = store.liveAccount ?? CanonicalMarket.accountFigures()
        return OptionChainEnvironment(
            underlying: fallbackContract,
            quote: store.quote(for: fallbackContract),
            expirations: store.trading.expirations[fallbackContract.symbol] ?? [],
            chains: store.trading.chains[fallbackContract.symbol] ?? [:],
            positions: store.effectivePositions,
            workingOrders: store.effectiveOpenOrders,
            account: fallbackAccount,
            gate: store.currentTradeGate(forSymbol: fallbackContract.symbol),
            isReplaying: store.replayEngine.isReplaying,
            frozenSince: store.connectionState.isConnected ? nil : store.lastDisconnectedAt,
            serverVersion: store.gatewayInfo?.serverVersion,
            now: store.clock.now,
            settings: store.settings,
            localizer: store.localizer
        )
    }

    public func syncFromStore() {
        guard !isSyncingStore else { return }
        isSyncingStore = true
        defer { isSyncingStore = false }

        let env = Self.makeEnvironment(from: store)
        viewModel.receive(env)
        syncViews()

        if store.isStarted,
           store.navigation.page == .trade,
           store.navigation.tradeSubView == .optionChain {
            scheduleChainLoadIfNeeded()
            scheduleComboPreviewIfNeeded()
        }
    }

    /// Loads option expirations and the selected (plus any leg-referenced) expiration chain from `KeelStore`'s broker.
    public func ensureChainLoaded() async {
        guard !Task.isCancelled, store.isStarted else { return }
        guard let contract = store.equityOrIndexContract(forSymbol: store.navigation.activeSymbol) else {
            syncFromStore()
            return
        }
        guard contract.isTradable else {
            syncFromStore()
            return
        }

        if store.trading.expirations[contract.symbol] == nil {
            await store.loadFacts(for: contract)
            guard !Task.isCancelled, store.isStarted else { return }
            _ = await store.loadOptionExpirations(for: contract)
            guard !Task.isCancelled, store.isStarted else { return }
        }

        if let env = store.optionChainEnvironment(for: contract) {
            viewModel.receive(env)
        }

        var guardCount = 0
        while let missingId = viewModel.missingExpiryId, guardCount < 4 {
            guard !Task.isCancelled, store.isStarted else { return }
            guardCount += 1
            let ok = await store.loadOptionChain(for: contract, expiryId: missingId)
            guard !Task.isCancelled, store.isStarted else { return }
            if let env = store.optionChainEnvironment(for: contract) {
                viewModel.receive(env)
            }
            if !ok || viewModel.missingExpiryId == missingId {
                break
            }
        }

        let legExpiryIds = Set(viewModel.builder.legs.compactMap(\.expiryId))
        for legExp in legExpiryIds where store.trading.chains[contract.symbol]?[legExp] == nil {
            guard !Task.isCancelled, store.isStarted else { return }
            if await store.loadOptionChain(for: contract, expiryId: legExp),
               !Task.isCancelled,
               store.isStarted,
               let env = store.optionChainEnvironment(for: contract) {
                viewModel.receive(env)
            }
        }

        guard !Task.isCancelled, store.isStarted else { return }
        await refreshComboPreviewIfNeeded()
        guard !Task.isCancelled, store.isStarted else { return }
        syncViews()
    }

    private func scheduleChainLoadIfNeeded() {
        guard store.isStarted else { return }
        let env = viewModel.environment
        guard env.underlying.isTradable else { return }
        let needsExpiries = env.expirations.isEmpty
        let missingExp = viewModel.missingExpiryId
        guard needsExpiries || missingExp != nil else { return }

        let loadKey = "\(env.underlying.symbol):\(missingExp ?? "expiries")"
        guard activeLoadKey != loadKey else { return }
        chainLoadTask?.cancel()
        activeLoadKey = loadKey
        chainLoadTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.store.isStarted else { return }
            defer {
                if self.activeLoadKey == loadKey {
                    self.activeLoadKey = nil
                }
            }
            await self.ensureChainLoaded()
        }
    }

    private func scheduleComboPreviewIfNeeded() {
        guard store.isStarted, let subject = viewModel.builder.previewSubject else { return }
        let key = "\(subject.draft.contract.symbol):\(subject.legs.map { "\($0.mergeKey)=\($0.quantity)" }.joined(separator: ","))"
        guard activePreviewKey != key else { return }
        comboPreviewTask?.cancel()
        activePreviewKey = key
        comboPreviewTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.store.isStarted else { return }
            defer {
                if self.activePreviewKey == key {
                    self.activePreviewKey = nil
                }
            }
            await self.refreshComboPreviewIfNeeded()
            guard !Task.isCancelled, self.store.isStarted else { return }
            self.syncViews()
        }
    }

    private func refreshComboPreviewIfNeeded() async {
        guard !Task.isCancelled,
              store.isStarted,
              let subject = viewModel.builder.previewSubject,
              let ticketEnv = store.orderTicketEnvironment(for: subject.draft.contract) else {
            return
        }
        let reviewVM = OrderReviewViewModel.combination(subject, environment: ticketEnv)
        guard let request = reviewVM.previewRequest,
              let preview = try? await store.previewOrder(request),
              !Task.isCancelled,
              store.isStarted else {
            return
        }
        viewModel.builder.receive(preview: preview, for: subject)
    }

    // MARK: - Public Actions & Keyboard / Context Menu Drivers

    @discardableResult
    public func selectExpiry(_ id: String) async -> Bool {
        let changed = viewModel.chooseExpiry(id)
        viewModel.revealExpiry(width: Double(currentChainColumnWidth))
        syncViews()
        if changed {
            await ensureChainLoaded()
        }
        return changed
    }

    @discardableResult
    public func stepExpiry(by step: Int) async -> Bool {
        let changed = viewModel.stepExpiry(by: step)
        viewModel.revealExpiry(width: Double(currentChainColumnWidth))
        syncViews()
        if changed {
            await ensureChainLoaded()
        }
        return changed
    }

    @discardableResult
    public func clickOptionCell(strike: Double, right: OptionRight, side: OrderSide) -> Bool {
        let ok = viewModel.clickCell(strike: strike, right: right, side: side)
        if ok {
            syncViews()
            scheduleComboPreviewIfNeeded()
        }
        return ok
    }

    public func addStockLeg(_ side: OrderSide) {
        viewModel.addShares(side)
        syncViews()
        scheduleComboPreviewIfNeeded()
    }

    @discardableResult
    public func applyStrategyTemplate(_ templateId: StrategyTemplateId) async -> Bool {
        guard let note = viewModel.builder.apply(templateId) else { return false }
        let sym = viewModel.environment.underlying.symbol
        await store.record(note, symbol: sym) { [weak self] previousDraft in
            guard let self else { return }
            self.viewModel.builder.restore(previousDraft)
            self.syncViews()
        }
        await refreshComboPreviewIfNeeded()
        syncViews()
        return true
    }

    @discardableResult
    public func clearStrategy() async -> Bool {
        guard let note = viewModel.builder.clear() else { return false }
        let sym = viewModel.environment.underlying.symbol
        await store.record(note, symbol: sym) { [weak self] previousDraft in
            guard let self else { return }
            self.viewModel.builder.restore(previousDraft)
            self.syncViews()
        }
        syncViews()
        return true
    }

    @discardableResult
    public func openComboReviewFromBuilder() async -> Bool {
        viewModel.builder.commitNet()
        syncViews()
        guard let subject = viewModel.builder.reviewSubject else { return false }
        return await store.openComboReview(subject)
    }

    public func toggleColumnChooserPopover() {
        let anchorRect = groupBarView.columnsButtonAnchorRect(in: resolveOverlayHostView())
        store.togglePopover(
            OptionColumnChooserPopover.popoverId,
            anchor: OverlayAnchorRect(
                x: Double(anchorRect.origin.x),
                y: Double(anchorRect.origin.y),
                width: Double(anchorRect.width),
                height: Double(anchorRect.height)
            )
        )
    }

    /// Presents the contract context menu (`Buy…`, `Sell…`, `Buy 1…`, `Sell 1…`, `Remove From Strategy`, `Add Alert…`, `Exercise…`).
    @discardableResult
    public func presentContextMenuForContract(
        strike: Double,
        right: OptionRight,
        atRootPoint explicitRootPoint: CGPoint? = nil
    ) -> Bool {
        let items = viewModel.menu(strike: strike, right: right)
        guard !items.isEmpty else { return false }

        activeContractMenuState = (strike: strike, right: right, items: items)
        let host = resolveOverlayHostView()
        let resolvedPoint: CGPoint
        if let explicitRootPoint {
            resolvedPoint = explicitRootPoint
        } else if let cellR = chainTableView.cellFrame(strike: strike, right: right, column: .bid) {
            resolvedPoint = host.convert(CGPoint(x: cellR.maxX - 4, y: cellR.maxY - 2), from: chainTableView)
        } else {
            resolvedPoint = CGPoint(x: 640, y: 360)
        }

        var specs: [ContextMenuItemSpec] = []
        for item in items {
            if item.startsSection && !specs.isEmpty {
                specs.append(ContextMenuItemSpec(id: "sep-\(item.id)", title: "-"))
            }
            specs.append(
                ContextMenuItemSpec(
                    id: item.id,
                    title: item.title,
                    isEnabled: item.isEnabled,
                    disabledReason: item.disabledReason
                )
            )
        }

        store.presentContextMenu(
            ContextMenuOverlay(
                x: Double(resolvedPoint.x),
                y: Double(resolvedPoint.y),
                items: specs
            )
        )
        syncPopoverAndMenuOverlays()
        return true
    }

    /// Executes an item from the most recently presented contract context menu (`"buy"`, `"sell"`, `"addLong"`, `"addShort"`, `"remove"`, `"alert"`, `"exercise"`).
    @discardableResult
    public func invokeContractMenuItem(id: String) async -> Bool {
        guard let state = activeContractMenuState,
              let item = state.items.first(where: { $0.id == id }),
              item.isEnabled else {
            return false
        }
        store.presentContextMenu(nil)
        if let action = viewModel.choose(item, strike: state.strike, right: state.right) {
            await performChainAction(action)
        } else {
            syncViews()
            scheduleComboPreviewIfNeeded()
        }
        return true
    }

    private static func normalizedChainKeyEvent(_ event: KeyInputEvent) -> KeyInputEvent {
        if case .character(let ch) = event.key, ch.count == 1 {
            return KeyInputEvent(
                key: .character(ch.uppercased()),
                modifiers: event.modifiers,
                isEditingText: event.isEditingText,
                isCapsLockOn: event.isCapsLockOn,
                isTimelineFocused: event.isTimelineFocused
            )
        }
        return event
    }

    /// Routes keyboard events for the focused Option Chain (`←/→` expiry, `⌥←/⌥→` cell, `↑/↓` strike, `Return` stack leg, `B`/`S` single-leg Option Ticket).
    @discardableResult
    public func handleChainKey(_ event: KeyInputEvent) async -> OptionChainViewModel.KeyOutcome {
        if !viewModel.isFocused {
            viewModel.setFocused(true)
        }
        let prevExpiry = viewModel.expiryId
        let outcome = viewModel.handleKey(Self.normalizedChainKeyEvent(event))
        switch outcome {
        case .ignored:
            return .ignored
        case .handled:
            if viewModel.expiryId != prevExpiry {
                viewModel.revealExpiry(width: Double(currentChainColumnWidth))
                syncViews()
                await ensureChainLoaded()
            } else {
                syncViews()
                if let cursorStrike = viewModel.cursor?.strike {
                    chainTableView.scrollStrikeIntoView(cursorStrike)
                }
                scheduleComboPreviewIfNeeded()
            }
            return .handled
        case .perform(let action):
            syncViews()
            await performChainAction(action)
            return .perform(action)
        }
    }

    private func performChainAction(_ action: OptionChainAction) async {
        if let refusal = await store.perform(action) {
            let area = KeelStore.strategyNotes(viewModel.environment.underlying.symbol)
            await store.undoStack.postNote(in: area, text: refusal.text, kind: .warning)
            syncFromStore()
        } else {
            syncFromStore()
        }
    }

    // MARK: - Internal Callback Wiring & View Sync

    private func wireCallbacks() {
        headerView.onBuyShares = { [weak self] in
            guard let self, let action = self.viewModel.tradeShares(.buy) else { return }
            Task { @MainActor in
                await self.performChainAction(action)
            }
        }
        headerView.onSellShares = { [weak self] in
            guard let self, let action = self.viewModel.tradeShares(.sell) else { return }
            Task { @MainActor in
                await self.performChainAction(action)
            }
        }

        expiryStripView.onSelectExpiry = { [weak self] expId in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.selectExpiry(expId)
            }
        }
        expiryStripView.onScrollExpiries = { [weak self] step in
            guard let self else { return }
            self.viewModel.scrollExpiries(by: step, width: Double(self.currentChainColumnWidth))
            self.syncViews()
        }

        groupBarView.onToggleColumns = { [weak self] in
            self?.toggleColumnChooserPopover()
        }

        chainTableView.onClickOptionCell = { [weak self] strike, right, side in
            _ = self?.clickOptionCell(strike: strike, right: right, side: side)
        }
        chainTableView.onRightClickOptionCell = { [weak self] strike, right, ptInTable in
            guard let self else { return }
            let host = self.resolveOverlayHostView()
            let rootPt = host.convert(ptInTable, from: self.chainTableView)
            _ = self.presentContextMenuForContract(strike: strike, right: right, atRootPoint: rootPt)
        }
        chainTableView.onRightClickHeader = { [weak self] _ in
            self?.toggleColumnChooserPopover()
        }
        chainTableView.onAddStockLeg = { [weak self] side in
            self?.addStockLeg(side)
        }
        chainTableView.onFocusChanged = { [weak self] focused in
            guard let self, self.viewModel.isFocused != focused else { return }
            self.viewModel.setFocused(focused)
            self.syncViews()
        }
        chainTableView.onKeyInput = { [weak self] event in
            guard let self else { return false }
            if !self.viewModel.isFocused {
                self.viewModel.setFocused(true)
            }
            let prevExpiry = self.viewModel.expiryId
            let outcome = self.viewModel.handleKey(Self.normalizedChainKeyEvent(event))
            switch outcome {
            case .ignored:
                return false
            case .handled:
                let expChanged = (self.viewModel.expiryId != prevExpiry)
                if expChanged {
                    self.viewModel.revealExpiry(width: Double(self.currentChainColumnWidth))
                }
                self.syncViews()
                if !expChanged, let strike = self.viewModel.cursor?.strike {
                    self.chainTableView.scrollStrikeIntoView(strike)
                }
                if expChanged {
                    Task { @MainActor [weak self] in await self?.ensureChainLoaded() }
                } else {
                    self.scheduleComboPreviewIfNeeded()
                }
                return true
            case .perform(let action):
                self.syncViews()
                Task { @MainActor [weak self] in await self?.performChainAction(action) }
                return true
            }
        }

        columnChooserPopover.onToggleColumn = { [weak self] col in
            guard let self else { return }
            if self.viewModel.toggleColumn(col) {
                self.syncViews()
            }
        }
        columnChooserPopover.onClose = { [weak self] in
            guard let self else { return }
            if self.store.overlays.popover?.id == OptionColumnChooserPopover.popoverId {
                self.store.closePopover()
            }
        }

        strategyBuilderView.onSelectTemplate = { [weak self] tplId in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.applyStrategyTemplate(tplId)
            }
        }
        strategyBuilderView.onFlipLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.flip(legId) {
                self.syncViews()
                self.scheduleComboPreviewIfNeeded()
            }
        }
        strategyBuilderView.onIncreaseLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.increase(legId) {
                self.syncViews()
                self.scheduleComboPreviewIfNeeded()
            }
        }
        strategyBuilderView.onDecreaseLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.decrease(legId) {
                self.syncViews()
                self.scheduleComboPreviewIfNeeded()
            }
        }
        strategyBuilderView.onRemoveLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.remove(legId) {
                self.syncViews()
                self.scheduleComboPreviewIfNeeded()
            }
        }
        strategyBuilderView.onHoverPayoffX = { [weak self] x, box in
            guard let self else { return }
            self.viewModel.builder.point(atX: x, in: box)
            self.strategyBuilderView.update(builder: self.viewModel.builder, localizer: self.store.localizer)
        }
        strategyBuilderView.onNetTextChanged = { [weak self] text in
            guard let self else { return }
            self.viewModel.builder.typeNet(text)
            self.strategyBuilderView.update(builder: self.viewModel.builder, localizer: self.store.localizer)
        }
        strategyBuilderView.onNetTextCommitted = { [weak self] in
            guard let self else { return }
            self.viewModel.builder.commitNet()
            self.syncViews()
        }
        strategyBuilderView.onNetKeyEvent = { [weak self] event in
            guard let self else { return }
            let outcome = self.viewModel.builder.handleNetKey(event)
            switch outcome {
            case .ignored:
                break
            case .handled:
                self.syncViews()
            case .review(let subject):
                self.syncViews()
                Task { @MainActor [weak self] in
                    _ = await self?.store.openComboReview(subject)
                }
            }
        }
        strategyBuilderView.onPickPrice = { [weak self] pick in
            guard let self else { return }
            self.viewModel.builder.pick(pick)
            self.syncViews()
            self.scheduleComboPreviewIfNeeded()
        }
        strategyBuilderView.onSelectTimeInForce = { [weak self] tif in
            guard let self else { return }
            self.viewModel.builder.chooseTimeInForce(tif)
            self.syncViews()
        }
        strategyBuilderView.onClear = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.clearStrategy()
            }
        }
        strategyBuilderView.onReview = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.openComboReviewFromBuilder()
            }
        }
        strategyBuilderView.onUndoNote = { [weak self] note in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.performUndo(entryId: note.undoEntryId)
                self.syncFromStore()
            }
        }
        strategyBuilderView.onDismissNote = { [weak self] note in
            guard let self else { return }
            Task { @MainActor in
                await self.store.dismissInlineNote(in: note.area)
                self.syncFromStore()
            }
        }
    }

    private var isSplitVisible: Bool {
        if case .index = viewModel.phase {
            return false
        }
        let w = surfaceView.bounds.width > 0 ? surfaceView.bounds.width : 1176
        return w >= Self.splitWidthThreshold
    }

    private var currentChainColumnWidth: CGFloat {
        let totalW = surfaceView.bounds.width > 0 ? surfaceView.bounds.width : 1176
        return isSplitVisible ? max(360, totalW - StrategyBuilderView.paneWidth) : max(360, totalW)
    }

    private func syncViews() {
        let loc = store.localizer
        let sym = viewModel.environment.underlying.symbol
        let chainW = Double(currentChainColumnWidth)
        let phase = viewModel.phase

        headerView.configure(
            header: viewModel.header,
            isTradable: viewModel.environment.underlying.isTradable,
            isFrozen: viewModel.environment.frozenSince != nil,
            isLiveChain: phase == .chain,
            buySharesHelp: loc.format("options.ui.buySharesHelp", sym),
            sellSharesHelp: loc.format("options.ui.sellSharesHelp", sym)
        )

        switch phase {
        case .chain:
            expiryStripView.isHidden = false
            groupBarView.isHidden = false
            chainTableView.isHidden = false
            indexEmptyStateView.isHidden = true
            statusMessageView.isHidden = true

            expiryStripView.earningsBadgeText = loc.string("options.ui.earningsBadge")
            expiryStripView.earlierExpiriesHelp = loc.string("options.ui.earlierExpiries")
            expiryStripView.laterExpiriesHelp = loc.string("options.ui.laterExpiries")
            expiryStripView.strip = viewModel.expiryStrip(width: chainW)

            groupBarView.configure(
                callsTitle: loc.string("options.ui.calls"),
                expiryLine: viewModel.expiryLine ?? "",
                putsTitle: loc.string("options.ui.puts"),
                columnsTitle: loc.string("options.ui.columns"),
                columnsHelp: loc.string("options.ui.columnsHelp")
            )

            chainTableView.isFrozen = (viewModel.environment.frozenSince != nil)
            chainTableView.spotHelpText = loc.string("options.ui.spotHelp")
            chainTableView.addBuySharesHelpText = loc.format("options.ui.addBuySharesHelp", sym)
            chainTableView.addSellSharesHelpText = loc.format("options.ui.addSellSharesHelp", sym)
            chainTableView.columnHeads = viewModel.columnHeads(width: chainW)
            chainTableView.rows = viewModel.rows(width: chainW)

            if let expId = viewModel.expiryId {
                chainTableView.autoScrollToSpotIfNeeded(key: "\(sym):\(expId)")
            }

        case .index(let text, let buttonTitle, let proxySymbol):
            expiryStripView.isHidden = true
            groupBarView.isHidden = true
            chainTableView.isHidden = true
            statusMessageView.isHidden = true
            indexEmptyStateView.isHidden = false
            indexEmptyStateView.title = loc.string("options.ui.noOptionChain")
            indexEmptyStateView.subtitle = text
            indexEmptyStateView.actionTitle = buttonTitle
            indexEmptyStateView.onAction = { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.performChainAction(.openChain(symbol: proxySymbol))
                }
            }

        case .loading(let text), .unavailable(let text):
            expiryStripView.isHidden = true
            groupBarView.isHidden = true
            chainTableView.isHidden = true
            indexEmptyStateView.isHidden = true
            statusMessageView.isHidden = false
            statusMessageView.text = text
        }

        columnChooserPopover.title = loc.string("options.ui.columns")
        columnChooserPopover.choices = viewModel.columnChoices
        columnChooserPopover.droppedColumnsText = viewModel.droppedColumnsText(width: chainW)

        strategyBuilderView.undoButtonTitle = store.phraseBook.undo
        strategyBuilderView.dismissAccessibilityLabel = store.accessibilityLabels.dismissButtonLabel()
        strategyBuilderView.inlineNote = store.undoSnapshot.note(for: KeelStore.strategyNotes(sym))
        strategyBuilderView.update(builder: viewModel.builder, localizer: loc)
        strategyBuilderView.isHidden = !isSplitVisible

        surfaceView.needsLayout = true
        surfaceView.needsDisplay = true
        syncPopoverAndMenuOverlays()
    }

    // MARK: - Layout & Root Overlays (`OptionColumnChooserPopover` & Contract `KeelMenuView`)

    private func layoutOptionsSurface() {
        let bounds = surfaceView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        let split = isSplitVisible
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let sideW: CGFloat = split ? StrategyBuilderView.paneWidth : 0
        let mainW = max(0, bounds.width - sideW)
        let mainX: CGFloat = (split && isRTL) ? sideW : 0
        let sideX: CGFloat = isRTL ? 0 : mainW

        strategyBuilderView.isHidden = !split
        if split {
            strategyBuilderView.frame = CGRect(x: sideX, y: 0, width: sideW, height: bounds.height)
            strategyBuilderView.layoutSubtreeIfNeeded()
        }

        var y: CGFloat = 0
        let headH = headerView.preferredHeight(forWidth: mainW)
        headerView.frame = CGRect(x: mainX, y: y, width: mainW, height: headH)
        y += headH

        switch viewModel.phase {
        case .chain:
            expiryStripView.frame = CGRect(x: mainX, y: y, width: mainW, height: OptionExpiryStripView.stripHeight)
            y += OptionExpiryStripView.stripHeight

            groupBarView.frame = CGRect(x: mainX, y: y, width: mainW, height: OptionGroupBarView.barHeight)
            y += OptionGroupBarView.barHeight

            let tableH = max(0, bounds.height - y)
            chainTableView.frame = CGRect(x: mainX, y: y, width: mainW, height: tableH)
            chainTableView.layoutSubtreeIfNeeded()
            if let expId = viewModel.expiryId {
                chainTableView.autoScrollToSpotIfNeeded(key: "\(viewModel.environment.underlying.symbol):\(expId)")
            }

            // Re-sync width-responsive columns and chips if `mainW` changed
            let heads = viewModel.columnHeads(width: Double(mainW))
            if heads.calls != chainTableView.columnHeads.calls || heads.puts != chainTableView.columnHeads.puts {
                expiryStripView.strip = viewModel.expiryStrip(width: Double(mainW))
                chainTableView.columnHeads = heads
                chainTableView.rows = viewModel.rows(width: Double(mainW))
                columnChooserPopover.droppedColumnsText = viewModel.droppedColumnsText(width: Double(mainW))
            }

        case .index:
            indexEmptyStateView.frame = CGRect(x: mainX, y: y, width: mainW, height: max(120, bounds.height - y))
            indexEmptyStateView.layoutSubtreeIfNeeded()

        case .loading, .unavailable:
            statusMessageView.frame = CGRect(x: mainX, y: y, width: mainW, height: max(120, bounds.height - y))
        }

        syncPopoverAndMenuOverlays()
    }

    private func resolveOverlayHostView() -> NSView {
        if let content = surfaceView.window?.contentView,
           surfaceView === content || surfaceView.isDescendant(of: content) {
            return content
        }
        var cur: NSView = surfaceView
        while let parent = cur.superview {
            cur = parent
        }
        return cur
    }

    private func syncPopoverAndMenuOverlays() {
        let host = resolveOverlayHostView()
        let isActiveOptionsPage = !store.isLocked
            && store.navigation.page == .trade
            && store.navigation.tradeSubView == .optionChain
        let pop = isActiveOptionsPage ? store.overlays.popover : nil
        let isColumnsPop = (pop?.id == OptionColumnChooserPopover.popoverId)

        if !isColumnsPop {
            columnChooserPopover.removeFromSuperview()
        } else {
            for sub in host.subviews where String(describing: type(of: sub)).contains("GenericPopoverOverlayHostView") {
                sub.isHidden = true
            }
            let lockCover = host.subviews.first(where: { $0 is LockScreenCoverView })
            if columnChooserPopover.superview !== host {
                columnChooserPopover.removeFromSuperview()
                if let lockCover {
                    host.addSubview(columnChooserPopover, positioned: .below, relativeTo: lockCover)
                } else {
                    host.addSubview(columnChooserPopover)
                }
            }
            let hostBounds = host.bounds.width > 0 ? host.bounds : CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            let anchor: CGRect
            if let a = pop?.anchor, a.width > 0, a.height > 0 {
                anchor = CGRect(x: a.x, y: a.y, width: a.width, height: a.height)
            } else {
                anchor = groupBarView.columnsButtonAnchorRect(in: host)
            }
            _ = columnChooserPopover.place(at: anchor, within: hostBounds)
        }

        if isActiveOptionsPage, store.overlays.contextMenu != nil, activeContractMenuState != nil {
            for sub in host.subviews {
                if let menuView = sub as? KeelMenuView {
                    menuView.onSelectItem = { [weak self] itemId in
                        guard let self else { return }
                        Task { @MainActor in
                            if !(await self.invokeContractMenuItem(id: itemId)) {
                                self.store.presentContextMenu(nil)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Internal Supporting Views

private extension Contract {
    static var fallbackNVDA: Contract {
        if let c = CanonicalMarket.contract(for: "NVDA") {
            return c
        }
        return CanonicalMarket.heldTSLAPutContract
    }
}

@MainActor
private final class OptionChainSurfaceView: KeelFlippedView, KeelThemeable {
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

// MARK: - Underlying Quote & IV / IV Rank / HV / Expected Move Header (`.op-head`)

@MainActor
private final class OptionUnderlyingHeaderView: KeelFlippedView, KeelThemeable {
    var header: OptionChainHeader
    var isTradable: Bool
    var isFrozen: Bool
    var isLiveChain: Bool

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            buySharesButton.theme = theme
            sellSharesButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    var onBuyShares: (() -> Void)?
    var onSellShares: (() -> Void)?

    let buySharesButton: KeelButton
    let sellSharesButton: KeelButton

    init(
        header: OptionChainHeader,
        isTradable: Bool,
        isFrozen: Bool,
        isLiveChain: Bool,
        buySharesHelp: String,
        sellSharesHelp: String,
        theme: KeelTheme
    ) {
        self.header = header
        self.isTradable = isTradable
        self.isFrozen = isFrozen
        self.isLiveChain = isLiveChain
        self.theme = theme

        self.buySharesButton = KeelButton(
            title: header.buyTitle,
            role: .standard,
            size: .small,
            isEnabled: header.tradeDisabledReason == nil,
            disabledReason: header.tradeDisabledReason,
            theme: theme
        )
        self.sellSharesButton = KeelButton(
            title: header.sellTitle,
            role: .standard,
            size: .small,
            isEnabled: header.tradeDisabledReason == nil,
            disabledReason: header.tradeDisabledReason,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        buySharesButton.customToolTip = buySharesHelp
        sellSharesButton.customToolTip = sellSharesHelp
        buySharesButton.onAction = { [weak self] in self?.onBuyShares?() }
        sellSharesButton.onAction = { [weak self] in self?.onSellShares?() }

        addSubview(buySharesButton)
        addSubview(sellSharesButton)
        syncButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configure(
        header: OptionChainHeader,
        isTradable: Bool,
        isFrozen: Bool,
        isLiveChain: Bool,
        buySharesHelp: String,
        sellSharesHelp: String
    ) {
        self.header = header
        self.isTradable = isTradable
        self.isFrozen = isFrozen
        self.isLiveChain = isLiveChain
        buySharesButton.customToolTip = buySharesHelp
        sellSharesButton.customToolTip = sellSharesHelp
        syncButtons()
        needsLayout = true
        needsDisplay = true
    }

    private func syncButtons() {
        buySharesButton.isHidden = !isTradable
        sellSharesButton.isHidden = !isTradable
        buySharesButton.title = header.buyTitle
        sellSharesButton.title = header.sellTitle
        buySharesButton.isEnabled = (header.tradeDisabledReason == nil)
        sellSharesButton.isEnabled = (header.tradeDisabledReason == nil)
        buySharesButton.disabledReason = header.tradeDisabledReason
        sellSharesButton.disabledReason = header.tradeDisabledReason
    }

    private var inlineRow1Notices: [TicketNotice] {
        guard !header.notices.isEmpty else { return [] }
        if header.notices.count > 1 {
            return Array(header.notices.dropLast())
        }
        // Single notice: if frozen or delayed, show as inline tag on Row 1; if replay sentence, show on Row 3 banner.
        let text = header.notices[0].text
        if isFrozen || text.count <= 32 {
            return header.notices
        }
        return []
    }

    private var bannerNotice: TicketNotice? {
        guard let last = header.notices.last else { return nil }
        if inlineRow1Notices.contains(last) {
            return nil
        }
        return last
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        var h: CGFloat = 7 + 28 + 4
        if isLiveChain {
            let metricsItems = buildMetricSegments()
            let font = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)
            let greeksW = KeelTypography.measureSingleLine(header.greeksText, font: KeelTypography.font(.subheadline)).width
            var totalMetricsW: CGFloat = 0
            for item in metricsItems {
                totalMetricsW += KeelTypography.measureSingleLine(item.text, font: font).width + (item.rankBarValue != nil ? 62 : 0) + 14
            }
            let wraps = (totalMetricsW + greeksW + 24 > max(360, width))
            h += wraps ? 40 : 22
        }
        if bannerNotice != nil {
            h += 26
        }
        return h
    }

    override func layout() {
        super.layout()
        guard isTradable else { return }
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let buyS = buySharesButton.intrinsicContentSize
        let sellS = sellSharesButton.intrinsicContentSize
        let y: CGFloat = 7 + (28 - buyS.height) * 0.5

        if isRTL {
            sellSharesButton.frame = CGRect(x: 12, y: y, width: sellS.width, height: sellS.height)
            buySharesButton.frame = CGRect(x: 12 + sellS.width + 8, y: y, width: buyS.width, height: buyS.height)
        } else {
            sellSharesButton.frame = CGRect(x: bounds.width - 12 - sellS.width, y: y, width: sellS.width, height: sellS.height)
            buySharesButton.frame = CGRect(x: sellSharesButton.frame.minX - 8 - buyS.width, y: y, width: buyS.width, height: buyS.height)
        }
    }

    private struct MetricSegment {
        let text: String
        let rankBarValue: Int?
    }

    private func buildMetricSegments() -> [MetricSegment] {
        var list: [MetricSegment] = []
        if let iv = header.impliedVolatilityText {
            list.append(MetricSegment(text: iv, rankBarValue: nil))
        }
        if let hv = header.historicalVolatilityText {
            list.append(MetricSegment(text: hv, rankBarValue: nil))
        }
        if let rank = header.rankText {
            list.append(MetricSegment(text: rank, rankBarValue: header.impliedVolatilityRank))
        }
        if let em = header.expectedMoveText {
            list.append(MetricSegment(text: em, rankBarValue: nil))
        }
        if let vol = header.volumeText {
            list.append(MetricSegment(text: vol, rankBarValue: nil))
        }
        return list
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        // Row 1 (`.op-h1`): Symbol, Name, Last, Change, Frozen/Delayed tags
        let r1Y: CGFloat = 7
        let r1H: CGFloat = 28
        var cursorX: CGFloat = 12
        let rightLimit: CGFloat = isTradable ? max(120, buySharesButton.frame.minX - 12) : (rect.width - 12)

        let symFont = KeelTypography.font(.title3, emphasized: true, tabularDigits: false)
        let nameFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let lastFont = KeelTypography.systemFont(ofSize: 15, weight: .semibold, tabularDigits: true)
        let chgFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let tagFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: true)

        let symW = KeelTypography.measureSingleLine(header.symbol, font: symFont).width
        KeelTypography.drawSingleLine(
            header.symbol,
            in: CGRect(x: cursorX, y: r1Y, width: symW + 2, height: r1H),
            font: symFont,
            color: theme.text,
            alignment: .left
        )
        cursorX += symW + 8

        let lastW = KeelTypography.measureSingleLine(header.lastText, font: lastFont).width
        let chgW = header.changeText.isEmpty ? 0 : (KeelTypography.measureSingleLine(header.changeText, font: chgFont).width + 8)
        let maxNameW = max(36, min(220, rightLimit - cursorX - lastW - chgW - 16))
        let actualNameW = min(maxNameW, KeelTypography.measureSingleLine(header.name, font: nameFont).width)
        if actualNameW > 20 {
            KeelTypography.drawSingleLine(
                header.name,
                in: CGRect(x: cursorX, y: r1Y, width: actualNameW, height: r1H),
                font: nameFont,
                color: theme.muted,
                alignment: .left
            )
            cursorX += actualNameW + 8
        }

        let priceAlpha: CGFloat = isFrozen ? 0.55 : 1.0
        KeelTypography.drawSingleLine(
            header.lastText,
            in: CGRect(x: cursorX, y: r1Y, width: lastW + 2, height: r1H),
            font: lastFont,
            color: theme.text.withAlphaComponent(priceAlpha),
            alignment: .left
        )
        cursorX += lastW + 8

        if !header.changeText.isEmpty, cursorX + 30 < rightLimit {
            let chgColor: NSColor
            switch header.changeTone {
            case .up: chgColor = theme.rise
            case .down: chgColor = theme.fall
            case .neutral: chgColor = theme.muted
            }
            let w = min(rightLimit - cursorX, KeelTypography.measureSingleLine(header.changeText, font: chgFont).width + 2)
            KeelTypography.drawSingleLine(
                header.changeText,
                in: CGRect(x: cursorX, y: r1Y, width: w, height: r1H),
                font: chgFont,
                color: chgColor.withAlphaComponent(priceAlpha),
                alignment: .left
            )
            cursorX += w + 8
        }

        for notice in inlineRow1Notices {
            let tw = KeelTypography.measureSingleLine(notice.text, font: tagFont).width + 12
            guard cursorX + tw <= rightLimit else { break }
            let tagR = CGRect(x: cursorX, y: r1Y + 5, width: tw, height: 18)
            KeelDrawing.fillRoundedRect(tagR, radius: 4.5, color: theme.warningSoft)
            KeelTypography.drawSingleLine(notice.text, in: tagR, font: tagFont, color: theme.warning, alignment: .center)
            cursorX += tw + 6
        }

        // Row 2 (`.op-h2`): IV, HV, IV rank + 56×6 bar, Expected move, Options volume, Greeks: IB model
        var nextY: CGFloat = r1Y + r1H + 2
        if isLiveChain {
            let metricFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)
            let capFont = KeelTypography.font(.subheadline)
            let greeksW = KeelTypography.measureSingleLine(header.greeksText, font: capFont).width

            var mx: CGFloat = 12
            var my: CGFloat = nextY
            let rowH: CGFloat = 20
            let maxLineX = rect.width - 12

            for seg in buildMetricSegments() {
                let textW = KeelTypography.measureSingleLine(seg.text, font: metricFont).width
                let barExtra: CGFloat = seg.rankBarValue != nil ? 62 : 0
                let segW = textW + barExtra

                if mx + segW > maxLineX && mx > 12 {
                    mx = 12
                    my += 18
                }

                if let rankVal = seg.rankBarValue {
                    drawMetricAttributed(seg.text, at: CGPoint(x: mx, y: my), height: rowH, font: metricFont)
                    let barX = mx + textW + 6
                    let barR = CGRect(x: barX, y: my + (rowH - 6) * 0.5, width: 56, height: 6)
                    KeelDrawing.fillRoundedRect(barR, radius: 3, color: theme.sunk)
                    KeelDrawing.strokeRoundedRect(barR, radius: 3, lineWidth: 0.5, color: theme.line)
                    let clamped = CGFloat(min(100, max(0, rankVal))) / 100.0
                    if clamped > 0 {
                        let fillR = CGRect(x: barR.minX, y: barR.minY, width: max(3, barR.width * clamped), height: barR.height)
                        KeelDrawing.fillRoundedRect(fillR, radius: 3, color: theme.accent)
                    }
                } else {
                    drawMetricAttributed(seg.text, at: CGPoint(x: mx, y: my), height: rowH, font: metricFont)
                }
                mx += segW + 14
            }

            let greeksY = (mx + greeksW <= maxLineX) ? my : (my + 18)
            KeelTypography.drawSingleLine(
                header.greeksText,
                in: CGRect(x: max(12, maxLineX - greeksW - 2), y: greeksY, width: greeksW + 2, height: rowH),
                font: capFont,
                color: theme.muted,
                alignment: .right
            )
            nextY = greeksY + rowH + 2
        }

        // Row 3 (`.op-line`): Replay notice banner
        if let banner = bannerNotice {
            let bannerR = CGRect(x: 12, y: nextY + 2, width: max(0, rect.width - 24), height: 22)
            KeelDrawing.fillRoundedRect(bannerR, radius: 6, color: theme.warningSoft)
            KeelTypography.drawSingleLine(
                banner.text,
                in: bannerR.insetBy(dx: 8, dy: 0),
                font: KeelTypography.font(.callout),
                color: theme.warning,
                alignment: .left
            )
        }
    }

    /// Colors figure tokens (`48.0%`, `±$12.33`, `38`, `182K`) in `theme.text` and surrounding label words in `theme.muted`.
    private func drawMetricAttributed(_ text: String, at origin: CGPoint, height: CGFloat, font: NSFont) {
        let tokens = text.split(separator: " ", omittingEmptySubsequences: false)
        let mutable = NSMutableAttributedString()
        for (idx, rawToken) in tokens.enumerated() {
            if idx > 0 {
                mutable.append(NSAttributedString(string: " ", attributes: [.font: font, .foregroundColor: theme.muted]))
            }
            let token = String(rawToken)
            let isNumericFigure = token.contains("%")
                || token.contains("$")
                || token.contains("\u{00B1}")
                || (token.first?.isNumber == true)
            let fg = isNumericFigure ? theme.text : theme.muted
            mutable.append(NSAttributedString(string: token, attributes: [.font: font, .foregroundColor: fg]))
        }
        let measured = mutable.size()
        let drawY = origin.y + (height - measured.height) * 0.5
        mutable.draw(at: CGPoint(x: origin.x, y: drawY))
    }
}

// MARK: - `Calls | <expiryLine> | Puts | Columns` Group Bar (`.op-grp`)

@MainActor
private final class OptionGroupBarView: KeelFlippedView, KeelThemeable {
    static let barHeight: CGFloat = 26

    var callsTitle: String
    var expiryLine: String
    var putsTitle: String

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            columnsButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    var onToggleColumns: (() -> Void)?

    let columnsButton: KeelButton

    init(
        callsTitle: String,
        expiryLine: String,
        putsTitle: String,
        columnsTitle: String,
        columnsHelp: String,
        theme: KeelTheme
    ) {
        self.callsTitle = callsTitle
        self.expiryLine = expiryLine
        self.putsTitle = putsTitle
        self.theme = theme
        self.columnsButton = KeelButton(
            title: columnsTitle,
            role: .plain,
            size: .small,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        columnsButton.customToolTip = columnsHelp
        columnsButton.onAction = { [weak self] in
            self?.onToggleColumns?()
        }
        addSubview(columnsButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func configure(
        callsTitle: String,
        expiryLine: String,
        putsTitle: String,
        columnsTitle: String,
        columnsHelp: String
    ) {
        self.callsTitle = callsTitle
        self.expiryLine = expiryLine
        self.putsTitle = putsTitle
        columnsButton.title = columnsTitle
        columnsButton.customToolTip = columnsHelp
        needsLayout = true
        needsDisplay = true
    }

    func columnsButtonAnchorRect(in targetView: NSView) -> CGRect {
        targetView.convert(columnsButton.frame, from: self)
    }

    override func layout() {
        super.layout()
        let size = columnsButton.intrinsicContentSize
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let x = isRTL ? 12 : (bounds.width - 12 - size.width)
        columnsButton.frame = CGRect(x: x, y: (bounds.height - size.height) * 0.5, width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let headFont = KeelTypography.font(.headline)
        let subFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)

        let callsW = KeelTypography.measureSingleLine(callsTitle, font: headFont).width
        let putsW = KeelTypography.measureSingleLine(putsTitle, font: headFont).width

        let callsRect = CGRect(x: 18, y: 0, width: callsW + 4, height: rect.height)
        KeelTypography.drawSingleLine(callsTitle, in: callsRect, font: headFont, color: theme.text, alignment: .left)

        let putsMaxX = max(callsRect.maxX + 20, columnsButton.frame.minX - 10)
        let putsRect = CGRect(x: putsMaxX - putsW - 2, y: 0, width: putsW + 2, height: rect.height)
        KeelTypography.drawSingleLine(putsTitle, in: putsRect, font: headFont, color: theme.text, alignment: .right)

        let centerMinX = callsRect.maxX + 10
        let centerMaxX = putsRect.minX - 10
        if centerMaxX > centerMinX {
            let centerRect = CGRect(x: centerMinX, y: 0, width: centerMaxX - centerMinX, height: rect.height)
            KeelTypography.drawSingleLine(expiryLine, in: centerRect, font: subFont, color: theme.muted, alignment: .center)
        }
    }
}

@MainActor
private final class OptionStatusMessageView: KeelFlippedView, KeelThemeable {
    var text: String {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(text: String, theme: KeelTheme) {
        self.text = text
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            text,
            in: bounds.insetBy(dx: 24, dy: 0),
            font: KeelTypography.font(.body),
            color: theme.muted,
            alignment: .center
        )
    }
}
