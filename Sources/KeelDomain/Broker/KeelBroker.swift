import Foundation

/// Single broker boundary separating `KeelCore` and `KeelApp` from any transport or IB wire implementation (`RULES.md` Rule 12, `PLAN.md` §1.2).
///
/// `KeelCore` and `KeelApp` never import `KeelWire` or `KeelIB`; both `SimulatedBroker` (`KeelSimulate`)
/// and `IBBroker` (`KeelIB`) conform to `KeelBroker`.
public protocol KeelBroker: Sendable {
    func connect() async throws
    func disconnect() async
    func events() -> AsyncStream<BrokerEvent>
    /// The events for the reader that watches alerts: when it is slow, prices are merged, but not those at which the course turned.
    func eventFeed() -> BrokerEventFeed

    func connectionState() async -> BrokerConnectionState
    /// Whether a Gateway session is open (`managedAccounts` and `nextValidId` have arrived) and healthy,
    /// including while the broker is still loading the account (`A237`).
    func hasOpenSession() async -> Bool
    func gatewayInfo() async -> GatewayInfoSnapshot

    // What belongs to an account is asked for with its number. Of an account that is not the shown one there is nothing here.
    /// The accounts whose Gateway is known: one row for each in the popover at the title.
    func accounts() async -> [BrokerAccount]
    /// Goes to another account: a Gateway of several accounts turns to it, otherwise the one it is signed in at is asked. When that does
    /// not answer, the connection is `disconnected` and the account is not known beyond its number.
    func showAccount(_ number: AccountNumber) async throws
    /// `nil` until IB has sent them.
    func accountFigures(of account: AccountNumber) async -> AccountFigures?
    func positions(of account: AccountNumber) async -> [Position]
    func openOrders(of account: AccountNumber) async -> [Order]
    /// Open orders reported by IB Gateway that Keel does not show in Orders (`A230`).
    func unshownOpenOrders(of account: AccountNumber) async -> [UnshownOrder]
    func completedOrders(of account: AccountNumber) async -> [CompletedOrder]
    /// The fills since midnight in New York. IB Gateway keeps no earlier ones.
    func executions(of account: AccountNumber) async -> [OrderExecution]
    func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot?

    /// Quotes, books and tapes count their readers: every call to subscribe is one more until it is unsubscribed. They stay subscribed over
    /// an outage and a new connection. Which of them has a line comes as `BrokerEvent.marketLineChanged`.
    func subscribeQuotes(_ contracts: [Contract]) async
    /// Like `subscribeQuotes(_:)`, which means `.foreground`; a line that only `.alert` readers hold is the first to go when the lines run out.
    func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async
    func unsubscribeQuotes(_ contracts: [Contract]) async
    func unsubscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async
    /// The place of every quote that is read, by the id of its contract: who keeps a line when there are too few (`A97`).
    func rankQuotes(_ places: [String: QuotePlace]) async
    /// These quotes are asked for next, each in a call of its own: the first of them must not come after a lower place (`A118`).
    func expectQuotes(_ contractIds: [String]) async
    /// The quote of this moment, asked for once and without a line of its own. `nil` when nothing came.
    func quoteOnce(of contract: Contract) async -> Quote?
    func subscribeDepth(_ contract: Contract, rows: Int) async
    func unsubscribeDepth(_ contract: Contract) async
    func subscribeTimeAndSales(_ contract: Contract) async
    func unsubscribeTimeAndSales(_ contract: Contract) async

    func bars(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> [Bar]
    /// `bars` with what the broker knows about its answer.
    func barAnswer(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> BarAnswer
    func stopLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) async
    /// The sessions of the last `lastDays` trading days, oldest first; a holiday has no entry. IB refuses the question for options
    /// (`GATEWAY-FACTS.md`, "Past sessions"): their days come from the calendar of the underlying with the option's own hours.
    func tradingSchedule(
        for contract: Contract,
        lastDays: Int
    ) async throws -> [HistoricalDaySchedule]
    /// The hours in which `contract` trades 24/7 beside its other sessions: the evening hour and the weekend. `.notTraded` where IBKR
    /// has none for it. IB says it on the contract's exchange `EARLY` (`GATEWAY-FACTS.md`).
    func aroundTheClockHours(for contract: Contract) async throws -> AroundTheClockHours
    /// Daily implied or realized volatility of the last `lastDays` trading days, oldest first, as annualized fractions.
    func volatilityHistory(
        for contract: Contract,
        kind: VolatilityKind,
        lastDays: Int
    ) async throws -> [VolatilityPoint]
    func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket]
    func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec]
    /// The whole chain, once it is known of every strike whether the expiry has it.
    func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot
    /// The same while it grows (`A113`): first with every strike there may be, then with those that are, until all are known. It ends with
    /// rows that are still being looked up when IBKR did not answer about them. Who stops reading stops the questions.
    func optionChainUpdates(underlying: String, expiryId: String) -> AsyncThrowingStream<OptionChainSnapshot, any Error>
    func calculateOptionModel(
        contract: Contract,
        optionPrice: Double?,
        impliedVol: Double?,
        spot: Double
    ) async throws -> OptionModelQuote

    func newsProviders() async -> [NewsProvider]
    /// `nil` when the question was not answered: an empty list says that the login has none.
    func newsProvidersAnswer() async -> [NewsProvider]?
    func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline]
    func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody
    func bulletins() async -> [ExchangeBulletin]
    func scannerDescriptors() async -> [ScannerDescriptor]
    func runScanner(code: String, limit: Int) async throws -> [ScannerRow]
    func searchSymbols(query: String) async throws -> [SymbolSearchMatch]
    func contractMetadata(for contract: Contract) async throws -> ContractMetadata
    /// The listings whose facts are open: their quotes also bring the figures of an auction and of a fund's value (`A92`).
    func followFigures(of contracts: [Contract]) async
    /// What the columns of the positions show beside the usual figures of a line, and of which listings (`A123`).
    func followColumns(_ figures: Set<LineFigures>, of contracts: [Contract]) async
    /// The estimated day of the next earnings of a stock. `nil` when the broker has no way to look for it.
    func nextEarnings(of contract: Contract) async throws -> EarningsSearch?

    // An order names its account itself. A broker refuses one for an account that it does not show (`BrokerError.anotherAccount`).
    func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview
    func placeOrder(_ request: BrokerOrderRequest) async throws -> Order
    func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber) async throws -> Order
    func cancelOrder(id: String, in account: AccountNumber) async throws
    func cancelAllOrders(in account: AccountNumber) async throws
    func exerciseOption(_ request: OptionExerciseRequest) async throws

    /// What the lists of IBKR say about orders whose answer an earlier run of Keel, or an earlier visit to their account, has lost: an answer
    /// for each, in their order. It asks and sends nothing. It throws when the lists cannot be read now.
    /// The answers that are lost while the account stays on show come as `BrokerEvent.sentOrderResolved`.
    func findOrders(_ questions: [OrderQuestion], in account: AccountNumber) async throws -> [OrderFinding]
}

/// Bars, and whether a part of them could not be read.
public struct BarAnswer: Sendable, Hashable {
    public var bars: [Bar]
    /// The hour from 8:00 to 9:00 PM comes from another exchange, which did not answer: trade dates without it are not whole.
    public var misses: Bool
    /// The account has no subscription for the newest candles of this contract: they come late (`2188`).
    public var isDelayed: Bool

    public init(bars: [Bar], misses: Bool = false, isDelayed: Bool = false) {
        self.bars = bars
        self.misses = misses
        self.isDelayed = isDelayed
    }
}

extension KeelBroker {
    public func unshownOpenOrders(of account: AccountNumber) async -> [UnshownOrder] {
        _ = account
        return []
    }

    public func optionChainUpdates(underlying: String, expiryId: String) -> AsyncThrowingStream<OptionChainSnapshot, any Error> {
        AsyncThrowingStream { continuation in
            let question = Task {
                do {
                    continuation.yield(try await optionChain(underlying: underlying, expiryId: expiryId))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in question.cancel() }
        }
    }

    public func newsProvidersAnswer() async -> [NewsProvider]? { await newsProviders() }
    public func hasOpenSession() async -> Bool { false }

    /// Of a broker without a `BrokerEventHub` nobody knows how far it was read.
    public func eventFeed() -> BrokerEventFeed {
        BrokerEventFeed(events: events()) { true }
    }

    public func findOrders(_ questions: [OrderQuestion], in account: AccountNumber) async throws -> [OrderFinding] {
        let lists = await openOrders(of: account) + completedOrders(of: account).map(\.order)
        guard await connectionState().accountId == account else { throw BrokerError.notConnected }
        return questions.map { $0.finding(in: lists) }
    }

    public func barAnswer(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> BarAnswer {
        BarAnswer(bars: try await bars(
            contract: contract, interval: interval, query: query, extendedHours: extendedHours, keepUpToDate: keepUpToDate
        ))
    }

    public func followFigures(of contracts: [Contract]) async {}
    public func followColumns(_ figures: Set<LineFigures>, of contracts: [Contract]) async {}

    public func nextEarnings(of contract: Contract) async throws -> EarningsSearch? { nil }

    public func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        _ = role
        await subscribeQuotes(contracts)
    }

    public func unsubscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        _ = role
        await unsubscribeQuotes(contracts)
    }

    /// A broker with a line for everything needs no order.
    public func rankQuotes(_ places: [String: QuotePlace]) async {}
    public func expectQuotes(_ contractIds: [String]) async {}

    public func quoteOnce(of contract: Contract) async -> Quote? { nil }

    public func tradingSchedule(
        for contract: Contract,
        lastDays: Int
    ) async throws -> [HistoricalDaySchedule] {
        _ = (contract, lastDays)
        throw BrokerError.gatewayError(
            code: 162,
            message: "Historical trading schedule is not available."
        )
    }

    public func volatilityHistory(
        for contract: Contract,
        kind: VolatilityKind,
        lastDays: Int
    ) async throws -> [VolatilityPoint] {
        _ = (contract, kind, lastDays)
        throw BrokerError.gatewayError(
            code: 162,
            message: "Historical volatility data is not available."
        )
    }
}

/// A stream of events, with word whether its reader is done with everything that was sent.
public struct BrokerEventFeed: Sendable {
    public let events: AsyncStream<BrokerEvent>
    /// True when nothing waits and the reader has come back for more, or when nobody reads the stream any longer.
    public let isRead: @Sendable () -> Bool
    /// Marks everything already queued at this instant and returns a check that becomes true once the reader has handled up to it.
    public let mark: @Sendable () -> @Sendable () -> Bool

    public init(
        events: AsyncStream<BrokerEvent>,
        isRead: @escaping @Sendable () -> Bool,
        mark: (@Sendable () -> @Sendable () -> Bool)? = nil
    ) {
        self.events = events
        self.isRead = isRead
        self.mark = mark ?? { isRead }
    }
}

/// Snapshot of deterministic simulation controls exposed for the `Simulate` menu (`PLAN.md` §1.2, `chrome.js`).
public struct BrokerSimulationState: Sendable, Hashable, Codable {
    public let tick: Int
    public let holdPrices: Bool
    public let isConnectionUp: Bool
    public let isReadOnly: Bool

    public init(
        tick: Int = 0,
        holdPrices: Bool = false,
        isConnectionUp: Bool = true,
        isReadOnly: Bool = false
    ) {
        self.tick = max(0, tick)
        self.holdPrices = holdPrices
        self.isConnectionUp = isConnectionUp
        self.isReadOnly = isReadOnly
    }
}

/// Deterministic simulation control interface implemented by `SimulatedBroker` for the `Simulate` menu and deterministic tests (`PLAN.md` §1.2).
public protocol BrokerSimulationControl: Sendable {
    func stepTick() async
    func setHoldPrices(_ hold: Bool) async
    func setConnectionUp(_ up: Bool) async
    func setReadOnly(_ readOnly: Bool) async
    func resetToCanonicalMoment() async
    /// For tests: somebody signs IB Gateway in with these accounts. While the connection is down they are found when it comes back.
    func signIn(to accounts: [AccountNumber]) async
}

extension BrokerSimulationControl {
    /// Advances `count` deterministic simulation ticks sequentially.
    public func stepTicks(_ count: Int) async {
        guard count > 0 else { return }
        for _ in 0..<count {
            await stepTick()
        }
    }
}
