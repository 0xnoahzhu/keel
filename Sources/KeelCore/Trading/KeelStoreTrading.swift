import Foundation
import KeelDomain
import KeelStorage

// How the order window, the review, the command palette and the option chain reach the store. Orders go out through the
// store's gated broker functions and nowhere else.

/// What the order window was opened with, while that is no order the person wrote: one that Keel filled in, or a kept draft with the side
/// or the price of what was clicked.
struct OpenedOrder: Sendable {
    let shown: OrderDraft
    /// The kept draft it goes on with, as it was kept.
    var kept: OrderDraft?
}

/// A Clear that Undo can take back: the draft as it was, and the one that stood in the window when it came back.
@MainActor
final class ClearedDraft {
    let old: OrderDraft
    var newer: OrderDraft?
    init(_ old: OrderDraft) { self.old = old }
}

/// A change of a working order that Undo can bring back (A217): the order as it was then, and the change that stood on it when the old one
/// came back.
@MainActor
final class DroppedChange {
    let order: Order
    let old: PortfolioPendingOrderModification
    var newer: PortfolioPendingOrderModification?
    init(_ old: PortfolioPendingOrderModification, of order: Order) { (self.old, self.order) = (old, order) }
}

/// What the trading views need beside the account and the quotes.
public struct TradingWorkspace: Sendable {
    /// `nil` once the window stands on a draft of the person, or its order was sent.
    var openedOrder: OpenedOrder?
    /// The price fields of the open order window whose text cannot be read: the chart of Trade behind it draws no line for them.
    var unreadDraftFields: Set<OrderTicketField> = []
    /// Every Clear of the draft in the order window, by its entry on the list for Undo (`A210`).
    var clears: [Int: ClearedDraft] = [:]
    /// Every dropped change of a working order, by its entry on the list for Undo (A217).
    var drops: [Int: DroppedChange] = [:]
    /// Goes up whenever a change is dropped or comes back: the open window of its order writes its fields anew.
    public internal(set) var changeTurns = 0
    /// What IBKR says about a contract, by `Contract.id`: price steps, order types, hours.
    public internal(set) var facts: [String: ContractMetadata] = [:]
    /// The trade date each of them was asked for: hours and order types are asked for again on the next one.
    var factDates: [String: TradeDate] = [:]
    /// The questions for them that IBKR has not answered yet, by `Contract.id`.
    var factQuestions: [String: Task<Void, Never>] = [:]
    /// What IBKR said about trading a stock day and night, with the trade date it was asked on, and the open questions (A57).
    var aroundTheClock: [String: (day: TradeDate, hours: AroundTheClockHours)] = [:]
    var aroundTheClockQuestions: [String: Task<Void, Never>] = [:]
    /// Option expiries by symbol, and their chains by symbol and expiry.
    public internal(set) var expirations: [String: [OptionExpirationSpec]] = [:]
    public internal(set) var chains: [String: [String: OptionChainSnapshot]] = [:]
    /// The symbols looked at last on Trade and Charts, newest first (A60).
    public internal(set) var recentSymbols: [String] = []
    /// Cached search index of pages, tabs and settings, rebuilt only when language, settings or conditional row visibility changes (`A163`).
    var paletteIndexCache: (key: PaletteIndexCacheKey, places: [PaletteIndexedPlace])?
    /// The review on screen, and the sheet it stands in.
    public internal(set) var review: OrderReviewSession?
    var reviewSheet: SheetOverlay?
    /// True while `start(_:showing:)` is presenting a new review so `refreshReview()` does not re-enter synchronously (`A188`).
    var isPresentingReview = false
    /// Test seam switching off Safeguard A (skipping the window notification on review open) to verify Safeguard B alone (`A188`).
    var skipsOpeningReviewNotifyForTests = false
    /// The store tells the review and the change of a working order about everything that happens.
    var observer: UUID?
    /// The trade date on which the user asked for no more alerts before a cancel.
    var cancelAlertRestsOn: TradeDate?
    /// The interval and optional lookback range of the small chart in the order window (`A186`).
    public internal(set) var orderChartIntervalId = "5m"
    public internal(set) var orderChartRangeId: ChartRangeId?
    /// Where the user dragged or zoomed the order chart so clearing a range never jumps (`A186`).
    var orderChartViewedPart: ChartViewedPart?
    /// The candles that were asked for on its left, and the series they belong to (`A119`).
    var orderChartOlder: (key: MarketBarSeriesKey, count: Int)?
    /// The questions IB's option model was asked last, each with the price of the underlying it was asked at.
    var modelAsks: [OptionModelQuestion: OptionModelAsk] = [:]
    /// The hours that the contracts of the chains came with, read once (`A113`).
    var optionHours: (text: String, schedule: SessionSchedule)?
    /// The order that the review sent last, and the note that says so (A21).
    var sentOrderId: String?
    var sentNote: SentOrderNote?
    /// How many texts of that note are on their way to the page: until they stand there, the page still shows an older one.
    var sentNotesOnTheirWay = 0
    /// Orders and changes whose answer was lost with the connection, by order id. They may work at IBKR already: their drafts are
    /// offered again only when the lists of the next connection do not have them (A33).
    var unanswered: [String: UnansweredOrder] = [:]
    /// The orders a closing order took the place of, by the id of the closing order: a refusal that comes late names them.
    var replacedOrders: [String: [Order]] = [:]
    /// The exercises and lapses that Keel has sent, of every account: another one may come back.
    var sentExercises: [SentExercise] = []
    var areSentExercisesRead = false
    /// The strategy that has just gone out, until the builder has taken note of it (A104).
    var sentStrategy: SentStrategy?
    /// The strategy that the builder opens with, until the page of its chain has taken it.
    var strategyAgain: StrategyAgain?
    /// The contract whose order window should begin with the keyboard in Limit price (`Enter a Price…`, `PRF-orders-13`).
    var contractFocusingPriceInTicket: String?
    /// What IBKR answered to cancels, and what it said about working orders (G01).
    var answers = OrderAnswers()
    /// The contract that the note about a draft is about, with the text of that note.
    var draftNoteOwner: (text: String, contractId: String)?
    /// The messages about orders that left the review and have no answer yet, by contract: no second one of the same contract goes out
    /// beside them, whatever became of the sheet.
    var onTheirWay: [String: Int] = [:]
    /// The closing order in the open review that failed after it had cancelled others. Its words stand in that review alone: when the
    /// account goes, they go out as a notification.
    var failedClose: FailedClose?
    /// The orders whose cancel had left for a closing order that was not sent then, by order id: their end says so (A105).
    var stopsOfFailedClose: [String: StopOfAFailedClose] = [:]
    /// The orders whose cancel Keel has sent itself, by hand or for a closing order: that they go is what somebody here wanted (A220).
    var cancelsSent: Set<String> = []
    /// Those of them that have ended since, and those that had ended before the closing order was given up (A109).
    var goneOfFailedClose: [Order] = []
    /// The contract whose closing is being prepared: its price is asked for before the sheet is there.
    var contractToClose: Contract?
    /// The symbol in the condition editor, the one IBKR is asked about, and the pause between them while somebody types (A88).
    var conditionSymbol: String?
    var askedConditionSymbol: String?
    var conditionSymbolPause: Task<Void, Never>?
    /// The orders that left, were not refused, and of which IBKR has not said a word, by order id (A95).
    var withoutWord: [String: OrderWithoutWord] = [:]
    /// What this run has written down and not struck out yet: no question of an earlier run, although it stands on the same disk.
    var writtenDownNow: Set<String> = []
    /// The orders of the contract under review whose word came while the review was open: IBKR has them.
    var arrivedBesideReview: [String] = []
    /// What the first lists said about the orders without an answer of the run before.
    var found: [FoundOrder] = []
    /// When Keel sent its orders, those of every account.
    var sentTimes: [SentOrderTime] = []
    var areSentTimesRead = false
    /// The entries whose stop and target are looked at, those that had their last look, and the sizes that were told (A106).
    var watchedEntries: [String: WatchedEntry] = [:]
    var judgedEntries: Set<String> = []
    var toldPartSizes: Set<String> = []
    /// The ends that were told, by the id of their entry.
    var toldEnds: Set<String> = []
    /// The orders that the question of Cancel All on the screen names.
    var ordersInCancelAll: Set<String> = []
    /// The unshown open orders that the question of Cancel All on the screen names (`A230`).
    var unshownOrdersInCancelAll: [UnshownOrder] = []
    /// When Keel learned last that an order of its own never reached IBKR (A114).
    var lastNotArrivedAt: Date?
    /// The closing orders that wait for their cancels, those that were not sent and have an open cancel, and those of an earlier run that
    /// the lists are asked about, by the id of their entry on the disk (A114).
    var closingsUnderWay: [String: OrderQuestion] = [:]
    var closingsOnTheDisk: [String: ClosingOnTheDisk] = [:]
    var closingsLookedFor: Set<String> = []
    /// Looks at the stops of `stopsOfFailedClose` until it is clear what became of each (A216).
    var stopWatch: Task<Void, Never>?
    /// Protective stops last seen working for this account, kept across runs (A220 points 3 and 4).
    var loadedWatchedStops: [WatchedStop]?
    var hasJudgedWatchedStops = false
    var isJudgingWatchedStops = false
    var lastSavedWatchedStops: [WatchedStop]?
    var watchedStopsReadySince: Date?
    var watchedStopsTask: Task<Void, Never>?
    var handCancelledStops: Set<String> = []
    /// Since when each protective stop has been seen at work with the time in force it has, by permanent number and by order id (A220).
    var stopsSeenSince: [String: StopSeenSince] = [:]
}

struct FailedClose: Sendable {
    let order: OrderDraft?
    let error: BrokerError
}

struct UnansweredOrder: Sendable {
    /// `nil` for a change, a closing and a combination: they are made anew from the order, the position or the chain.
    let draft: OrderDraft?
    let sentence: String
    /// The order itself, for the notification.
    let order: OrderDraft?
    /// When it left Keel.
    let sentAt: Date
    /// The orders that a closing order takes the place of: they were cancelled before it left.
    var cancelled: [Order] = []
    /// The review that sent it: its words can change while the answer is away.
    var session: UUID?
    /// Its account was left before, and a notice has said that nobody knows.
    var wasToldAsLost = false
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

    var tradingPhrases: TradingPhrases { TradingPhrases(localizer: localizer, now: clock.now) }

    var currentTradeDate: TradeDate { SessionSchedule.usEquities.tradeDate(at: clock.now) }

    /// `Do not ask again today` holds until the trade date ends.
    public var isCancelAlertResting: Bool { suppressCancelOrderAlertToday && trading.cancelAlertRestsOn == currentTradeDate }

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
        var environment = OrderTicketEnvironment(
            contract: contract,
            quote: quote(for: contract),
            position: effectivePositions.first { $0.contract.holdingKey == contract.holdingKey },
            account: account,
            schedule: facts?.schedule,
            priceIncrementRule: facts?.priceIncrementRule,
            serverVersion: gatewayInfo?.serverVersion,
            supportedOrderTypes: facts.flatMap { $0.supportedOrderTypes.isEmpty ? nil : $0.supportedOrderTypes },
            aroundTheClock: aroundTheClockHours(of: contract),
            ineligibilityReason: facts?.ineligibilityReasons.first,
            gate: currentTradeGate(forSymbol: contract.symbol),
            now: clock.now,
            frozenSince: frozenMoment.map { localizer.standingTime($0, now: clock.now) },
            isReplaying: replayEngine.isReplaying,
            isDemo: isDemo,
            settings: settings,
            conditionContracts: known,
            conditionQuotes: quotes(for: known),
            localizer: localizer
        )
        environment.conditionLookup = conditionLookup
        environment.areServersAway = areServersAway
        environment.arePositionsKnown = arePositionsKnown || !connectionState.isConnected || replayEngine.isReplaying
        environment.isHalted = isTradingHalted(contract)
        environment.areOptionsClosed = closedOptionMark(of: contract) != nil
        environment.waitsForCancels = trading.closingsUnderWay.values.contains { $0.told?.contract.holdingKey == contract.holdingKey }
        environment.areOrdersKnown = areOrdersKnown || !connectionState.isConnected || replayEngine.isReplaying
        environment.areOrdersSilent = !environment.areOrdersKnown && areOrdersSilent
        if contract.kind == .option,
           let stock = known.first(where: { $0.symbol == contract.symbol && $0.kind != .option }) ?? brokerContract(forSymbol: contract.symbol) {
            let baseSchedule = trading.facts[stock.id]?.schedule ?? market.facts(stock).value?.schedule ?? stock.sessionSchedule()
            environment.stockSchedule = aroundTheClockHours(of: stock).map(baseSchedule.applying(aroundTheClock:)) ?? baseSchedule
        }
        if environment.quote?.bid == nil || environment.quote?.ask == nil {
            environment.lastKnownPrice = lastKnownPrice(of: contract, position: environment.position)
            environment.reasonForNoPrice = reasonForNoPrice(of: contract)
        }
        let held = environment.position?.quantity ?? 0
        let sent = openExercises(of: shownAccount) { $0.id == contract.id ? held : nil }.filter { $0.request.contract.id == contract.id }
        environment.ordersWithoutWord = ordersWithoutWord(for: contract)
        environment.ordersArrivedBeside = trading.arrivedBesideReview
        environment.soldCallCover = SoldCallCover(
            of: contract.symbol, positions: effectivePositions, workingOrders: effectiveOpenOrders, beside: [contract]
        )
        environment.heldCalls = HeldCalls(of: contract.symbol, positions: effectivePositions, workingOrders: effectiveOpenOrders)
        environment.sharesBesideExercise = sharesBesideExercise(of: contract)
        environment.exercisesSentToday = sent.reduce(0) { $0 + $1.request.quantity }
        environment.areExercisesOfToday = sent.allSatisfy { EasternWallTime(date: $0.sentAt).calendarDate == EasternWallTime(date: clock.now).calendarDate }
        return environment
    }

    /// How long the condition editor waits for the next letter before IBKR is asked about a symbol Keel has not met.
    static let pauseBeforeSymbolQuestion: Duration = .milliseconds(400)

    /// The condition editor stands on `text`; `nil` when it is closed. A symbol that Keel has not met is looked up at IBKR: when the editor
    /// opens at once, while somebody types after a short pause.
    public func watchConditionSymbol(_ text: String?) {
        let symbol = text.map(SymbolDirectory.normalizeSymbol)
        guard symbol != trading.conditionSymbol else { return }
        let isOpening = trading.conditionSymbol == nil
        trading.conditionSymbol = symbol
        trading.conditionSymbolPause?.cancel()
        trading.conditionSymbolPause = nil
        guard let symbol, !isOpening, knownContract(forSymbol: symbol) == nil else {
            trading.askedConditionSymbol = symbol
            return symbol == nil ? updateMarketNeeds() : tradingDidChange()
        }
        trading.conditionSymbolPause = Task { [weak self, clock] in
            do { try await clock.sleep(for: Self.pauseBeforeSymbolQuestion) } catch { return }
            guard let self, !Task.isCancelled, self.trading.conditionSymbol == symbol else { return }
            self.trading.askedConditionSymbol = symbol
            self.tradingDidChange()
        }
    }

    /// What IBKR said about the symbol of the condition editor, as far as it has been asked.
    private var conditionLookup: TicketSymbolLookup {
        let symbol = trading.conditionSymbol ?? ""
        guard symbol == trading.askedConditionSymbol, case .refused(let error) = market.facts(symbol) else {
            return TicketSymbolLookup(symbol: symbol, answer: .waiting)
        }
        return switch error {
        case .unknownSymbol, .scopeViolation: TicketSymbolLookup(symbol: symbol, answer: .unknown)
        default: TicketSymbolLookup(symbol: symbol, answer: .refused(refusalSentence(error)))
        }
    }

    /// The id of the working order that the open window or the open review changes, whether it still works or not.
    var idOfOrderInChange: String? {
        guard let sheet = overlays.sheet, sheet.id == Self.orderWindowSheetId || sheet.id == Self.reviewSheetId,
              let argument = sheet.argument, argument.hasPrefix(Self.changePrefix) else { return nil }
        return String(argument.dropFirst(Self.changePrefix.count))
    }

    /// The working order the open window changes.
    public var orderInChange: Order? {
        idOfOrderInChange.flatMap { id in liveOpenOrders.first { $0.id == id } }
    }

    /// The change of a working order as it stands: with what a row, a dragged line or this window left on it.
    public func changeTicket(for order: Order) -> OrderTicketViewModel? {
        guard let environment = orderTicketEnvironment(for: order.contract) else { return nil }
        var ticket = OrderTicketViewModel(modifying: order, environment: environment)
        if let pending = portfolioState.pendingModificationsByOrderId[order.id] { ticket.take(pending.patch) }
        return ticket
    }

    /// The working orders of the account, as the questions before Cancel All count them.
    var workingOrderCount: Int { liveOpenOrders.filter(\.status.isWorking).count }

    /// The working orders that Cancel All reaches. IBKR's one request for all of them takes those of every account of the login: with
    /// several accounts Keel cancels its own orders, and those of other programs go on working (`IBBroker.cancelAllOrders`).
    var ordersOfCancelAll: [Order] {
        let working = liveOpenOrders.filter(\.status.isWorking)
        guard accountDesk.login.count > 1 else { return working }
        return working.filter { $0.isPlacedByKeel(clientId: gatewayInfo?.clientId ?? 0) }
    }

    /// Open orders the Gateway reported that Keel does not show and that Cancel All will cancel (`reqGlobalCancel` runs only on a
    /// single-account login; `A230`).
    var unshownOrdersOfCancelAll: [UnshownOrder] {
        guard accountDesk.login.count <= 1 else { return [] }
        return liveUnshownOpenOrders.filter(\.isWorking)
    }

    /// Leaves the change that is being written on its order, where its row and its line on the chart show it. Nothing is sent.
    public func keepChange(of ticket: OrderTicketViewModel) {
        guard let id = ticket.modifiedOrder?.id else { return }
        let change = PortfolioPendingOrderModification.make(orderId: id, patch: ticket.patch, isOption: ticket.isOption, localizer: localizer)
        guard change?.patch != portfolioState.pendingModificationsByOrderId[id]?.patch else { return }
        portfolioState.pendingModificationsByOrderId[id] = change
        tradingDidChange()
    }

    /// The order window tells what of its draft cannot be read just now; nothing once it is closed.
    public func setUnreadDraftFields(of ticket: OrderTicketViewModel?) {
        let fields = ticket.map { $0.isModifying ? [] : $0.unreadPriceFields } ?? []
        guard trading.unreadDraftFields != fields else { return }
        trading.unreadDraftFields = fields
        tradingDidChange()
    }

    /// The open draft with the prices that Keel proposed at the market of this moment.
    func openDraftAtTheMarket() -> OrderDraft? { activeOrderDraft.map(atTheMarket) }

    private func atTheMarket(_ draft: OrderDraft) -> OrderDraft {
        guard !draft.isTouched || !draft.proposedPrices.isEmpty,
              let environment = orderTicketEnvironment(for: draft.contract) else { return draft }
        return OrderTicketViewModel.following(draft, in: environment)
    }

    /// The open order window: a new order or the change of a working one. Nil while it is closed.
    public func orderTicket() -> OrderTicketViewModel? {
        viewModelBuildCount &+= 1
        if let order = orderInChange { return changeTicket(for: order) }
        guard overlays.sheet?.id == Self.orderWindowSheetId else { return nil }
        guard let draft = activeOrderDraft, let environment = orderTicketEnvironment(for: draft.contract) else { return nil }
        return OrderTicketViewModel(draft: draft, environment: environment)
    }

    /// The trading schedule IBKR gave for `contract`, or the contract's own fallback schedule.
    func orderSchedule(of contract: Contract) -> SessionSchedule {
        trading.facts[contract.id]?.schedule ?? contract.sessionSchedule()
    }

    /// False when orders are blocked; an alert says why.
    func passesGate(for contract: Contract) -> Bool {
        // The review on screen says that its order is being sent.
        guard !isReviewBeingSent else { return false }
        if let reason = reasonToWait(for: contract) {
            showTradeGateAlert(reason: reason)
            return false
        }
        let gate = currentTradeGate(forSymbol: contract.symbol)
        if !gate.isAllowed { showTradeGateAlert(gate) }
        return gate.isAllowed
    }

    /// Confirm was pressed and IBKR has not answered: until then nothing takes the review away or begins it anew. Only the lock covers
    /// it, and only the end of Keel or another account ends it.
    public var isReviewBeingSent: Bool {
        guard let session = trading.review, isOrderReviewOpen else { return false }
        return session.outcome == nil && session.review.arming.isSending && !session.wasLeft
    }

    /// Why an order of this contract has to wait: another one has no answer yet.
    private func reasonToWait(for contract: Contract) -> String? {
        guard trading.onTheirWay[contract.id] != nil else { return nil }
        return localizer.format("review.onItsWay", tradingPhrases.contractLabel(contract))
    }

    /// The longest a window or a review that is about to open waits for IBKR. Then it opens with what is known.
    static let longestWaitForFacts: Duration = .seconds(3)

    /// Asks IBKR, once a trade date, for the price steps, order types and hours of a contract. Its quotes come while the
    /// surface that shows it can be seen. Returns with the answer, or without it when it takes too long; a late one still
    /// reaches the surface.
    public func loadFacts(for contract: Contract) async {
        addKnownContract(contract)
        syncOrderWindowNeeds()
        loadAroundTheClockHours(of: contract)
        if trading.factDates[contract.id] != currentTradeDate { await waitForFacts(of: contract) }
        await flushBrokerEvents()
        tradingDidChange()
    }

    private func waitForFacts(of contract: Contract) async {
        let question = trading.factQuestions[contract.id] ?? askForFacts(of: contract)
        let (answered, end) = AsyncStream.makeStream(of: Void.self)
        let clock = clock
        let limit = Task {
            try? await clock.sleep(for: Self.longestWaitForFacts)
            end.finish()
        }
        Task {
            await question.value
            end.finish()
        }
        for await _ in answered { break }
        limit.cancel()
    }

    private func askForFacts(of contract: Contract) -> Task<Void, Never> {
        let today = currentTradeDate
        let question = Task { [weak self, broker] in
            let facts = try? await broker.contractMetadata(for: contract)
            guard let self else { return }
            self.trading.factQuestions[contract.id] = nil
            guard let facts else { return }
            self.trading.facts[contract.id] = facts
            self.trading.factDates[contract.id] = today
            self.tradingDidChange()
            if facts.areHoursOpen == true { self.askForHoursLater(of: contract) }
        }
        trading.factQuestions[contract.id] = question
        return question
    }

    /// The calendar of IBKR had not come with the other facts: they are asked for again until it has (A118).
    private func askForHoursLater(of contract: Contract) {
        let clock = clock
        Task { [weak self, broker] in
            for pause in [2, 5, 15, 60, 300] {
                guard (try? await clock.sleep(for: .seconds(pause))) != nil, let self,
                      self.trading.facts[contract.id]?.areHoursOpen == true else { return }
                guard let facts = try? await broker.contractMetadata(for: contract), facts.areHoursOpen != true else { continue }
                self.trading.facts[contract.id] = facts
                return self.tradingDidChange()
            }
        }
    }

    /// Opens the order window for a contract: its kept draft, or a fresh one with the defaults of Settings. The window
    /// does not wait for IBKR; what IBKR says about the contract arrives while it is open.
    @discardableResult
    public func openOrderTicket(for contract: Contract, side: OrderSide) async -> Bool {
        let act = LoggedAct(log, "open-order-ticket", ["contract": contract, "side": side]); defer { act.end() }
        guard passesGate(for: contract), let environment = orderTicketEnvironment(for: contract) else { return act.no("passesGate(for: contract), let environment = orderTicketEnvironment(for: contract)") }
        let open = activeOrderDraft.flatMap { $0.contract.id == contract.id ? $0 : nil }
        let kept = open == nil ? parkedOrderDraftsByKey[contract.id] : nil
        let draft = turned(open ?? kept ?? OrderTicketViewModel.freshDraft(side: side, environment: environment), to: side)
        showOrderWindow(draft, isUnderReview: false, opened: kept.map { OpenedOrder(shown: draft, kept: $0) })
        await loadFacts(for: contract)
        return true
    }

    /// Opens the order window with a finished draft. It takes the place of a draft of the same
    /// contract, which undo brings back. With `reviews` it goes on to the review when nothing stands against the order;
    /// otherwise the window shows what is missing.
    @discardableResult
    public func openOrderTicket(draft: OrderDraft, reviews: Bool) async -> Bool {
        await openOrderTicket(draft: draft, reviews: reviews, focusesPrice: false)
    }

    /// The same with an order that Keel filled in: closed as it was opened, the window leaves no draft.
    @discardableResult
    func openOrderTicket(proposing draft: OrderDraft, focusesPrice: Bool = false) async -> Bool {
        await openOrderTicket(draft: draft, reviews: false, focusesPrice: focusesPrice, isProposal: true)
    }

    private func openOrderTicket(draft: OrderDraft, reviews: Bool, focusesPrice: Bool, isProposal: Bool = false) async -> Bool {
        let act = LoggedAct(log, "open-order-ticket", ["reviews": reviews]); defer { act.end() }
        guard passesGate(for: draft.contract) else {
            trading.contractFocusingPriceInTicket = nil
            return act.no("passesGate(for: draft.contract)")
        }
        let id = draft.contract.id
        let replaced = activeOrderDraft?.contract.id == id ? activeOrderDraft : parkedOrderDraftsByKey[id]
        showOrderWindow(draft, isUnderReview: false, focusesPrice: focusesPrice, opened: isProposal ? OpenedOrder(shown: draft) : nil)
        if let replaced, replaced != draft { await recordDiscard(of: replaced, redo: draft) }
        await loadFacts(for: draft.contract)
        // The user may have gone on, or left, while IBKR answered.
        if reviews, activeOrderDraft?.isSameOrder(as: draft) == true, let ticket = orderTicket() { openReview(of: ticket) }
        return true
    }

    /// Every `Modify…` of a working order of Keel leads here. A change that stands on the order already, written in its row or
    /// dragged on the chart, goes to the review; without one, or with one that cannot be sent as it is, the order window opens
    /// on the order. Nothing is sent, and no new order comes of it. An order from another program cannot be changed.
    @discardableResult
    public func openOrderChange(id: String) async -> Bool {
        let act = LoggedAct(log, "open-order-change", ["id": id]); defer { act.end() }
        guard let contract = showOrderChange(id: id) else { return act.no("let contract = showOrderChange(id: id)") }
        await loadFacts(for: contract)
        return true
    }

    /// The same for a button or a line on a chart, which do not wait for what IBKR says about the contract.
    @discardableResult
    public func openModifyOrderReview(orderId: String) -> Bool {
        let act = LoggedAct(log, "open-modify-order-review", ["orderId": orderId]); defer { act.end() }
        guard let contract = showOrderChange(id: orderId) else { return act.no("let contract = showOrderChange(id: orderId)") }
        Task { [weak self] in await self?.loadFacts(for: contract) }
        return true
    }

    private func showOrderChange(id: String) -> Contract? {
        guard let order = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }),
              passesGate(for: order.contract), let ticket = changeTicket(for: order) else { return nil }
        let check = canOrderBeModified(order)
        guard check.allowed else {
            showTradeGateAlert(reason: check.reason)
            return nil
        }
        if !ticket.patch.isEmpty, ticket.reviewDisabledReason == nil {
            start(
                .order(in: ticket, workingOrders: liveOpenOrders, clientId: order.clientId),
                showing: .standalone(argument: Self.changePrefix + id)
            )
        } else {
            closeOrderWindowParkingDraft()
            openSheet(Self.orderWindowSheetId, argument: Self.changePrefix + id)
            watchTrading()
        }
        return order.contract
    }

    /// The changed order filled or was cancelled meanwhile: there is nothing left to change.
    private func closeChangeWithoutOrder() {
        guard idOfOrderInChange != nil, orderInChange == nil,
              trading.review?.review.arming.isSending != true else { return }
        endReview()
        closeOrderWindowParkingDraft()
        Task { [weak self] in
            await self?.postTradingNote(self?.localizer.string("review.stale.order"), in: Self.orderNotes, kind: .warning, atBell: .unread)
        }
    }

    /// Takes an edit of the order window. A review of the old draft closes.
    public func updateOrderDraft(_ draft: OrderDraft) {
        guard let current = activeOrderDraft, current.contract.id == draft.contract.id, current != draft, !isReviewBeingSent else { return }
        let closesReview = isOrderReviewOpen
        setOrderDraft(draft, isReviewOpen: false)
        if closesReview {
            let text = localizer.string("review.stale.draft")
            trading.draftNoteOwner = (text, draft.contract.id)
            Task { [weak self] in await self?.postTradingNote(text, in: Self.draftNotes) }
        }
    }

    /// The note about a draft for the order window of its contract. The window of another one does not show it.
    public func draftNote(forContractId id: String) -> InlineNote? {
        guard let note = undoSnapshot.note(for: Self.draftNotes), !note.isOutsideWindow, let owner = trading.draftNoteOwner,
              owner.contractId == id, owner.text == note.text else { return nil }
        return note
    }

    /// Closes the window. A draft the user worked on stays and can be resumed.
    public func closeOrderWindow() async {
        let act = LoggedAct(log, "close-order-window"); defer { act.end() }
        guard !isReviewBeingSent else { act.no("isReviewBeingSent"); return }
        let keptName = draftThatStays.map { tradingPhrases.contractLabel($0.contract) }
        closeOrderWindowParkingDraft()
        if let keptName {
            await postTradingNote(
                localizer.format("ticket.draft.kept", keptName),
                detail: localizer.string("ticket.draft.keptText"),
                in: Self.draftNotes,
                isOutsideWindow: true
            )
        }
    }

    /// Discard Change in the order window: the order goes on as it is, and the window closes.
    public func discardOrderChange() async {
        let act = LoggedAct(log, "discard-order-change"); defer { act.end() }
        guard !isReviewBeingSent else { act.no("isReviewBeingSent"); return }
        guard let id = idOfOrderInChange else { act.no("idOfOrderInChange"); return }
        // The person gave it up and sees the order as it was: nothing says so (A124).
        let dropped = takeChangeOff(id)
        closeOrderWindowParkingDraft()
        tradingDidChange()
        if let dropped { await recordDrop(dropped) }
    }

    /// × beside a changed price, on a chart or in a row: the order goes on as it is. Undo brings the change back, Redo drops it again. None of
    /// it is sent.
    public func discardChange(ofOrder id: String) async {
        let act = LoggedAct(log, "discard-change", ["orderId": id]); defer { act.end() }
        guard !(isReviewBeingSent && idOfOrderInChange == id) else { act.no("isReviewBeingSent"); return }
        guard portfolioState.pendingModificationsByOrderId[id] != nil else { act.no("there is no change"); return }
        let dropped = takeChangeOff(id)
        tradingDidChange()
        if let dropped { await recordDrop(dropped) }
    }

    private func takeChangeOff(_ id: String) -> DroppedChange? {
        guard let old = portfolioState.pendingModificationsByOrderId.removeValue(forKey: id) else { return nil }
        trading.changeTurns += 1
        return liveOpenOrders.first { $0.id == id }.map { DroppedChange(old, of: $0) }
    }

    private func recordDrop(_ drop: DroppedChange) async {
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let entry = await undoStack.record(
            label: localizer.string("ticket.action.discardChange"),
            undo: { [weak self] in await self?.takeBack(drop) },
            redo: { [weak self] in await self?.repeats(drop) }
        )
        await refreshTradingNotes()
        let known = Set((undoSnapshot.undoEntries + undoSnapshot.redoEntries).map(\.id))
        trading.drops = trading.drops.filter { known.contains($0.key) }
        trading.drops[entry.id] = drop
    }

    private func takeBack(_ drop: DroppedChange) async {
        let id = drop.order.id
        guard await isAsItWas(drop.order) else { return }
        drop.newer = portfolioState.pendingModificationsByOrderId[id]
        setChange(drop.old, of: id)
    }

    /// A change that was written since then stays.
    private func repeats(_ drop: DroppedChange) async {
        let id = drop.order.id
        guard portfolioState.pendingModificationsByOrderId[id]?.patch == drop.old.patch else { return }
        setChange(drop.newer, of: id)
    }

    private func setChange(_ change: PortfolioPendingOrderModification?, of id: String) {
        portfolioState.pendingModificationsByOrderId[id] = change
        trading.changeTurns += 1
        tradingDidChange()
    }

    /// Whether the order still works on the terms the change was written for; otherwise a note says why the change does not come back.
    private func isAsItWas(_ old: Order) async -> Bool {
        let now = liveOpenOrders.first { $0.id == old.id && $0.status.isWorking }
        if let now, now.status != .pendingCancel, now.status != .preCancelled, Self.terms(of: now) == Self.terms(of: old) { return true }
        let text = localizer.string(now == nil ? "review.stale.order" : "ticket.change.notBack")
        let isInWindow = idOfOrderInChange == old.id
        if isInWindow { trading.draftNoteOwner = (text, old.contract.id) }
        await postTradingNote(text, in: isInWindow ? Self.draftNotes : Self.orderNotes, kind: .warning)
        return false
    }

    /// What was asked for. The stop of a trailing order and the limit behind it run with the market.
    private static func terms(of order: Order) -> OrderDraft {
        var draft = OrderTicketViewModel.draft(for: order)
        if draft.trailing != nil { (draft.stopPrice, draft.limitPrice, draft.triggerPrice, draft.initialStop) = (nil, nil, nil, nil) }
        return draft
    }

    /// Clear in the order window. Undo brings the old draft back, Redo the one that stood there instead.
    public func clearOrderDraft() async {
        let act = LoggedAct(log, "clear-order-draft"); defer { act.end() }
        guard var ticket = orderTicket(), !ticket.isModifying else { act.no("var ticket = orderTicket(), !ticket.isModifying"); return }
        let old = ticket.clear()
        updateOrderDraft(ticket.draft)
        guard old.isTouched else { act.no("old.isTouched"); return }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let text = localizer.format("ticket.draft.cleared", tradingPhrases.contractLabel(old.contract))
        trading.draftNoteOwner = (text, old.contract.id)
        let clear = ClearedDraft(old)
        let entry = await undoStack.record(
            label: localizer.string("ticket.draft.undoClear"),
            area: Self.draftNotes,
            noteText: text,
            undo: { [weak self] in await self?.takeBack(clear) },
            redo: { [weak self] in await self?.repeats(clear) }
        )
        if activeOrderDraft?.contract.id == old.contract.id { trading.clears[entry.id] = clear }
        await refreshTradingNotes()
    }

    private func takeBack(_ clear: ClearedDraft) {
        clear.newer = activeOrderDraft?.contract.id == clear.old.contract.id ? activeOrderDraft : nil
        restoreOrderDraft(clear.old)
    }

    private func repeats(_ clear: ClearedDraft) {
        // With the window closed a draft that nobody has touched is not kept.
        if let newer = clear.newer, newer.isTouched || activeOrderDraft?.contract.id == newer.contract.id {
            restoreOrderDraft(newer, replacing: clear.old)
        } else {
            dropOrderDraft(clear.old)
        }
    }

    /// Whether Undo or Redo in the order window has a Clear of its own draft to take back or to repeat, or the dropped change of its own
    /// order: the newest change of all, with nothing written into the old draft since. Any other change stands behind the window and stays
    /// (`A210`, `A217`).
    public func reachesClear(_ command: CommandId) -> Bool {
        guard !isLocked else { return false }
        if let id = idOfOrderInChange { return reachesDrop(command, ofOrder: id) }
        guard isOrderFormOpen, let draft = activeOrderDraft else { return false }
        switch command {
        case .undo: return undoSnapshot.topUndo.flatMap { trading.clears[$0.id] }.map { draft.contract.id == $0.old.contract.id } == true
        case .redo: return undoSnapshot.topRedo.flatMap { trading.clears[$0.id] }.map { draft.isSameOrder(as: $0.old) } == true
        default: return false
        }
    }

    private func reachesDrop(_ command: CommandId, ofOrder id: String) -> Bool {
        guard overlays.sheet?.id == Self.orderWindowSheetId, overlays.confirmationAlert == nil, !isOrderReviewOpen else { return false }
        switch command {
        case .undo: return undoSnapshot.topUndo.flatMap { trading.drops[$0.id] }?.order.id == id
        case .redo:
            guard let drop = undoSnapshot.topRedo.flatMap({ trading.drops[$0.id] }), drop.order.id == id else { return false }
            return portfolioState.pendingModificationsByOrderId[id]?.patch == drop.old.patch
        default: return false
        }
    }

    /// Undo or Redo in the order window. What is on its way comes first: afterwards the newest change can be another one.
    public func performInOrderWindow(_ command: CommandId) async {
        let act = LoggedAct(log, "perform-in-order-window", ["command": command.rawValue]); defer { act.end() }
        _ = await changesOnTheWay.beginAfterAll()
        changesOnTheWay.end()
        guard reachesClear(command) else { act.no("reachesClear(command)"); return }
        if command == .undo { await performUndo(entryId: undoSnapshot.topUndo?.id) } else { await performRedo() }
    }

    /// Keeps a draft that a figure in a row of Portfolio made. It takes the place of the open or the kept draft of its contract, which
    /// undo brings back. False when a draft would have to go and no order can be written now: then that one stays.
    func keepDraftOfRow(_ draft: OrderDraft) async -> Bool {
        let id = draft.contract.id
        let isOpen = activeOrderDraft?.contract.id == id && !isReviewBeingSent
        let replaced = isOpen ? activeOrderDraft : parkedOrderDraftsByKey[id]
        let gate = currentTradeGate(forSymbol: draft.contract.symbol)
        guard replaced?.isTouched != true || gate.isAllowed else {
            raiseT16GateAlert(gate)
            return false
        }
        if isOpen { clearT16ActiveOrderDraft() }
        parkOrderDraftDirectly(draft)
        if let replaced, let kept = parkedOrderDraftsByKey[id], !replaced.isSameOrder(as: kept) { await recordDiscard(of: replaced, redo: kept) }
        return true
    }

    /// Discards the open or the kept draft of a contract. Undo brings it back as a kept one.
    @discardableResult
    public func discardOrderDraft(contractId: String) async -> Bool {
        let act = LoggedAct(log, "discard-order-draft", ["contractId": contractId]); defer { act.end() }
        let isOpen = activeOrderDraft?.contract.id == contractId
        guard let draft = isOpen ? activeOrderDraft : parkedOrderDraftsByKey[contractId] else { return act.no("let draft = isOpen ? activeOrderDraft : parkedOrderDraftsByKey[contractId]") }
        guard !isOpen || !isReviewBeingSent else { return act.no("!isReviewBeingSent") }
        if isOpen {
            setOrderDraft(nil, isReviewOpen: false)
            closeOrderWindowParkingDraft()
        }
        parkOrderDraft(nil, key: contractId)
        await recordDiscard(of: draft)
        return true
    }

    /// An order that was sent and has no answer may stand at IBKR: its draft never comes back by undo.
    func recordDiscard(of draft: OrderDraft, redo next: OrderDraft? = nil) async {
        guard draft.isTouched, !isUnanswered(draft) else { return }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        let text = localizer.format("ticket.draft.discarded", tradingPhrases.contractLabel(draft.contract))
        // Only the window of the draft that took its place says so.
        trading.draftNoteOwner = next.map { (text, $0.contract.id) }
        await undoStack.record(
            label: localizer.string("ticket.draft.undoDiscard"),
            area: Self.draftNotes,
            noteText: text,
            undo: { [weak self] in await self?.restoreOrderDraft(draft, replacing: next) },
            redo: { [weak self] in
                if let next { await self?.restoreOrderDraft(next, replacing: draft) } else { await self?.dropOrderDraft(draft) }
            }
        )
        await refreshTradingNotes()
    }

    private func restoreOrderDraft(_ draft: OrderDraft, replacing expected: OrderDraft? = nil) {
        if activeOrderDraft?.contract.id == draft.contract.id {
            setOrderDraft(atTheMarket(draft), isReviewOpen: false)
        } else if parkedOrderDraftsByKey[draft.contract.id].map({ expected.map($0.isSameOrder(as:)) == true }) ?? true {
            parkOrderDraft(draft, key: draft.contract.id)
        }
    }

    /// A draft that was written since then stays.
    private func dropOrderDraft(_ draft: OrderDraft) {
        guard parkedOrderDraftsByKey[draft.contract.id]?.isSameOrder(as: draft) == true else { return }
        parkOrderDraft(nil, key: draft.contract.id)
    }

    func postTradingNote(
        _ text: String?,
        detail: String? = nil,
        in area: UndoArea,
        kind: InlineNoteKind = .info,
        atBell: InlineNoteAtBell = .quietly,
        isOutsideWindow: Bool = false
    ) async {
        guard let text else { return }
        await undoStack.postNote(in: area, text: text, detail: detail, kind: kind, atBell: atBell, isOutsideWindow: isOutsideWindow)
        await refreshTradingNotes()
    }
}

// MARK: - Review

extension KeelStore {
    /// The review on screen, until its sheet closes: also while its order is on the way to IBKR. Whatever opens a review
    /// starts it; asking for it starts nothing.
    public func openedReview() -> OrderReviewSession? {
        isReviewOnScreen ? trading.review : nil
    }

    /// Review in the order window: a new order, or the change of a working one. False while something stands against it.
    @discardableResult
    public func openReview(of ticket: OrderTicketViewModel) -> Bool {
        let act = LoggedAct(log, "open-review"); defer { act.end() }
        guard passesGate(for: ticket.draft.contract), ticket.reviewDisabledReason == nil else { return act.no("passesGate(for: ticket.draft.contract), ticket.reviewDisabledReason == nil") }
        if ticket.isModifying { keepChange(of: ticket) }
        start(
            .order(in: ticket, workingOrders: liveOpenOrders, clientId: gatewayInfo?.clientId ?? 0),
            showing: .orderWindow(draft: ticket.isModifying ? activeOrderDraft : ticket.draft)
        )
        return true
    }

    /// The position that `Close Position…` and `Add Stop…` act on: the one whose row is selected, else that of
    /// the symbol which the menu names. Nil: the menu dims both.
    public var positionForTradeMenu: Position? {
        let held = effectivePositions.filter { $0.quantity != 0 }
        if case .position(let id)? = markedSelection, let selected = held.first(where: { $0.id == id }) { return selected }
        // The row of an order or a fill of an option names its contract too: never the shares, and never another option.
        if let contract = optionOfSelectedRow { return held.first { $0.contract.id == contract.id } }
        return heldPosition(ofSymbol: effectiveTradeSymbol, in: held)
    }

    /// The shares held of a symbol. A symbol names no option: which of them is meant only a contract can say (A87).
    private func heldPosition(ofSymbol symbol: String, in held: [Position]) -> Position? {
        held.first { $0.contract.symbol == symbol && $0.contract.kind != .option }
    }

    private func reviewClosing(of position: Position) {
        guard let environment = reviewEnvironment(for: position.contract) else { return }
        switch OrderReviewViewModel.close(
            environment: environment, workingOrders: liveOpenOrders, clientId: gatewayInfo?.clientId ?? 0
        ) {
        case .success(let review):
            start(review, showing: .standalone(argument: position.contract.id))
        case .failure(let refusal):
            Task { [weak self] in await self?.postTradingNote(refusal.text, in: Self.orderNotes, kind: .warning) }
        }
    }

    /// Reviews the closing of a position, shares or one option contract.
    @discardableResult
    public func openClosingReview(contractId: String) async -> Bool {
        let act = LoggedAct(log, "open-closing-review", ["contractId": contractId]); defer { act.end() }
        guard let position = effectivePositions.first(where: { $0.contract.id == contractId && $0.quantity != 0 }),
              passesGate(for: position.contract) else { return act.no("let position = effectivePositions.first(where: { $0.contract.id == contractId && $0.qua...") }
        // The price comes from the quote; the rest may arrive while the sheet is open.
        if quote(for: position.contract) == nil {
            let (sheet, review) = (overlays.sheet, trading.review)
            trading.contractToClose = position.contract
            await loadFacts(for: position.contract)
            await waitForClosingPrice(of: position)
            trading.contractToClose = nil
            // The wait can take seconds: what was opened, sent or locked meanwhile is not covered by this review (JN3-S4).
            guard !isLocked, !isReviewBeingSent, overlays.sheet == sheet, trading.review === review, passesGate(for: position.contract),
                  let position = effectivePositions.first(where: { $0.contract.id == contractId && $0.quantity != 0 }) else {
                syncOrderWindowNeeds()
                return act.no("something else was opened, sent or locked while the price was awaited")
            }
            reviewClosing(of: position)
        } else {
            reviewClosing(of: position)
        }
        await loadFacts(for: position.contract)
        return true
    }

    /// Reviews the strategy beside the option chain.
    @discardableResult
    public func openComboReview(_ subject: ComboReviewSubject) async -> Bool {
        let act = LoggedAct(log, "open-combo-review"); defer { act.end() }
        guard passesGate(for: subject.draft.contract),
              var environment = reviewEnvironment(for: subject.draft.contract) else { return act.no("passesGate(for: subject.draft.contract), let environment = reviewEnvironment(for: ...") }
        for contract in subject.draft.comboLegs.compactMap(\.contract) {
            if let q = quote(for: contract) { environment.conditionQuotes[contract.id] = q }
        }
        start(.combination(subject, environment: environment), showing: .standalone(argument: nil))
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
        guard let environment = reviewEnvironment(for: contract) else { return nil }
        switch OrderReviewViewModel.exercise(action, quantity: quantity, environment: environment, workingOrders: liveOpenOrders) {
        case .success(let review):
            start(review, showing: .standalone(argument: nil))
            return nil
        case .failure(let refusal):
            return refusal
        }
    }

    private enum ReviewPresentation {
        case standalone(argument: String?)
        case orderWindow(draft: OrderDraft?)
        case alreadyPresented
    }

    @discardableResult
    private func start(
        _ review: OrderReviewViewModel,
        showing presentation: ReviewPresentation = .alreadyPresented
    ) -> OrderReviewSession {
        // The review sends in the account it was opened in, or not at all.
        let account = review.accountNumber
        let session = OrderReviewSession(review: review, clock: clock, actions: OrderReviewSession.Actions(
            preview: { [weak self] request in
                guard let self else { throw CancellationError() }
                return try await self.previewOrder(request)
            },
            send: { [weak self] submission in
                guard let self else { throw CancellationError() }
                // The review as it is now: the limit of a closing order has followed the market, the size or the hours were changed in it.
                let session = self.trading.review
                let review = session?.review ?? review
                let draft = review.kind == .place ? review.ticket?.draft : nil
                let sentAt = self.clock.now
                let contractId = review.environment.contract.id
                self.trading.onTheirWay[contractId, default: 0] += 1
                defer {
                    let left = (self.trading.onTheirWay[contractId] ?? 1) - 1
                    self.trading.onTheirWay[contractId] = left > 0 ? left : nil
                    self.endQuitQuestionIfAnswered()
                }
                var toReplace: [Order] = []
                // What an earlier try has left to follow is this one's from here on, and goes on being followed when it does not leave.
                var followed: [String: StopOfAFailedClose] = [:]
                do {
                    switch submission {
                    case .place(let request):
                        // Whoever sent an order meant it: refused, it stays as a draft.
                        self.trading.openedOrder = nil
                        let replaced = self.liveOpenOrders.filter { request.cancelsWorkingOrderIds.contains($0.id) }
                        toReplace = replaced
                        for order in replaced { followed[order.id] = self.trading.stopsOfFailedClose.removeValue(forKey: order.id) }
                        let order = try await self.placeOrder(request, draft: draft, told: review.reviewedDraft)
                        if account == self.shownAccount {
                            self.trading.sentOrderId = order.id
                            if !replaced.isEmpty { self.trading.replacedOrders[order.id] = replaced }
                            if let combo = review.combo { self.trading.sentStrategy = SentStrategy(orderId: order.id, subject: combo) }
                        }
                        await self.tellSent(order)
                    case .modify(let id, let patch):
                        let order = try await self.modifyOrder(id: id, patch: patch, in: account, told: review.reviewedDraft)
                        if account == self.shownAccount {
                            self.trading.sentOrderId = order.id
                            self.dropPendingOrderModification(orderId: id)
                        }
                        await self.notify(.changed, order)
                    case .exercise(let request):
                        if account == self.shownAccount { self.trading.sentOrderId = nil }
                        try await self.exerciseOption(request)
                    }
                } catch BrokerError.answerUnknown(let id, let isChange, let cancelled) {
                    self.logOrderWithoutAnswer(id: id, isChange: isChange)
                    guard account == self.shownAccount else {
                        await self.tellOfLostAnswer(review.reviewedDraft, in: account, cancelled: cancelled)
                        throw BrokerError.answerUnknown(id: id, isChange: isChange, cancelled: cancelled)
                    }
                    self.trading.unanswered[id] = UnansweredOrder(
                        draft: draft, sentence: review.sentence, order: review.reviewedDraft, sentAt: sentAt,
                        cancelled: cancelled, session: session?.id
                    )
                    // The sheet was left meanwhile: its draft is kept back here, not offered.
                    if !self.isReviewOnScreen, let draft { self.forgetSentDraft(draft) }
                    throw BrokerError.answerUnknown(id: id, isChange: isChange, cancelled: cancelled)
                } catch let error as BrokerError where error.isCloseHeldBack {
                    await self.followCancels(ofFailedClose: error, among: toReplace, in: account)
                    self.trading.cancelsSent.subtract(Set(toReplace.map(\.id)).subtracting(error.cancelledByClosing.map(\.id)))
                    guard !error.cancelledByClosing.isEmpty else { throw error }
                    let failed = FailedClose(order: review.reviewedDraft, error: error)
                    session?.failedClose = failed
                    if account == self.shownAccount { self.trading.failedClose = failed } else { await self.tell(failed, in: account) }
                    throw error
                } catch {
                    self.trading.cancelsSent.subtract(toReplace.map(\.id))
                    if account == self.shownAccount { await self.followAgain(followed) }
                    throw error
                }
            }
        ))
        let install: (SheetOverlay?) -> Void = { sheet in
            self.endReview()
            self.trading.review = session
            self.trading.reviewSheet = sheet
            let shown = self.shownQuote(of: review.environment.contract, at: self.clock.now)
            self.orderThreads.reviewOpened(
                review, changes: review.kind == .modify ? self.idOfOrderInChange : nil, quote: shown?.quote, quoteAge: shown?.age
            )
            self.logState(why: "a review opened")
            self.watchTrading()
            session.start()
        }
        let wasPresenting = trading.isPresentingReview
        trading.isPresentingReview = true
        defer { trading.isPresentingReview = wasPresenting }
        switch presentation {
        case .standalone(let argument):
            showReview(argument: argument) { sheet in install(sheet) }
        case .orderWindow(let draft):
            setOrderDraft(draft, isReviewOpen: true) { sheet in install(sheet) }
        case .alreadyPresented:
            install(overlays.sheet)
        }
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
        guard !trading.isPresentingReview, let session = trading.review, session.outcome == nil else { return }
        guard isReviewOnScreen else {
            if !session.review.arming.isSending { endReview() }
            return
        }
        if var environment = reviewEnvironment(for: session.review.environment.contract) {
            if session.review.kind == .combo {
                for contract in session.review.combo?.draft.comboLegs.compactMap(\.contract) ?? [] {
                    if let q = quote(for: contract) { environment.conditionQuotes[contract.id] = q }
                }
            }
            if !session.review.arming.isSending, environment.gate.isAllowed, let reason = reasonToWait(for: environment.contract) {
                environment.gate = TradeActionGate(isAllowed: false, reason: reason)
            }
            session.receive(environment, workingOrders: liveOpenOrders, finishedOrders: liveCompletedOrders, positions: effectivePositions)
            if session.review.kind == .close, overlays.sheet?.id == Self.orderWindowSheetId, !session.review.arming.isSending { keepDraftOfReview() }
        }
    }

    func endReview() {
        let session = trading.review
        trading.review = nil
        trading.reviewSheet = nil
        trading.failedClose = nil
        trading.arrivedBesideReview = []
        if let session { orderThreads.reviewClosed(why: session.outcome == nil ? "left" : "sent") }
        session?.onChange = nil
        session?.cancel()
    }

    /// The review of the ticket in the open window, whatever stands against the order; the sheet says it.
    func startReviewOfOpenTicket() {
        guard let ticket = orderTicket() else { return }
        start(.order(in: ticket, workingOrders: liveOpenOrders, clientId: gatewayInfo?.clientId ?? 0))
    }

    func abortActiveReviewForShutdown() {
        let session = trading.review
        trading.review = nil
        trading.reviewSheet = nil
        session?.abandon()
    }

    /// Trades in other hours, after IBKR refused the chosen ones (10378). The draft of the window follows.
    public func useHoursInReview(_ choice: TradingHoursChoice) {
        let act = LoggedAct(log, "use-hours-in-review", ["choice": String(describing: choice)]); defer { act.end() }
        trading.review?.useHours(choice)
        keepDraftOfReview()
    }

    /// Takes the size IBKR suggests in its preview. The draft of the window follows.
    public func useSuggestedSizeInReview() {
        let act = LoggedAct(log, "use-suggested-size-in-review"); defer { act.end() }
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
        guard let session = trading.review, !session.review.arming.isSending else { return leaveSendingReview() }
        endReview()
        if session.review.isAnswerUnknown {
            closeOrderWindowParkingDraft()
        } else if overlays.sheet?.id == Self.orderWindowSheetId {
            setOrderDraft(activeOrderDraft, isReviewOpen: false)
        } else {
            closeOrderWindowParkingDraft()
        }
    }

    /// Sends the reviewed order only when `shown` matches the open review session and content version (`A188`).
    /// Once IBKR has it the sheet closes and a note repeats the order; a refusal stays in the sheet, or becomes a note when left.
    public func confirmReview(shown: ShownReview?) async {
        guard let session = trading.review, let sheet = trading.reviewSheet else {
            log.write(.do, "confirm-review", ["result": "refused", "why": "no review is open"])
            return
        }
        guard let shown, shown == session.shownIdentity else {
            let sameSession = shown?.sessionId == session.id
            log.write(.do, "confirm-review", [
                "result": "refused",
                "why": shown == nil ? "review not drawn" : (sameSession ? "shown review version differs" : "shown review differs"),
                "kind": session.review.kind.rawValue
            ])
            if !sameSession { session.restartArming() }
            tradingDidChange()
            return
        }
        // Snapshot what the user had before them when pressing Confirm (`A188` item 16).
        let beforeKind = session.review.kind
        let beforeSubmission = session.review.submission
        let beforeWarnings = session.review.warnings
        let beforeRegime = session.review.exerciseStockPriceRegime

        // Another order of this contract may have left since the last look.
        if trading.onTheirWay[session.review.environment.contract.id] != nil { refreshReview() }
        // For an exercise, judge by the store's state of this very moment (`A180`).
        if session.review.kind == .exercise, session.outcome == nil, !session.review.arming.isSending {
            refreshReview()
        }
        let closingHeldBack = holdsBackClosing(session)

        // Last check before sending (`A188` item 16): nothing material may have changed between the check and `session.confirm()`.
        let afterKind = session.review.kind
        let afterSubmission = session.review.submission
        let afterWarnings = session.review.warnings
        let sameKind = afterKind == beforeKind
        let sameSubmission = afterSubmission == beforeSubmission
        let sameRegime = afterKind != .exercise || session.review.exerciseStockPriceRegime == beforeRegime
        let onlyPriceText = OrderReviewViewModel.hasOnlyPriceTextChange(
            kind: afterKind, from: beforeWarnings, to: afterWarnings
        )
        if closingHeldBack || !sameKind || !sameSubmission || !sameRegime || !onlyPriceText {
            log.write(.do, "confirm-review", [
                "result": "refused",
                "why": closingHeldBack ? "the market has left the limit of the closing order" : "review changed before sending",
                "kind": afterKind.rawValue
            ])
            session.restartArming()
            tradingDidChange()
            return
        }
        let canSend = session.outcome == nil && session.review.footer.isConfirmEnabled
        let why = canSend ? nil : session.review.footer.statusText
        if canSend {
            let shown = shownQuote(of: session.review.environment.contract, at: clock.now)
            orderThreads.confirmed(session.review, quote: shown?.quote, quoteAge: shown?.age)
            logState(why: "confirm")
        }
        await session.confirm()
        let isSent = session.outcome != nil
        log.write(.do, "confirm-review", [
            "result": isSent ? "done" : "refused", "why": isSent ? nil : why ?? session.review.preview.refusalText
        ])
        // Its notes and its draft went with the account.
        guard session.review.accountNumber == shownAccount else { return }
        let isCurrent = trading.review === session
        if case .sent(let text)? = session.outcome {
            let isOnScreen = isCurrent && isReviewOnScreen
            if isCurrent { endReview() }
            if sheet.id == Self.orderWindowSheetId, sheet.argument == nil, let sent = session.review.ticket?.draft {
                forgetSentDraft(sent)
            }
            if isOnScreen { closeOrderWindowParkingDraft() }
            let sentId = trading.sentOrderId
            let hasWord = sentId.map { trading.withoutWord[$0] == nil } ?? true
            await postTradingNote(
                hasWord ? text : localizer.format("sent.note.unconfirmed", session.review.sentence), in: Self.orderNotes, kind: hasWord ? .info : .warning,
                atBell: .already
            )
            await startFollowingSentOrder(id: sentId, sentence: session.review.sentence)
        } else if session.wasLeft {
            await tellLeftClosing(session, isCurrent: isCurrent)
        } else if isCurrent, !isReviewOnScreen {
            let reason = session.review.preview.refusalText
            endReview()
            await postTradingNote(reason, in: Self.orderNotes, kind: .warning, atBell: .unread)
        }
    }

    func isUnanswered(_ draft: OrderDraft) -> Bool { trading.unanswered.values.contains { $0.draft == draft } }

    /// What the lists of the next connection say about an order or a change whose answer was lost: the review says it when it is
    /// still open, a notification otherwise. A draft that never arrived is offered again.
    func resolveUnansweredOrder(id: String, isChange: Bool, hasArrived: Bool, order: Order?) async {
        // Nobody asks any more, or not yet: `findKeptOrders` reads the questions of an account when it is on show again.
        // One whose answer was lost this moment is on its way to the disk, and its review does not know it yet.
        if trading.unanswered[id] == nil { await ordersAnswered() }
        guard let lost = trading.unanswered[id] else { return order.map(takeOrder) ?? () }
        // Not in the lists of today says nothing about an order of yesterday.
        if !hasArrived, !isChange, isBeyondLists(lost.sentAt) { return await leaveOrderUnknown(id: id) }
        trading.unanswered[id] = nil
        let account = shownAccount
        await tellResolved(lost, id: id, isChange: isChange, hasArrived: hasArrived, order: order)
        // Last: when Keel ends in between, the next start tells it again instead of never.
        if let account { await forgetQuestion(id, of: account) }
    }

    private func tellResolved(_ lost: UnansweredOrder, id: String, isChange: Bool, hasArrived: Bool, order: Order?) async {
        if let order { takeOrder(order) }
        let shown = isReviewOnScreen ? trading.review : nil
        let session = shown?.review.isAnswerUnknown == true && shown?.id == lost.session ? shown : nil
        guard hasArrived else {
            if let session {
                session.resolve(hasArrived: false)
                return
            }
            if let draft = lost.draft, activeOrderDraft?.contract.id != draft.contract.id, parkedOrderDraftsByKey[draft.contract.id] == nil {
                parkOrderDraft(draft, key: draft.contract.id)
            }
            await notifyLost(lost, id: id, order: order, isChange: isChange)
            return
        }
        guard let order else { return }
        if session == nil { noteArrivalBesideReview(lost.order) }
        if isChange { dropPendingOrderModification(orderId: id) }
        // The note, the bell and a refusal that comes later name what went for it (A106).
        if !lost.cancelled.isEmpty { trading.replacedOrders[order.id] = lost.cancelled }
        if !isChange { await noteSentTime(of: order, at: lost.sentAt, replaced: lost.cancelled) }
        if let session {
            session.resolve(hasArrived: true)
            endReview()
            if let draft = lost.draft { forgetSentDraft(draft) }
            closeOrderWindowParkingDraft()
            await postTradingNote(session.review.sentText, in: Self.orderNotes, atBell: .already)
            await startFollowingSentOrder(id: order.id, sentence: session.review.sentence)
        } else if let draft = lost.draft {
            forgetSentDraft(draft)
        }
        // One of an earlier run can have ended while Keel was closed: the bell says how, as the banner does. An end in this run is told by
        // a message of its own.
        let noticeId = isChange ? nil : noticeId(ofSent: id, at: lost.sentAt)
        switch order.status {
        case _ where !lost.isOfEarlierRun: await notify(isChange ? .changed : .placed, order, isUnread: true)
        case .inactive where !lost.cancelled.isEmpty:
            await tellEnd(
                order, as: .rejected, id: noticeId, detail: order.rejectReason.map { "IBKR: \($0)." } ?? "",
                replaced: await takeReplaced(by: order.id)
            )
        case .inactive:
            await notify(.rejected, order, id: noticeId, tellsOrder: false, detail: order.rejectReason.map { "IBKR: \($0)." } ?? "", isUnread: true)
        case .cancelled where !lost.cancelled.isEmpty, .apiCancelled where !lost.cancelled.isEmpty:
            let isUnseen = liveCompletedOrders.first(where: { $0.order.id == order.id })?.isEndedUnseen == true
            await tellEnd(
                order, as: isUnseen ? .endedUnseen : .cancelled, id: noticeId,
                detail: isUnseen ? Localizer.english.string("became.fact.unseen") : "",
                replaced: await takeReplaced(by: order.id)
            )
        case .cancelled, .apiCancelled:
            let isUnseen = liveCompletedOrders.first(where: { $0.order.id == order.id })?.isEndedUnseen == true
            await notify(
                isUnseen ? .endedUnseen : .cancelled, order, id: noticeId,
                detail: isUnseen ? Localizer.english.string("became.fact.unseen") : "",
                isUnread: true
            )
        default: await notify(isChange ? .changed : .placed, order, id: noticeId, isUnread: true)
        }
    }

    /// The lists of IBKR cannot tell any more what became of it: a notice says where to look, and nothing is offered again.
    func leaveOrderUnknown(id: String) async {
        guard let lost = trading.unanswered.removeValue(forKey: id), let account = shownAccount else { return }
        await tellOfLostAnswer(
            lost.order, in: account, id: lost.isOfEarlierRun ? noticeId(ofSent: id, at: lost.sentAt) : nil, detail: "start.question.unknown",
            cancelled: lost.cancelled
        )
        await forgetQuestion(id, of: account)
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

// MARK: - Notifications About Orders

extension KeelStore {
    /// Tells of an order that Keel sent or changed, or that ended without a fill (what Settings calls `Orders placed or changed`).
    /// The text is stored in English beside the order itself, from which another language is written.
    func notify(
        _ news: OrderNotice.News,
        _ order: Order,
        id: String? = nil,
        tellsOrder: Bool = true,
        detail: String = "",
        brokerWords: String? = nil,
        isUnread: Bool = false
    ) async {
        let hasEnded = news == .cancelled || news == .expired
        var notice = OrderNotice(
            news, draftToTell(of: order), quote: quote(for: order.contract), tellsOrder: tellsOrder, detail: detail,
            orderQuantity: order.totalQuantity, brokerWords: brokerWords
        )
        if hasEnded { notice.take(OrderTally(order)) }
        await notify(
            notice,
            id: id,
            destination: hasEnded ? "none" : "orders",
            facts: Self.orderIdFacts(order),
            isUnread: isUnread,
            in: order.accountId,
            orderId: order.id
        )
    }

    func notify(
        _ notice: OrderNotice, id: String? = nil, destination: String = "none", facts: [NotificationFact] = [], isUnread: Bool,
        needsAction: Bool = false, in account: AccountNumber, orderId: String? = nil
    ) async {
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        // A position without its stop is told as loudly as a refusal, also to whoever wants no word about orders placed or changed.
        await deliverCategoryNotification(
            preferenceKind: needsAction ? .reject : .order,
            soundCue: needsAction ? .reject : .order,
            owner: .account(account),
            item: NotificationItem(
                id: id ?? nextGeneratedNotificationId(prefix: "ord"),
                timestamp: clock.now,
                kind: .order,
                symbol: notice.draft.contract.symbol,
                title: phrases.title(of: notice),
                body: phrases.body(of: notice, at: clock.now),
                destination: destination,
                actionLabel: destination == "none" ? "" : destination == "chart" ? "Show Chart" : "Show in Orders",
                facts: facts,
                needsAction: needsAction,
                isUnread: isUnread,
                order: notice
            ),
            orderId: orderId
        )
    }

    /// IBKR refused a change after it had seemed to take it (A33).
    func notifyChangeRefused(orderId: String, reason: String) async {
        guard let order = liveOpenOrders.first(where: { $0.id == orderId }) ?? liveCompletedOrders.first(where: { $0.order.id == orderId })?.order
        else { return }
        let detail = Localizer.english.format("review.fact.changeRefused", reason)
        await notify(.changeRefused, order, tellsOrder: false, detail: detail, isUnread: true)
    }

    /// An order or a change that never reached IBKR, told when its review is closed.
    private func notifyLost(_ lost: UnansweredOrder, id: String, order: Order?, isChange: Bool) async {
        let english = Localizer.english
        if isChange, let order {
            await notify(.changeRefused, order, tellsOrder: false, detail: english.string("review.fact.changeNotArrived"), isUnread: true)
        } else if let order = lost.order, let account = shownAccount {
            await tellOfSentOrder(
                .notArrived, order, id: noticeId(ofSent: id, at: lost.sentAt), detail: "review.fact.orderNotArrived", in: account, needsAction: false,
                replaced: lost.cancelled, orderId: id
            )
        }
    }

    /// A closing order failed after it had cancelled others, and the review that says so is gone with its account: the position there
    /// stands without them.
    func tell(_ failed: FailedClose, in account: AccountNumber) async {
        guard let order = failed.order else { return }
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        let gone = failed.error.cancelledByClosing.map(OrderTicketViewModel.draft(for:))
        var brokerWords: String?
        if case .closeRefused(_, let reason, _) = failed.error { brokerWords = "\(OrderReviewViewModel.withoutStop(reason))." }
        let (news, detail): (OrderNotice.News, String) = switch failed.error {
        case .closeRefused: (.rejected, "")
        case .closeNotSent(.anotherAccount, _): (.notArrived, Localizer.english.string("review.fact.orderNotArrived"))
        case .closeNotSent(let why, _): (.notArrived, OrderReviewViewModel.message(for: why, phrases: phrases))
        case .closeStopped(let blocking, let reason, _):
            // Without a connection nobody confirmed the cancel; only a reason of IBKR's own is one to tell.
            (.notArrived, OrderReviewViewModel.message(
                for: BrokerError.closeStopped(
                    blocking: blocking, reason: reason == BrokerError.notConnected.description ? nil : reason, cancelled: []
                ), phrases: phrases
            ))
        default: (.notArrived, OrderReviewViewModel.message(for: failed.error, phrases: phrases))
        }
        let notice = OrderNotice(news, order, detail: detail, cancelledBefore: gone, brokerWords: brokerWords)
        await deliverCategoryNotification(
            preferenceKind: .reject,
            soundCue: .reject,
            owner: .account(account),
            item: NotificationItem(
                id: nextGeneratedNotificationId(prefix: "rej"),
                timestamp: clock.now,
                // Only what IBKR refused is a refusal.
                kind: news == .rejected ? .reject : .order,
                symbol: order.contract.symbol,
                title: phrases.title(of: notice),
                body: phrases.body(of: notice, at: clock.now),
                destination: "orders",
                actionLabel: "Show in Orders",
                needsAction: true,
                isUnread: true,
                order: notice
            )
        )
    }

    static let orderIdFact = "IB order id"

    static func orderIdFacts(_ order: Order?) -> [NotificationFact] {
        guard let order, order.orderId != 0 else { return [] }
        return [NotificationFact(label: orderIdFact, value: String(order.orderId))]
    }

    /// The row of the order that a notification names, as long as Orders has one.
    func rowOfOrder(named item: NotificationItem) -> WorkspaceSelection? {
        guard let id = item.facts.first(where: { $0.label == Self.orderIdFact })?.value else { return nil }
        // Another program can have given its order the same number: the symbol counts too, and Keel's own order comes first.
        func isNamed(_ order: Order) -> Bool {
            String(order.orderId) == id && (item.symbol == nil || order.contract.symbol == item.symbol)
        }
        func first(_ orders: [Order]) -> Order? { orders.first { $0.isPlacedByKeel(clientId: gatewayInfo?.clientId ?? 0) } ?? orders.first }
        if let open = first(effectiveOpenOrders.filter { isNamed($0) && $0.status.isWorking }) { return .order(id: open.id) }
        let done = effectiveCompletedOrders.filter { $0.outcome == .cancelled || $0.outcome == .expired } + rejectedOrdersToday
        return first(done.map(\.order).filter(isNamed)).map { .cancelledOrder(id: $0.id) }
    }

    /// An order that IBKR took off the list without a fill. IBKR may say it more than once; the entry has the order's own id.
    func notifyEndOfOrder(id: String, stopsBefore: Set<String>? = nil) async {
        guard let ended = liveCompletedOrders.first(where: { $0.order.id == id }),
              ended.outcome == .cancelled || ended.outcome == .expired else { return }
        guard !ended.neverArrived else { return await tellNeverArrived(ended.order) }
        // Order ids can start again on another day.
        let day = Int((ended.completedAt ?? clock.now).timeIntervalSince1970 / 86_400)
        let entryId = "ord-end-\(id)-\(day)"
        // Two messages can bring the end at the same time: the first one tells it, with what it finds.
        let isFirst = !notificationEntries.contains { $0.id == entryId } && trading.toldEnds.insert(entryId).inserted
        let replaced = await takeReplaced(by: id)
        guard isFirst else { return }
        // "Cancelled by Trader" is what the title says already; internal markers are never shown.
        let news: OrderNotice.News = ended.isEndedUnseen ? .endedUnseen : ended.outcome == .expired ? .expired : .cancelled
        let detail: String
        if ended.isEndedUnseen {
            detail = Localizer.english.string("became.fact.unseen")
        } else {
            let why = ended.statusText == "Cancelled" || ended.statusText == "Cancelled by Trader" || ended.statusText == "Expired"
                ? ""
                : ended.statusText
            detail = why.isEmpty || why.hasSuffix(".") ? why : why + "."
        }
        followIfCancelledElsewhere(ended, stopsBefore: stopsBefore)
        if await tellEndAfterFailedClose(ended, id: entryId) { return }
        await tellEnd(ended.order, as: news, id: entryId, detail: detail, replaced: replaced)
    }
}

/// Cache key deciding when the search index of pages and settings must be rebuilt (`A163`).
struct PaletteIndexCacheKey: Sendable, Equatable {
    let localizer: Localizer
    let settings: KeelSettings
    let isConnected: Bool
    let isDemo: Bool
    let hasGatewayInfo: Bool
    let hasUnreadMessages: Bool
    let hasNightlyRestart: Bool
    let isGatewayChoiceUnsaved: Bool
    let isTryingToConnect: Bool
    let areServersAway: Bool
}

// MARK: - The Search Field of the Toolbar

extension KeelStore {
    /// Cached pages, tabs, shortcuts, Settings panes and visible setting rows; rebuilt only when language, settings or
    /// conditional row visibility changes, never at each typed letter (`A163`).
    public func palettePlaces() -> [PaletteIndexedPlace] {
        let info = gatewayInfo
        let key = PaletteIndexCacheKey(
            localizer: localizer,
            settings: settings,
            isConnected: connectionState.isConnected,
            isDemo: isDemo,
            hasGatewayInfo: info != nil,
            hasUnreadMessages: (info?.unreadMessages ?? 0) > 0,
            hasNightlyRestart: info?.nightlyRestartMinuteET != nil,
            isGatewayChoiceUnsaved: isGatewayChoiceUnsaved,
            isTryingToConnect: isTryingToConnect,
            areServersAway: areServersAway || isWithoutServersFromStart
        )
        if let cached = trading.paletteIndexCache, cached.key == key {
            return cached.places
        }
        let built = PalettePlaceIndex.build(store: self)
        trading.paletteIndexCache = (key, built)
        return built
    }

    /// What the search works on: every stock, ETF and index Keel knows, with its price, the symbols looked at last, and
    /// the cached index of pages and settings.
    public func paletteEnvironment() -> PaletteEnvironment? {
        guard isStarted else { return nil }
        let known = knownContracts
        var environment = PaletteEnvironment(
            contracts: known,
            quotes: quotes(for: known),
            heldSymbols: Set(effectivePositions.filter { $0.quantity != 0 }.map(\.contract.symbol)),
            recentSymbols: trading.recentSymbols,
            places: palettePlaces(),
            isAccountKnown: liveAccount != nil,
            now: clock.now,
            localizer: localizer
        )
        environment.areServersAway = isOnlyIBKRAway
        return environment
    }

    public func commandPalette() -> CommandPaletteViewModel? {
        paletteEnvironment().map { CommandPaletteViewModel(environment: $0) }
    }

    /// The prices of the rows that the search shows. Without rows Keel stops asking for them.
    public func askForPricesInSearch(of contracts: [Contract]) {
        guard isStarted, !contracts.isEmpty else { return market.release(.commandPalette) }
        // A contract that a search has named brings its price only when the store knows it.
        for contract in contracts { rememberContract(contract) }
        market.setNeeds(Set(contracts.map { .quote($0) }), for: .commandPalette)
    }

    /// Opens what was chosen in the search on Trade and closes the search.
    public func openFromSearch(_ contract: Contract) async {
        let act = LoggedAct(log, "open-from-search", ["symbol": contract.symbol]); defer { act.end() }
        if let popover = overlays.popover, popover.id == "palette" { togglePopover(popover.id, anchor: popover.anchor) }
        addKnownContract(contract)
        setDisplayMode(.list, for: .trade)
        await selectSymbol(contract.symbol, page: .trade, tradeSubView: .chart)
        await loadFacts(for: contract)
        act.done()
    }

    /// Goes to a page, Portfolio tab, Keyboard Shortcuts, Settings, pane or individual setting from the search (`A163`).
    /// Leaves orders, connection, lock, lists and settings untouched.
    public func openFromSearch(_ place: PalettePlace) async {
        let act = LoggedAct(log, "open-place-from-search", ["place": String(describing: place)]); defer { act.end() }
        if let popover = overlays.popover, popover.id == "palette" { togglePopover(popover.id, anchor: popover.anchor) }
        switch place {
        case .page(let page):
            guard navigation.page != page else { act.done(); return }
            await navigate(to: page)
        case .portfolioTab(let tab):
            guard navigation.page != .portfolio || portfolioState.activeTab != tab else { act.done(); return }
            if navigation.page != .portfolio {
                await navigate(to: .portfolio)
            }
            selectPortfolioTab(tab)
        case .keyboardShortcuts:
            openAuxiliaryWindow("settings.shortcuts")
        case .settings:
            let pane = auxiliaryWindow("settings")?.settingsPane ?? lastSettingsPane
            openSettings(pane: pane)
        case .settingsPane(let pane):
            openSettings(pane: pane)
        case .setting(let pane, let targetId):
            openSettings(pane: pane, highlightTarget: targetId)
        }
        act.done()
    }

    /// Trade and Charts show this symbol now: it is the first of the symbols looked at last.
    func noteLookedAt(_ symbol: String) {
        guard !symbol.isEmpty, trading.recentSymbols.first != symbol else { return }
        trading.recentSymbols = Array(([symbol] + trading.recentSymbols.filter { $0 != symbol }).prefix(CommandPaletteViewModel.maximumRecents))
    }
}

// MARK: - Option Chain

extension KeelStore {
    /// What the option chain of a stock, an ETF or an index is worked out from. Nil until the account is known.
    public func optionChainEnvironment(for contract: Contract) -> OptionChainEnvironment? {
        liveAccount == nil ? nil : chainEnvironment(for: contract)
    }

    /// The hours of these options as IBKR names them; they differ from stock to stock (`HOURS-SPEC.md`).
    private func optionHours(among chains: [String: OptionChainSnapshot]) -> SessionSchedule? {
        for snapshot in chains.values {
            guard let named = snapshot.rows.lazy.compactMap({ $0.callContract ?? $0.putContract }).first(where: { $0.tradingHours?.isEmpty == false })
            else { continue }
            let text = "\(named.tradingHours ?? "") \(named.liquidHours ?? "")"
            if let known = trading.optionHours, known.text == text { return known.schedule }
            let schedule = named.sessionSchedule()
            trading.optionHours = (text, schedule)
            return schedule
        }
        return nil
    }

    /// The same before the account is known: the chain waits, and nothing is made up for it.
    public func chainEnvironment(for contract: Contract) -> OptionChainEnvironment {
        let now = clock.now
        let live = liveQuote(for: contract)
        let spot = live?.last
        let listed = market.expirations(contract.symbol)
        // The broker does not wait for the history of the volatility: the figures that need it follow here (`A82`).
        let volatility = newestVolatility(of: contract, kind: .implied)
        var expirations = listed.value?.sorted { $0.tradeDate < $1.tradeDate } ?? trading.expirations[contract.symbol] ?? []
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
        let history = market.volatility(contract, kind: .implied).value?.map(\.value) ?? []
        let realized = newestVolatility(of: contract, kind: .realized)
        // An expiry whose options have a volatility of their own goes by it, everywhere; the others by that for 30 days (`A93`).
        let own = Set(chains.filter { $0.value.ownVolatility(spot: spot) != nil }.keys)
        chains = chains.mapValues { snapshot in
            snapshot.atThisMoment(
                spot: spot,
                now: now,
                rank: BarStatistics.ivRank(values: history),
                volatility: volatility,
                historicalVolatility: realized
            )
        }
        expirations = expirations.map { expiry in
            guard let chain = chains[expiry.id], chain.impliedVolatility > 0 else {
                return expiry.counted(at: now, spot: spot, newest: volatility)
            }
            return expiry.counted(at: now, spot: chain.spot, newest: chain.impliedVolatility)
        }
        let hours = optionHours(among: chains)
        var environment = OptionChainEnvironment(
            underlying: contract,
            // The chain is one of now, also in a replay: its share price, positions and orders are too (`A110`, `A128`).
            quote: replayEngine.isReplaying ? live : quote(for: contract),
            expirations: expirations,
            chains: chains,
            positions: replayEngine.isReplaying ? livePositions : effectivePositions,
            workingOrders: replayEngine.isReplaying ? liveOpenOrders : effectiveOpenOrders,
            account: liveAccount,
            gate: currentTradeGate(forSymbol: contract.symbol),
            isReplaying: replayEngine.isReplaying,
            frozenSince: frozenMoment,
            optionVolumeToday: live?.optionVolumeToday,
            optionVolumeAverage: live?.optionVolumeAverage,
            serverVersion: gatewayInfo?.serverVersion,
            schedule: hours ?? sample?.sessionSchedule() ?? .usOptions,
            now: clock.now,
            settings: settings,
            localizer: localizer
        )
        environment.areHoursNamed = hours != nil
        environment.areServersAway = areServersAway
        environment.isWaitingForExpirations = expirations.isEmpty && listed.isWaiting
        environment.expirationsRefusal = expirations.isEmpty ? listed.error.map { refusalText(for: $0) } : nil
        environment.chainRefusals = refusals
        environment.earnings = market.facts(contract.symbol).value?.earnings
        environment.expiriesOnThirtyDays = Set(expirations.map(\.id)).subtracting(own)
        environment.strikeLines = connectionState.isConnected ? market.strikeLines : nil
        if (spot ?? 0) <= 0 {
            environment.priceRefusal = market.quoteRefusal(contractId: contract.id).map(refusalText(for:))
            environment.lastClose = lastDailyClose(of: contract)
        }
        environment.isVolatilityRanked = BarStatistics.ivRank(values: history) != nil
        environment.volatilityRefusal = market.volatilityRefusal(contract, kind: .implied).map { refusalText(for: $0) }
        environment.priceRules = trading.facts.values.reduce(into: [:]) { rules, facts in
            if facts.contract.symbol == contract.symbol { rules[facts.contract.id] = facts.priceIncrementRule }
        }
        return environment
    }

    /// Asks IBKR for the expiries of a symbol. False when it did not answer.
    @discardableResult
    public func loadOptionExpirations(for contract: Contract) async -> Bool {
        guard contract.isTradable, let found = (await log.attempt("load the expiries of a symbol") {
            try await broker.optionExpirations(underlying: contract.symbol)
        }) else { return false }
        trading.expirations[contract.symbol] = found.sorted { $0.tradeDate < $1.tradeDate }
        tradingDidChange()
        return true
    }

    /// Asks IBKR for the chain of one expiry, or for its new figures. False when it did not answer.
    @discardableResult
    public func loadOptionChain(for contract: Contract, expiryId: String) async -> Bool {
        guard contract.isTradable,
              let snapshot = (await log.attempt("load an option chain") {
                  try await broker.optionChain(underlying: contract.symbol, expiryId: expiryId)
              }) else { return false }
        trading.chains[contract.symbol, default: [:]][expiryId] = snapshot
        tradingDidChange()
        return true
    }

    // MARK: The Contract the Chain Opens At

    /// Opens the option chain of `symbol`; at `contract` it shows its expiry with the cursor on its row.
    public func openOptionChain(of symbol: String, at contract: Contract?) async {
        let act = LoggedAct(log, "open-option-chain", ["symbol": symbol, "contract": contract]); defer { act.end() }
        if let contract, let option = contract.option {
            let held = effectivePositions.first { $0.contract.holdingKey == contract.holdingKey }?.quantity ?? 1
            peekState.focusedChainCursor = PeekOptionChainCursorFocus(
                underlyingSymbol: contract.symbol,
                expiryCode: option.expiry,
                strike: option.strike,
                right: option.right,
                focusAskSide: held < 0,
                tradingClass: option.tradingClass
            )
        }
        await selectSymbol(symbol, page: .trade, tradeSubView: .optionChain)
    }

    /// Where the chain of `symbol` was asked to open, once.
    public func takeRequestedChainCursor(of symbol: String) -> PeekOptionChainCursorFocus? {
        guard let wanted = peekState.focusedChainCursor, wanted.underlyingSymbol == symbol else { return nil }
        peekState.focusedChainCursor = nil
        return wanted
    }

    /// The held option a notification is about: the one it names, or the only one of its symbol.
    func optionContract(named item: NotificationItem) -> Contract? {
        let held = effectivePositions.map(\.contract).filter { $0.kind == .option && $0.symbol == item.symbol }
        let texts = [item.title] + item.facts.map(\.value)
        return held.first { contract in texts.contains { $0.contains(contract.displayLabel) } } ?? (held.count == 1 ? held[0] : nil)
    }

    /// The contract under the cursor of the chain: Quick Look shows it as long as that chain is on the page.
    public func previewChainContract(_ contract: Contract?) {
        // The chain says it at every drawing: only another contract is an act.
        guard contract?.id != peekState.previewedOptionContract?.id else { return }
        let act = LoggedAct(log, "preview-chain-contract", ["contract": contract]); defer { act.end() }
        peekState.isPreviewOfChain = contract != nil
        if overlays.isPeekOpen {
            previewOptionContract(contract)
        } else {
            peekState.previewedOptionContract = contract
        }
    }

    /// The contract the preview panel shows of the chain; the arrow keys in the panel move it.
    public var previewedChainContract: Contract? {
        peekState.isPreviewOfChain ? optionPreview : nil
    }

    /// Does what the option chain asks for. A refused exercise comes back with its reason.
    @discardableResult
    public func perform(_ action: OptionChainAction) async -> OrderReviewRefusal? {
        switch action {
        case .openTicket(let contract, let side):
            await openOrderTicket(for: contract, side: side)
        case .addAlert(let contract):
            // Without a price it was never seen by the store (`PRF-fates-9`).
            if contract.kind == .option { takeOver(contract) }
            openSheet("alertwin", argument: (contract.kind == .option ? AlertWindowRequest.option(contractId: contract.id) : .symbol(contract.symbol)).argument)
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
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await undoStack.record(
            label: note.undoLabel,
            area: Self.strategyNotes(symbol),
            noteText: note.text,
            undo: { await restore(before) }
        )
        await refreshTradingNotes()
    }
}
