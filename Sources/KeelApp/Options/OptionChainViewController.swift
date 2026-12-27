import AppKit
import KeelCore
import KeelDomain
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
    /// Below this the prices of the chain cannot be read any more. The chain gives up its outer columns long before.
    static let narrowestChainWidth: CGFloat = 260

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
    let groupBarView: OptionGroupBarView
    private let indexEmptyStateView: KeelEmptyStateView
    private let statusMessageView: OptionStatusMessageView

    private var observerToken: UUID?
    private var isSyncingStore = false
    private var activePreviewKey: String?
    /// The strategy whose preview IBKR refused last, and when: the same question again at every price would be refused as often (`A97`).
    private var refusedPreview: (key: String, at: Date)?
    private static let secondsUntilPreviewIsAskedAgain: TimeInterval = 30
    /// The row of the contract the page was opened at still has to be brought into view.
    private var bringsCursorIntoView = false
    /// While the chain is scrolled the prices stay with the rows it stood on. Those that come to rest in view are asked for then:
    /// a quick pull across a hundred strikes asks for none of them.
    private static let restAfterScrolling: Duration = .milliseconds(250)
    private var scrollRest: Task<Void, Never>?
    private var isPlacingRows = false
    private var haveRowsMoved = false
    private var restingStrikes: (chain: String, strikes: [Double]) = ("", [])

    private var laidOutChainWidth: CGFloat = 0
    private var laidOutExpiryChipWidths: (full: Double, compact: Double) = (0, 0)
    private var lastLaidOutWindowSize: CGSize?
    /// The contract that the chain and the preview panel both stand on.
    private var sharedContractId: String?
    private var comboPreviewTask: Task<Void, Never>?
    private var isPreviewResting = false
    private var isOpeningComboReview = false
    /// A template was chosen and nothing was asked for it yet: its legs still wait for a price.
    private var isPreviewDueAtOnce = false
    private static let secondsClicksRest: TimeInterval = 0.3
    private var activeContractMenuState: (chainIdentity: String, strike: Double, right: OptionRight, items: [OptionContractMenuItem])?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme

        let initialEnv = Self.makeEnvironment(from: store)
        let initialVM = OptionChainViewModel(environment: initialEnv, columns: store.optionChainColumns)
        self.viewModel = initialVM
        let loc = store.localizer

        self.surfaceView = OptionChainSurfaceView(accessibilityTitle: loc.string("trade.options"), theme: theme)
        self.headerView = OptionUnderlyingHeaderView(
            header: initialVM.header,
            isTradable: initialEnv.underlying.isTradable,
            isFrozen: initialEnv.frozenSince != nil || initialEnv.standing != nil,
            isLiveChain: initialVM.phase == .chain,
            buySharesHelp: loc.format("options.ui.buySharesHelp", initialEnv.underlying.symbol),
            sellSharesHelp: loc.format("options.ui.sellSharesHelp", initialEnv.underlying.symbol),
            theme: theme
        )
        let initialChips = initialVM.allExpiryChips()
        let initialFullChipW = Double(OptionExpiryStripView.requiredChipWidth(for: initialChips))
        let initialCompactChipW = Double(OptionExpiryStripView.compactChipWidth(for: initialChips))
        self.expiryStripView = OptionExpiryStripView(
            strip: initialVM.expiryStrip(width: 835, chipWidth: initialFullChipW, compactChipWidth: initialCompactChipW),
            earningsBadgeText: loc.string("options.ui.earningsBadge"),
            earlierExpiriesHelp: loc.string("options.ui.earlierExpiries"),
            laterExpiriesHelp: loc.string("options.ui.laterExpiries"),
            theme: theme
        )
        self.expiryStripView.fullChipWidth = CGFloat(initialFullChipW)
        self.expiryStripView.compactChipWidth = CGFloat(initialCompactChipW)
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
            clock: store.clock,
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
        surfaceView.takesKeyboardAsPage { [weak self] in self?.chainTableView.keyboardView }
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
        store.market.release(.optionChain)
        store.market.release(.strategyBuilder)
        comboPreviewTask?.cancel()
        comboPreviewTask = nil
        activePreviewKey = nil
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
        }
    }

    // MARK: - Store & Broker Chain Synchronization

    private static func makeEnvironment(from store: KeelStore) -> OptionChainEnvironment {
        store.chainEnvironment(for: shownContract(in: store))
    }

    /// The contract of the symbol on show. One that IB has not answered for yet is a stock without a name.
    private static func shownContract(in store: KeelStore) -> Contract {
        let symbol = store.navigation.activeSymbol
        return store.market.facts(symbol).value?.contract
            ?? store.equityOrIndexContract(forSymbol: symbol)
            ?? (try? Contract.stock(symbol))
            // The store takes no name that is not a US symbol, so this is never reached; an index has no chain.
            ?? Contract.builtInIndices[0]
    }

    private static func canBeSeen(in store: KeelStore) -> Bool {
        !store.isLocked && store.navigation.page == .trade && store.navigation.tradeSubView == .optionChain
    }

    private var idOfAskedSteps: String?

    /// Declares what the page reads now: the chosen expiry, those of the legs, and quotes only for the rows in view.
    private func syncNeeds() {
        guard Self.canBeSeen(in: store) else {
            store.syncOptionChainNeeds(symbol: nil)
            return
        }
        let legs = viewModel.builder.legs
        let strikes = viewModel.phase == .chain ? strikesAtRest() : []
        let visible = strikes.flatMap { strike in
            [OptionRight.call, .put].compactMap { viewModel.contract(strike: strike, right: $0) }
        }
        loadPriceSteps()
        store.syncOptionChainNeeds(
            symbol: store.navigation.activeSymbol,
            expiryIds: Set(legs.compactMap(\.expiryId) + [viewModel.expiryId].compactMap { $0 }),
            visibleContracts: visible,
            legs: viewModel.builder.legContracts
        )
    }

    /// The price of a single leg moves in the steps of its contract, which only IBKR knows.
    private func loadPriceSteps() {
        guard let contract = viewModel.builder.singleLegContract, contract.id != idOfAskedSteps,
              viewModel.environment.priceRules[contract.id] == nil else { return }
        idOfAskedSteps = contract.id
        Task { [weak self] in await self?.store.loadFacts(for: contract) }
    }

    /// The strikes to follow: those in view, and during a scroll those that were in view before it.
    private func strikesAtRest() -> [Double] {
        let chain = "\(store.navigation.activeSymbol):\(viewModel.expiryId ?? "")"
        if scrollRest == nil || restingStrikes.chain != chain {
            scrollRest?.cancel()
            scrollRest = nil
            restingStrikes = (chain, chainTableView.visibleStrikes)
        }
        return restingStrikes.strikes
    }

    /// Puts the rows of a chain in their place. On the way they stand for a moment where nobody sees them, such as at the first strike:
    /// what is asked for is decided afterwards (`A97`).
    private func placeRows(_ work: () -> Void) {
        let isWithin = isPlacingRows
        isPlacingRows = true
        work()
        isPlacingRows = isWithin
        guard !isWithin, haveRowsMoved else { return }
        haveRowsMoved = false
        visibleRowsChanged(isScrolling: false)
    }

    private func visibleRowsChanged(isScrolling: Bool) {
        guard !isPlacingRows else {
            haveRowsMoved = true
            return
        }
        scrollRest?.cancel()
        scrollRest = nil
        guard isScrolling else {
            syncNeeds()
            return
        }
        let clock = store.clock
        scrollRest = Task { [weak self] in
            try? await clock.sleep(for: Self.restAfterScrolling)
            guard !Task.isCancelled, let self else { return }
            scrollRest = nil
            syncNeeds()
            // VoiceOver reads the rows around those in view.
            NSAccessibility.post(element: chainTableView, notification: .layoutChanged)
        }
    }

    public func syncFromStore() {
        guard !isSyncingStore else { return }
        isSyncingStore = true
        defer { isSyncingStore = false }

        receiveEnvironment()
        clearSentStrategy()
        openStrategyAgain()
        if Self.canBeSeen(in: store), let place = store.takeRequestedChainCursor(of: viewModel.environment.underlying.symbol) {
            viewModel.open(at: place)
            let w = currentExpiryChipWidths
            viewModel.revealExpiry(width: Double(currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
            bringsCursorIntoView = true
            chainTableView.keyboardView.takeKeyboard()
            viewModel.setFocused(true)
        }
        syncViews()

        syncNeeds()
        if store.isStarted, Self.canBeSeen(in: store) {
            scheduleComboPreviewIfNeeded()
        }
    }

    /// AppKit hands the keyboard of a view that goes out of sight to the next control: here Buy Shares, where Space opens an
    /// order. The window keeps it while a chain loads, and the chain gets it back unless the user has gone elsewhere.
    private func showChainTable(_ shows: Bool) {
        let keyboard = view.window.map(KeelKeyboard.of)
        if shows {
            chainTableView.isHidden = false
            keyboard?.offer(to: chainTableView.keyboardView)
        } else if !chainTableView.isHidden {
            // Before the rows go: AppKit would give their keyboard to the next control, Buy Shares.
            if keyboard?.owner === chainTableView.keyboardView { view.takeKeyboard() }
            chainTableView.isHidden = true
        }
    }

    private func receiveEnvironment() {
        let shownExpiry = viewModel.expiryId
        viewModel.receive(Self.makeEnvironment(from: store))
        if viewModel.chosenColumns != store.optionChainColumns { viewModel.chooseColumns(store.optionChainColumns) }
        if viewModel.expiryId != shownExpiry {
            let w = currentExpiryChipWidths
            viewModel.revealExpiry(width: Double(currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
        }
    }

    /// The contract under the cursor is the one Quick Look shows; the arrow keys in the panel move the cursor along.
    private func shareContractWithPreview() {
        guard Self.canBeSeen(in: store) else { return }
        if let shown = store.previewedChainContract, shown.id != sharedContractId, sharedContractId != nil {
            sharedContractId = shown.id
            viewModel.moveCursor(to: shown)
            if let strike = viewModel.cursor?.strike { chainTableView.scrollStrikeIntoView(strike) }
        } else if let contract = viewModel.contractUnderCursor {
            sharedContractId = contract.id
            store.previewChainContract(store.market.knownContract(id: contract.id) ?? contract)
        }
    }

    private func scrollChain() {
        guard let expiryId = viewModel.expiryId else { return }
        chainTableView.autoScrollToSpotIfNeeded(key: "\(viewModel.environment.underlying.symbol):\(expiryId)")
        guard bringsCursorIntoView, viewModel.phase == .chain, chainTableView.bounds.height > 0 else { return }
        // The chain is here: it has the strike, or, of an adjusted contract, it never will.
        if let strike = viewModel.cursor?.strike { _ = chainTableView.centerStrike(strike) }
        bringsCursorIntoView = false
    }

    /// Waits until the expiries and the chains of the chosen expiry and of the legs have arrived, or were refused.
    public func ensureChainLoaded() async {
        for _ in 0..<4 {
            guard !Task.isCancelled, store.isStarted else { return }
            syncNeeds()
            let asked = store.market.needs(for: .optionChain)
            await store.market.settled()
            guard !Task.isCancelled, store.isStarted else { return }
            receiveEnvironment()
            syncViews()
            syncNeeds()
            if store.market.needs(for: .optionChain) == asked { break }
        }
        await askForComboPreview()
        guard !Task.isCancelled, store.isStarted else { return }
        syncViews()
    }

    /// The question of this strategy that is on its way already, or a new one.
    private func askForComboPreview() async {
        scheduleComboPreviewIfNeeded(atOnce: true)
        await comboPreviewTask?.value
    }

    /// The strategy is the person's own from now on, and no template that waits for its prices.
    private func legsWereClicked() {
        isPreviewDueAtOnce = false
        scheduleComboPreviewIfNeeded()
    }

    /// Every click changes the strategy, and only where the clicks rest is it one that somebody wants to see: until then none asks.
    /// - Parameter atOnce: for a template, which is a whole strategy with one click.
    private func scheduleComboPreviewIfNeeded(atOnce: Bool = false) {
        guard store.isStarted, let subject = viewModel.builder.previewSubject else { return }
        let atOnce = atOnce || isPreviewDueAtOnce
        let key = "\(subject.draft.contract.symbol):\(subject.legs.map { "\($0.mergeKey)=\($0.quantity)" }.joined(separator: ","))"
        guard activePreviewKey != key || (atOnce && isPreviewResting) else { return }
        if let refusedPreview, refusedPreview.key == key,
           store.clock.now.timeIntervalSince(refusedPreview.at) < Self.secondsUntilPreviewIsAskedAgain { return }
        comboPreviewTask?.cancel()
        activePreviewKey = key
        (isPreviewResting, isPreviewDueAtOnce) = (!atOnce, false)
        comboPreviewTask = Task { @MainActor [weak self, clock = store.clock] in
            if !atOnce { guard (try? await clock.sleep(seconds: Self.secondsClicksRest)) != nil else { return } }
            guard let self, !Task.isCancelled, self.store.isStarted else { return }
            self.isPreviewResting = false
            defer {
                if self.activePreviewKey == key {
                    self.activePreviewKey = nil
                }
            }
            let hasAnswer = await self.refreshComboPreviewIfNeeded()
            guard !Task.isCancelled, self.store.isStarted else { return }
            self.refusedPreview = hasAnswer ? nil : (key, self.store.clock.now)
            self.syncViews()
        }
    }

    /// Returns `false` when the question was refused, and `true` also when there was nothing to ask.
    private func refreshComboPreviewIfNeeded() async -> Bool {
        guard !Task.isCancelled,
              store.isStarted,
              let subject = viewModel.builder.previewSubject,
              let ticketEnv = store.orderTicketEnvironment(for: subject.draft.contract) else {
            return true
        }
        let reviewVM = OrderReviewViewModel.combination(subject, environment: ticketEnv)
        guard let request = reviewVM.previewRequest else { return true }
        do {
            let preview = try await store.previewOrder(request)
            guard !Task.isCancelled, store.isStarted else { return true }
            viewModel.builder.receive(preview: preview, for: subject)
            return true
        } catch {
            // The store has written it into the thread of the order.
            guard !Task.isCancelled, store.isStarted else { return true }
            viewModel.builder.receive(previewFailure: error, for: subject, in: request.accountId)
            return false
        }
    }

    // MARK: - Public Actions & Keyboard / Context Menu Drivers

    @discardableResult
    public func selectExpiry(_ id: String) async -> Bool {
        let changed = viewModel.chooseExpiry(id)
        let w = currentExpiryChipWidths
        viewModel.revealExpiry(width: Double(currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
        syncViews()
        if changed {
            await ensureChainLoaded()
        }
        return changed
    }

    @discardableResult
    public func stepExpiry(by step: Int) async -> Bool {
        let changed = viewModel.stepExpiry(by: step)
        let w = currentExpiryChipWidths
        viewModel.revealExpiry(width: Double(currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
        syncViews()
        if changed {
            await ensureChainLoaded()
        }
        return changed
    }

    @discardableResult
    public func clickOptionCell(strike: Double, right: OptionRight, side: OrderSide) -> Bool {
        // A leg goes where it can be seen: the docked preview gives the builder its place back.
        if !isSplitVisible, store.overlays.isPeekOpen, !store.overlays.isPeekFloating { store.closePeek() }
        let ok = viewModel.clickCell(strike: strike, right: right, side: side)
        if !ok { sayWhyNoLeg(strike: strike, right: right) }
        if ok {
            syncViews()
            legsWereClicked()
        } else {
            // The cursor went there all the same: `B` and `S` trade the contract under it.
            syncViews()
        }
        return ok
    }

    public func addStockLeg(_ side: OrderSide) {
        viewModel.addShares(side)
        syncViews()
        legsWereClicked()
    }

    @discardableResult
    public func applyStrategyTemplate(_ templateId: StrategyTemplateId) async -> Bool {
        guard let note = viewModel.builder.apply(templateId) else { return false }
        isPreviewDueAtOnce = true
        let sym = viewModel.environment.underlying.symbol
        await store.record(note, symbol: sym) { [weak self] previousDraft in
            guard let self else { return }
            self.viewModel.builder.restore(previousDraft)
            self.syncViews()
        }
        await askForComboPreview()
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
        guard !store.isOrderReviewOpen, !isOpeningComboReview else { return false }
        isOpeningComboReview = true
        defer { isOpeningComboReview = false }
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

    @discardableResult
    private func toggleColumn(_ column: OptionChainColumn) -> Bool {
        guard viewModel.toggleColumn(column) else { return false }
        store.chooseOptionChainColumns(viewModel.chosenColumns)
        syncViews()
        return true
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

        let currentIdentity = "\(viewModel.environment.underlying.symbol):\(viewModel.expiryId ?? "")"
        activeContractMenuState = (chainIdentity: currentIdentity, strike: strike, right: right, items: items)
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
            ),
            onSelect: { [weak self] spec in
                guard let self else { return false }
                Task { @MainActor in
                    if !(await self.invokeContractMenuItem(id: spec.id)) {
                        self.store.presentContextMenu(nil)
                    }
                }
                return true
            }
        )
        return true
    }

    /// Executes an item from the most recently presented contract context menu (`"buy"`, `"sell"`, `"addLong"`, `"addShort"`, `"remove"`, `"alert"`, `"exercise"`).
    @discardableResult
    public func invokeContractMenuItem(id: String) async -> Bool {
        let currentIdentity = "\(viewModel.environment.underlying.symbol):\(viewModel.expiryId ?? "")"
        guard let state = activeContractMenuState,
              state.chainIdentity == currentIdentity,
              viewModel.contract(strike: state.strike, right: state.right) != nil,
              let item = state.items.first(where: { $0.id == id }),
              item.isEnabled else {
            return false
        }
        activeContractMenuState = nil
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
                let w = currentExpiryChipWidths
                viewModel.revealExpiry(width: Double(currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
                syncViews()
                await ensureChainLoaded()
            } else {
                if event.key == .return, let place = viewModel.cursor { sayWhyNoLeg(strike: place.strike, right: place.cell.right) }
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
            let w = self.currentExpiryChipWidths
            self.viewModel.scrollExpiries(by: step, width: Double(self.currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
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
        chainTableView.onVisibleRowsChanged = { [weak self] in self?.visibleRowsChanged(isScrolling: $0) }
        chainTableView.onAddStockLeg = { [weak self] side in
            self?.addStockLeg(side)
        }
        chainTableView.onFocusChanged = { [weak self] focused in
            guard let self, self.viewModel.isFocused != focused else { return }
            self.viewModel.setFocused(focused)
            if !focused, !self.store.overlays.isPeekOpen {
                self.sharedContractId = nil
                self.store.previewChainContract(nil)
            }
            self.syncViews()
        }
        chainTableView.onKeyInput = { [weak self] event in
            guard let self else { return false }
            if !self.viewModel.isFocused {
                self.viewModel.setFocused(true)
            }
            // The panel walks the chain with these keys, and the cursor goes along: the press climbs on to it.
            if self.store.previewedChainContract != nil, self.store.overlays.isPeekOpen, KeelStore.isPanelKey(event) { return false }
            let prevExpiry = self.viewModel.expiryId
            let outcome = self.viewModel.handleKey(Self.normalizedChainKeyEvent(event))
            switch outcome {
            case .ignored:
                return false
            case .handled:
                let expChanged = (self.viewModel.expiryId != prevExpiry)
                if expChanged {
                    let w = self.currentExpiryChipWidths
                    self.viewModel.revealExpiry(width: Double(self.currentChainColumnWidth), chipWidth: w.full, compactChipWidth: w.compact)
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
            self?.toggleColumn(col)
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
                self.legsWereClicked()
            }
        }
        strategyBuilderView.onIncreaseLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.increase(legId) {
                self.syncViews()
                self.legsWereClicked()
            }
        }
        strategyBuilderView.onDecreaseLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.decrease(legId) {
                self.syncViews()
                self.legsWereClicked()
            }
        }
        strategyBuilderView.onRemoveLeg = { [weak self] legId in
            guard let self else { return }
            if self.viewModel.builder.remove(legId) {
                self.syncViews()
                self.legsWereClicked()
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
                guard !self.store.isOrderReviewOpen, !self.isOpeningComboReview else { return }
                self.isOpeningComboReview = true
                Task { @MainActor [weak self] in
                    defer { self?.isOpeningComboReview = false }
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
            guard let self, !self.store.isOrderReviewOpen, !self.isOpeningComboReview else { return }
            Task { @MainActor in
                _ = await self.openComboReviewFromBuilder()
            }
        }
    }

    private var isSplitVisible: Bool {
        if case .index = viewModel.phase {
            return false
        }
        let w = surfaceView.bounds.width > 0 ? surfaceView.bounds.width : 1176
        return w >= StrategyBuilderView.paneWidth + Self.narrowestChainWidth
    }

    private func strategyPaneWidth(forTotalWidth totalW: CGFloat) -> CGFloat {
        let defaultMainW = totalW - StrategyBuilderView.paneWidth
        guard viewModel.phase == .chain else { return StrategyBuilderView.paneWidth }
        let defaultHeads = viewModel.columnHeads(width: Double(defaultMainW))
        let needed = OptionChainColumnGeometry.minimumTableWidth(
            calls: defaultHeads.calls,
            puts: defaultHeads.puts,
            figures: chainTableView.figureTexts
        )
        guard needed > defaultMainW else { return StrategyBuilderView.paneWidth }
        return max(StrategyBuilderView.minimumPaneWidth, StrategyBuilderView.paneWidth - (needed - defaultMainW))
    }

    private var currentChainColumnWidth: CGFloat {
        let totalW = surfaceView.bounds.width > 0 ? surfaceView.bounds.width : 1176
        guard isSplitVisible else { return max(Self.narrowestChainWidth, totalW) }
        return totalW - strategyPaneWidth(forTotalWidth: totalW)
    }

    /// That an adjusted contract cannot be a leg, after a click on one.
    private var reasonNoLeg: (note: InlineNote, place: String)?
    private var leavingReason: Task<Void, Never>?

    private func sayWhyNoLeg(strike: Double, right: OptionRight) {
        reasonNoLeg = viewModel.reasonNoLeg(strike: strike, right: right).map {
            (InlineNote(area: KeelStore.strategyNotes(viewModel.environment.underlying.symbol), text: $0), placeInChain)
        }
        leavingReason?.cancel()
        guard reasonNoLeg != nil else { return }
        leavingReason = Task { [weak self, clock = store.clock] in
            guard (try? await clock.sleep(for: .seconds(6))) != nil, !Task.isCancelled else { return }
            self?.reasonNoLeg = nil
            self?.syncFromStore()
        }
    }

    private var placeInChain: String {
        "\(viewModel.environment.underlying.symbol) \(viewModel.expiryId ?? "") \(viewModel.cursor.map { "\($0.strike) \($0.cell)" } ?? "") \(shapeOfLegs)"
    }

    /// Until the cursor, the expiry or the legs are others.
    private func noteAboutNoLeg() -> InlineNote? {
        if reasonNoLeg?.place != placeInChain { reasonNoLeg = nil }
        return reasonNoLeg?.note
    }

    /// The last change of all legs, whose Undo brings the old ones back, with the legs that stood there after it.
    private var legsBesideNote: (entry: Int, legs: [String])?

    private var shapeOfLegs: [String] { viewModel.builder.legs.map { "\($0.mergeKey) \($0.quantity) \($0.isHeld)" } }

    /// Command-Z after a template or Clear brings the old legs back until the person works on: then it would throw the new ones away (`REH-V16`).
    private func forgetOldLegs() {
        let area = KeelStore.strategyNotes(viewModel.environment.underlying.symbol)
        guard let entry = store.undoSnapshot.note(for: area)?.undoEntryId else { return }
        if legsBesideNote?.entry != entry { legsBesideNote = (entry, shapeOfLegs) }
        guard legsBesideNote?.legs != shapeOfLegs else { return }
        Task { @MainActor [weak self] in
            guard let self, self.store.undoSnapshot.note(for: area)?.undoEntryId == entry else { return }
            await self.store.forgetInlineNote(entry, in: area)
        }
    }

    /// A strategy that has gone out leaves the builder, which could send it a second time; Undo brings the legs back as a draft (`REH-V21`).
    private func clearSentStrategy() {
        let symbol = viewModel.environment.underlying.symbol
        guard let sent = store.takeSentStrategy(of: symbol), let note = viewModel.builder.clear(after: sent) else { return }
        Task { @MainActor [weak self] in await self?.record(note, symbol: symbol) }
    }

    /// `Place Again…` of a combination: its legs stand in the builder, and Undo brings back those that stood there.
    private func openStrategyAgain() {
        let symbol = viewModel.environment.underlying.symbol
        guard Self.canBeSeen(in: store), let again = store.takeStrategyAgain(of: symbol) else { return }
        if !isSplitVisible, store.overlays.isPeekOpen, !store.overlays.isPeekFloating { store.closePeek() }
        let hadLegs = viewModel.builder.hasLegs
        let note = viewModel.builder.open(again)
        guard hadLegs else { return }
        Task { @MainActor [weak self] in await self?.record(note, symbol: symbol) }
    }

    /// `Undo` of a note about the legs: the strategy of before stands in the builder again. Nothing is sent.
    private func record(_ note: StrategyNote, symbol: String) async {
        await store.record(note, symbol: symbol) { [weak self] previousDraft in
            guard let self, self.viewModel.environment.underlying.symbol == symbol else { return }
            self.viewModel.builder.restore(previousDraft)
            self.syncViews()
        }
        syncViews()
    }

    private func syncViews() {
        shareContractWithPreview()
        viewModel.builder.receive(models: store.optionModels(
            for: Self.canBeSeen(in: store) ? viewModel.builder.modelQuestions : [],
            spot: store.liveQuote(for: viewModel.environment.underlying)?.last
        ))
        let loc = store.localizer
        let sym = viewModel.environment.underlying.symbol
        let chainW = Double(currentChainColumnWidth)
        let phase = viewModel.phase
        let currentIdentity = "\(sym):\(viewModel.expiryId ?? "")"
        if let state = activeContractMenuState {
            let stillValid = !store.isLocked
                && phase == .chain
                && state.chainIdentity == currentIdentity
                && viewModel.contract(strike: state.strike, right: state.right) != nil
            if !stillValid {
                activeContractMenuState = nil
                if store.overlays.contextMenu != nil {
                    store.presentContextMenu(nil)
                }
            }
        }

        headerView.isWaitingForStrikes = viewModel.isWaitingForStrikes
        headerView.figuresToCome = viewModel.figuresToCome
        headerView.configure(
            header: viewModel.header,
            isTradable: viewModel.environment.underlying.isTradable,
            isFrozen: viewModel.environment.frozenSince != nil || viewModel.environment.standing != nil,
            isLiveChain: phase == .chain || viewModel.isWaitingForStrikes,
            buySharesHelp: loc.format("options.ui.buySharesHelp", sym),
            sellSharesHelp: loc.format("options.ui.sellSharesHelp", sym)
        )

        switch phase {
        case .chain:
            expiryStripView.isHidden = false
            groupBarView.isHidden = false
            showChainTable(true)
            indexEmptyStateView.isHidden = true
            statusMessageView.isHidden = true

            configureStrip(width: chainW)
            configureGroupBar()

            chainTableView.isFrozen = (viewModel.environment.frozenSince != nil)
            chainTableView.chainIdentity = "\(sym):\(viewModel.expiryId ?? "")"
            chainTableView.shortBuyTitle = loc.string("trade.buy")
            chainTableView.shortSellTitle = loc.string("trade.sell")
            chainTableView.strikeHelpText = loc.string("options.column.help.strike")
            chainTableView.spotHelpText = loc.string("options.ui.spotHelp")
            chainTableView.addBuySharesHelpText = loc.format("options.ui.addBuySharesHelp", sym)
            chainTableView.addSellSharesHelpText = loc.format("options.ui.addSellSharesHelp", sym)
            placeRows {
                chainTableView.columnHeads = viewModel.columnHeads(width: chainW)
                chainTableView.rows = viewModel.rows(width: chainW)

                scrollChain()
            }
            let updatedChainW = Double(currentChainColumnWidth)
            if abs(updatedChainW - chainW) > 0.5 {
                configureStrip(width: updatedChainW)
            }

        case .index(let text, let buttonTitle, let proxySymbol):
            expiryStripView.isHidden = true
            groupBarView.isHidden = true
            showChainTable(false)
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
            // Only the strikes are missing or refused: the way to the other expiries stays open, and the keyboard stays on the chain.
            let showsExpiries = viewModel.showsExpiries
            expiryStripView.isHidden = !showsExpiries
            if showsExpiries { configureStrip(width: chainW) }
            groupBarView.isHidden = !viewModel.isWaitingForStrikes
            if viewModel.isWaitingForStrikes { configureGroupBar() }
            showChainTable(showsExpiries)
            if showsExpiries { chainTableView.rows = viewModel.rows(width: chainW) }
            indexEmptyStateView.isHidden = true
            statusMessageView.isHidden = false
            statusMessageView.text = text
        }

        columnChooserPopover.title = loc.string("options.ui.columns")
        columnChooserPopover.choices = viewModel.columnChoices
        columnChooserPopover.droppedColumnsText = viewModel.droppedColumnsText(width: chainW)

        // Why the last click made no leg stands there until the next step in the chain (A117).
        forgetOldLegs()
        strategyBuilderView.inlineNote = noteAboutNoLeg()
        strategyBuilderView.update(builder: viewModel.builder, localizer: loc)
        strategyBuilderView.isHidden = !isSplitVisible

        surfaceView.needsLayout = true
        surfaceView.needsDisplay = true
        syncPopoverAndMenuOverlays()
    }

    private var expiryChipWidthCache: (language: SupportedLanguage, key: [String], full: Double, compact: Double)?

    private var currentExpiryChipWidths: (full: Double, compact: Double) {
        let lang = store.localizer.language
        let key = viewModel.environment.expirations.map { "\($0.id)|\($0.dte)|\($0.expectedMove)" }
        if let cached = expiryChipWidthCache, cached.language == lang, cached.key == key {
            return (cached.full, cached.compact)
        }
        let allChips = viewModel.allExpiryChips()
        let full = Double(OptionExpiryStripView.requiredChipWidth(for: allChips))
        let compact = Double(OptionExpiryStripView.compactChipWidth(for: allChips))
        expiryChipWidthCache = (lang, key, full, compact)
        return (full, compact)
    }

    private func configureStrip(width: Double) {
        let loc = store.localizer
        expiryStripView.earningsBadgeText = loc.string("options.ui.earningsBadge")
        expiryStripView.earlierExpiriesHelp = loc.string("options.ui.earlierExpiries")
        expiryStripView.laterExpiriesHelp = loc.string("options.ui.laterExpiries")
        let w = currentExpiryChipWidths
        expiryStripView.fullChipWidth = CGFloat(w.full)
        expiryStripView.compactChipWidth = CGFloat(w.compact)
        if w.full != laidOutExpiryChipWidths.full || w.compact != laidOutExpiryChipWidths.compact {
            laidOutExpiryChipWidths = w
            viewModel.revealExpiry(width: width, chipWidth: w.full, compactChipWidth: w.compact)
        }
        expiryStripView.strip = viewModel.expiryStrip(width: width, chipWidth: w.full, compactChipWidth: w.compact)
    }

    private func configureGroupBar() {
        let loc = store.localizer
        groupBarView.configure(
            callsTitle: loc.string("options.ui.calls"),
            expiryLine: viewModel.expiryLine ?? "",
            putsTitle: loc.string("options.ui.puts"),
            columnsTitle: loc.string("options.ui.columns"),
            columnsHelp: loc.string("options.ui.columnsHelp")
        )
        groupBarView.expiryHelp = loc.string("options.expiry.lineHelp")
    }

    // MARK: - Layout & Root Overlays (`OptionColumnChooserPopover` & Contract `KeelMenuView`)

    private func layoutOptionsSurface() {
        let bounds = surfaceView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        let currentWindowSize = view.window?.frame.size
        let isWindowResize: Bool
        if let prev = lastLaidOutWindowSize, let next = currentWindowSize {
            isWindowResize = abs(prev.width - next.width) > 0.5 || abs(prev.height - next.height) > 0.5
        } else {
            isWindowResize = false
        }
        if let currentWindowSize {
            lastLaidOutWindowSize = currentWindowSize
        }

        let split = isSplitVisible
        let sideW: CGFloat = split ? strategyPaneWidth(forTotalWidth: bounds.width) : 0
        let mainW = currentChainColumnWidth
        let w = currentExpiryChipWidths
        expiryStripView.fullChipWidth = CGFloat(w.full)
        expiryStripView.compactChipWidth = CGFloat(w.compact)
        if mainW != laidOutChainWidth || w.full != laidOutExpiryChipWidths.full || w.compact != laidOutExpiryChipWidths.compact {
            // Fewer expiries fit now (width, preview, or language changed): the one on show stays among them.
            laidOutChainWidth = mainW
            laidOutExpiryChipWidths = w
            viewModel.revealExpiry(width: Double(mainW), chipWidth: w.full, compactChipWidth: w.compact)
            expiryStripView.strip = viewModel.expiryStrip(width: Double(mainW), chipWidth: w.full, compactChipWidth: w.compact)
        }
        let mainX: CGFloat = 0
        let sideX: CGFloat = mainW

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
            chainTableView.withWindowResize(isWindowResize) {
                placeRows {
                    chainTableView.frame = CGRect(x: mainX, y: y, width: mainW, height: tableH)
                    chainTableView.layoutSubtreeIfNeeded()
                    scrollChain()
                }

                // Re-sync width-responsive columns and chips if `mainW` changed
                let heads = viewModel.columnHeads(width: Double(mainW))
                if heads.calls != chainTableView.columnHeads.calls || heads.puts != chainTableView.columnHeads.puts {
                    let chipW = currentExpiryChipWidths
                    expiryStripView.strip = viewModel.expiryStrip(width: Double(mainW), chipWidth: chipW.full, compactChipWidth: chipW.compact)
                    chainTableView.columnHeads = heads
                    chainTableView.rows = viewModel.rows(width: Double(mainW))
                    columnChooserPopover.droppedColumnsText = viewModel.droppedColumnsText(width: Double(mainW))
                }
            }

        case .index:
            indexEmptyStateView.frame = CGRect(x: mainX, y: y, width: mainW, height: max(120, bounds.height - y))
            indexEmptyStateView.layoutSubtreeIfNeeded()

        case .loading, .unavailable:
            if viewModel.showsExpiries {
                expiryStripView.frame = CGRect(x: mainX, y: y, width: mainW, height: OptionExpiryStripView.stripHeight)
                y += OptionExpiryStripView.stripHeight
            }
            if viewModel.isWaitingForStrikes {
                groupBarView.frame = CGRect(x: mainX, y: y, width: mainW, height: OptionGroupBarView.barHeight)
                y += OptionGroupBarView.barHeight
            }
            if viewModel.showsExpiries { chainTableView.frame = CGRect(x: mainX, y: y, width: mainW, height: max(0, bounds.height - y)) }
            statusMessageView.frame = CGRect(x: mainX, y: y, width: mainW, height: max(120, bounds.height - y))
        }

        syncPopoverAndMenuOverlays()
    }

    private func resolveOverlayHostView() -> NSView {
        PageOverlaySupport.rootView(of: surfaceView)
    }

    private func syncPopoverAndMenuOverlays() {
        let host = resolveOverlayHostView()
        let isActiveOptionsPage = !store.isLocked
            && store.navigation.page == .trade
            && store.navigation.tradeSubView == .optionChain
        let pop = isActiveOptionsPage ? store.overlays.popover : nil
        let isColumnsPop = (pop?.id == OptionColumnChooserPopover.popoverId)
        groupBarView.isColumnsOpen = isColumnsPop

        if !isColumnsPop {
            columnChooserPopover.removeFromSuperview()
        } else {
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
            groupBarView.layoutSubtreeIfNeeded()
            let live = groupBarView.columnsButtonAnchorRect(in: host)
            let anchor: CGRect
            if !live.isEmpty {
                anchor = live
            } else if let a = pop?.anchor, a.width > 0, a.height > 0 {
                anchor = CGRect(x: a.x, y: a.y, width: a.width, height: a.height)
            } else {
                anchor = live
            }
            _ = columnChooserPopover.place(at: anchor, within: hostBounds)
        }
    }
}

// MARK: - Internal Supporting Views

@MainActor
private final class OptionChainSurfaceView: KeelGroundView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?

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

    /// It keeps the keyboard for the rows while they load.
    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override var ground: NSColor { theme.background }
}

// MARK: - Underlying Quote & IV / IV Rank / HV / Expected Move Header (`.op-head`)

@MainActor
private final class OptionUnderlyingHeaderView: KeelFlippedView, KeelThemeable {
    var header: OptionChainHeader
    var isTradable: Bool
    var isFrozen: Bool
    var isLiveChain: Bool
    /// Another expiry is on its way: the head keeps its height, so that the expiries stay under the pointer.
    var isWaitingForStrikes = false
    /// What the figures that have not come yet will look like: their line has its height from the beginning (A117).
    var figuresToCome: [String] = []
    private var heightOfFigures: (width: CGFloat, height: CGFloat) = (0, 0)

    var theme: KeelTheme {
        didSet {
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
            role: .buy,
            size: .small,
            isEnabled: header.tradeDisabledReason == nil,
            disabledReason: header.tradeDisabledReason,
            theme: theme
        )
        self.sellSharesButton = KeelButton(
            title: header.sellTitle,
            role: .sell,
            size: .small,
            isEnabled: header.tradeDisabledReason == nil,
            disabledReason: header.tradeDisabledReason,
            theme: theme
        )
        super.init(frame: .zero)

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

    private static let longestTag = 24

    private var inlineRow1Notices: [TicketNotice] {
        guard !header.notices.isEmpty else { return [] }
        if header.notices.count > 1 {
            // Only a sentence needs a line of its own.
            return (header.notices.last?.text.count ?? 0) <= Self.longestTag ? header.notices : Array(header.notices.dropLast())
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

    private static let topPadding: CGFloat = 7
    private static let lineHeight: CGFloat = 28
    private static let sideMargin: CGFloat = 12
    private static let bannerHeight: CGFloat = 22

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        var h = Self.topPadding + Self.lineHeight + buttonLineHeight(forWidth: width) + 4
        if isLiveChain { h += 2 + figuresHeight(forWidth: width) }
        if bannerNotice != nil { h += 2 + 3 + Self.bannerHeight }
        return h
    }

    private func figuresHeight(forWidth width: CGFloat) -> CGFloat {
        let whole = figures + figuresToCome.map { Figure(text: $0, value: $0, rank: nil, help: nil) }
        let own = figureLayout(of: whole, forWidth: width).height
        if isWaitingForStrikes, heightOfFigures.width == width { return max(own, heightOfFigures.height) }
        heightOfFigures = (width, own)
        return own
    }

    /// The buttons get a line of their own when they would cover the price, its change, or an inline status badge (`Halted`/`Delayed`).
    private func buttonLineHeight(forWidth width: CGFloat) -> CGFloat {
        guard isTradable else { return 0 }
        let symbolW = KeelTypography.measureSingleLine(header.symbol, font: symbolFont).width
        let lastW = KeelTypography.measureSingleLine(header.lastText, font: lastFont).width
        let buttonsW = buySharesButton.intrinsicContentSize.width + 8 + sellSharesButton.intrinsicContentSize.width
        let changeW = header.changeText.isEmpty ? 0 : KeelTypography.measureSingleLine(header.changeText, font: figureFont).width + 10
        let noticesW = inlineRow1Notices.reduce(CGFloat(0)) {
            $0 + KeelTagView.measuredSize(for: KeelTagModel(text: $1.text, tone: .warning, isCompact: false)).width + 6
        }
        return 12 + symbolW + 8 + lastW + 8 + changeW + noticesW + buttonsW + 12 > width ? Self.lineHeight : 0
    }

    override func layout() {
        super.layout()
        guard isTradable else { return }
        let buyS = buySharesButton.intrinsicContentSize
        let sellS = sellSharesButton.intrinsicContentSize
        let y: CGFloat = 7 + (28 - buyS.height) * 0.5 + buttonLineHeight(forWidth: bounds.width)

        sellSharesButton.frame = CGRect(x: bounds.width - 12 - sellS.width, y: y, width: sellS.width, height: sellS.height)
        buySharesButton.frame = CGRect(x: sellSharesButton.frame.minX - 8 - buyS.width, y: y, width: buyS.width, height: buyS.height)
    }

    // MARK: The Figures of the Second Line (`.op-h2`)

    private var symbolFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .semibold, tabularDigits: false) }
    private var lastFont: NSFont { KeelTypography.figures(ofSize: 15, weight: .semibold) }
    private var figureFont: NSFont { KeelTypography.figures(ofSize: 13, weight: .regular) }
    private var wordFont: NSFont { KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false) }
    private var captionFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false) }

    /// A figure with the words around it. The rank has its bar between its name and the number.
    private struct Figure {
        let text: String
        /// The part in the color of the text; everything else is grey.
        let value: String
        let rank: Int?
        let help: String?
    }

    private var figures: [Figure] {
        var list: [Figure] = []
        func add(_ text: String?, _ value: String?, rank: Int? = nil, help: String?) {
            if let text { list.append(Figure(text: text, value: value ?? text, rank: rank, help: help)) }
        }
        add(header.impliedVolatilityText, header.impliedVolatilityValue, help: header.impliedVolatilityHelp)
        add(header.historicalVolatilityText, header.historicalVolatilityValue, help: nil)
        add(header.rankText, header.impliedVolatilityRank.map { String($0) }, rank: header.impliedVolatilityRank, help: header.rankHelp)
        add(header.expectedMoveText, header.expectedMoveValue, help: header.expectedMoveHelp)
        add(header.volumeText, nil, help: header.volumeHelp)
        return list
    }

    private static let rankBarSize = CGSize(width: 56, height: 6)
    private static let rankGap: CGFloat = 6

    /// The name of the rank, its number and its word, each a piece of its own around the bar.
    private func rankPieces(_ figure: Figure) -> (name: String, value: String, word: String) {
        guard let range = figure.text.range(of: figure.value, options: .backwards) else { return (figure.text, "", "") }
        func trimmed(_ part: Substring) -> String { part.trimmingCharacters(in: .whitespaces) }
        return (trimmed(figure.text[..<range.lowerBound]), figure.value, trimmed(figure.text[range.upperBound...]))
    }

    private func width(of text: String, font: NSFont) -> CGFloat { KeelTypography.measureSingleLine(text, font: font).width }

    private func width(of figure: Figure) -> CGFloat {
        guard figure.rank != nil else {
            if figure.value == figure.text {
                return width(of: figure.text, font: wordFont)
            }
            let range = figure.text.range(of: figure.value) ?? figure.text.startIndex..<figure.text.endIndex
            return width(of: String(figure.text[..<range.lowerBound]), font: wordFont)
                + width(of: figure.value, font: figureFont)
                + width(of: String(figure.text[range.upperBound...]), font: wordFont)
        }
        let pieces = rankPieces(figure)
        var total = width(of: pieces.name, font: wordFont) + Self.rankGap + Self.rankBarSize.width
        if !pieces.value.isEmpty { total += Self.rankGap + width(of: pieces.value, font: figureFont) }
        if !pieces.word.isEmpty { total += Self.rankGap + width(of: pieces.word, font: wordFont) }
        return total
    }

    /// Where the figures stand, from the top of their first line. What does not fit goes to the next line, and so does the
    /// caption about the Greeks, which stands at the right end of a line that has room for it.
    private func figureLayout(of list: [Figure]? = nil, forWidth width: CGFloat) -> (origins: [CGPoint], greeks: CGRect, height: CGFloat) {
        let left = Self.sideMargin, right = width - Self.sideMargin
        let gap: CGFloat = 14, line: CGFloat = 16, pitch: CGFloat = 18
        let greeksW = ceil(KeelTypography.measureSingleLine(caption.text, font: captionFont).width) + 1
        var at = CGPoint(x: left, y: 0)
        var origins: [CGPoint] = []
        for figure in list ?? figures {
            let figureW = self.width(of: figure)
            if at.x + figureW > right, at.x > left { at = CGPoint(x: left, y: at.y + pitch) }
            origins.append(at)
            at.x += figureW + gap
        }
        let isBeside = at.x + gap + greeksW <= right
        if !isBeside, at.x > left { at = CGPoint(x: left, y: at.y + pitch) }
        let greeks = CGRect(x: isBeside ? right - greeksW : left, y: at.y, width: greeksW, height: line)
        // One line alone stands in the middle of the 22 points it has at least.
        let height = max(22, at.y + line)
        let top = (height - at.y - line) * 0.5
        return (origins.map { CGPoint(x: $0.x, y: $0.y + top) }, greeks.offsetBy(dx: 0, dy: top), height)
    }

    /// Where the Greeks come from, and what the first line has no room for: a narrow window says it too.
    private var caption: (text: String, help: String?) {
        let shown = Set(headLine().tags.map(\.text))
        let left = inlineRow1Notices.map(\.text).filter { !shown.contains($0) }
        let helps = [header.greeksHelp as String?] + left.map { header.noticeHelps[$0] }
        return (([header.greeksText] + left).joined(separator: " \u{00B7} "), helps.compactMap { $0 }.joined(separator: "\n"))
    }

    private var figuresTop: CGFloat { Self.topPadding + Self.lineHeight + buttonLineHeight(forWidth: bounds.width) + 2 }

    /// The figures and the caption with what they mean.
    private func figurePlaces() -> [(rect: CGRect, text: String, help: String?)] {
        guard isLiveChain else { return [] }
        let layout = figureLayout(forWidth: bounds.width), top = figuresTop
        let places = zip(figures, layout.origins).map { figure, origin in
            (CGRect(x: origin.x, y: top + origin.y, width: width(of: figure), height: 16), figure.text, figure.help)
        }
        return places + [(layout.greeks.offsetBy(dx: 0, dy: top), caption.text, caption.help)]
    }

    override func accessibilityChildren() -> [Any]? {
        let label = [header.symbol, header.name, header.lastText, header.changeText].filter { !$0.isEmpty }.spokenList()
        let price = PageAccessibilityElement.make(label: label, rect: CGRect(x: 0, y: 7, width: bounds.width, height: 28), in: self)
        let tags = headLine().tags.map { ($0.rect, $0.text, header.noticeHelps[$0.text]) }
        let words = (tags + figurePlaces()).map { rect, text, help in
            let element = PageAccessibilityElement.make(label: text, rect: rect, in: self)
            element.setAccessibilityHelp(help)
            return element
        }
        return [price] + words + (super.accessibilityChildren() ?? [])
    }

    private var figureTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let figureTracking { removeTrackingArea(figureTracking) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        figureTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        toolTip = headLine().tags.first { $0.rect.contains(point) }.flatMap { header.noticeHelps[$0.text] }
            ?? figurePlaces().first { $0.rect.contains(point) }?.help
    }

    override func mouseExited(with event: NSEvent) {
        toolTip = nil
    }

    // MARK: Drawing

    private struct Word {
        let text: String
        let rect: CGRect
        let font: NSFont
        let color: NSColor
    }

    /// The first line (`.op-h1`): symbol, name, price, change, and a tag while the chain stands still or is late.
    private func headLine() -> (words: [Word], tags: [(text: String, rect: CGRect)]) {
        var words: [Word] = []
        var x = Self.sideMargin
        let limit = isTradable && buttonLineHeight(forWidth: bounds.width) == 0
            ? max(120, buySharesButton.frame.minX - 12) : bounds.width - Self.sideMargin
        func measured(_ text: String, _ font: NSFont) -> CGFloat { KeelTypography.measureSingleLine(text, font: font).width }
        func add(_ text: String, _ font: NSFont, _ color: NSColor, width: CGFloat) {
            words.append(Word(
                text: text, rect: CGRect(x: x, y: Self.topPadding, width: width + 1, height: Self.lineHeight), font: font, color: color
            ))
            x += width + 8
        }
        let alpha = isFrozen ? OptionsLook.frozenAlpha : 1
        let nameFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        add(header.symbol, symbolFont, theme.text, width: measured(header.symbol, symbolFont))

        let lastW = measured(header.lastText, lastFont)
        let changeW = header.changeText.isEmpty ? 0 : measured(header.changeText, figureFont) + 8
        // Halted stands beside the price at every width: the name gives way first, then the change (A122).
        let haltedRoom = inlineRow1Notices.filter(\.isRefusal).reduce(0) { $0 + OptionsLook.tagWidth($1.text) + 8 }
        let nameRoom = limit - x - lastW - changeW - haltedRoom
        let nameW = min(measured(header.name, nameFont), max(36, min(220, nameRoom - 16)))
        if nameW > 20, nameW + 8 <= nameRoom { add(header.name, nameFont, theme.muted, width: nameW) }

        add(header.lastText, lastFont, theme.text.withAlphaComponent(alpha), width: lastW)
        if !header.changeText.isEmpty, x + (haltedRoom > 0 ? changeW - 9 : 30) < limit - haltedRoom {
            let color: NSColor = switch header.changeTone {
            case .up: theme.rise
            case .down: theme.fall
            case .neutral: theme.muted
            }
            add(header.changeText, figureFont, color.withAlphaComponent(alpha), width: min(limit - x, changeW - 8))
        }

        var tags: [(text: String, rect: CGRect)] = []
        for notice in inlineRow1Notices {
            let w = OptionsLook.tagWidth(notice.text)
            guard x + w <= limit else { break }
            let y = Self.topPadding + (Self.lineHeight - OptionsLook.tagHeight) * 0.5
            tags.append((notice.text, CGRect(x: x, y: y, width: w, height: OptionsLook.tagHeight)))
            x += w + 8
        }
        return (words, tags)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let line = headLine()
        for word in line.words {
            KeelTypography.drawSingleLine(word.text, in: word.rect, font: word.font, color: word.color, alignment: .left)
        }
        for tag in line.tags {
            let isRefusal = header.notices.contains { $0.isRefusal && $0.text == tag.text }
            OptionsLook.drawTag(tag.text, in: tag.rect, fill: isRefusal ? theme.dangerSoft : theme.warningSoft, ink: isRefusal ? theme.danger : theme.warning)
        }

        var y = figuresTop
        if isLiveChain {
            let layout = figureLayout(forWidth: bounds.width)
            for (figure, origin) in zip(figures, layout.origins) {
                draw(figure, at: CGPoint(x: origin.x, y: y + origin.y))
            }
            KeelTypography.drawSingleLine(
                caption.text, in: layout.greeks.offsetBy(dx: 0, dy: y), font: captionFont, color: theme.muted, alignment: .left
            )
            y += figuresHeight(forWidth: bounds.width) + 2
        }

        // The sentence about a replay (`.op-line`)
        if let banner = bannerNotice {
            let rect = CGRect(x: Self.sideMargin, y: y + 3, width: max(0, bounds.width - 2 * Self.sideMargin), height: Self.bannerHeight)
            KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.warningSoft)
            KeelTypography.drawSingleLine(
                banner.text, in: rect.insetBy(dx: 8, dy: 0), font: wordFont, color: theme.warning, alignment: .left
            )
        }
    }

    private func draw(_ figure: Figure, at origin: CGPoint) {
        var x = origin.x
        func piece(_ text: String, _ font: NSFont, _ color: NSColor, gap: CGFloat = 0) {
            guard !text.isEmpty else { return }
            let w = width(of: text, font: font)
            KeelTypography.drawSingleLine(
                text, in: CGRect(x: x, y: origin.y, width: w + 1, height: 16), font: font, color: color, alignment: .left
            )
            x += w + gap
        }
        guard let rank = figure.rank else {
            if figure.value == figure.text {
                piece(figure.text, wordFont, theme.text)
                return
            }
            let range = figure.text.range(of: figure.value) ?? figure.text.startIndex..<figure.text.endIndex
            piece(String(figure.text[..<range.lowerBound]), wordFont, theme.muted)
            piece(figure.value, figureFont, theme.text)
            piece(String(figure.text[range.upperBound...]), wordFont, theme.muted)
            return
        }
        let pieces = rankPieces(figure)
        piece(pieces.name, wordFont, theme.muted, gap: Self.rankGap)
        let bar = CGRect(origin: CGPoint(x: x, y: origin.y + 5), size: Self.rankBarSize)
        KeelDrawing.fillRoundedRect(bar, radius: 3, color: theme.sunk)
        KeelDrawing.strokeRoundedRect(bar, radius: 3, lineWidth: 0.5, color: theme.line)
        let share = CGFloat(min(100, max(0, rank))) / 100
        if share > 0 {
            let filled = CGRect(x: bar.minX, y: bar.minY, width: max(3, bar.width * share), height: bar.height)
            KeelDrawing.fillRoundedRect(filled, radius: 3, color: theme.accent)
        }
        x = bar.maxX + Self.rankGap
        piece(pieces.value, figureFont, theme.text, gap: Self.rankGap)
        piece(pieces.word, wordFont, theme.muted)
    }
}

// MARK: - `Calls | <expiryLine> | Puts | Columns` Group Bar (`.op-grp`)

@MainActor
final class OptionGroupBarView: KeelFlippedView, KeelThemeable {
    static let barHeight: CGFloat = 30

    var callsTitle: String
    var expiryLine: String
    var putsTitle: String
    /// Where the time in the middle comes from.
    var expiryHelp = ""
    /// The button stays filled while its popover is open.
    var isColumnsOpen = false {
        didSet { if isColumnsOpen != oldValue { needsDisplay = true } }
    }

    var theme: KeelTheme {
        didSet {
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

    override func accessibilityChildren() -> [Any]? {
        let line = PageAccessibilityElement.make(label: expiryLine, rect: bounds, in: self)
        line.setAccessibilityHelp(expiryHelp)
        return [line] + (super.accessibilityChildren() ?? [])
    }

    private var lineRect = CGRect.zero
    private var isLineCutOff = false
    private var lineTracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let lineTracking { removeTrackingArea(lineTracking) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        lineTracking = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard lineRect.contains(convert(event.locationInWindow, from: nil)) else { return toolTip = nil }
        // Where there is no room for the whole line, the help begins with it.
        toolTip = isLineCutOff ? "\(expiryLine)\n\(expiryHelp)" : expiryHelp
    }

    override func mouseExited(with event: NSEvent) {
        toolTip = nil
    }

    func columnsButtonAnchorRect(in targetView: NSView) -> CGRect {
        targetView.convert(columnsButton.frame, from: self)
    }

    override func layout() {
        super.layout()
        let size = columnsButton.intrinsicContentSize
        let x = bounds.width - 12 - size.width
        columnsButton.frame = CGRect(x: x, y: (bounds.height - size.height) * 0.5, width: size.width, height: size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let headFont = KeelTypography.font(.headline)
        let subFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)

        let callsW = KeelTypography.measureSingleLine(callsTitle, font: headFont).width
        let putsW = KeelTypography.measureSingleLine(putsTitle, font: headFont).width

        let callsRect = CGRect(x: 18, y: 0, width: callsW + 1, height: rect.height)
        KeelTypography.drawSingleLine(callsTitle, in: callsRect, font: headFont, color: theme.text, alignment: .left)

        let putsMaxX = max(callsRect.maxX + 20, columnsButton.frame.minX - 10)
        let putsRect = CGRect(x: putsMaxX - putsW - 1, y: 0, width: putsW + 1, height: rect.height)
        KeelTypography.drawSingleLine(putsTitle, in: putsRect, font: headFont, color: theme.text, alignment: .right)

        let centerMinX = callsRect.maxX + 10
        let centerMaxX = putsRect.minX - 10
        if centerMaxX > centerMinX {
            let centerRect = CGRect(x: centerMinX, y: 0, width: centerMaxX - centerMinX, height: rect.height)
            var shown = expiryLine
            let parts = expiryLine.components(separatedBy: " \u{00B7} ")
            while KeelTypography.measureSingleLine(shown, font: subFont).width > centerRect.width,
                  let lastDot = shown.range(of: " \u{00B7} ", options: .backwards) {
                shown = String(shown[..<lastDot.lowerBound])
            }
            if parts.count >= 2, shown == parts[0],
               KeelTypography.measureSingleLine(parts[1], font: subFont).width <= centerRect.width {
                shown = parts[1]
            }
            let shownW = KeelTypography.measureSingleLine(shown, font: subFont).width
            KeelTypography.drawSingleLine(shown, in: centerRect, font: subFont, color: theme.muted, alignment: .center)
            let lineW = min(centerRect.width, shownW)
            isLineCutOff = shown != expiryLine || shownW > centerRect.width
            lineRect = CGRect(x: centerRect.midX - lineW * 0.5, y: 0, width: lineW, height: rect.height)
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
