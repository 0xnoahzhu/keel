import Foundation
import KeelDomain
import KeelCore

/// Independent, completely non-sample test broker for `T27` and `A17`–`A22` (`PLAN.md` T27).
///
/// Uses account `DU7744110`, May 2027 dates (`Tue May 18 2027, 10:40 AM ET`), and an invented universe
/// (`ZZTA`, `QRNX`, `VLTX`, `KLYR`, `BRMX`, `ZNTH`, `MVRK`) with prices near `7` and `3,000`.
/// Supports normal, slow (`KeelClock`-driven), silent, refusing, and manually gated late-answer modes,
/// while counting every question asked and tracking active subscriptions.
public actor OtherMarketBroker: KeelBroker, MarketExtendedBroker, BrokerSimulationControl {
    // MARK: - Canonical Constants of the Other Market

    public static let accountId = AccountNumber(written: "DU7744110")
    public static let referenceTradeDate = TradeDate(year: 2027, month: 5, day: 18)
    public static let referenceNow: Date = referenceTradeDate.easternDate(hour: 10, minute: 40, second: 0)

    public struct InstrumentSeed: Sendable, Hashable {
        public let contract: Contract
        public let basePrice: Double
        public let previousClose: Double
        public let averageVolume: Int
        public let impliedVol: Double
        public let realizedVol: Double
        public let ruleId: Int
    }

    public enum Mode: Sendable, Equatable {
        case normal
        case slow(Duration)
        case silent
        case refusing(BrokerError)
    }

    public enum OperationKind: String, Sendable, Hashable, CaseIterable {
        case contractMetadata
        case bars
        case volumeProfile
        case tradingSchedule
        case volatilitySeries
        case optionExpirations
        case optionChain
        case calculateOptionModel
        case headlines
        case newsArticle
        case runScanner
        case searchSymbols
        case aroundTheClockHours
    }

    public struct QuestionCounts: Sendable, Equatable {
        public var connect: Int = 0
        public var disconnect: Int = 0
        public var subscribeQuotes: Int = 0
        public var subscribedQuoteContracts: Int = 0
        public var subscribeQuotesForeground: Int = 0
        public var subscribeQuotesAlert: Int = 0
        public var unsubscribeQuotes: Int = 0
        public var unsubscribedQuoteContracts: Int = 0
        public var subscribeDepth: Int = 0
        public var unsubscribeDepth: Int = 0
        public var subscribeTimeAndSales: Int = 0
        public var unsubscribeTimeAndSales: Int = 0
        public var bars: Int = 0
        public var stopLiveBars: Int = 0
        public var volumeProfile: Int = 0
        public var tradingSchedule: Int = 0
        public var volatilitySeries: Int = 0
        public var optionExpirations: Int = 0
        public var optionChain: Int = 0
        public var calculateOptionModel: Int = 0
        public var newsProviders: Int = 0
        public var headlines: Int = 0
        public var newsArticle: Int = 0
        public var bulletins: Int = 0
        public var scannerDescriptors: Int = 0
        public var runScanner: Int = 0
        public var searchSymbols: Int = 0
        public var contractMetadata: Int = 0
        public var aroundTheClockHours: Int = 0

        public init() {}
    }

    /// Handle allowing a test to hold an in-flight broker call and deliver a late answer after a newer call succeeds.
    public struct HeldReply<Value: Sendable>: Sendable {
        public let id: UInt64
        fileprivate let resumeClosure: @Sendable (Result<Value, any Error>) -> Void

        public func deliver(_ value: Value) {
            resumeClosure(.success(value))
        }

        public func fail(_ error: BrokerError) {
            resumeClosure(.failure(error))
        }
    }

    // MARK: - Universe Builders

    public static let seeds: [InstrumentSeed] = {
        var list: [InstrumentSeed] = []
        if let zzta = try? Contract.stock("ZZTA", conId: 910_001, name: "Zeta Turbine Corp", primaryExchange: "NYSE") {
            list.append(InstrumentSeed(contract: zzta, basePrice: 7.34, previousClose: 7.10, averageVolume: 4_200_000, impliedVol: 0.44, realizedVol: 0.38, ruleId: 901))
        }
        if let qrnx = try? Contract.stock("QRNX", conId: 910_002, name: "Quorion Matrix Inc", primaryExchange: "NASDAQ") {
            list.append(InstrumentSeed(contract: qrnx, basePrice: 3_042.50, previousClose: 2_995.00, averageVolume: 880_000, impliedVol: 0.29, realizedVol: 0.24, ruleId: 902))
        }
        if let vltx = try? Contract.stock("VLTX", conId: 910_003, name: "Veltex Fluid Systems", primaryExchange: "NYSE") {
            list.append(InstrumentSeed(contract: vltx, basePrice: 8.12, previousClose: 8.40, averageVolume: 2_950_000, impliedVol: 0.51, realizedVol: 0.46, ruleId: 901))
        }
        if let klyr = try? Contract.stock("KLYR", conId: 910_004, name: "Klyra Optical Holdings", primaryExchange: "NASDAQ") {
            list.append(InstrumentSeed(contract: klyr, basePrice: 2_890.25, previousClose: 2_850.00, averageVolume: 610_000, impliedVol: 0.31, realizedVol: 0.27, ruleId: 902))
        }
        if let brmx = try? Contract.stock("BRMX", conId: 910_005, name: "Brimex Logistics Corp", primaryExchange: "NYSE") {
            list.append(InstrumentSeed(contract: brmx, basePrice: 6.85, previousClose: 6.70, averageVolume: 3_400_000, impliedVol: 0.39, realizedVol: 0.33, ruleId: 901))
        }
        if let znth = try? Contract.etf("ZNTH", conId: 910_006, name: "Zenith Grid Trust", primaryExchange: "ARCA") {
            list.append(InstrumentSeed(contract: znth, basePrice: 3_115.80, previousClose: 3_100.00, averageVolume: 1_500_000, impliedVol: 0.19, realizedVol: 0.16, ruleId: 902))
        }
        if let mvrk = try? Contract.etf("MVRK", conId: 910_007, name: "Maverick Harbor ETF", primaryExchange: "ARCA") {
            list.append(InstrumentSeed(contract: mvrk, basePrice: 7.95, previousClose: 7.80, averageVolume: 5_100_000, impliedVol: 0.22, realizedVol: 0.18, ruleId: 901))
        }
        let indexPrices: [String: (base: Double, prev: Double)] = [
            "SPX": (6_820.40, 6_795.00),
            "NDX": (23_410.00, 23_290.00),
            "RUT": (2_645.20, 2_630.00),
            "VIX": (13.85, 14.20)
        ]
        for idxContract in Contract.builtInIndices {
            if let pair = indexPrices[idxContract.symbol] {
                list.append(
                    InstrumentSeed(
                        contract: idxContract,
                        basePrice: pair.base,
                        previousClose: pair.prev,
                        averageVolume: 0,
                        impliedVol: 0.15,
                        realizedVol: 0.13,
                        ruleId: 903
                    )
                )
            }
        }
        return list
    }()

    public static func contract(for symbol: String) -> Contract {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let found = seeds.first(where: { $0.contract.symbol == upper })?.contract {
            return found
        }
        if let fallback = try? Contract.stock(upper, conId: 999_001, name: "\(upper) Test Equity") {
            return fallback
        }
        return seeds[0].contract
    }

    // MARK: - Internal State

    private let clock: any KeelClock
    private let eventHub: BrokerEventHub
    private var mode: Mode
    private var refusalsByOperation: [OperationKind: BrokerError] = [:]

    private var isConnectedFlag: Bool = false
    private var isConnectionUpFlag: Bool = true
    private var isReadOnlyFlag: Bool = false
    private var holdPricesFlag: Bool = false
    private var lostAtTimestamp: Date?
    private var tickStep: Int = 0
    private var suppressInitialDepthSnapshot: Bool = false

    private var questionCounts = QuestionCounts()
    private var searchQueriesLog: [String] = []
    private var metadataSymbolsLog: [String] = []

    private var subscribedQuotesById: [String: (contract: Contract, role: MarketQuoteRole)] = [:]
    private var subscribedDepthById: [String: (contract: Contract, rows: Int)] = [:]
    private var subscribedTradesById: [String: Contract] = [:]
    private var subscribedLiveBarsByKey: [String: (contract: Contract, interval: BarInterval, extendedHours: Bool)] = [:]

    // Silent & Manual Held-Reply Waiters
    private var nextGateId: UInt64 = 1
    private var silentWaiters: [UInt64: CheckedContinuation<Void, any Error>] = [:]
    private var holdNextBars: Bool = false
    private var givenBars: [String: [Bar]] = [:]
    private var barFailures: [String: BrokerError] = [:]
    private var oneShotBarFailures: [String: BrokerError] = [:]
    private var givenChains: [String: OptionChainSnapshot] = [:]
    private var holdNextStopLiveBars: Bool = false
    private var heldStopContinuation: CheckedContinuation<Void, Never>?
    private var heldStopEnteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var liveBarOrder: [String] = []
    private var openFees: Set<String> = []
    private var openHours: Set<String> = []
    /// The stocks whose facts were asked for with what it costs to borrow them, one for each question.
    public private(set) var feeQuestions: [String] = []
    private var givenLimits: [String: (reasons: [String], borrowFee: Double?)] = [:]
    private var historyBySeries: [String: [Bar]] = [:]
    /// One recorded historical/live bar request seen by `OtherMarketBroker` (`A243`).
    public struct RecordedBarCall: Sendable, Hashable {
        public let symbol: String
        public let interval: BarInterval
        public let query: BarQuery
        public let extendedHours: Bool
        public let keepUpToDate: Bool
    }

    private var barQuestions: [BarQuery] = []
    private var barCalls: [RecordedBarCall] = []
    private var missesEarlyHour = false
    private var givenPositions: [Position]?
    private var givenAccount: AccountFigures?
    private var givenExecutions: [OrderExecution]?
    private var heldBarsWaiters: [HeldReply<[Bar]>] = []
    private var heldBarsWaiterWaiters: [CheckedContinuation<HeldReply<[Bar]>, Never>] = []

    private var holdNextSearch: Bool = false
    private var heldSearchWaiters: [HeldReply<[SymbolSearchMatch]>] = []
    private var heldSearchWaiterWaiters: [CheckedContinuation<HeldReply<[SymbolSearchMatch]>, Never>] = []

    private let seedsBySymbol: [String: InstrumentSeed]

    // MARK: - Initialization

    public init(
        clock: any KeelClock = TestClock(now: OtherMarketBroker.referenceNow),
        mode: Mode = .normal
    ) {
        self.clock = clock
        self.mode = mode
        var map: [String: InstrumentSeed] = [:]
        for seed in Self.seeds {
            map[seed.contract.symbol] = seed
        }
        self.seedsBySymbol = map

        let initialAccount = Self.buildAccountFigures(step: 0)
        let initialPositions = Self.buildPositions(step: 0, seedsBySymbol: map)
        let initialGateway = Self.buildGatewayInfo(
            isReadOnly: false,
            budget: BrokerDataBudget()
        )
        self.eventHub = BrokerEventHub(
            initialState: BrokerStateSnapshot(
                connection: .disconnected,
                gatewayInfo: initialGateway,
                account: initialAccount,
                positions: initialPositions,
                openOrders: Self.buildOpenOrders(seedsBySymbol: map),
                completedOrders: []
            )
        )
    }

    // MARK: - Inspection & Test Configuration

    public func counts() -> QuestionCounts {
        questionCounts
    }

    public func resetCounts() {
        questionCounts = QuestionCounts()
        searchQueriesLog.removeAll()
        metadataSymbolsLog.removeAll()
    }

    public func recordedSearchQueries() -> [String] {
        searchQueriesLog
    }

    public func recordedMetadataSymbols() -> [String] {
        metadataSymbolsLog
    }

    public func activeQuoteContractIds() -> Set<String> {
        Set(subscribedQuotesById.keys)
    }

    public func activeQuoteRoles() -> [String: MarketQuoteRole] {
        subscribedQuotesById.mapValues(\.role)
    }

    public func activeDepthContractIds() -> Set<String> {
        Set(subscribedDepthById.keys)
    }

    public func activeTimeAndSalesContractIds() -> Set<String> {
        Set(subscribedTradesById.keys)
    }

    public func activeLiveBarSeriesKeys() -> Set<String> {
        Set(subscribedLiveBarsByKey.keys)
    }

    private var aroundTheClockBySymbol: [String: AroundTheClockHours] = [:]

    public func setMode(_ newMode: Mode) {
        mode = newMode
        if newMode != .silent {
            cancelAllSilentWaiters()
        }
    }

    public func setRefusal(_ error: BrokerError?, for operation: OperationKind) {
        if let error {
            refusalsByOperation[operation] = error
        } else {
            refusalsByOperation.removeValue(forKey: operation)
        }
    }

    /// What every scan answers from now on; nil for all stocks in their own order.
    public func setScanRanking(_ symbols: [String]?) { scanRanking = symbols }

    public func setSuppressInitialDepthSnapshot(_ suppress: Bool) {
        suppressInitialDepthSnapshot = suppress
    }

    /// Arms a one-shot manual barrier on the next `bars(...)` call and suspends until that call arrives, returning its `HeldReply`.
    public func interceptNextBarsCall() async -> HeldReply<[Bar]> {
        if !heldBarsWaiters.isEmpty {
            return heldBarsWaiters.removeFirst()
        }
        holdNextBars = true
        return await withCheckedContinuation { continuation in
            heldBarsWaiterWaiters.append(continuation)
        }
    }

    /// Arms a one-shot manual barrier on the next `searchSymbols(...)` call and suspends until that call arrives, returning its `HeldReply`.
    public func interceptNextSearchCall() async -> HeldReply<[SymbolSearchMatch]> {
        if !heldSearchWaiters.isEmpty {
            return heldSearchWaiters.removeFirst()
        }
        holdNextSearch = true
        return await withCheckedContinuation { continuation in
            heldSearchWaiterWaiters.append(continuation)
        }
    }

    /// Pushes a synthetic depth snapshot for `contract` (used to deliver first depth rows after `suppressInitialDepthSnapshot`).
    public func emitDepthSnapshot(for contract: Contract, rows: Int = 5) {
        let book = makeOrderBook(for: contract, rows: rows)
        eventHub.publish(.depthUpdated(contractId: contract.id, book: book))
    }

    /// Pushes a synthetic trade print for `contract`.
    public func emitTradePrint(for contract: Contract, price: Double? = nil, size: Int = 100) {
        let px = price ?? currentPrice(for: contract)
        let print = TradePrint(
            timestamp: clock.now,
            price: px,
            size: size,
            venue: "NYSE",
            side: .buy,
            session: SessionKind.regular.rawValue
        )
        eventHub.publish(.tradePrint(contractId: contract.id, print: print))
    }

    /// Pushes a synthetic live bar event for `contract`.
    public func emitLiveBar(
        for contract: Contract,
        interval: BarInterval,
        extendedHours: Bool = false,
        bar: Bar
    ) {
        eventHub.publish(
            .liveBarUpdated(
                contract: contract,
                interval: interval,
                extendedHours: extendedHours,
                bar: bar
            )
        )
    }

    /// Publishes exactly this event.
    public func emit(_ event: BrokerEvent) {
        eventHub.publish(event)
    }

    /// The account has these positions from now on.
    public func setPositions(_ positions: [Position]) {
        givenPositions = positions
        eventHub.publish(.positionsUpdated(accountId: Self.accountId, positions: positions))
    }

    /// The account has these figures from now on.
    public func setAccount(_ figures: AccountFigures) {
        givenAccount = figures
        eventHub.publish(.accountUpdated(figures))
    }

    /// Answers bar questions for this symbol and length with these bars, in every mode.
    public func setBars(_ bars: [Bar], for symbol: String, interval: BarInterval) {
        givenBars["\(symbol) \(interval.rawValue)"] = bars
    }

    /// Questions for bars of this symbol and length fail with `error`, whatever else was given; `nil`: they are answered again.
    public func failBars(for symbol: String, interval: BarInterval, with error: BrokerError?) {
        barFailures["\(symbol) \(interval.rawValue)"] = error
    }

    /// The very next question for bars of this symbol and length fails once with `error`, then answers normally.
    public func failNextBars(for symbol: String, interval: BarInterval, with error: BrokerError) {
        oneShotBarFailures["\(symbol) \(interval.rawValue)"] = error
    }

    /// Returns this exact snapshot for `optionChain(underlying:expiryId:)`.
    public func setOptionChain(_ snapshot: OptionChainSnapshot?, for symbol: String, expiryId: String) {
        givenChains["\(symbol.uppercased()) \(expiryId)"] = snapshot
    }

    /// Holds the next `stopLiveBars` call until `releaseHeldStopLiveBars()` is called.
    public func setHoldNextStopLiveBars(_ hold: Bool) {
        holdNextStopLiveBars = hold
    }

    /// Suspends until a held `stopLiveBars` call has entered the broker.
    public func waitForHeldStopLiveBars() async {
        if heldStopContinuation != nil { return }
        await withCheckedContinuation { continuation in
            heldStopEnteredWaiters.append(continuation)
        }
    }

    /// Lets a held `stopLiveBars` call finish.
    public func releaseHeldStopLiveBars() {
        heldStopContinuation?.resume()
        heldStopContinuation = nil
    }

    public func recordedLiveBarOrder() -> [String] {
        liveBarOrder
    }

    /// The facts of `symbol` come before IBKR's calendar of its hours.
    public func setHoursOpen(_ isOpen: Bool, for symbol: String) { if isOpen { openHours.insert(symbol) } else { openHours.remove(symbol) } }

    /// The facts of `symbol` come without what it costs to borrow it: the history does not say it now.
    public func setFeeOpen(_ isOpen: Bool, for symbol: String) { if isOpen { openFees.insert(symbol) } else { openFees.remove(symbol) } }

    /// What IB says about trading `symbol` in this account.
    public func setLimits(_ reasons: [String], borrowFee: Double?, for symbol: String) { givenLimits[symbol] = (reasons, borrowFee) }

    /// Everything that was traded of a symbol, by interval. Questions are answered from it the way IB does: what the query says of it.
    public func setHistory(_ bars: [Bar], for symbol: String, interval: BarInterval) {
        historyBySeries["\(symbol) \(interval.rawValue)"] = bars
    }

    /// The questions for bars since the last call, oldest first.
    public func takeBarQuestions() -> [BarQuery] {
        defer { barQuestions = [] }
        return barQuestions
    }

    /// The full bar calls (including `extendedHours`) since the last call, oldest first.
    public func takeBarCalls() -> [RecordedBarCall] {
        defer { barCalls = [] }
        return barCalls
    }

    /// Whether the exchange of the first night hour stays silent (`BarAnswer.misses`).
    public func setMissesEarlyHour(_ misses: Bool) { missesEarlyHour = misses }

    public func barAnswer(
        contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool
    ) async throws -> BarAnswer {
        let bars = try await bars(
            contract: contract, interval: interval, query: query, extendedHours: extendedHours, keepUpToDate: keepUpToDate
        )
        return BarAnswer(bars: bars, misses: missesEarlyHour)
    }

    private static func part(of bars: [Bar], for query: BarQuery) -> [Bar] {
        func day(_ bar: Bar) -> TradeDate {
            bar.interval.isIntraday
                ? SessionSchedule.usEquities.tradeDate(at: bar.timestamp) : TradeDate(easternCalendarDateOf: bar.timestamp)
        }
        var found = bars
        if let end = query.endTimestamp { found = found.filter { $0.timestamp < end } }
        if let date = query.tradeDate { found = found.filter { $0.interval.isIntraday ? day($0) == date : day($0) <= date } }
        if let count = query.durationTradingDays {
            let days = Set(Set(found.map(day)).sorted().suffix(count))
            found = found.filter { days.contains(day($0)) }
        }
        return query.maxCount.map { Array(found.suffix($0)) } ?? found
    }

    /// Pushes a synthetic quote update for `contract`.
    public func emitQuote(for contract: Contract, lastPrice: Double) {
        let seed = seedsBySymbol[contract.symbol]
        let prev = seed?.previousClose ?? (lastPrice * 0.98)
        let q = Quote(
            symbol: contract.symbol,
            last: lastPrice,
            lastSize: 200,
            bid: (lastPrice - 0.01),
            ask: (lastPrice + 0.01),
            bidSize: 300,
            askSize: 400,
            open: prev,
            high: max(prev, lastPrice) + 0.05,
            low: min(prev, lastPrice) - 0.05,
            previousClose: prev,
            regularClose: prev,
            markPrice: lastPrice,
            vwap: (prev + lastPrice) / 2.0,
            volume: 125_000 + tickStep * 1_000,
            averageVolume: seed?.averageVolume ?? 1_000_000,
            feedKind: .live,
            lastTradeTimestamp: clock.now
        )
        eventHub.publish(.quoteUpdated(contractId: contract.id, quote: q))
    }

    /// Pushes a synthetic option Greeks update for `contract`.
    public func emitOptionGreeks(for contract: Contract, greeks: OptionGreeks) {
        eventHub.publish(.optionGreeksUpdated(contract: contract, greeks: greeks))
    }

    /// Pushes a synthetic live news headline event.
    public func emitHeadline(_ headline: NewsHeadline) {
        eventHub.publish(.headlineReceived(headline))
    }

    /// Pushes a synthetic broker notice (such as `2152` depth exchange notice).
    public func emitNotice(code: Int, message: String) {
        eventHub.publish(.brokerNotice(code: code, message: message, timestamp: clock.now))
    }

    /// The Gateway takes a line away, or gives it back.
    public func emitLine(_ line: MarketLineKind, of contract: Contract, hasLine: Bool) {
        eventHub.publish(.marketLineChanged(contractId: contract.id, line: line, hasLine: hasLine))
    }

    // MARK: - KeelBroker Lifecycle & Account State

    public func connect() async throws {
        questionCounts.connect += 1
        isConnectedFlag = true
        let conn = currentConnectionState()
        eventHub.publish(.connectionChanged(conn))
        answerAllAgain()
        emitCurrentBudget()
    }

    private func answerAllAgain() {
        for (contract, _) in subscribedQuotesById.values { Task { await self.answerQuotes([contract]) } }
        for (contract, rows) in subscribedDepthById.values { Task { await self.answerDepth(contract, rows: rows) } }
        for contract in subscribedTradesById.values { Task { await self.answerTrades(contract) } }
    }

    public func disconnect() async {
        questionCounts.disconnect += 1
        isConnectedFlag = false
        subscribedLiveBarsByKey.removeAll()
        cancelAllSilentWaiters()
        eventHub.publish(.connectionChanged(.disconnected))
        emitCurrentBudget()
    }

    public nonisolated func events() -> AsyncStream<BrokerEvent> {
        eventHub.subscribe()
    }

    public nonisolated func eventFeed() -> BrokerEventFeed {
        eventHub.feed()
    }

    public func connectionState() async -> BrokerConnectionState {
        currentConnectionState()
    }

    public func gatewayInfo() async -> GatewayInfoSnapshot {
        Self.buildGatewayInfo(isReadOnly: isReadOnlyFlag, budget: currentBudget())
    }

    public func accounts() async -> [BrokerAccount] {
        let gateway = await gatewayInfo()
        return [BrokerAccount(number: Self.accountId, host: gateway.host, port: gateway.port)]
    }

    public func showAccount(_ number: AccountNumber) async throws {
        guard number == Self.accountId else { throw BrokerError.accountNotReachable(number) }
    }

    public func signIn(to accounts: [AccountNumber]) async {}

    public func accountFigures(of account: AccountNumber) async -> AccountFigures? {
        account != Self.accountId ? nil : givenAccount ?? Self.buildAccountFigures(step: tickStep)
    }

    public func positions(of account: AccountNumber) async -> [Position] {
        account != Self.accountId ? [] : givenPositions ?? Self.buildPositions(step: tickStep, seedsBySymbol: seedsBySymbol)
    }

    public func openOrders(of account: AccountNumber) async -> [Order] {
        account != Self.accountId ? [] : Self.buildOpenOrders(seedsBySymbol: seedsBySymbol)
    }

    public func completedOrders(of account: AccountNumber) async -> [CompletedOrder] {
        []
    }

    /// Replaces the broker's initial executions for tests that seed exact fills.
    public func setExecutions(_ executions: [OrderExecution]?) {
        givenExecutions = executions
    }

    public func executions(of account: AccountNumber) async -> [OrderExecution] {
        guard account == Self.accountId else { return [] }
        if let givenExecutions { return givenExecutions }
        let zzta = Self.contract(for: "ZZTA")
        guard let exec = try? OrderExecution(
            execId: "EX-OTH-7001",
            orderId: 901,
            clientId: 0,
            accountId: Self.accountId,
            contract: zzta,
            side: .buy,
            quantity: 100,
            price: 7.20,
            venue: "NYSE",
            timestamp: Self.referenceTradeDate.easternDate(hour: 9, minute: 45),
            commission: 1.00,
            realizedPnL: nil
        ) else {
            return []
        }
        return [exec]
    }

    public func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot? {
        switch mode {
        case .silent, .refusing: return nil
        case .slow, .normal: break
        }
        let px = currentPrice(for: contract)
        return BidAskSnapshot(timestamp: at, bid: px - 0.01, ask: px + 0.01, bidSize: 200, askSize: 200)
    }

    // MARK: - Subscriptions (`KeelBroker` & `MarketExtendedBroker`)

    public func subscribeQuotes(_ contracts: [Contract]) async {
        await subscribeQuotes(contracts, forRole: .foreground)
    }

    public func subscribeQuotes(_ contracts: [Contract], forRole role: MarketQuoteRole) async {
        guard !contracts.isEmpty else { return }
        questionCounts.subscribeQuotes += 1
        questionCounts.subscribedQuoteContracts += contracts.count
        switch role {
        case .foreground, .order:
            questionCounts.subscribeQuotesForeground += 1
        case .alert:
            questionCounts.subscribeQuotesAlert += 1
        }

        for contract in contracts {
            subscribedQuotesById[contract.id] = (contract, role)
        }
        emitCurrentBudget()
        await answerQuotes(contracts)
    }

    private func answerQuotes(_ contracts: [Contract]) async {
        guard isConnectedFlag, isConnectionUpFlag else { return }
        switch mode {
        case .silent, .refusing:
            return
        case .slow(let delay):
            try? await clock.sleep(for: delay)
            guard !Task.isCancelled, isConnectedFlag, isConnectionUpFlag else { return }
        case .normal:
            break
        }

        for contract in contracts where subscribedQuotesById[contract.id] != nil {
            let q = makeQuote(for: contract)
            eventHub.publish(.quoteUpdated(contractId: contract.id, quote: q))
            if contract.kind == .option, let g = q.greeks {
                eventHub.publish(.optionGreeksUpdated(contract: contract, greeks: g))
            }
        }
    }

    public func unsubscribeQuotes(_ contracts: [Contract]) async {
        await unsubscribeQuotes(contracts, forRole: .foreground)
    }

    public func unsubscribeQuotes(_ contracts: [Contract], forRole role: MarketQuoteRole) async {
        _ = role
        guard !contracts.isEmpty else { return }
        questionCounts.unsubscribeQuotes += 1
        questionCounts.unsubscribedQuoteContracts += contracts.count
        for contract in contracts {
            subscribedQuotesById.removeValue(forKey: contract.id)
        }
        emitCurrentBudget()
    }

    public func subscribeDepth(_ contract: Contract, rows: Int) async {
        questionCounts.subscribeDepth += 1
        subscribedDepthById[contract.id] = (contract, max(1, rows))
        emitCurrentBudget()
        await answerDepth(contract, rows: rows)
    }

    private func answerDepth(_ contract: Contract, rows: Int) async {
        guard isConnectedFlag, isConnectionUpFlag, !suppressInitialDepthSnapshot else {
            return
        }
        switch mode {
        case .silent, .refusing:
            return
        case .slow(let delay):
            try? await clock.sleep(for: delay)
            guard !Task.isCancelled, isConnectedFlag, isConnectionUpFlag else { return }
        case .normal:
            break
        }

        guard subscribedDepthById[contract.id] != nil else { return }
        let book = makeOrderBook(for: contract, rows: max(1, rows))
        eventHub.publish(.depthUpdated(contractId: contract.id, book: book))
    }

    public func unsubscribeDepth(_ contract: Contract) async {
        questionCounts.unsubscribeDepth += 1
        subscribedDepthById.removeValue(forKey: contract.id)
        emitCurrentBudget()
    }

    public func subscribeTimeAndSales(_ contract: Contract) async {
        questionCounts.subscribeTimeAndSales += 1
        subscribedTradesById[contract.id] = contract
        emitCurrentBudget()
        await answerTrades(contract)
    }

    private func answerTrades(_ contract: Contract) async {
        guard isConnectedFlag, isConnectionUpFlag else { return }
        switch mode {
        case .silent, .refusing:
            return
        case .slow(let delay):
            try? await clock.sleep(for: delay)
            guard !Task.isCancelled, isConnectedFlag, isConnectionUpFlag else { return }
        case .normal:
            break
        }

        guard subscribedTradesById[contract.id] != nil else { return }
        let print = TradePrint(
            timestamp: clock.now,
            price: currentPrice(for: contract),
            size: 150 + tickStep * 10,
            venue: "NYSE",
            side: (tickStep % 2 == 0) ? .buy : .sell,
            session: SessionKind.regular.rawValue
        )
        eventHub.publish(.tradePrint(contractId: contract.id, print: print))
    }

    public func unsubscribeTimeAndSales(_ contract: Contract) async {
        questionCounts.unsubscribeTimeAndSales += 1
        subscribedTradesById.removeValue(forKey: contract.id)
        emitCurrentBudget()
    }

    // MARK: - Historical Bars, Schedules, Volatility, Options, News, Scanners, Metadata

    public func bars(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> [Bar] {
        questionCounts.bars += 1
        barQuestions.append(query)
        barCalls.append(RecordedBarCall(
            symbol: contract.symbol,
            interval: interval,
            query: query,
            extendedHours: extendedHours,
            keepUpToDate: keepUpToDate
        ))
        guard interval.composition == nil else { throw BrokerError.noBars(of: interval) }
        guard keepUpToDate else { return try await candles(of: contract, interval: interval, query: query) }
        liveBarOrder.append("start")
        let liveKey = Self.liveBarKey(contract: contract, interval: interval, extendedHours: extendedHours)
        let isFirst = subscribedLiveBarsByKey.updateValue((contract, interval, extendedHours), forKey: liveKey) == nil
        emitCurrentBudget()
        do { return try await candles(of: contract, interval: interval, query: query) } catch {
            // As with IBKR: whoever gets no candles has no running series either (`A96`).
            if isFirst {
                subscribedLiveBarsByKey[liveKey] = nil
                emitCurrentBudget()
            }
            throw error
        }
    }

    private func candles(of contract: Contract, interval: BarInterval, query: BarQuery) async throws -> [Bar] {
        let key = "\(contract.symbol) \(interval.rawValue)"
        if let oneShot = oneShotBarFailures.removeValue(forKey: key) { throw oneShot }
        if let failure = barFailures[key] { throw failure }
        if let given = givenBars[key] {
            return given
        }

        if holdNextBars {
            holdNextBars = false
            return try await parkHeldBarsReply()
        }

        try await applyQueryGate(for: .bars)
        if contract.kind == .option && !interval.isIntraday {
            throw BrokerError.gatewayError(code: 162, message: "Historical Market Data Service error message:No data of type EODChart is available.")
        }
        guard isKnownSymbol(contract.symbol) else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        if let history = historyBySeries["\(contract.symbol) \(interval.rawValue)"] { return Self.part(of: history, for: query) }
        return generateBars(for: contract, interval: interval, query: query)
    }

    public func stopLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) async {
        questionCounts.stopLiveBars += 1
        liveBarOrder.append("stop-enter")
        if holdNextStopLiveBars {
            holdNextStopLiveBars = false
            await withCheckedContinuation { continuation in
                heldStopContinuation = continuation
                let waiters = heldStopEnteredWaiters
                heldStopEnteredWaiters.removeAll()
                for waiter in waiters { waiter.resume() }
            }
        }
        let liveKey = Self.liveBarKey(contract: contract, interval: interval, extendedHours: extendedHours)
        subscribedLiveBarsByKey.removeValue(forKey: liveKey)
        liveBarOrder.append("stop-exit")
        emitCurrentBudget()
    }

    public func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket] {
        _ = regularHoursOnly
        questionCounts.volumeProfile += 1
        try await applyQueryGate(for: .volumeProfile)
        guard isKnownSymbol(contract.symbol) else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        let base = currentPrice(for: contract)
        let step = (base > 500) ? 2.50 : 0.05
        return (-3...3).map { offset in
            VolumePriceBucket(
                price: ((base + Double(offset) * step) * 100.0).rounded() / 100.0,
                size: Double(80_000 - abs(offset) * 15_000)
            )
        }
    }

    public func tradingSchedule(for contract: Contract, lastDays: Int) async throws -> [HistoricalDaySchedule] {
        questionCounts.tradingSchedule += 1
        try await applyQueryGate(for: .tradingSchedule)
        guard isKnownSymbol(contract.symbol) else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        var out: [HistoricalDaySchedule] = []
        var cursor = Self.referenceTradeDate
        while out.count < max(1, lastDays) {
            if cursor.weekday.isWeekday {
                out.append(
                    HistoricalDaySchedule(
                        tradeDate: cursor,
                        regularOpenMinute: 570,
                        regularCloseMinute: 960,
                        extendedCloseMinute: 1_200,
                        includesEarlyInTradingHours: true,
                        hasEarlyPauseGap: false
                    )
                )
            }
            cursor = cursor.addingCalendarDays(-1)
        }
        return out.reversed()
    }

    public func volatilitySeries(
        for contract: Contract,
        kind: MarketVolatilityKind,
        lastDays: Int
    ) async throws -> [MarketVolatilitySample] {
        questionCounts.volatilitySeries += 1
        try await applyQueryGate(for: .volatilitySeries)
        guard let seed = seedsBySymbol[contract.symbol] else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        let anchor = (kind == .implied) ? seed.impliedVol : seed.realizedVol
        var out: [MarketVolatilitySample] = []
        var cursor = Self.referenceTradeDate
        var idx = 0
        while out.count < max(1, lastDays) {
            if cursor.weekday.isWeekday {
                let wave = Double((idx % 7) - 3) * 0.008
                let val = max(0.05, anchor + wave + Double(tickStep) * 0.002)
                out.append(
                    MarketVolatilitySample(
                        tradeDate: cursor,
                        timestamp: cursor.easternDate(hour: 16, minute: 0),
                        value: val
                    )
                )
                idx += 1
            }
            cursor = cursor.addingCalendarDays(-1)
        }
        return out.reversed()
    }

    public func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] {
        questionCounts.optionExpirations += 1
        try await applyQueryGate(for: .optionExpirations)
        let norm = SymbolSearchMatch.normalizeQuery(underlying).uppercased()
        guard let seed = seedsBySymbol[norm], seed.contract.kind != .index else {
            throw BrokerError.unknownSymbol(underlying)
        }
        let spot = currentPrice(for: seed.contract)
        let dates = [
            TradeDate(year: 2027, month: 5, day: 21),
            TradeDate(year: 2027, month: 6, day: 18),
            TradeDate(year: 2027, month: 7, day: 16)
        ]
        let step = (spot > 500) ? 25.0 : 0.5
        let strikes = (-4...4).map { idx in
            let center = (spot / step).rounded() * step
            return max(step, center + Double(idx) * step)
        }
        return dates.map { td in
            let summary = OptionExpirySummary.make(
                tradeDate: td,
                now: Self.referenceTradeDate.easternDate(minuteOfDay: 640),
                spot: spot,
                impliedVolatility: seed.impliedVol
            )
            return OptionExpirationSpec(summary: summary, strikes: strikes, volatility: seed.impliedVol)
        }
    }

    public func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        questionCounts.optionChain += 1
        try await applyQueryGate(for: .optionChain)
        let norm = SymbolSearchMatch.normalizeQuery(underlying).uppercased()
        if let given = givenChains["\(norm) \(expiryId)"] { return given }
        guard let seed = seedsBySymbol[norm], seed.contract.kind != .index else {
            throw BrokerError.unknownSymbol(underlying)
        }
        let expiryDate = TradeDate(yyyymmdd: expiryId) ?? TradeDate(year: 2027, month: 6, day: 18)
        let spot = currentPrice(for: seed.contract)
        let dte = max(1, expiryDate.calendarDays(from: Self.referenceTradeDate))
        let T = BlackScholes.timeToExpiryYears(dte: dte, currentMinuteET: 640)
        let em = max(0.05, spot * seed.impliedVol * T.squareRoot())
        let step = (spot > 500) ? 25.0 : 0.5
        let center = (spot / step).rounded() * step

        let rows: [OptionChainRow] = (-3...3).map { idx in
            let strike = max(step, center + Double(idx) * step)
            let callBS = BlackScholes.evaluate(spot: spot, strike: strike, timeToExpiryYears: T, volatility: seed.impliedVol, right: .call)
            let putBS = BlackScholes.evaluate(spot: spot, strike: strike, timeToExpiryYears: T, volatility: seed.impliedVol, right: .put)
            let callMid = max(0.02, (callBS.price * 100.0).rounded() / 100.0)
            let putMid = max(0.02, (putBS.price * 100.0).rounded() / 100.0)
            let callLeg = OptionChainQuote(
                bid: max(0.01, callMid - 0.01),
                ask: callMid + 0.01,
                mid: callMid,
                last: callMid,
                mark: callMid,
                impliedVolatility: seed.impliedVol,
                delta: callBS.delta,
                gamma: callBS.gamma,
                theta: callBS.theta,
                vega: callBS.vega,
                openInterest: 1_400 + abs(idx) * 200,
                volume: 320 + tickStep * 5
            )
            let putLeg = OptionChainQuote(
                bid: max(0.01, putMid - 0.01),
                ask: putMid + 0.01,
                mid: putMid,
                last: putMid,
                mark: putMid,
                impliedVolatility: seed.impliedVol,
                delta: putBS.delta,
                gamma: putBS.gamma,
                theta: putBS.theta,
                vega: putBS.vega,
                openInterest: 1_150 + abs(idx) * 180,
                volume: 260 + tickStep * 4
            )
            return OptionChainRow(
                strike: strike,
                call: callLeg,
                put: putLeg,
                spot: spot,
                expectedMove: em
            )
        }

        let chain = OptionChain(
            symbol: norm,
            expiryId: expiryDate.yyyymmdd,
            expiryDate: expiryDate,
            expiryLabel: expiryDate.shortLabel,
            dte: dte,
            spot: spot,
            impliedVolatility: seed.impliedVol,
            ivRank: 48,
            expectedMove: (em * 100.0).rounded() / 100.0,
            strikeStep: step,
            rows: rows
        )
        return OptionChainSnapshot(
            chain: chain,
            historicalVolatility: seed.realizedVol,
            feedKind: .live,
            asOfTimestamp: clock.now
        )
    }

    public func calculateOptionModel(
        contract: Contract,
        optionPrice: Double?,
        impliedVol: Double?,
        spot: Double
    ) async throws -> OptionModelQuote {
        questionCounts.calculateOptionModel += 1
        try await applyQueryGate(for: .calculateOptionModel)
        let opt = contract.option
        let strike = opt?.strike ?? spot
        let right = opt?.right ?? .call
        let expiryDate = opt.flatMap { TradeDate(yyyymmdd: $0.expiry) } ?? TradeDate(year: 2027, month: 6, day: 18)
        let dte = max(1, expiryDate.calendarDays(from: Self.referenceTradeDate))
        let T = BlackScholes.timeToExpiryYears(dte: dte, currentMinuteET: 640)
        let resolvedIV = impliedVol
            ?? optionPrice.flatMap { BlackScholes.impliedVolatility(targetPrice: $0, spot: spot, strike: strike, timeToExpiryYears: T, right: right) }
            ?? 0.35
        let bs = BlackScholes.evaluate(spot: spot, strike: strike, timeToExpiryYears: T, volatility: resolvedIV, right: right)
        let px = optionPrice ?? ((bs.price * 100.0).rounded() / 100.0)
        return OptionModelQuote(
            contract: contract,
            spot: spot,
            optionPrice: px,
            impliedVolatility: resolvedIV,
            greeks: OptionGreeks(
                impliedVolatility: resolvedIV,
                delta: bs.delta,
                gamma: bs.gamma,
                theta: bs.theta,
                vega: bs.vega,
                optionPrice: px,
                underlyingPrice: spot
            ),
            source: .ibModel
        )
    }

    /// The login has no providers of news, or the question about them is not answered.
    public enum News: Sendable { case two, none, notAnswered }
    private var news = News.two
    public func setNews(_ news: News) { self.news = news }

    public func newsProvidersAnswer() async -> [NewsProvider]? {
        guard news == .notAnswered else { return await newsProviders() }
        questionCounts.newsProviders += 1
        return nil
    }

    public func newsProviders() async -> [NewsProvider] {
        questionCounts.newsProviders += 1
        guard news == .two else { return [] }
        return [
            NewsProvider(code: "BRFG", name: "Briefing.com General Market Columns", isIncludedFree: true),
            NewsProvider(code: "DJNL", name: "Dow Jones Newsletters", isIncludedFree: true)
        ]
    }

    public func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] {
        questionCounts.headlines += 1
        try await applyQueryGate(for: .headlines)
        let all: [NewsHeadline] = [
            NewsHeadline(
                id: "OTH-NEWS-1",
                articleId: "ART-701",
                providerCode: "BRFG",
                providerName: "Briefing.com",
                timestamp: Self.referenceTradeDate.easternDate(hour: 10, minute: 15),
                tradeDate: Self.referenceTradeDate,
                dayOffset: 0,
                minuteET: 615,
                timeLabel: "10:15 AM",
                headline: "Zeta Turbine expands industrial rotor backlog for Q3",
                relatedSymbols: ["ZZTA"],
                directlyMentionsQuerySymbol: true
            ),
            NewsHeadline(
                id: "OTH-NEWS-2",
                articleId: "ART-702",
                providerCode: "DJNL",
                providerName: "Dow Jones",
                timestamp: Self.referenceTradeDate.easternDate(hour: 9, minute: 50),
                tradeDate: Self.referenceTradeDate,
                dayOffset: 0,
                minuteET: 590,
                timeLabel: "9:50 AM",
                headline: "Quorion Matrix unveils high-density optical fabric",
                relatedSymbols: ["QRNX", "KLYR"],
                directlyMentionsQuerySymbol: true
            )
        ]
        if let symbol {
            let norm = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let filtered = all.filter { $0.relatedSymbols.contains(norm) }
            return Array(filtered.prefix(max(1, limit)))
        }
        return Array(all.prefix(max(1, limit)))
    }

    public func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        questionCounts.newsArticle += 1
        try await applyQueryGate(for: .newsArticle)
        let cleanProvider = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch (cleanProvider, articleId) {
        case ("BRFG", "ART-701"):
            return NewsArticleBody(
                id: "OTH-NEWS-1",
                articleId: "ART-701",
                providerCode: "BRFG",
                providerName: "Briefing.com",
                timestamp: Self.referenceTradeDate.easternDate(hour: 10, minute: 15),
                tradeDate: Self.referenceTradeDate,
                dayOffset: 0,
                minuteET: 615,
                timeLabel: "10:15 AM",
                headline: "Zeta Turbine expands industrial rotor backlog for Q3",
                relatedSymbols: ["ZZTA"],
                paragraphs: [
                    "Zeta Turbine Corp reported multi-year rotor orders across three domestic plants.",
                    "Shipments are scheduled to begin in July 2027."
                ]
            )
        case ("DJNL", "ART-702"):
            return NewsArticleBody(
                id: "OTH-NEWS-2",
                articleId: "ART-702",
                providerCode: "DJNL",
                providerName: "Dow Jones",
                timestamp: Self.referenceTradeDate.easternDate(hour: 9, minute: 50),
                tradeDate: Self.referenceTradeDate,
                dayOffset: 0,
                minuteET: 590,
                timeLabel: "9:50 AM",
                headline: "Quorion Matrix unveils high-density optical fabric",
                relatedSymbols: ["QRNX", "KLYR"],
                paragraphs: [
                    "Quorion Matrix introduced its fifth-generation optical switch backplane."
                ]
            )
        default:
            throw BrokerError.articleNotFound(providerCode: providerCode, articleId: articleId)
        }
    }

    public func bulletins() async -> [ExchangeBulletin] {
        questionCounts.bulletins += 1
        return [
            ExchangeBulletin(
                id: "OTH-BUL-1",
                kind: .exchange,
                timestamp: Self.referenceTradeDate.easternDate(hour: 9, minute: 30),
                tradeDate: Self.referenceTradeDate,
                dayOffset: 0,
                minuteET: 570,
                title: "NYSE Systems Normal",
                text: "All matching engines operating normally on May 18 2027.",
                originatingExchange: "NYSE"
            )
        ]
    }

    public func scannerDescriptors() async -> [ScannerDescriptor] {
        questionCounts.scannerDescriptors += 1
        return ScannerPresetCode.allCases.map { ScannerDescriptor(code: $0.rawValue, preset: $0) }
    }

    private var scanRanking: [String]?

    public func runScanner(code: String, limit: Int) async throws -> [ScannerRow] {
        questionCounts.runScanner += 1
        try await applyQueryGate(for: .runScanner)
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let preset = ScannerPresetCode(rawValue: clean) else {
            throw BrokerError.scannerNotFound(code: code)
        }
        let all = Self.seeds.filter { $0.contract.kind != .index }
        let equities = scanRanking.map { $0.compactMap { symbol in all.first { $0.contract.symbol == symbol } } } ?? all
        return Array(equities.prefix(max(1, limit))).enumerated().map { idx, seed in
            let last = currentPrice(for: seed.contract)
            let chg = last - seed.previousClose
            let pct = (chg / seed.previousClose) * 100.0
            return ScannerRow(
                scannerCode: clean,
                preset: preset,
                rank: idx + 1,
                contract: seed.contract,
                last: last,
                changePercent: pct,
                volume: 640_000 + idx * 120_000,
                extraKind: preset.defaultExtraKind,
                extraValue: (preset.defaultExtraKind == .priceChange) ? chg : Double(640_000 + idx * 120_000) * last
            )
        }
    }

    public func searchSymbols(query: String) async throws -> [SymbolSearchMatch] {
        questionCounts.searchSymbols += 1
        searchQueriesLog.append(query)

        if holdNextSearch {
            holdNextSearch = false
            return try await parkHeldSearchReply()
        }

        try await applyQueryGate(for: .searchSymbols)
        let normalizedUpper = SymbolSearchMatch.normalizeQuery(query).uppercased()
        guard !normalizedUpper.isEmpty else { return [] }

        var out: [(rank: Int, match: SymbolSearchMatch)] = []
        for seed in Self.seeds {
            let c = seed.contract
            let name = c.name ?? c.symbol
            if let r = SymbolSearchMatch.matchRank(symbol: c.symbol, name: name, normalizedUpperQuery: normalizedUpper) {
                out.append((r, SymbolSearchMatch(contract: c, name: name, hasOptions: c.kind != .index)))
            }
        }
        out.sort { $0.rank < $1.rank }
        return out.map(\.match)
    }

    public func aroundTheClockHours(for contract: Contract) async throws -> AroundTheClockHours {
        questionCounts.aroundTheClockHours += 1
        try await applyQueryGate(for: .aroundTheClockHours)
        return aroundTheClockBySymbol[contract.symbol] ?? .unnamed
    }

    /// What the exchange EARLY says about a stock.
    public func setAroundTheClock(_ hours: AroundTheClockHours, for symbol: String) { aroundTheClockBySymbol[symbol] = hours }

    public func contractMetadata(for contract: Contract) async throws -> ContractMetadata {
        questionCounts.contractMetadata += 1
        metadataSymbolsLog.append(contract.symbol)
        try await applyQueryGate(for: .contractMetadata)

        guard let seed = seedsBySymbol[contract.symbol] else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }

        let resolvedContract = (contract.kind == .option) ? contract : seed.contract
        let bandIncrement = (seed.basePrice > 500 && contract.kind != .option) ? 0.01 : 0.01
        let band = try PriceIncrementBand(lowEdge: 0.0, increment: bandIncrement)
        let rule = try PriceIncrementRule(ruleId: seed.ruleId, bands: [band])
        let baseSchedule: SessionSchedule = (resolvedContract.kind == .index)
            ? .usIndices
            : ((resolvedContract.kind == .option) ? .usOptions : .usEquities)

        var metadata = ContractMetadata(
            contract: resolvedContract,
            timeZoneId: "America/New_York",
            tradingHours: resolvedContract.tradingHours ?? "20270517:2100-20270518:2000;20270518:2100-20270519:2000",
            liquidHours: resolvedContract.liquidHours ?? "20270518:0930-20270518:1600;20270519:0930-20270519:1600",
            schedule: baseSchedule,
            priceIncrementRule: rule,
            supportedOrderTypes: ["MKT", "LMT", "STP", "STP LMT", "TRAIL"],
            validExchanges: [resolvedContract.exchange],
            ineligibilityReasons: givenLimits[contract.symbol]?.reasons ?? [],
            beta: 1.15,
            averageVolume: seed.averageVolume,
            week52High: seed.basePrice * 1.28,
            week52Low: seed.basePrice * 0.74,
            optionImpliedVolatility: seed.impliedVol,
            historicalVolatility: seed.realizedVol,
            strikeStep: (seed.basePrice > 500) ? 25.0 : 0.5,
            borrowFeeRate: givenLimits[contract.symbol]?.borrowFee
        )
        if BrokerAsker.wantsBorrowFee { feeQuestions.append(contract.symbol) }
        if openFees.contains(contract.symbol) || !BrokerAsker.wantsBorrowFee { metadata.isBorrowFeeOpen = true }
        if openHours.contains(contract.symbol) { metadata.areHoursOpen = true }
        return metadata
    }

    // MARK: - Order Operations (Minimal Conformance for `KeelBroker`)

    public func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        guard isConnectedFlag, isConnectionUpFlag else { throw BrokerError.notConnected }
        if isReadOnlyFlag { throw BrokerError.readOnlyAPI() }
        let px = request.limitPrice ?? currentPrice(for: request.contract)
        let notional = abs(Double(request.quantity) * px * Double(request.contract.multiplier))
        let initDelta = notional * 0.25
        let maintDelta = notional * 0.20
        return OrderWhatIfPreview(
            initMarginBefore: 31_000,
            initMarginChange: initDelta,
            initMarginAfter: 31_000 + initDelta,
            maintMarginBefore: 26_000,
            maintMarginChange: maintDelta,
            maintMarginAfter: 26_000 + maintDelta,
            equityWithLoanBefore: 184_500,
            equityWithLoanAfter: 184_500,
            commissionMin: 1.00,
            commissionMax: 1.25
        )
    }

    public func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        guard isConnectedFlag, isConnectionUpFlag else { throw BrokerError.notConnected }
        if isReadOnlyFlag { throw BrokerError.readOnlyAPI() }
        let numId = 1_000 + tickStep
        let order = try Order(
            id: "ORD-OTH-\(numId)",
            orderId: numId,
            permId: 770_000 + tickStep,
            clientId: request.clientId,
            accountId: Self.accountId,
            contract: request.contract,
            side: request.side,
            orderType: request.orderType,
            totalQuantity: Decimal(request.quantity),
            limitPrice: request.limitPrice,
            auxPrice: request.auxPrice,
            tif: request.tif,
            tradingHours: request.tradingHours.rawValue,
            outsideRth: request.tradingHours.outsideRth,
            includeEarly: request.tradingHours.includeEarly,
            status: .submitted
        )
        eventHub.publish(.orderUpdated(order))
        return order
    }

    public func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber) async throws -> Order {
        _ = patch
        throw BrokerError.orderNotFound(id: id)
    }

    public func cancelOrder(id: String, in account: AccountNumber) async throws {
        guard isConnectedFlag, isConnectionUpFlag else { throw BrokerError.notConnected }
        if isReadOnlyFlag { throw BrokerError.readOnlyAPI() }
        eventHub.publish(.orderCancelled(accountId: Self.accountId, orderId: id, reason: "Cancelled by Trader", timestamp: clock.now))
    }

    public func cancelAllOrders(in account: AccountNumber) async throws {
        guard isConnectedFlag, isConnectionUpFlag else { throw BrokerError.notConnected }
        if isReadOnlyFlag { throw BrokerError.readOnlyAPI() }
    }

    public func exerciseOption(_ request: OptionExerciseRequest) async throws {
        _ = request
        guard isConnectedFlag, isConnectionUpFlag else { throw BrokerError.notConnected }
    }

    // MARK: - BrokerSimulationControl

    public func stepTick() async {
        guard !holdPricesFlag else { return }
        tickStep += 1
        guard isConnectedFlag, isConnectionUpFlag, mode != .silent else { return }

        let now = clock.now
        for (_, sub) in subscribedQuotesById {
            let q = makeQuote(for: sub.contract)
            eventHub.publish(.quoteUpdated(contractId: sub.contract.id, quote: q))
            if sub.contract.kind == .option, let g = q.greeks {
                eventHub.publish(.optionGreeksUpdated(contract: sub.contract, greeks: g))
            }
        }
        for (_, sub) in subscribedDepthById {
            let book = makeOrderBook(for: sub.contract, rows: sub.rows)
            eventHub.publish(.depthUpdated(contractId: sub.contract.id, book: book))
        }
        for (_, contract) in subscribedTradesById {
            let print = TradePrint(
                timestamp: now,
                price: currentPrice(for: contract),
                size: 100 + (tickStep * 25),
                venue: "NYSE",
                side: (tickStep % 2 == 0) ? .buy : .sell,
                session: SessionKind.regular.rawValue
            )
            eventHub.publish(.tradePrint(contractId: contract.id, print: print))
        }
        for (_, live) in subscribedLiveBarsByKey {
            let px = currentPrice(for: live.contract)
            let dur = Double(live.interval.durationSeconds ?? 300)
            let bucketEpoch = floor(now.timeIntervalSince1970 / dur) * dur
            let bar = Bar(
                timestamp: Date(timeIntervalSince1970: bucketEpoch),
                open: px - 0.03,
                high: px + 0.06,
                low: max(0.01, px - 0.07),
                close: px,
                volume: 4_500 + tickStep * 120,
                vwap: px - 0.01,
                interval: live.interval,
                session: SessionKind.regular.rawValue
            )
            eventHub.publish(
                .liveBarUpdated(
                    contract: live.contract,
                    interval: live.interval,
                    extendedHours: live.extendedHours,
                    bar: bar
                )
            )
        }
        eventHub.publish(.positionsUpdated(accountId: Self.accountId, positions: Self.buildPositions(step: tickStep, seedsBySymbol: seedsBySymbol)))
        eventHub.publish(.accountUpdated(Self.buildAccountFigures(step: tickStep)))
    }

    public func setHoldPrices(_ hold: Bool) async {
        holdPricesFlag = hold
    }

    public func setConnectionUp(_ up: Bool) async {
        guard isConnectionUpFlag != up else { return }
        isConnectionUpFlag = up
        let now = clock.now
        if !up {
            lostAtTimestamp = now
            // `KeelBroker` keeps the readers of quotes, books and tapes and opens their lines again.
            subscribedLiveBarsByKey.removeAll()
            eventHub.publish(.connectionChanged(.reconnecting(lostAt: now, attempt: 1)))
        } else {
            let lost = lostAtTimestamp ?? now
            lostAtTimestamp = nil
            eventHub.publish(.connectionChanged(currentConnectionState()))
            eventHub.publish(
                .outageRecovered(
                    BrokerOutageRecoverySummary(
                        lostAt: lost,
                        restoredAt: now,
                        retryAttempts: 1,
                        backfilledBarsCount: 2,
                        missedFillsCount: 0,
                        subscriptionsPreservedByGateway: false
                    )
                )
            )
            answerAllAgain()
        }
        emitCurrentBudget()
    }

    public func setReadOnly(_ readOnly: Bool) async {
        isReadOnlyFlag = readOnly
        eventHub.publish(.connectionChanged(currentConnectionState()))
        eventHub.publish(.gatewayInfoUpdated(Self.buildGatewayInfo(isReadOnly: readOnly, budget: currentBudget())))
    }

    public func resetToCanonicalMoment() async {
        tickStep = 0
        holdPricesFlag = false
        isConnectionUpFlag = true
        isReadOnlyFlag = false
        eventHub.publish(.connectionChanged(currentConnectionState()))
        eventHub.publish(.positionsUpdated(accountId: Self.accountId, positions: Self.buildPositions(step: 0, seedsBySymbol: seedsBySymbol)))
        eventHub.publish(.accountUpdated(Self.buildAccountFigures(step: 0)))
    }

    // MARK: - Internal Gate & Data Generators

    private func applyQueryGate(for operation: OperationKind) async throws {
        guard isConnectedFlag, isConnectionUpFlag else {
            throw BrokerError.notConnected
        }
        if let specific = refusalsByOperation[operation] {
            throw specific
        }
        switch mode {
        case .normal:
            return
        case .refusing(let err):
            throw err
        case .slow(let delay):
            try await clock.sleep(for: delay)
            try Task.checkCancellation()
            guard isConnectedFlag, isConnectionUpFlag else {
                throw BrokerError.notConnected
            }
        case .silent:
            try await parkSilentWaiter()
        }
    }

    private func parkSilentWaiter() async throws {
        let id = nextGateId
        nextGateId += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled || !isConnectedFlag || mode != .silent {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                silentWaiters[id] = continuation
            }
        } onCancel: {
            Task { await self.cancelSilentWaiter(id: id) }
        }
    }

    private func cancelSilentWaiter(id: UInt64) {
        if let waiter = silentWaiters.removeValue(forKey: id) {
            waiter.resume(throwing: CancellationError())
        }
    }

    private func cancelAllSilentWaiters() {
        let waiters = Array(silentWaiters.values)
        silentWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(throwing: CancellationError())
        }
    }

    private func parkHeldBarsReply() async throws -> [Bar] {
        let gateId = nextGateId
        nextGateId += 1
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[Bar], any Error>) in
            let handle = HeldReply<[Bar]>(id: gateId) { result in
                continuation.resume(with: result)
            }
            if !heldBarsWaiterWaiters.isEmpty {
                let observer = heldBarsWaiterWaiters.removeFirst()
                observer.resume(returning: handle)
            } else {
                heldBarsWaiters.append(handle)
            }
        }
    }

    private func parkHeldSearchReply() async throws -> [SymbolSearchMatch] {
        let gateId = nextGateId
        nextGateId += 1
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[SymbolSearchMatch], any Error>) in
            let handle = HeldReply<[SymbolSearchMatch]>(id: gateId) { result in
                continuation.resume(with: result)
            }
            if !heldSearchWaiterWaiters.isEmpty {
                let observer = heldSearchWaiterWaiters.removeFirst()
                observer.resume(returning: handle)
            } else {
                heldSearchWaiters.append(handle)
            }
        }
    }

    private func isKnownSymbol(_ symbol: String) -> Bool {
        seedsBySymbol[symbol.uppercased()] != nil
    }

    private func currentPrice(for contract: Contract) -> Double {
        if let opt = contract.option, let seed = seedsBySymbol[contract.symbol] {
            let spot = seed.basePrice + Double(tickStep) * ((seed.basePrice > 500) ? 3.25 : 0.06)
            let intrinsic = (opt.right == .call) ? max(0, spot - opt.strike) : max(0, opt.strike - spot)
            let timeVal = (seed.basePrice > 500) ? 18.40 : 0.35
            return ((intrinsic + timeVal + Double(tickStep) * 0.03) * 100.0).rounded() / 100.0
        }
        guard let seed = seedsBySymbol[contract.symbol] else {
            return 7.50 + Double(tickStep) * 0.05
        }
        let deltaPerTick = (seed.basePrice > 500) ? 3.25 : 0.06
        return ((seed.basePrice + Double(tickStep) * deltaPerTick) * 100.0).rounded() / 100.0
    }

    private func makeQuote(for contract: Contract) -> Quote {
        let last = currentPrice(for: contract)
        let seed = seedsBySymbol[contract.symbol]
        let spreadHalf = (last > 500) ? 0.25 : 0.01
        let prev = (contract.kind == .option)
            ? max(0.05, last - 0.08)
            : (seed?.previousClose ?? (last - 0.10))
        let greeks: OptionGreeks?
        if let opt = contract.option {
            greeks = OptionGreeks(
                impliedVolatility: seed?.impliedVol ?? 0.40,
                delta: (opt.right == .call) ? 0.52 : -0.48,
                gamma: 0.04,
                theta: -0.02,
                vega: 0.09,
                optionPrice: last,
                underlyingPrice: seed?.basePrice ?? 7.34
            )
        } else {
            greeks = nil
        }
        return Quote(
            symbol: contract.symbol,
            last: last,
            lastSize: 100,
            bid: (contract.kind == .index) ? nil : max(0.01, last - spreadHalf),
            ask: (contract.kind == .index) ? nil : (last + spreadHalf),
            bidSize: (contract.kind == .index) ? nil : 400,
            askSize: (contract.kind == .index) ? nil : 500,
            open: prev,
            high: max(prev, last) + spreadHalf * 2.0,
            low: max(0.01, min(prev, last) - spreadHalf * 2.0),
            previousClose: prev,
            regularClose: prev,
            markPrice: last,
            vwap: ((prev + last) / 2.0 * 100.0).rounded() / 100.0,
            volume: (contract.kind == .index) ? nil : (310_000 + tickStep * 2_500),
            averageVolume: seed?.averageVolume,
            week52High: (seed?.basePrice ?? last) * 1.28,
            week52Low: (seed?.basePrice ?? last) * 0.74,
            historicalVolatility: seed?.realizedVol,
            optionImpliedVolatility: seed?.impliedVol,
            greeks: greeks,
            feedKind: (contract.kind == .index) ? .delayed : .live,
            lastTradeTimestamp: clock.now
        )
    }

    private func makeOrderBook(for contract: Contract, rows: Int) -> OrderBookSnapshot {
        let mid = currentPrice(for: contract)
        let step = (mid > 500) ? 0.25 : 0.01
        let venues = ["NYSE", "ARCA", "IEX", "BATS", "EDGX"]
        let count = max(1, min(10, rows))
        let bids = (0..<count).map { idx in
            DepthLevel(
                price: ((mid - step * Double(idx + 1)) * 100.0).rounded() / 100.0,
                size: 200 + idx * 100 + tickStep * 10,
                marketMaker: venues[idx % venues.count]
            )
        }
        let asks = (0..<count).map { idx in
            DepthLevel(
                price: ((mid + step * Double(idx + 1)) * 100.0).rounded() / 100.0,
                size: 250 + idx * 100 + tickStep * 10,
                marketMaker: venues[(idx + 1) % venues.count]
            )
        }
        return OrderBookSnapshot(
            symbol: contract.symbol,
            bids: bids,
            asks: asks,
            isFullDepthSubscribed: true
        )
    }

    private func generateBars(
        for contract: Contract,
        interval: BarInterval,
        query: BarQuery
    ) -> [Bar] {
        let stepSeconds = Double(interval.durationSeconds ?? 86_400)
        let count = max(1, query.maxCount ?? query.durationTradingDays.map { $0 * Int(86_400 / stepSeconds) } ?? 24)
        let base = currentPrice(for: contract)
        let anchorEnd: Date
        if let endTs = query.endTimestamp {
            // Inclusive of `endTs` (matching IB `endDateTime`), spaced strictly by `stepSeconds` backwards.
            anchorEnd = endTs
        } else if let td = query.tradeDate {
            anchorEnd = td.easternDate(hour: 15, minute: 55)
        } else {
            let raw = clock.now.timeIntervalSince1970
            let aligned = floor(raw / stepSeconds) * stepSeconds
            anchorEnd = Date(timeIntervalSince1970: aligned)
        }

        let waveUnit = (base > 500) ? 4.0 : 0.04
        return (0..<count).map { idx in
            let reverseIndex = count - 1 - idx
            let ts = anchorEnd.addingTimeInterval(-Double(reverseIndex) * stepSeconds)
            let drift = Double((idx % 5) - 2) * waveUnit
            let open = max(0.05, ((base + drift - waveUnit * 0.5) * 100.0).rounded() / 100.0)
            let close = max(0.05, ((base + drift + waveUnit * 0.5) * 100.0).rounded() / 100.0)
            let high = max(open, close) + waveUnit
            let low = max(0.02, min(open, close) - waveUnit)
            return Bar(
                timestamp: ts,
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 8_000 + idx * 250,
                vwap: ((open + close) / 2.0 * 100.0).rounded() / 100.0,
                interval: interval,
                session: interval.isIntraday ? SessionKind.regular.rawValue : nil
            )
        }
    }

    private func currentConnectionState() -> BrokerConnectionState {
        guard isConnectedFlag else { return .disconnected }
        if !isConnectionUpFlag {
            return .reconnecting(lostAt: lostAtTimestamp ?? clock.now, attempt: 1)
        }
        return .connected(
            accountId: Self.accountId,
            mode: .paper,
            serverVersion: 228,
            readOnly: isReadOnlyFlag,
            farms: [
                BrokerDataFarmStatus(name: "usfarm", connectivity: .connected),
                BrokerDataFarmStatus(name: "ushmds", connectivity: .connected)
            ]
        )
    }

    private func currentBudget() -> BrokerDataBudget {
        let depthContracts = subscribedDepthById.values.map(\.contract)
        return BrokerDataBudget(
            marketDataLinesUsed: subscribedQuotesById.count + subscribedLiveBarsByKey.count,
            marketDataLinesLimit: 100,
            depthLinesUsed: subscribedDepthById.count,
            depthLinesLimit: 3,
            tickByTickStreamsUsed: subscribedTradesById.count,
            tickByTickStreamsLimit: 3,
            scannersUsed: 0,
            scannersLimit: 10,
            historyRequestsLast10Min: min(60, questionCounts.bars),
            historyRequestsPer10MinLimit: 60,
            liveBarStreamsUsed: subscribedLiveBarsByKey.count,
            depthSubscribedSymbols: depthContracts.map(\.symbol).sorted(),
            depthSubscribedContractIds: depthContracts.map(\.id).sorted()
        )
    }

    private func emitCurrentBudget() {
        let budget = currentBudget()
        eventHub.publish(.dataBudgetUpdated(budget))
        eventHub.publish(.gatewayInfoUpdated(Self.buildGatewayInfo(isReadOnly: isReadOnlyFlag, budget: budget)))
    }

    private static func liveBarKey(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) -> String {
        "\(contract.id)|\(interval.rawValue)|\(extendedHours)"
    }

    private static func buildGatewayInfo(
        isReadOnly: Bool,
        budget: BrokerDataBudget
    ) -> GatewayInfoSnapshot {
        GatewayInfoSnapshot(
            host: "127.0.0.1",
            port: 19_000,
            clientId: 7,
            accountId: accountId,
            serverVersion: 228,
            gatewayVersionLabel: "228",
            isReadOnlyAPI: isReadOnly,
            nightlyRestartMinuteET: 1_410,
            autoReconnect: true,
            usEquitiesPermission: .streaming,
            usOptionsPermission: .streaming,
            delayedSymbols: ["SPX", "NDX", "RUT", "VIX"],
            farms: [
                BrokerDataFarmStatus(name: "usfarm", connectivity: .connected),
                BrokerDataFarmStatus(name: "ushmds", connectivity: .connected)
            ],
            budget: budget
        )
    }

    private static func buildPositions(
        step: Int,
        seedsBySymbol: [String: InstrumentSeed]
    ) -> [Position] {
        var out: [Position] = []
        if let zztaSeed = seedsBySymbol["ZZTA"] {
            let px = ((zztaSeed.basePrice + Double(step) * 0.06) * 100.0).rounded() / 100.0
            let qty = 400
            let avg = 6.90
            if let pos = try? Position(
                id: zztaSeed.contract.id,
                accountId: accountId,
                contract: zztaSeed.contract,
                quantity: Decimal(qty),
                averagePrice: avg,
                marketPrice: px,
                previousClose: zztaSeed.previousClose,
                dayPnL: Double(qty) * (px - zztaSeed.previousClose),
                unrealizedPnL: Double(qty) * (px - avg),
                realizedPnL: 0
            ) {
                out.append(pos)
            }
        }
        if let qrnxSeed = seedsBySymbol["QRNX"] {
            let px = ((qrnxSeed.basePrice + Double(step) * 3.25) * 100.0).rounded() / 100.0
            let qty = 10
            let avg = 2_980.00
            if let pos = try? Position(
                id: qrnxSeed.contract.id,
                accountId: accountId,
                contract: qrnxSeed.contract,
                quantity: Decimal(qty),
                averagePrice: avg,
                marketPrice: px,
                previousClose: qrnxSeed.previousClose,
                dayPnL: Double(qty) * (px - qrnxSeed.previousClose),
                unrealizedPnL: Double(qty) * (px - avg),
                realizedPnL: 0
            ) {
                out.append(pos)
            }
        }
        return out
    }

    private static func buildOpenOrders(seedsBySymbol: [String: InstrumentSeed]) -> [Order] {
        guard let vltx = seedsBySymbol["VLTX"]?.contract,
              let ord = try? Order(
                  id: "ORD-OTH-501",
                  orderId: 501,
                  permId: 775_001,
                  clientId: 7,
                  accountId: accountId,
                  contract: vltx,
                  side: .buy,
                  orderType: "LMT",
                  totalQuantity: 200,
                  limitPrice: 7.85,
                  tif: .day,
                  tradingHours: TradingHoursChoice.regular.rawValue,
                  status: .submitted
              ) else {
            return []
        }
        return [ord]
    }

    private static func buildAccountFigures(step: Int) -> AccountFigures {
        let zztaPx = 7.34 + Double(step) * 0.06
        let qrnxPx = 3_042.50 + Double(step) * 3.25
        let stockVal = 400.0 * zztaPx + 10.0 * qrnxPx
        let cash = 151_140.00
        let netLiq = cash + stockVal
        let dayPnL = 400.0 * (zztaPx - 7.10) + 10.0 * (qrnxPx - 2_995.00)
        let unreal = 400.0 * (zztaPx - 6.90) + 10.0 * (qrnxPx - 2_980.00)
        let initMargin = stockVal * 0.25
        let maintMargin = stockVal * 0.20
        let excess = netLiq - maintMargin

        if let figures = try? AccountFigures(
            accountId: accountId,
            mode: .paper,
            currency: "USD",
            netLiquidation: netLiq,
            dayPnL: dayPnL,
            unrealizedPnL: unreal,
            realizedPnL: 0,
            excessLiquidity: excess,
            buyingPower: (netLiq - initMargin) * 4.0,
            initialMargin: initMargin,
            maintenanceMargin: maintMargin,
            cash: cash,
            stockMarketValue: stockVal,
            optionMarketValue: 0,
            equityWithLoan: netLiq,
            availableFunds: netLiq - initMargin,
            leverage: stockVal / netLiq,
            sma: excess,
            cushion: excess / netLiq,
            dayTradesRemaining: 3,
            asOfLabel: "10:40 AM",
            asOfMinuteET: 640,
            asOfTimestamp: referenceNow
        ) {
            return figures
        }
        fatalError("Invalid OtherMarketBroker AccountFigures")
    }
}
