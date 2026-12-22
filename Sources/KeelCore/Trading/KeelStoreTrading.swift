import Foundation
import KeelDomain
import KeelStorage

// How the order window, the review, the command palette and the option chain reach the store. Orders go out through the
// store's gated broker functions and nowhere else.

/// What the trading views need beside the account and the quotes.
public struct TradingWorkspace: Sendable {
    /// What IBKR says about a contract, by `Contract.id`: price steps, order types, hours.
    public internal(set) var facts: [String: ContractMetadata] = [:]
    /// The trade date each of them was asked for: hours and order types are asked for again on the next one.
    var factDates: [String: TradeDate] = [:]
    /// Option expiries by symbol, and their chains by symbol and expiry.
    public internal(set) var expirations: [String: [OptionExpirationSpec]] = [:]
    public internal(set) var chains: [String: [String: OptionChainSnapshot]] = [:]
    /// Newest first.
    public internal(set) var paletteRecents: [PaletteRecent] = []
    /// The review on screen, and the sheet it stands in.
    public internal(set) var review: OrderReviewSession?
    var reviewSheet: SheetOverlay?
    /// The store tells the review and the change of a working order about everything that happens.
    var observer: UUID?
    /// The trade date on which the user asked for no more alerts before a cancel.
    var cancelAlertRestsOn: TradeDate?
    /// The interval of the small chart in the order window.
    public internal(set) var orderChartIntervalId = "5m"
    /// The questions IB's option model was asked last, each with the price of the underlying it was asked at.
    var modelAsks: [OptionModelQuestion: OptionModelAsk] = [:]
    /// The order that the review sent last, and the note that says so (A21).
    var sentOrderId: String?
    var sentNote: SentOrderNote?
}

// MARK: - Order Window

extension KeelStore {
    static let orderWindowSheetId = "orderWindow"
    static let reviewSheetId = "review"
    private static let changePrefix = "modify:"

    /// Notes about drafts, about sent orders, and about the strategy beside a chain.
    public static let draftNotes = UndoArea("draft")
    public static let orderNotes = UndoArea("orders")
    public static func strategyNotes(_ symbol: String) -> UndoArea { UndoArea("options.\(symbol)") }

    private var tradingPhrases: TradingPhrases { TradingPhrases(localizer: localizer, now: clock.now) }

    var currentTradeDate: TradeDate { SessionSchedule.usEquities.tradeDate(at: clock.now) }

    /// `Do not ask again today` holds until the trade date ends.
    var isCancelAlertResting: Bool { suppressCancelOrderAlertToday && trading.cancelAlertRestsOn == currentTradeDate }

    /// Every stock, ETF and index the app knows: positions, lists, the market strip and what was looked up.
    private var knownContracts: [Contract] {
        var known = contractsById.filter { $0.value.kind != .option }
        for symbol in Set(watchlists.flatMap(\.symbols)) where equityAndIndexContractIdsBySymbol[symbol] == nil {
            if let contract = brokerContract(forSymbol: symbol) { known[contract.id] = contract }
        }
        return known.values.sorted { $0.symbol < $1.symbol }
    }

    private func quotes(for contracts: [Contract]) -> [String: Quote] {
        Dictionary(contracts.compactMap { contract in quote(for: contract).map { (contract.id, $0) } }) { first, _ in first }
    }

    private var frozenMoment: Date? { connectionState.isConnected ? nil : lastDisconnectedAt }

    /// What an order window for `contract` is worked out from. Nil until the account is known.
    public func orderTicketEnvironment(for contract: Contract) -> OrderTicketEnvironment? {
        guard let account = liveAccount else { return nil }
        let facts = trading.facts[contract.id] ?? market.facts(contract).value
        let known = knownContracts
        return OrderTicketEnvironment(
            contract: contract,
            quote: quote(for: contract),
            position: effectivePositions.first { $0.contract.id == contract.id },
            account: account,
            schedule: facts?.schedule,
            priceIncrementRule: facts?.priceIncrementRule,
            serverVersion: gatewayInfo?.serverVersion,
            supportedOrderTypes: facts.flatMap { $0.supportedOrderTypes.isEmpty ? nil : $0.supportedOrderTypes },
            ineligibilityReason: facts?.ineligibilityReasons.first,
            gate: currentTradeGate(forSymbol: contract.symbol),
            now: clock.now,
            frozenSince: frozenMoment.map {
                localizer.format("ticket.when.time", KeelFormat.timeOfDay(minute: EasternWallTime(date: $0).minuteOfDay))
            },
            isReplaying: replayEngine.isReplaying,
            settings: settings,
            conditionContracts: known,
            conditionQuotes: quotes(for: known),
            localizer: localizer
        )
    }

    /// The working order the open window changes.
    public var orderInChange: Order? {
        guard let sheet = overlays.sheet, sheet.id == Self.orderWindowSheetId,
              let argument = sheet.argument, argument.hasPrefix(Self.changePrefix) else { return nil }
        return liveOpenOrders.first { $0.id == argument.dropFirst(Self.changePrefix.count) }
    }

    /// The open order window: a new order or the change of a working one. Nil while it is closed.
    public func orderTicket() -> OrderTicketViewModel? {
        guard overlays.sheet?.id == Self.orderWindowSheetId else { return nil }
        viewModelBuildCount &+= 1
        if let order = orderInChange {
            return orderTicketEnvironment(for: order.contract).map { OrderTicketViewModel(modifying: order, environment: $0) }
        }
        guard let draft = activeOrderDraft, let environment = orderTicketEnvironment(for: draft.contract) else { return nil }
        return OrderTicketViewModel(draft: draft, environment: environment)
    }

    /// False when orders are blocked; an alert says why.
    private func passesGate(for contract: Contract) -> Bool {
        let gate = currentTradeGate(forSymbol: contract.symbol)
        if !gate.isAllowed { showTradeGateAlert(reason: gate.reason) }
        return gate.isAllowed
    }

    /// Asks IBKR, once a trade date, for the price steps, order types and hours of a contract. Its quotes come while the
    /// surface that shows it can be seen.
    public func loadFacts(for contract: Contract) async {
        addKnownContract(contract)
        syncOrderWindowNeeds()
        let today = currentTradeDate
        if trading.factDates[contract.id] != today, let facts = try? await broker.contractMetadata(for: contract) {
            trading.facts[contract.id] = facts
            trading.factDates[contract.id] = today
        }
        await flushBrokerEvents()
        tradingDidChange()
    }

    /// Opens the order window for a contract: its kept draft, or a fresh one with the defaults of Settings. The window
    /// does not wait for IBKR; what IBKR says about the contract arrives while it is open.
    @discardableResult
    public func openOrderTicket(for contract: Contract, side: OrderSide) async -> Bool {
        guard passesGate(for: contract), let environment = orderTicketEnvironment(for: contract) else { return false }
        let open = activeOrderDraft.flatMap { $0.contract.id == contract.id ? $0 : nil }
        var ticket = OrderTicketViewModel(
            draft: open ?? parkedOrderDraftsByKey[contract.id] ?? OrderTicketViewModel.freshDraft(side: side, environment: environment),
            environment: environment
        )
        if ticket.draft.side != side { ticket.chooseSide(side) }
        showOrderWindow(ticket.draft, isUnderReview: false)
        await loadFacts(for: contract)
        return true
    }

    /// Opens the order window with a finished draft, as the palette writes one. It takes the place of a draft of the same
    /// contract, which undo brings back. With `reviews` it goes on to the review when nothing stands against the order;
    /// otherwise the window shows what is missing.
    @discardableResult
    public func openOrderTicket(draft: OrderDraft, reviews: Bool) async -> Bool {
        guard passesGate(for: draft.contract) else { return false }
        let id = draft.contract.id
        let replaced = activeOrderDraft?.contract.id == id ? activeOrderDraft : parkedOrderDraftsByKey[id]
        showOrderWindow(draft, isUnderReview: false)
        if let replaced, replaced != draft { await recordDiscard(of: replaced, redo: draft) }
        await loadFacts(for: draft.contract)
        // The user may have gone on, or left, while IBKR answered.
        if reviews, activeOrderDraft == draft, let ticket = orderTicket() { openReview(of: ticket) }
        return true
    }

    /// Opens the order window on a working order of Keel (`Modify…`). An order from another program cannot be changed.
    @discardableResult
    public func openOrderChange(id: String) async -> Bool {
        guard let order = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }), !order.isCombo,
              passesGate(for: order.contract) else { return false }
        guard order.clientId == (gatewayInfo?.clientId ?? 0) else {
            showTradeGateAlert(reason: phraseBook.outsideKeel)
            return false
        }
        closeOrderWindowParkingDraft()
        openSheet(Self.orderWindowSheetId, argument: Self.changePrefix + id)
        watchTrading()
        await loadFacts(for: order.contract)
        return true
    }

    /// The changed order filled or was cancelled meanwhile: there is nothing left to change.
    private func closeChangeWithoutOrder() {
        guard let sheet = overlays.sheet, sheet.id == Self.orderWindowSheetId, orderInChange == nil,
              sheet.argument?.hasPrefix(Self.changePrefix) == true,
              trading.review?.review.arming.isSending != true else { return }
        endReview()
        closeOrderWindowParkingDraft()
        Task { [weak self] in
            await self?.postTradingNote(self?.localizer.string("review.stale.order"), in: Self.orderNotes, kind: .warning)
        }
    }

    /// Takes an edit of the order window. A review of the old draft closes.
    public func updateOrderDraft(_ draft: OrderDraft) {
        guard let current = activeOrderDraft, current.contract.id == draft.contract.id, current != draft else { return }
        let closesReview = isOrderReviewOpen
        setOrderDraft(draft, isReviewOpen: false)
        if closesReview {
            Task { [weak self] in await self?.postTradingNote(self?.localizer.string("review.stale.draft"), in: Self.draftNotes) }
        }
    }

    /// Closes the window. A draft the user worked on stays and can be resumed.
    public func closeOrderWindow() async {
        let isKept = isActiveOrderDraftTouched && activeOrderDraft != nil
        closeOrderWindowParkingDraft()
        if isKept { await postTradingNote(localizer.string("ticket.draft.kept"), in: Self.draftNotes) }
    }

    /// Clear in the order window. Undo brings the old draft back.
    public func clearOrderDraft() async {
        guard var ticket = orderTicket(), !ticket.isModifying else { return }
        let old = ticket.clear()
        updateOrderDraft(ticket.draft)
        guard old.isTouched else { return }
        await undoStack.record(
            label: localizer.string("ticket.draft.undoClear"),
            area: Self.draftNotes,
            noteText: localizer.format("ticket.draft.cleared", tradingPhrases.contractLabel(old.contract)),
            undo: { [weak self] in await self?.restoreOrderDraft(old) }
        )
        await refreshTradingNotes()
    }

    /// Discards the open or the kept draft of a contract. Undo brings it back as a kept one.
    public func discardOrderDraft(contractId: String) async {
        let isOpen = activeOrderDraft?.contract.id == contractId
        guard let draft = isOpen ? activeOrderDraft : parkedOrderDraftsByKey[contractId] else { return }
        if isOpen {
            setOrderDraft(nil, isReviewOpen: false)
            closeOrderWindowParkingDraft()
        }
        parkOrderDraft(nil, key: contractId)
        await recordDiscard(of: draft)
    }

    private func recordDiscard(of draft: OrderDraft, redo next: OrderDraft? = nil) async {
        guard draft.isTouched else { return }
        let contractId = draft.contract.id
        await undoStack.record(
            label: localizer.string("ticket.draft.undoDiscard"),
            area: Self.draftNotes,
            noteText: localizer.format("ticket.draft.discarded", tradingPhrases.contractLabel(draft.contract)),
            undo: { [weak self] in await self?.restoreOrderDraft(draft) },
            redo: { [weak self] in
                if let next { await self?.restoreOrderDraft(next) } else { await self?.dropOrderDraft(contractId: contractId) }
            }
        )
        await refreshTradingNotes()
    }

    private func restoreOrderDraft(_ draft: OrderDraft) {
        if activeOrderDraft?.contract.id == draft.contract.id {
            setOrderDraft(draft, isReviewOpen: false)
        } else if parkedOrderDraftsByKey[draft.contract.id] == nil {
            parkOrderDraft(draft, key: draft.contract.id)
        }
    }

    private func dropOrderDraft(contractId: String) {
        parkOrderDraft(nil, key: contractId)
    }

    private func postTradingNote(_ text: String?, in area: UndoArea, kind: InlineNoteKind = .info) async {
        guard let text else { return }
        await undoStack.postNote(in: area, text: text, kind: kind)
        await refreshTradingNotes()
    }
}

// MARK: - Review

extension KeelStore {
    /// The review on screen. The first call after the sheet opened asks IBKR for the preview and starts the arming delay.
    /// Nil while no review is open, or when there is nothing to review: then the sheet closes and a note says why.
    public func openedReview() -> OrderReviewSession? {
        guard isOrderReviewOpen else { return nil }
        if let session = trading.review, session.outcome == nil, isReviewOnScreen { return session }
        let clientId = gatewayInfo?.clientId ?? 0
        if let ticket = orderTicket() {
            return start(.order(in: ticket, workingOrders: liveOpenOrders, clientId: clientId))
        }
        guard overlays.sheet?.id == Self.reviewSheetId, let wanted = overlays.sheet?.argument else { return nil }
        let held = effectivePositions.filter { $0.quantity != 0 }
        guard let position = held.first(where: { $0.contract.id == wanted })
                ?? held.first(where: { $0.contract.symbol == wanted && $0.contract.kind != .option })
                ?? held.first(where: { $0.contract.symbol == wanted }),
              let environment = orderTicketEnvironment(for: position.contract) else { return nil }
        switch OrderReviewViewModel.close(environment: environment, workingOrders: liveOpenOrders, clientId: clientId) {
        case .success(let review):
            return start(review)
        case .failure(let refusal):
            closeOrderWindowParkingDraft()
            Task { [weak self] in await self?.postTradingNote(refusal.text, in: Self.orderNotes, kind: .warning) }
            return nil
        }
    }

    /// Review in the order window: a new order, or the change of a working one. False while something stands against it.
    @discardableResult
    public func openReview(of ticket: OrderTicketViewModel) -> Bool {
        guard passesGate(for: ticket.draft.contract), ticket.reviewDisabledReason == nil else { return false }
        if ticket.isModifying {
            setOrderDraft(activeOrderDraft, isReviewOpen: true)
        } else {
            setOrderDraft(ticket.draft, isReviewOpen: true)
        }
        start(.order(in: ticket, workingOrders: liveOpenOrders, clientId: gatewayInfo?.clientId ?? 0))
        return true
    }

    /// Reviews the closing of a position, shares or one option contract.
    @discardableResult
    public func openClosingReview(contractId: String) async -> Bool {
        guard let position = effectivePositions.first(where: { $0.contract.id == contractId && $0.quantity != 0 }),
              passesGate(for: position.contract) else { return false }
        // The price comes from the quote; the rest may arrive while the sheet is open.
        if quote(for: position.contract) == nil {
            market.setNeeds([.quote(position.contract)], for: .orderWindow)
            await loadFacts(for: position.contract)
        }
        showReview(argument: contractId)
        await loadFacts(for: position.contract)
        return true
    }

    /// Reviews the strategy beside the option chain.
    @discardableResult
    public func openComboReview(_ subject: ComboReviewSubject) async -> Bool {
        guard passesGate(for: subject.draft.contract),
              let environment = orderTicketEnvironment(for: subject.draft.contract) else { return false }
        showReview(argument: nil)
        start(.combination(subject, environment: environment))
        await loadFacts(for: subject.draft.contract)
        return true
    }

    /// Reviews the exercise of a held option, or its lapse. The refusal says why there is nothing to exercise.
    public func openExerciseReview(
        _ contract: Contract,
        action: OptionExerciseAction = .exercise,
        quantity: Int? = nil
    ) async -> OrderReviewRefusal? {
        guard passesGate(for: contract) else { return OrderReviewRefusal(currentTradeGate(forSymbol: contract.symbol).reason) }
        guard let environment = orderTicketEnvironment(for: contract) else { return nil }
        switch OrderReviewViewModel.exercise(action, quantity: quantity, environment: environment) {
        case .success(let review):
            showReview(argument: nil)
            start(review)
            return nil
        case .failure(let refusal):
            return refusal
        }
    }

    @discardableResult
    private func start(_ review: OrderReviewViewModel) -> OrderReviewSession {
        endReview()
        let session = OrderReviewSession(review: review, clock: clock, actions: OrderReviewSession.Actions(
            preview: { [weak self] request in
                guard let self else { throw CancellationError() }
                return try await self.previewOrder(request)
            },
            send: { [weak self] submission in
                guard let self else { throw CancellationError() }
                switch submission {
                case .place(let request): self.trading.sentOrderId = try await self.placeOrder(request).id
                case .modify(let id, let patch): self.trading.sentOrderId = try await self.modifyOrder(id: id, patch: patch).id
                case .exercise(let request):
                    self.trading.sentOrderId = nil
                    try await self.exerciseOption(request)
                }
            }
        ))
        trading.review = session
        trading.reviewSheet = overlays.sheet
        watchTrading()
        session.start()
        return session
    }

    private func watchTrading() {
        guard trading.observer == nil else { return }
        trading.observer = addObserver(isVisible: { [weak self] in
            guard let self else { return false }
            return self.trading.review != nil || self.orderInChange != nil
        }, restsWithMainWindow: false) { [weak self] in
            self?.refreshReview()
            self?.closeChangeWithoutOrder()
        }
    }

    private var isReviewOnScreen: Bool { isOrderReviewOpen && overlays.sheet == trading.reviewSheet }

    /// Every change of the store reaches the review: the gate, the position and the working orders. When the sheet was
    /// closed in another way, by Esc or by a replay, the review ends with it. An order on its way to IBKR is seen through
    /// by `confirmReview`.
    private func refreshReview() {
        guard let session = trading.review, session.outcome == nil else { return }
        guard isReviewOnScreen else {
            if !session.review.arming.isSending { endReview() }
            return
        }
        if let environment = orderTicketEnvironment(for: session.review.environment.contract) {
            session.receive(environment, workingOrders: liveOpenOrders)
        }
    }

    private func endReview() {
        let session = trading.review
        trading.review = nil
        trading.reviewSheet = nil
        session?.cancel()
    }

    func abortActiveReviewForShutdown() {
        let session = trading.review
        trading.review = nil
        trading.reviewSheet = nil
        session?.abortForShutdown()
    }

    /// Trades in other hours, after IBKR refused the chosen ones (10378). The draft of the window follows.
    public func useHoursInReview(_ choice: TradingHoursChoice) {
        trading.review?.useHours(choice)
        keepDraftOfReview()
    }

    /// Takes the size IBKR suggests in its preview. The draft of the window follows.
    public func useSuggestedSizeInReview() {
        trading.review?.useSuggestedSize()
        keepDraftOfReview()
    }

    private func keepDraftOfReview() {
        guard let draft = trading.review?.review.ticket?.draft, draft != activeOrderDraft,
              activeOrderDraft?.contract.id == draft.contract.id else { return }
        setOrderDraft(draft, isReviewOpen: true)
    }

    /// Back from the review to the order window, or out of the sheet. The draft stays.
    public func cancelReview() {
        guard let session = trading.review, !session.review.arming.isSending else { return }
        endReview()
        if overlays.sheet?.id == Self.orderWindowSheetId {
            setOrderDraft(activeOrderDraft, isReviewOpen: false)
        } else {
            closeOrderWindowParkingDraft()
        }
    }

    /// Sends the reviewed order. Once IBKR has it the sheet closes and a note repeats the order; a refusal stays in the
    /// sheet, or becomes a note when the sheet was left meanwhile.
    public func confirmReview() async {
        guard let session = trading.review, let sheet = trading.reviewSheet else { return }
        await session.confirm()
        let isCurrent = trading.review === session
        if case .sent(let text)? = session.outcome {
            let isOnScreen = isCurrent && isReviewOnScreen
            if isCurrent { endReview() }
            if sheet.id == Self.orderWindowSheetId, sheet.argument == nil, let sent = session.review.ticket?.draft {
                forgetSentDraft(sent)
            }
            if isOnScreen { closeOrderWindowParkingDraft() }
            let sentId = trading.sentOrderId
            await postTradingNote(text, in: Self.orderNotes)
            await startFollowingSentOrder(id: sentId, sentence: session.review.sentence)
        } else if isCurrent, !isReviewOnScreen {
            let reason = session.review.preview.refusalText
            endReview()
            await postTradingNote(reason, in: Self.orderNotes, kind: .warning)
        }
    }

    /// A sent order leaves no draft behind, open or kept, that could be sent a second time.
    private func forgetSentDraft(_ sent: OrderDraft) {
        let id = sent.contract.id
        if let open = activeOrderDraft, open.contract.id == id, open == sent || !open.isTouched {
            setOrderDraft(nil, isReviewOpen: false)
            if overlays.sheet == SheetOverlay(id: Self.orderWindowSheetId) { closeOrderWindowParkingDraft() }
        }
        if parkedOrderDraftsByKey[id] == sent { parkOrderDraft(nil, key: id) }
    }
}

// MARK: - Command Palette

extension KeelStore {
    /// What the palette searches: contracts, lists, commands and pages, with the account for typed orders.
    public func paletteEnvironment() -> PaletteEnvironment? {
        guard let account = liveAccount else { return nil }
        let known = knownContracts
        return PaletteEnvironment(
            contracts: known,
            quotes: quotes(for: known),
            positions: effectivePositions,
            account: account,
            activeContract: known.first { $0.symbol == navigation.activeSymbol },
            lists: watchlists.filter { !$0.isHidden },
            menus: menus(),
            gate: tradeGate,
            now: clock.now,
            localizer: localizer
        )
    }

    /// A fresh palette with the choices of last time.
    public func commandPalette() -> CommandPaletteViewModel? {
        paletteEnvironment().map { CommandPaletteViewModel(environment: $0, recents: trading.paletteRecents) }
    }

    /// IBKR's symbol search, for symbols the app does not know yet.
    public func searchSymbols(_ query: String) async -> [SymbolSearchMatch] {
        (try? await broker.searchSymbols(query: query)) ?? []
    }

    /// Does what was chosen in the palette and closes it. No choice sends an order: a typed one goes to the review.
    @discardableResult
    public func perform(_ action: PaletteAction, recents: [PaletteRecent]) async -> Bool {
        if case .type = action { return true }
        trading.paletteRecents = recents
        if let popover = overlays.popover, popover.id == "palette" { togglePopover(popover.id, anchor: popover.anchor) }
        switch action {
        case .openTicket(let draft):
            return await openOrderTicket(draft: draft, reviews: false)
        case .reviewOrder(let draft):
            return await openOrderTicket(draft: draft, reviews: true)
        case .trade(let contract, let side):
            return await openOrderTicket(for: contract, side: side)
        case .showSymbol(let contract, let page, let view):
            addKnownContract(contract)
            await selectSymbol(contract.symbol, page: page, tradeSubView: view)
            await loadFacts(for: contract)
            return true
        case .replay(let date, let minute):
            return enterReplay(dayOffset: replayDayIndex(of: date), relativeMinuteET: minute)
        case .backToToday:
            return returnToLive()
        case .command(let id):
            return await dispatchCommand(id)
        case .page(let page):
            await navigate(to: page)
            return true
        case .list(let id):
            // The lists stand in the sidebar of Trade and Charts.
            if navigation.page != .charts { await navigate(to: .trade) }
            return await showList(id: id)
        case .newAlert(let contract):
            openAlertWindow(for: contract)
            return true
        case .type:
            return true
        }
    }

    private func openAlertWindow(for contract: Contract) {
        openSheet("alertwin", argument: contract.kind == .option ? contract.id : contract.symbol)
    }
}

// MARK: - Option Chain

extension KeelStore {
    /// What the option chain of a stock, an ETF or an index is worked out from. Nil until the account is known.
    public func optionChainEnvironment(for contract: Contract) -> OptionChainEnvironment? {
        liveAccount == nil ? nil : chainEnvironment(for: contract)
    }

    /// The same before the account is known: the chain waits, and nothing is made up for it.
    public func chainEnvironment(for contract: Contract) -> OptionChainEnvironment {
        let today = currentTradeDate
        let listed = market.expirations(contract.symbol)
        let expirations = (listed.value?.sorted { $0.tradeDate < $1.tradeDate } ?? trading.expirations[contract.symbol] ?? [])
            .map { $0.counted(from: today) }
        let sample = expirations.first.flatMap { expiry in
            try? Contract.option(
                underlying: contract.symbol, expiry: expiry.id, strike: expiry.strikes.first ?? 100, right: .call,
                multiplier: expiry.multiplier, tradingClass: expiry.tradingClass
            )
        }
        var chains = trading.chains[contract.symbol] ?? [:]
        var refusals: [String: String] = [:]
        for expiry in expirations {
            let reading = market.chain(contract.symbol, expiry: expiry.id)
            if let snapshot = reading.value { chains[expiry.id] = snapshot }
            if let error = reading.error, chains[expiry.id] == nil { refusals[expiry.id] = refusalText(for: error) }
        }
        let spot = liveQuote(for: contract)?.last
        let history = market.volatility(contract, kind: .implied).value?.map(\.value) ?? []
        chains = chains.mapValues { snapshot in
            snapshot.atThisMoment(
                spot: spot,
                today: today,
                rank: BarStatistics.ivRank(values: history)
            )
        }
        var environment = OptionChainEnvironment(
            underlying: contract,
            quote: quote(for: contract),
            expirations: expirations,
            chains: chains,
            positions: effectivePositions,
            workingOrders: effectiveOpenOrders,
            account: liveAccount,
            gate: currentTradeGate(forSymbol: contract.symbol),
            isReplaying: replayEngine.isReplaying,
            frozenSince: frozenMoment,
            serverVersion: gatewayInfo?.serverVersion,
            schedule: sample?.sessionSchedule() ?? .usOptions,
            now: clock.now,
            settings: settings,
            localizer: localizer
        )
        environment.isWaitingForExpirations = expirations.isEmpty && listed.isWaiting
        environment.expirationsRefusal = expirations.isEmpty ? listed.error.map { refusalText(for: $0) } : nil
        environment.chainRefusals = refusals
        environment.isVolatilityRanked = BarStatistics.ivRank(values: history) != nil
        return environment
    }

    /// Asks IBKR for the expiries of a symbol. False when it did not answer.
    @discardableResult
    public func loadOptionExpirations(for contract: Contract) async -> Bool {
        guard contract.isTradable, let found = try? await broker.optionExpirations(underlying: contract.symbol) else { return false }
        trading.expirations[contract.symbol] = found.sorted { $0.tradeDate < $1.tradeDate }
        tradingDidChange()
        return true
    }

    /// Asks IBKR for the chain of one expiry, or for its new figures. False when it did not answer.
    @discardableResult
    public func loadOptionChain(for contract: Contract, expiryId: String) async -> Bool {
        guard contract.isTradable,
              let snapshot = try? await broker.optionChain(underlying: contract.symbol, expiryId: expiryId) else { return false }
        trading.chains[contract.symbol, default: [:]][expiryId] = snapshot
        tradingDidChange()
        return true
    }

    /// Does what the option chain asks for. A refused exercise comes back with its reason.
    @discardableResult
    public func perform(_ action: OptionChainAction) async -> OrderReviewRefusal? {
        switch action {
        case .openTicket(let contract, let side):
            await openOrderTicket(for: contract, side: side)
        case .addAlert(let contract):
            openAlertWindow(for: contract)
        case .reviewExercise(let contract):
            return await openExerciseReview(contract)
        case .openChain(let symbol):
            await selectSymbol(symbol, page: .trade, tradeSubView: .optionChain)
        }
        return nil
    }

    /// A template or Clear in the strategy builder, with undo. `restore` puts the old strategy back on screen.
    public func record(
        _ note: StrategyNote,
        symbol: String,
        restore: @escaping @MainActor @Sendable (StrategyDraft) -> Void
    ) async {
        let before = note.before
        await undoStack.record(
            label: note.undoLabel,
            area: Self.strategyNotes(symbol),
            noteText: note.text,
            undo: { await restore(before) }
        )
        await refreshTradingNotes()
    }
}
