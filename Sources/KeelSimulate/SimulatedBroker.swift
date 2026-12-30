import Foundation
import KeelDomain

// MARK: - SimulatedBroker Actor

/// Deterministic in-memory `KeelBroker` and `BrokerSimulationControl` actor over `KeelClock`,
/// reproducing live quote/depth/tape/bar ticking, all 18 stock/ETF + 10 option order types + `BAG` combinations,
/// `>= 500`-unit `30%` partial fills, parent/OCA brackets, directional trailing ratchets, what-if / `10378` / `360` previews,
/// `321` Read-Only API blocking, foreign-`clientId` single-cancel/modify refusals, delayed `F`/`PFE` quotes,
/// `BrokerDataBudget` meters, and outage freeze + reconnect catch-up bar/fill counts (`PLAN.md` §1.2 & T14).
public actor SimulatedBroker: KeelBroker, BrokerSimulationControl {
    public static let defaultTickInterval: Duration = .milliseconds(1_500)
    /// Full per-tick catch-up window (`600` ticks = `15` minutes at `1.5 s`, covering 2-minute nightly restarts and 10-minute outages without dropping ticks).
    private static let maxAutomaticCatchUpTicksPerWake = 600

    // MARK: - Configuration & Clock

    private let clock: any KeelClock
    private let tickInterval: Duration
    private let tickIntervalSeconds: Double
    public let clientId: Int
    /// The account on show, the only one whose orders and positions go out.
    public var accountId: AccountNumber { book.accountId }
    public var accountMode: AccountMode { book.accountId.mode }
    public var host: String { book.host }
    public var port: Int { book.port }
    public let serverVersion: Int
    public let gatewayVersionLabel: String
    private let longExpiry: LongExpiry?

    // MARK: - Mutable Actor State

    private let eventHub: BrokerEventHub
    private var tickerTask: Task<Void, Never>?
    private var isTickerRunning: Bool = false
    private var nextScheduledClockDeadline: Date?

    private var currentTick: Int = 0
    private var holdPrices: Bool = false
    private var contractIdsWithoutLine: Set<String> = []
    private var isConnectionUp: Bool = true
    private var isExplicitlyDisconnected: Bool = false
    private var isReadOnly: Bool = false

    private var orderMishap: OrderMishap?
    /// The order nobody has said a word about.
    private var silentOrder: Order?
    private var previewRefusal: BrokerError?
    public private(set) var previewsAsked = 0
    private var partsKeepTheirSize = false
    private var cancelMishaps: [String: CancelMishap] = [:]
    private var searchManner = SearchManner.atOnce
    private var gatewayMishap: GatewayMishap?
    private var silentConnections: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var hasEverConnected = false
    /// Counts what ends a connection: one that was on its way when it happened does not stand any more.
    private var disconnections = 0
    private var lateOrder: CheckedContinuation<Bool, Never>?
    private var lostAnswers: [(account: AccountNumber, id: String, isChange: Bool, hasArrived: Bool)] = []
    private var outageLostTick: Int?
    private var outageLostAt: Date?
    private var outageRetryAttempts: Int = 0
    private var outageFrozenOverrides: [String: Double]?
    private var clockBaselineTimestamp: Date
    private var lastObservedClockNow: Date
    private var lastSimulationTimestamp: Date
    private var tickTimestamps: [Int: Date] = [:]
    private var liveTape: SimulatedLiveTape
    /// The time of the newest bars that were sent: the next tick sends every bar that ran since.
    private var lastBarsStreamedAt: Date?
    private var lastEvaluatedTimestamp: Date?
    private var lastEvaluatedDayOffset: Int = CanonicalMarket.canonicalDayOffset
    private var lastEvaluatedMinuteET: Int = CanonicalMarket.canonicalMinuteET

    private var subscriptions = SimulatedSubscriptionTracker()
    /// What the simulated IBKR decides by itself (`docs/dev/LOG.md`).
    private let log: KeelLog
    /// Contracts whose last prints were already sent once: a stream that is asked for again goes on where it is.
    private var contractsWithPrintHistory: Set<String> = []
    private var priceOverrides: [String: Double] = [:]
    private var contractsWithoutHistory: Set<String> = []
    private var isHistoryTaken = false

    /// The account on show, and those a test has signed the Gateway in to before (`signIn`).
    private var book: SimulatedAccountBook
    private var otherBooks: [AccountNumber: SimulatedAccountBook] = [:]
    /// The accounts of the login. The market of the app has one and never another.
    private var login: [AccountNumber]
    /// Somebody signed in to these while the connection was down.
    private var nextLogin: [AccountNumber]?
    private let openingAccountId: AccountNumber

    private var workingEntries: [SimulatedWorkingOrderEntry] {
        get { book.workingEntries }
        set { book.workingEntries = newValue }
    }
    private var completedOrderRecords: [CompletedOrder] {
        get { book.completedOrderRecords }
        set { book.completedOrderRecords = newValue }
    }
    private var sessionExecutionsNewestFirst: [OrderExecution] {
        get { book.sessionExecutionsNewestFirst }
        set { book.sessionExecutionsNewestFirst = newValue }
    }
    private var holdingsByKey: [String: SessionPositionEntry] {
        get { book.holdingsByKey }
        set { book.holdingsByKey = newValue }
    }
    private var holdingKeyOrder: [String] {
        get { book.holdingKeyOrder }
        set { book.holdingKeyOrder = newValue }
    }
    private var sessionCashDelta: Double {
        get { book.sessionCashDelta }
        set { book.sessionCashDelta = newValue }
    }
    private var sessionRealizedTotal: Double {
        get { book.sessionRealizedTotal }
        set { book.sessionRealizedTotal = newValue }
    }
    private var sessionFillCount: Int {
        get { book.sessionFillCount }
        set { book.sessionFillCount = newValue }
    }
    private var sessionDayTradeCount: Int {
        get { book.sessionDayTradeCount }
        set { book.sessionDayTradeCount = newValue }
    }
    private var accountStanding: (figures: AccountFigures, fillCount: Int)? {
        get { book.accountStanding }
        set { book.accountStanding = newValue }
    }
    /// What a test market holds of a symbol instead of the shares of the canonical day, which has whole shares only.
    private let heldQuantities: [String: Decimal]
    private var nextSequenceNumber: Int = 1
    private var nextIBOrderId: Int = 4_201
    private var delayedNoticeEmittedSymbols: Set<String> = []

    // MARK: - Initialization & Lifecycle

    public init(
        clock: any KeelClock = TestClock(),
        tickInterval: Duration = SimulatedBroker.defaultTickInterval,
        host: String = "127.0.0.1",
        port: Int = 4_002,
        clientId: Int = 0,
        accountId: AccountNumber = CanonicalMarket.accountId,
        serverVersion: Int = GatewayInfoSnapshot.defaultMockServerVersion,
        gatewayVersionLabel: String? = nil,
        heldQuantities: [String: Decimal] = [:],
        longExpiry: LongExpiry? = nil,
        log: KeelLog = .silent
    ) {
        self.log = log
        self.heldQuantities = heldQuantities
        self.longExpiry = longExpiry
        let startNow = clock.now
        let startWall = EasternWallTime(date: startNow)
        self.clock = clock
        self.clockBaselineTimestamp = startNow
        self.lastObservedClockNow = startNow
        self.lastSimulationTimestamp = startNow
        self.tickTimestamps = [0: startNow]
        self.liveTape = SimulatedLiveTape(tick: 0, at: startNow)
        self.lastEvaluatedTimestamp = startNow
        self.lastEvaluatedDayOffset = startWall.calendarDate.mockDayOffset
        self.lastEvaluatedMinuteET = startWall.minuteOfDay
        self.tickInterval = tickInterval
        let (sec, atto) = tickInterval.components
        let computedSeconds = Double(sec) + Double(atto) * 1e-18
        self.tickIntervalSeconds = computedSeconds > 0 ? computedSeconds : 1.5
        self.clientId = clientId
        // It opens with one of these two; others come with `signIn`.
        let isLive = accountId == CanonicalMarket.liveAccountId
        let resolvedAccountId = isLive ? CanonicalMarket.liveAccountId : CanonicalMarket.accountId
        let resolvedAccountMode = resolvedAccountId.mode
        let initialBook = SimulatedAccountBook(of: resolvedAccountId, host: host, port: port, holding: heldQuantities, longExpiry: longExpiry, at: startNow)
        self.book = initialBook
        self.openingAccountId = resolvedAccountId
        self.login = [resolvedAccountId]
        self.serverVersion = serverVersion
        self.gatewayVersionLabel = gatewayVersionLabel
            ?? String(serverVersion)

        let resolvedGatewayLabel = gatewayVersionLabel
            ?? String(serverVersion)
        let initialFarms: [BrokerDataFarmStatus] = [
            BrokerDataFarmStatus(name: "usfarm", connectivity: .connected, statusCode: 2_104, detail: "Market data farm connection is OK:usfarm"),
            BrokerDataFarmStatus(name: "usopt", connectivity: .connected, statusCode: 2_104, detail: "Market data farm connection is OK:usopt"),
            BrokerDataFarmStatus(name: "ushmds", connectivity: .connected, statusCode: 2_106, detail: "HMDS data farm connection is OK:ushmds"),
            BrokerDataFarmStatus(name: "secdefil", connectivity: .connected, statusCode: 2_158, detail: "Sec-def data farm connection is OK:secdefil")
        ]
        let initialConnection: BrokerConnectionState = .connected(
            accountId: resolvedAccountId,
            mode: resolvedAccountMode,
            serverVersion: serverVersion,
            readOnly: false,
            farms: initialFarms
        )
        let initialNow = clock.now
        let initialSubscriptions = SimulatedSubscriptionTracker()
        let initialGateway = GatewayInfoSnapshot(
            host: host,
            port: port,
            clientId: clientId,
            accountId: resolvedAccountId,
            accountMode: resolvedAccountMode,
            serverVersion: serverVersion,
            gatewayVersionLabel: resolvedGatewayLabel,
            isReadOnlyAPI: false,
            nightlyRestartMinuteET: GatewayInfoSnapshot.defaultNightlyRestartMinuteET,
            nightlyRestartLabel: "11:45 PM ET",
            autoReconnect: true,
            usEquitiesPermission: .streaming,
            usOptionsPermission: .streaming,
            delayedSymbols: ["F", "PFE"],
            farms: initialFarms,
            budget: initialSubscriptions.budget(asOf: initialNow)
        )
        let seedPositions = Self.buildPositionsStatic(
            holdingKeyOrder: initialBook.holdingKeyOrder,
            holdingsByKey: initialBook.holdingsByKey,
            accountId: resolvedAccountId,
            atTick: 0,
            clientOverrides: [:],
            timestamp: initialNow
        )
        let seedAccount = Self.buildAccountFiguresStatic(
            accountId: resolvedAccountId,
            accountMode: resolvedAccountMode,
            atTick: 0,
            positions: seedPositions,
            holdingKeyOrder: initialBook.holdingKeyOrder,
            holdingsByKey: initialBook.holdingsByKey,
            clientOverrides: [:],
            timestamp: initialNow,
            asOf: Self.accountUpdateTime(at: initialNow),
            sessionFillCount: 0,
            sessionCashDelta: 0.0,
            sessionRealizedTotal: 0.0,
            sessionDayTradeCount: 0
        )

        self.eventHub = BrokerEventHub(
            initialState: BrokerStateSnapshot(
                connection: initialConnection,
                gatewayInfo: initialGateway,
                account: seedAccount,
                positions: seedPositions,
                openOrders: initialBook.workingEntries.map(\.order).filter { $0.status.isWorking },
                completedOrders: initialBook.completedOrderRecords
            ),
            log: log, clock: clock
        )
        subscriptions.log = log
    }

    deinit {
        tickerTask?.cancel()
        eventHub.finishAll(permanentlyClose: true)
    }

    // MARK: - Additional Deterministic Inspection & Test Hooks

    /// Current deterministic `Simulate` menu control snapshot.
    public func simulationState() -> BrokerSimulationState {
        catchUpAutomaticClockIfDue()
        return BrokerSimulationState(
            tick: currentTick,
            holdPrices: holdPrices,
            isConnectionUp: isConnectionUp,
            isReadOnly: isReadOnly
        )
    }

    /// Current quote snapshot for `contract` (frozen at `lostTick` while disconnected).
    public func quote(for contract: Contract) -> Quote? {
        catchUpAutomaticClockIfDue()
        return resolveQuote(for: contract, atTick: effectiveQuoteTick)
    }

    /// From now on there is no history of this contract, as with one that IBKR has no candles of.
    public func refuseHistory(of contract: Contract) { contractsWithoutHistory.insert(contract.id) }

    /// Every question for candles is refused, as IBKR does while it counts another session of the login (`A218`).
    public func takeHistory(_ isTaken: Bool) { isHistoryTaken = isTaken }

    /// Sets or clears an explicit price override for deterministic scenario testing (automatically cleared by `resetToCanonicalMoment()`).
    public func setPriceOverride(_ price: Double?, for contract: Contract) {
        catchUpAutomaticClockIfDue()
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        if let price, price.isFinite, price > 0 {
            priceOverrides[key] = KDMath.r2(price)
        } else {
            priceOverrides.removeValue(forKey: key)
        }
        liveTape.setOverrides(priceOverrides, from: currentTick)
        syncEventHubValuationSnapshot()
    }

    /// Clears all explicit test price overrides.
    public func clearPriceOverrides() {
        priceOverrides.removeAll()
        liveTape.setOverrides([:], from: currentTick)
        syncEventHubValuationSnapshot()
    }

    // MARK: - KeelBroker: Connection & Event Stream

    public nonisolated func events() -> AsyncStream<BrokerEvent> {
        eventHub.subscribe()
    }

    public nonisolated func eventFeed() -> BrokerEventFeed {
        eventHub.feed()
    }

    /// Sends messages as they would come from the market, for tests that need a burst of their own.
    internal nonisolated func publishForTests(_ events: [BrokerEvent]) {
        eventHub.publish(events)
    }

    internal nonisolated func makeTrackedEventStream() -> (id: UUID, stream: AsyncStream<BrokerEvent>) {
        eventHub.subscribeTracked()
    }

    internal nonisolated func pendingEventCount(for streamId: UUID) -> Int {
        eventHub.pendingEventCount(for: streamId)
    }

    internal nonisolated func deliveredEventCount(for streamId: UUID) -> Int {
        eventHub.deliveredEventCount(for: streamId)
    }

    public func connect() async throws {
        let before = disconnections
        try await passGateway()
        guard before == disconnections else { throw BrokerError.notConnected }
        // The lists of a new connection do not have what never arrived.
        silentOrder = nil
        if gatewayMishap == .withoutServers { return }
        hasEverConnected = true
        if !isConnectionUp && outageLostTick != nil && !isExplicitlyDisconnected {
            await performOutageRecovery()
            resolveLostAnswers()
            startTickerLoopIfNeeded()
            return
        }

        isExplicitlyDisconnected = false
        isConnectionUp = true
        takeSignedInAccount()
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil
        startTickerLoopIfNeeded()

        let conn = buildConnectionState()
        let gw = buildGatewayInfoSnapshot()
        let pos = buildPositions(atTick: effectiveQuoteTick)
        let acct = buildAccountFigures(atTick: effectiveQuoteTick, positions: pos)
        eventHub.publish([
            .connectionChanged(conn),
            .gatewayInfoUpdated(gw),
            .accountUpdated(acct),
            .positionsUpdated(accountId: accountId, positions: pos),
            .ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords)
        ] + currentStreamEvents(atTick: effectiveQuoteTick, at: currentSimulationTimestamp(forTick: currentTick)))
    }

    public func disconnect() async {
        disconnections += 1
        endSilence()
        endWait(isAnswered: false)
        stopTickerLoop()
        isExplicitlyDisconnected = true
        isConnectionUp = false
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil
        let brokenGateway = buildGatewayInfoSnapshot()
        eventHub.publish([
            .connectionChanged(.disconnected),
            .gatewayInfoUpdated(brokenGateway)
        ])
    }

    public func connectionState() async -> BrokerConnectionState {
        catchUpAutomaticClockIfDue()
        return buildConnectionState()
    }

    public func gatewayInfo() async -> GatewayInfoSnapshot {
        catchUpAutomaticClockIfDue()
        return buildGatewayInfoSnapshot()
    }

    // MARK: - KeelBroker: Account, Positions, Orders, and Executions

    public func accounts() async -> [BrokerAccount] {
        login.map { BrokerAccount(number: $0, host: host, port: port(of: $0)) }
    }

    private func port(of number: AccountNumber) -> Int {
        number.mode == accountMode ? port : port == 4_001 ? 4_002 : 4_001
    }

    /// One of the accounts of the login.
    public func showAccount(_ number: AccountNumber) async throws {
        catchUpAutomaticClockIfDue()
        guard login.contains(number) else { throw BrokerError.accountNotReachable(number) }
        changeBook(to: number)
        if isExplicitlyDisconnected {
            try await connect()
        } else {
            publishAccountOnShow()
        }
    }

    public func signIn(to accounts: [AccountNumber]) async {
        catchUpAutomaticClockIfDue()
        guard !accounts.isEmpty else { return }
        let isNewLogin = Set(accounts) != Set(login)
        nextLogin = accounts
        guard isConnectionUp, !isExplicitlyDisconnected else { return }
        takeSignedInAccount()
        publishAccountOnShow(includeStreams: isNewLogin)
    }

    private func changeBook(to number: AccountNumber) {
        guard number != book.accountId else { return }
        let port = port(of: number)
        // What IBKR says about an order after the change arrives nowhere.
        book.loseRefusals()
        otherBooks[book.accountId] = book
        book = otherBooks.removeValue(forKey: number) ?? SimulatedAccountBook(
            of: number, host: host, port: port, holding: heldQuantities, longExpiry: longExpiry, at: clock.now
        )
    }

    /// The connection stands at the accounts that somebody signed the Gateway in to meanwhile.
    private func takeSignedInAccount() {
        guard let next = nextLogin else { return }
        nextLogin = nil
        login = next
        if !next.contains(book.accountId) { changeBook(to: next[0]) }
    }

    /// The state of the connection first: it says whose the rest is. While the connection is down there is no rest.
    private func publishAccountOnShow(includeStreams: Bool = false) {
        var events: [BrokerEvent] = [.connectionChanged(buildConnectionState()), .gatewayInfoUpdated(buildGatewayInfoSnapshot())]
        if isConnectionUp, !isExplicitlyDisconnected {
            let positions = buildPositions(atTick: effectiveQuoteTick)
            events += [
                .accountUpdated(buildAccountFigures(atTick: effectiveQuoteTick, positions: positions)),
                .positionsUpdated(accountId: accountId, positions: positions),
                .ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords)
            ]
            if includeStreams {
                events += currentStreamEvents(
                    atTick: effectiveQuoteTick,
                    at: currentSimulationTimestamp(forTick: currentTick)
                )
            }
        }
        eventHub.publish(events)
    }

    /// Only the account on show has anything to say.
    private func isOnShow(_ account: AccountNumber) -> Bool { account == accountId }

    public func accountFigures(of account: AccountNumber) async -> AccountFigures? {
        catchUpAutomaticClockIfDue()
        guard isOnShow(account) else { return nil }
        let tick = effectiveQuoteTick
        let pos = buildPositions(atTick: tick)
        return buildAccountFigures(atTick: tick, positions: pos)
    }

    public func positions(of account: AccountNumber) async -> [Position] {
        catchUpAutomaticClockIfDue()
        guard isOnShow(account) else { return [] }
        return buildPositions(atTick: effectiveQuoteTick)
    }

    public func openOrders(of account: AccountNumber) async -> [Order] {
        catchUpAutomaticClockIfDue()
        guard isOnShow(account) else { return [] }
        return currentOpenOrdersList()
    }

    public func completedOrders(of account: AccountNumber) async -> [CompletedOrder] {
        catchUpAutomaticClockIfDue()
        guard isOnShow(account) else { return [] }
        let today = EasternWallTime(date: currentSimulationTimestamp(forTick: currentTick)).calendarDate
        return completedOrderRecords.filter { order in
            order.completedAt.map { EasternWallTime(date: $0).calendarDate == today } ?? true
        }
    }

    public func executions(of account: AccountNumber) async -> [OrderExecution] {
        catchUpAutomaticClockIfDue()
        guard isOnShow(account) else { return [] }
        let now = currentSimulationTimestamp(forTick: currentTick), today = EasternWallTime(date: now).calendarDate
        // Of what was there before the connection IB gives the calendar day alone.
        return sessionExecutionsNewestFirst.filter { $0.isOfRunningDay(at: now) }
            + book.openingExecutions.filter { EasternWallTime(date: $0.timestamp).calendarDate == today }
    }

    public func quoteAtFill(contract: Contract, at timestamp: Date) async -> BidAskSnapshot? {
        catchUpAutomaticClockIfDue()
        let now = currentSimulationTimestamp(forTick: currentTick)
        // IB charges 2× historical request weight for `BID_ASK` historical ticks (`PLAN.md` §1.6).
        subscriptions.recordHistoryRequest(at: now, weight: 2)
        emitBudgetSnapshot(asOf: now)
        return ChainAndBookGenerator.quoteAtFill(contract: contract, at: timestamp)
    }

    // MARK: - KeelBroker: Market-Data Subscriptions & Budget Tracking

    public func subscribeQuotes(_ contracts: [Contract]) async {
        await subscribeQuotes(contracts, for: .foreground)
    }

    public func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        catchUpAutomaticClockIfDue()
        guard !contracts.isEmpty else { return }
        let activeBatch = subscriptions.subscribeQuotes(contracts, for: role)
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)
        publishInitialQuotes(for: activeBatch, at: now)
    }

    public func unsubscribeQuotes(_ contracts: [Contract]) async {
        catchUpAutomaticClockIfDue()
        guard !contracts.isEmpty else { return }
        let promoted = subscriptions.unsubscribeQuotes(contracts)
        for contract in contracts where subscriptions.quoteReaderCount(for: contract) == 0 {
            eventHub.forgetMarketLine(.quote, contractId: contract.id)
        }
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)
        publishInitialQuotes(for: promoted, at: now)
    }

    public func quoteOnce(of contract: Contract) async -> Quote? {
        isConnectionUp ? quote(for: contract) : nil
    }

    public func unsubscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        catchUpAutomaticClockIfDue()
        guard !contracts.isEmpty else { return }
        let promoted = subscriptions.unsubscribeQuotes(contracts, for: role)
        for contract in contracts where subscriptions.quoteReaderCount(for: contract) == 0 {
            eventHub.forgetMarketLine(.quote, contractId: contract.id)
        }
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)
        publishInitialQuotes(for: promoted, at: now)
    }

    private func publishInitialQuotes(for contracts: [Contract], at now: Date) {
        guard !contracts.isEmpty, isConnectionUp, !subscriptions.isPausedByCompetingSession else { return }
        let tick = effectiveQuoteTick
        for contract in contracts {
            let rootSym = contract.symbol
            if CanonicalMarket.rawInstrumentSpec(for: rootSym)?.feedKind == .delayed,
               delayedNoticeEmittedSymbols.insert(rootSym).inserted {
                eventHub.publish(
                    .brokerNotice(
                        code: 10_089,
                        message: "Requested market data requires additional subscription for API. Displaying delayed market data for \(rootSym) (10089).",
                        timestamp: now
                    )
                )
            }
            if let q = resolveQuote(for: contract, atTick: tick) {
                eventHub.publish(.quoteUpdated(contractId: contract.id, quote: q))
                if contract.kind == .option, let greeks = q.greeks {
                    eventHub.publish(.optionGreeksUpdated(contract: contract, greeks: greeks))
                }
            }
        }
    }

    public func subscribeDepth(_ contract: Contract, rows: Int) async {
        catchUpAutomaticClockIfDue()
        let beforeIds = Set(subscriptions.depthSubscriptions.map(\.contract.id))
        let sub = subscriptions.subscribeDepth(contract, rows: rows)
        let afterIds = Set(subscriptions.depthSubscriptions.map(\.contract.id))
        for evictedId in beforeIds.subtracting(afterIds) {
            eventHub.forgetMarketLine(.book, contractId: evictedId)
        }
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)

        guard isConnectionUp, !isExplicitlyDisconnected, !subscriptions.isPausedByCompetingSession else { return }
        let levelCount = sub?.rows ?? max(1, rows)
        let book = ChainAndBookGenerator.orderBook(
            contract: contract,
            tick: effectiveQuoteTick,
            levels: levelCount,
            at: now
        )
        eventHub.publish(.depthUpdated(contractId: contract.id, book: book))
    }

    public func unsubscribeDepth(_ contract: Contract) async {
        catchUpAutomaticClockIfDue()
        subscriptions.unsubscribeDepth(contract)
        if !subscriptions.depthSubscriptions.contains(where: { $0.contract.id == contract.id }) {
            eventHub.forgetMarketLine(.book, contractId: contract.id)
        }
        emitBudgetSnapshot(asOf: currentSimulationTimestamp(forTick: currentTick))
    }

    public func subscribeTimeAndSales(_ contract: Contract) async {
        catchUpAutomaticClockIfDue()
        let beforeIds = Set(subscriptions.timeAndSalesContracts.map(\.id))
        let added = subscriptions.subscribeTimeAndSales(contract)
        let afterIds = Set(subscriptions.timeAndSalesContracts.map(\.id))
        for evictedId in beforeIds.subtracting(afterIds) {
            eventHub.forgetMarketLine(.trades, contractId: evictedId)
        }
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)

        guard added, isConnectionUp, !isExplicitlyDisconnected, !subscriptions.isPausedByCompetingSession else { return }
        if let latest = latestActiveTradePrint(
            for: contract,
            atTick: effectiveQuoteTick,
            timestamp: now
        ) {
            // IB sends the last prints with the first answer (`numberOfTicks` of `reqTickByTickData`), the oldest first.
            if contract.kind != .option, contractsWithPrintHistory.insert(contract.id).inserted {
                let past = ChainAndBookGenerator.timeAndSales(contract: contract, tick: effectiveQuoteTick, count: 30, at: now)
                for print in past.dropFirst().reversed() {
                    eventHub.publish(.tradePrint(contractId: contract.id, print: print))
                }
            }
            eventHub.publish(.tradePrint(contractId: contract.id, print: latest))
        }
    }

    public func unsubscribeTimeAndSales(_ contract: Contract) async {
        catchUpAutomaticClockIfDue()
        subscriptions.unsubscribeTimeAndSales(contract)
        if !subscriptions.timeAndSalesContracts.contains(where: { $0.id == contract.id }) {
            eventHub.forgetMarketLine(.trades, contractId: contract.id)
        }
        emitBudgetSnapshot(asOf: currentSimulationTimestamp(forTick: currentTick))
    }

    // MARK: - KeelBroker: Historical Bars, Live-Bar Lifecycle, Volume Profile, Options, News, Scanners, Metadata

    public func bars(
        contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        keepUpToDate: Bool
    ) async throws -> [Bar] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard CanonicalMarket.rawInstrumentSpec(for: contract.symbol) != nil else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        guard interval.composition == nil else { throw BrokerError.noBars(of: interval) }
        guard !contractsWithoutHistory.contains(contract.id) else { throw BrokerError.noBars(of: interval) }
        guard !isHistoryTaken else {
            throw BrokerError.gatewayError(
                code: 162,
                message: "Historical Market Data Service error message:Trading TWS session is connected from a different IP address"
            )
        }

        let now = currentSimulationTimestamp(forTick: currentTick)
        let supportsLiveBars = !(contract.kind == .option && !interval.isIntraday)
        if keepUpToDate && supportsLiveBars {
            let registration = subscriptions.registerLiveBars(
                contract: contract,
                interval: interval,
                extendedHours: extendedHours
            )
            if registration.isNewSubscription {
                subscriptions.recordHistoryRequest(at: now, weight: 1)
            }
        } else {
            subscriptions.recordHistoryRequest(at: now, weight: 1)
        }
        emitBudgetSnapshot(asOf: now)

        let series = BarGenerator.bars(
            contract: contract,
            interval: interval,
            query: query,
            extendedHours: extendedHours
        )
        return continued(
            series, of: contract, interval: interval, query: query, extendedHours: extendedHours,
            followsQuote: keepUpToDate && supportsLiveBars, at: now
        )
    }

    /// `series`, which ends at 1:52 PM at the latest, with what the market traded since.
    private func continued(
        _ series: [Bar],
        of contract: Contract,
        interval: BarInterval,
        query: BarQuery,
        extendedHours: Bool,
        followsQuote: Bool,
        at now: Date
    ) -> [Bar] {
        let isOpenEnded = query.tradeDate == nil && query.untilMinuteET == nil && query.endTimestamp == nil
        guard now > Self.lastGeneratedMoment else {
            guard followsQuote, isOpenEnded, isLiveBarSessionActive(contract: contract, extendedHours: extendedHours, at: now),
                  let lastBar = series.last,
                  let updatedLast = adjustLatestBar(lastBar, for: contract, atTick: effectiveQuoteTick) else {
                return series
            }
            return series.dropLast() + [updatedLast]
        }
        guard (query.tradeDate?.mockDayOffset ?? 0) >= 0, contract.kind != .option || interval.isIntraday else { return series }
        var end = query.endTimestamp ?? .distantFuture
        if let minute = query.untilMinuteET {
            end = min(end, BarGenerator.easternTimestamp(dayOffset: query.tradeDate?.mockDayOffset ?? 0, minuteET: minute))
        }
        guard end > Self.lastGeneratedMoment else { return series }
        var later = liveBars(of: contract, interval: interval, extendedHours: extendedHours, since: nil, now: now, until: end)
        if let day = query.tradeDate?.mockDayOffset {
            later.removeAll { $0.tradeDayOffset != day }
        }
        let whole = Self.joined(series, later)
        return query.maxCount.map { Array(whole.suffix(max(1, $0))) } ?? whole
    }

    /// The first moment that `BarGenerator` knows nothing about.
    private static let lastGeneratedMoment = BarGenerator.easternTimestamp(
        dayOffset: BarGenerator.canonicalNowDayOffset, minuteET: BarGenerator.canonicalNowMinuteET
    )

    private static func joined(_ earlier: [Bar], _ later: [Bar]) -> [Bar] {
        guard let last = earlier.last, let first = later.first, first.timestamp <= last.timestamp else { return earlier + later }
        guard first.timestamp == last.timestamp else {
            return earlier + later.drop { $0.timestamp <= last.timestamp }
        }
        return earlier.dropLast() + [last.continued(by: first)] + later.dropFirst()
    }

    private static func tradedPrice(of contract: Contract, atTick tick: Int, time: Date, overrides: [String: Double]) -> Double? {
        if contract.kind != .option, !SimulatedWeekend.isTrade(tick), isWeekend(time) { return nil }
        if overrides.isEmpty, contract.kind != .option {
            return BarGenerator.lastPrice(symbol: contract.symbol, tick: tick)
        }
        let quote = resolveQuoteStatic(for: contract, atTick: tick, overrides: overrides, timestamp: time)
        return quote.flatMap { $0.last ?? $0.markPrice }
    }

    private static func isWeekend(_ time: Date) -> Bool {
        let wall = EasternWallTime(date: time)
        return BarGenerator.session(dayOffset: wall.calendarDate.mockDayOffset, minuteET: wall.minuteOfDay) == .weekend
    }

    /// The bars of what was traded since 1:52 PM, those that ran at `since` and later; the newest ends with the quote of now.
    private func liveBars(
        of contract: Contract,
        interval: BarInterval,
        extendedHours: Bool,
        since: Date?,
        now: Date,
        until end: Date = .distantFuture
    ) -> [Bar] {
        let tick = effectiveQuoteTick
        let trades = liveTape.trades(of: contract, through: tick) { Self.tradedPrice(of: contract, atTick: $0, time: $1, overrides: $2) }
        var from = trades.startIndex
        if let since, interval.isIntraday {
            let start = SimulatedLiveTape.barStart(at: since, contract: contract, interval: interval, extendedHours: extendedHours) ?? since
            from = trades.lastIndex { $0.time < start }.map { $0 + 1 } ?? from
        }
        var recent = trades[from...]
        if end < .distantFuture {
            recent = recent.prefix { $0.time < end }
        } else if let quote = resolveQuote(for: contract, atTick: tick), let price = quote.last ?? quote.markPrice {
            recent.append(SimulatedLiveTape.Trade(time: now, price: price, volume: 0))
        }
        return SimulatedLiveTape.bars(
            of: recent,
            openingAt: from > trades.startIndex ? trades[from - 1].price : nil,
            contract: contract,
            interval: interval,
            extendedHours: extendedHours
        )
    }

    public func stopLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) async {
        catchUpAutomaticClockIfDue()
        let outcome = subscriptions.unregisterLiveBarsAndPromoteQuotes(
            contract: contract,
            interval: interval,
            extendedHours: extendedHours
        )
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)
        publishInitialQuotes(for: outcome.promotedQuotes, at: now)
    }

    public func aroundTheClockHours(for contract: Contract) async throws -> AroundTheClockHours {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard contract.kind == .stock || contract.kind == .etf else { return .notTraded }
        guard CanonicalMarket.rawInstrumentSpec(for: contract.symbol) != nil else { throw BrokerError.unknownSymbol(contract.symbol) }
        guard serverVersion >= HoursSentences.aroundTheClockServerVersion, !SimulatedWeekend.regularStocks.contains(contract.symbol) else {
            return .notTraded
        }
        // The next seven days, as IB lists them.
        let schedule = BarGenerator.sessionSchedule(for: contract)
        let today = schedule.tradeDate(at: currentSimulationTimestamp(forTick: currentTick))
        return AroundTheClockHours(intervals: (0..<7).compactMap { offset in
            schedule.segments(for: today.addingCalendarDays(offset)).first { $0.kind == .early || $0.kind == .weekend }
                .flatMap { try? HoursInterval(start: $0.start, end: $0.end) }
        })
    }

    public func tradingSchedule(
        for contract: Contract,
        lastDays: Int
    ) async throws -> [HistoricalDaySchedule] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard CanonicalMarket.rawInstrumentSpec(for: contract.symbol) != nil else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        guard lastDays > 0 else { return [] }
        let now = currentSimulationTimestamp(forTick: currentTick)
        subscriptions.recordHistoryRequest(at: now, weight: 1)
        emitBudgetSnapshot(asOf: now)
        let endTradeDate = SessionSchedule.usEquities.tradeDate(at: now)
        return BarGenerator.historicalDaySchedules(
            for: contract,
            endingOn: endTradeDate,
            lastDays: lastDays
        )
    }

    public func volatilityHistory(
        for contract: Contract,
        kind: VolatilityKind,
        lastDays: Int
    ) async throws -> [VolatilityPoint] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard CanonicalMarket.rawInstrumentSpec(for: contract.symbol) != nil else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        guard lastDays > 0 else { return [] }
        let now = currentSimulationTimestamp(forTick: currentTick)
        subscriptions.recordHistoryRequest(at: now, weight: 1)
        emitBudgetSnapshot(asOf: now)
        let endTradeDate = SessionSchedule.usEquities.tradeDate(at: now)
        return BarGenerator.volatilityPoints(
            symbol: contract.symbol,
            kind: kind,
            endingOn: endTradeDate,
            lastDays: lastDays
        )
    }

    public func volumeProfile(
        contract: Contract,
        regularHoursOnly: Bool
    ) async throws -> [VolumePriceBucket] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard CanonicalMarket.rawInstrumentSpec(for: contract.symbol) != nil else {
            throw BrokerError.unknownSymbol(contract.symbol)
        }
        return BarGenerator.volumeProfile(
            contract: contract,
            regularHoursOnly: regularHoursOnly
        )
    }

    public func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: underlying) else {
            throw BrokerError.unknownSymbol(underlying)
        }
        guard spec.kind != .index else { return [] }
        let listed = ChainAndBookGenerator.expirations(underlying: spec.symbol, tick: effectiveQuoteTick)
        return longExpiry?.listing(listed, of: spec.symbol) ?? listed
    }

    public func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: underlying) else {
            throw BrokerError.unknownSymbol(underlying)
        }
        guard spec.kind != .index else {
            throw BrokerError.scopeViolation(.indexNotTradable(symbol: spec.symbol))
        }
        guard let chain = ChainAndBookGenerator.optionChain(
            underlying: spec.symbol,
            expiryId: expiryId,
            tick: effectiveQuoteTick
        ) else {
            throw BrokerError.unknownSymbol(underlying)
        }
        if let longExpiry, longExpiry.isListed(spec.symbol, expiryId) {
            let own = Set(holdingKeyOrder.compactMap { holdingsByKey[$0]?.contract.id } + workingEntries.map(\.order.contract.id))
            return longExpiry.chain(from: chain, own: own) { resolveQuote(for: $0, atTick: effectiveQuoteTick) }
        }
        return chain
    }

    public func calculateOptionModel(
        contract: Contract,
        optionPrice: Double?,
        impliedVol: Double?,
        spot: Double
    ) async throws -> OptionModelQuote {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        return try ChainAndBookGenerator.calculateOptionModel(
            contract: contract,
            optionPrice: optionPrice,
            impliedVol: impliedVol,
            spot: spot
        )
    }

    public func newsProviders() async -> [NewsProvider] {
        catchUpAutomaticClockIfDue()
        return NewsAndScannerDataset.providers
    }

    public func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        if let symbol, !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard CanonicalMarket.rawInstrumentSpec(for: symbol) != nil else {
                throw BrokerError.unknownSymbol(symbol)
            }
        }
        return NewsAndScannerDataset.headlines(symbol: symbol, limit: limit)
    }

    public func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        return try NewsAndScannerDataset.article(providerCode: providerCode, articleId: articleId)
    }

    public func bulletins() async -> [ExchangeBulletin] {
        catchUpAutomaticClockIfDue()
        return NewsAndScannerDataset.bulletins
    }

    public func scannerDescriptors() async -> [ScannerDescriptor] {
        catchUpAutomaticClockIfDue()
        return NewsAndScannerDataset.scannerDescriptors
    }

    public func runScanner(code: String, limit: Int) async throws -> [ScannerRow] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        let rows = try NewsAndScannerDataset.runScanner(
            code: code,
            tick: effectiveQuoteTick,
            limit: limit
        )
        let now = currentSimulationTimestamp(forTick: currentTick)
        subscriptions.recordScannerRun(code: code)
        emitBudgetSnapshot(asOf: now)
        return rows
    }

    public func searchSymbols(query: String) async throws -> [SymbolSearchMatch] {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        switch searchManner {
        case .atOnce:
            break
        case .takes(let duration):
            try await clock.sleep(for: duration)
            try requireConnectedForQuery()
        case .never:
            try await clock.sleep(for: .seconds(86_400))
        case .refused(let code, let reason):
            throw BrokerError.gatewayError(code: code, message: reason)
        }
        return CanonicalMarket.searchSymbols(query: query)
    }

    /// How symbol searches are answered. A test sets it: a real Gateway takes about a second for each.
    public enum SearchManner: Sendable, Equatable {
        case atOnce, never
        case takes(Duration)
        case refused(code: Int, reason: String)
    }

    public func answerSearches(_ manner: SearchManner) { searchManner = manner }

    public func contractMetadata(for contract: Contract) async throws -> ContractMetadata {
        catchUpAutomaticClockIfDue()
        try requireConnectedForQuery()
        return try CanonicalMarket.contractMetadata(for: contract)
    }

    // MARK: - KeelBroker: Order What-If Preview, Placement, Modification, Cancellation, and Exercise

    public func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        catchUpAutomaticClockIfDue()
        try validateTradingGatesAndRequest(request)
        if !request.comboLegs.isEmpty && serverVersion < 228 {
            throw BrokerError.comboWhatIfUnsupported(
                code: 360,
                message: "What-if margin preview is not supported for combination orders on this Gateway version (360)."
            )
        }
        previewsAsked += 1
        if let previewRefusal { throw previewRefusal }
        return computeWhatIfPreview(for: sanitizeAndSnapOrderRequest(request))
    }

    /// Refuses every preview without figures, as IBKR does for what the account may not trade; `nil` answers them again.
    public func refusePreviews(with error: BrokerError?) { previewRefusal = error }

    /// What goes wrong with the next order or the next change. A test sets it.
    public enum OrderMishap: Sendable, Equatable {
        case refused(code: Int, reason: String)
        /// The connection breaks before the answer comes.
        case answerLost(arrives: Bool)
        /// The answer to an order comes with `answerLateOrder()`, or never, when the connection breaks before.
        case late
        /// It left, the connection holds, and IBKR says nothing about it until `endSilence(arrives:)` (A95).
        case noWord
        /// The orders that this one takes the place of are not confirmed as cancelled in time: it is not sent, and they work on (A109).
        case cancelsUnconfirmed
    }

    public func answerLateOrder() { endWait(isAnswered: true) }

    private func endWait(isAnswered: Bool) {
        let waiting = lateOrder
        lateOrder = nil
        waiting?.resume(returning: isAnswered)
    }

    /// Says something to the app that the simulation would not say by itself: a late refusal, the commission of a fill.
    public func say(_ events: [BrokerEvent]) { eventHub.publish(events) }

    public func meetNextOrder(with mishap: OrderMishap) { orderMishap = mishap }

    /// A change of the size of an entry leaves its stop and target as they are. What IBKR does is not known (`A72`, ORD-6).
    public func keepSizeOfParts() { partsKeepTheirSize = true }

    /// What goes wrong with the cancel of one order, alone or in a cancel of all of them. A test sets it.
    public enum CancelMishap: Sendable, Equatable {
        case refused(code: Int, reason: String)
        /// IBKR seems to take the cancel and refuses it a tick later. An order whose price is reached by then fills first.
        case refusedLater(code: Int, reason: String)
        /// The order works on, and nobody says why: IBKR names a refusal only to the program that placed the order.
        case ignored
    }

    public func meetCancel(ofOrder id: String, with mishap: CancelMishap?) { cancelMishaps[id] = mishap }

    /// How the IB Gateway of this market takes a connection (`G04`). `nil`: at once.
    public enum GatewayMishap: Sendable, Equatable {
        /// Nobody listens at the address, or the Gateway does not take Keel.
        case refuses(BrokerError)
        /// The connection stands after this time.
        case slow(Duration)
        /// Nothing ever comes back.
        case silent
        /// The Gateway takes Keel, and has no connection to IBKR itself (1100).
        case withoutServers

        /// The words for the hidden hand (`docs/dev/hand/README.md`).
        public static func named(_ word: String?) -> GatewayMishap? {
            switch word {
            case "away": .refuses(.notConnected)
            case "euro": .refuses(.accountNotInDollars(currency: "EUR"))
            case "slow": .slow(.seconds(10))
            case "silent": .silent
            case "servers": .withoutServers
            default: nil
            }
        }
    }

    /// Holds until something else is said, or until the connection is turned on in the menu Simulate.
    public func meetConnections(with mishap: GatewayMishap?) {
        gatewayMishap = mishap
        if mishap != nil, outageLostTick == nil, !hasEverConnected {
            isConnectionUp = false
            isExplicitlyDisconnected = true
        }
    }

    private func passGateway() async throws {
        switch gatewayMishap {
        case nil, .withoutServers: return
        case .refuses(let error): throw error
        case .slow(let time):
            do { try await clock.sleep(for: time) } catch { throw BrokerError.notConnected }
        case .silent:
            let id = UUID()
            await withCheckedContinuation { silentConnections[id] = $0 }
            throw BrokerError.notConnected
        }
    }

    private func endSilence() {
        let waiting = silentConnections
        silentConnections = [:]
        waiting.values.forEach { $0.resume() }
    }

    /// An order that another program placed, as the lists of IBKR show it. With the numbers 0 and 0 it is one of TWS.
    public func addOrder(ofOtherProgram order: Order) {
        workingEntries.append(SimulatedWorkingOrderEntry(
            order: order, placedTick: currentTick, placedAt: currentSimulationTimestamp(forTick: currentTick)
        ))
        eventHub.publish(.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords))
    }

    /// The lists of IBKR hold the orders that ended today only: the day is over (A106).
    public func forgetCompletedOrders() { completedOrderRecords = [] }

    /// An order ends while Keel is not connected, and no message says so. IBKR's list of finished orders has it, or not even that one.
    public func goesUnseen(_ id: String, isListed: Bool) {
        guard let place = workingEntries.firstIndex(where: { $0.order.id == id }) else { return }
        let order = SimulatedOrderMatcher.copyOrder(workingEntries.remove(at: place).order, status: .cancelled, whyHeld: .some(nil))
        guard isListed else { return }
        completedOrderRecords.insert(CompletedOrder(order: order, completedAt: clock.now, outcome: .cancelled), at: 0)
    }

    /// The sample day with an order of TWS, two orders that cannot be cancelled, a notice about an order and a margin warning.
    public func meetTrouble() {
        guard let qqq = CanonicalMarket.contract(for: "QQQ") else { return }
        if let foreign = try? Order(
            id: "tws-1", orderId: 0, permId: 900_001, clientId: 0, accountId: accountId, contract: qqq, side: .buy, orderType: "LMT",
            totalQuantity: 10, limitPrice: 400
        ) { addOrder(ofOtherProgram: foreign) }
        let words = "Cancel attempted when order is not in a cancellable state."
        meetCancel(ofOrder: "o4", with: .refused(code: 161, reason: words))
        meetCancel(ofOrder: "o3", with: .refusedLater(code: 10_148, reason: "OrderId 4102 that needs to be cancelled cannot be cancelled."))
        say([
            .orderNotice(
                accountId: accountId, orderId: "o2", code: 2_109,
                message: "Order Event Warning: Attribute 'Outside Regular Trading Hours' is ignored based on the order type and destination.",
                timestamp: clock.now
            ),
            .marginWarning(
                accountId: accountId, message: "Your account is close to its margin requirement. Positions may be liquidated.", timestamp: clock.now
            )
        ])
    }

    /// Marks an order whose cancel IBKR has got. One that is going to be refused later stays in the market.
    private func markCancelRequested(at idx: Int) -> Order {
        let target = workingEntries[idx].order
        let pending = SimulatedOrderMatcher.copyOrder(target, status: .pendingCancel)
        workingEntries[idx].order = pending
        workingEntries[idx].cancelRequestedTick = currentTick
        workingEntries[idx].pendingMarginRejectReason = nil
        if let mishap = cancelMishaps.removeValue(forKey: target.id) { book.refusedCancels[target.id] = (mishap, target.status) }
        return pending
    }

    /// Orders whose cancel is refused go back to work before the tick looks at their prices.
    private func putRefusedCancelsBackToWork() -> [String: CancelMishap] {
        var told: [String: CancelMishap] = [:]
        for (id, refused) in book.refusedCancels {
            guard let idx = workingEntries.firstIndex(where: { $0.order.id == id }), let asked = workingEntries[idx].cancelRequestedTick,
                  currentTick > asked else { continue }
            workingEntries[idx].order = SimulatedOrderMatcher.copyOrder(workingEntries[idx].order, status: refused.before)
            workingEntries[idx].cancelRequestedTick = nil
            book.refusedCancels[id] = nil
            told[id] = refused.mishap
        }
        return told
    }

    private func refusalEvents(_ told: [String: CancelMishap]) -> [BrokerEvent] {
        guard !told.isEmpty else { return [] }
        let known = workingEntries.map(\.order)
        let back = told.keys.sorted().compactMap { id in known.first { $0.id == id && $0.status.isWorking } }
        return back.map { .orderUpdated($0) } + [.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords)]
            + told.sorted { $0.key < $1.key }.compactMap { id, mishap in
                guard isConnectionUp, case .refusedLater(let code, let reason) = mishap else { return nil }
                return .orderCancelRefused(accountId: accountId, orderId: id, code: code, reason: reason)
            }
    }

    /// The same order, before IBKR's first word (`permId` is `nil`) and after it.
    private static func silent(_ request: BrokerOrderRequest, id: String, orderId: Int, permId: Int? = nil, status: IBOrderStatus = .pendingSubmit) throws -> Order {
        try Order(
            id: id, orderId: orderId, permId: permId, clientId: request.clientId, accountId: request.accountId, contract: request.contract,
            side: request.side, orderType: request.orderType, totalQuantity: Decimal(request.quantity), limitPrice: request.limitPrice,
            auxPrice: request.auxPrice, tif: request.tif, orderRef: request.orderRef, status: status,
            whyHeld: permId == nil ? OrderWaitingReason.unconfirmedToken : nil
        )
    }

    /// IBKR shows the order at last, or its lists turn out not to have it.
    public func endSilence(arrives: Bool) throws {
        guard let order = silentOrder else { return }
        silentOrder = nil
        let request = BrokerOrderRequest(
            accountId: order.accountId, contract: order.contract, side: order.side, orderType: order.orderType, quantity: order.totalQuantity.wholeShares,
            limitPrice: order.limitPrice, auxPrice: order.auxPrice, tif: order.tif, orderRef: order.orderRef
        )
        let now = currentSimulationTimestamp(forTick: currentTick)
        if arrives {
            let shown = try Self.silent(request, id: order.id, orderId: order.orderId, permId: 100_000 + order.orderId, status: .submitted)
            workingEntries.append(SimulatedWorkingOrderEntry(order: shown, placedTick: currentTick, placedAt: now, isHeldForParent: false))
            eventHub.publish(.orderUpdated(shown))
        } else {
            let gone = try Self.silent(request, id: order.id, orderId: order.orderId, status: .cancelled)
            completedOrderRecords.append(CompletedOrder(order: gone, completedAt: now, outcome: .cancelled, statusText: CompletedOrder.neverArrivedText))
            eventHub.publish(.orderCancelled(accountId: accountId, orderId: order.id, reason: CompletedOrder.neverArrivedText, timestamp: now))
        }
    }

    public func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        await OrderDeparture.isAboutToLeave("k\(nextSequenceNumber)")
        guard let mishap = orderMishap else { return try place(request) }
        orderMishap = nil
        catchUpAutomaticClockIfDue()
        try validateTradingGatesAndRequest(request)
        switch mishap {
        case .cancelsUnconfirmed:
            let blocking = currentOpenOrdersList().first { request.cancelsWorkingOrderIds.contains($0.id) }
            guard let blocking else { return try place(request) }
            throw BrokerError.closeStopped(blocking: blocking, reason: nil, cancelled: [])
        case .refused(let code, let reason):
            let gone = currentOpenOrdersList()
            eventHub.publish(try cancelSuperseded(request.cancelsWorkingOrderIds, at: currentSimulationTimestamp(forTick: currentTick)))
            let cancelled = gone.filter { order in !currentOpenOrdersList().contains { $0.id == order.id } }
            guard !cancelled.isEmpty else { throw BrokerError.orderRejected(code: code, reason: reason) }
            throw BrokerError.closeRefused(code: code, reason: reason, cancelled: cancelled)
        case .answerLost(let arrives):
            let id = arrives ? try place(request).id : allocateRecordId(prefix: "k")
            throw await loseAnswer(id, isChange: false, arrives: arrives)
        case .late:
            let (account, id) = (accountId, allocateRecordId(prefix: "k"))
            guard await withCheckedContinuation({ lateOrder = $0 }) else {
                lostAnswers.append((account, id, false, false))
                throw BrokerError.answerUnknown(id: id, isChange: false)
            }
            return try place(request)
        case .noWord:
            let order = try Self.silent(request, id: allocateRecordId(prefix: "k"), orderId: allocateIBOrderId())
            silentOrder = order
            return order
        }
    }

    public func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber) async throws -> Order {
        try requireTradingAllowed(in: account)
        await OrderDeparture.isAboutToLeave(id)
        guard let mishap = orderMishap else { return try change(id: id, patch: patch) }
        orderMishap = nil
        switch mishap {
        case .refused(let code, let reason):
            throw BrokerError.changeRefused(id: id, code: code, reason: reason)
        case .answerLost(let arrives):
            if arrives { _ = try change(id: id, patch: patch) }
            throw await loseAnswer(id, isChange: true, arrives: arrives)
        case .late, .noWord, .cancelsUnconfirmed:
            return try change(id: id, patch: patch)
        }
    }

    private func loseAnswer(_ id: String, isChange: Bool, arrives: Bool) async -> BrokerError {
        lostAnswers.append((accountId, id, isChange, arrives))
        await setConnectionUp(false)
        return .answerUnknown(id: id, isChange: isChange)
    }

    /// The lists of the new connection tell what became of every order whose answer was lost.
    private func resolveLostAnswers() {
        // Those of the other account come when it is on show again.
        let answers = lostAnswers.filter { $0.account == accountId }
        lostAnswers.removeAll { $0.account == accountId }
        eventHub.publish(answers.map { lost in
            let order = (currentOpenOrdersList() + completedOrderRecords.map(\.order)).first { $0.id == lost.id }
            return .sentOrderResolved(
                accountId: accountId, orderId: lost.id, isChange: lost.isChange, hasArrived: lost.hasArrived, order: lost.hasArrived || lost.isChange ? order : nil
            )
        })
    }

    private func place(_ request: BrokerOrderRequest) throws -> Order {
        catchUpAutomaticClockIfDue()
        try validateTradingGatesAndRequest(request)

        let tick = effectiveQuoteTick
        let now = currentSimulationTimestamp(forTick: currentTick)
        let normalizedRequest = sanitizeAndSnapOrderRequest(request)
        let preview = computeWhatIfPreview(for: normalizedRequest)
        let quote = resolveQuote(for: normalizedRequest.contract, atTick: tick)
        let normalizedType = OrderMenuEntryId.canonicalAPIOrderType(normalizedRequest.orderType)
        let activeSchedule = BarGenerator.sessionSchedule(for: normalizedRequest.contract)
        let currentSession = activeSchedule.session(at: now)
        let isActiveSession: Bool = {
            if !normalizedRequest.comboLegs.isEmpty {
                return currentSession == .regular
            }
            if normalizedRequest.tif == .opg || normalizedType == "MOC" || normalizedType == "LOC" {
                return false
            }
            switch normalizedType {
            case "MKT", "MTL", "MIDPRICE", "TRAIL MIT", "MIT", "SNAP MKT":
                return currentSession == .regular
            default:
                return normalizedRequest.tradingHours.covers(currentSession)
            }
        }()
        let initial = SimulatedOrderMatcher.initialPlacementPrices(
            for: normalizedRequest,
            quote: quote,
            isActiveSession: isActiveSession
        )

        let marginRejectReason: String?
        if let imAfter = preview.initMarginAfter,
           let ewlBefore = preview.equityWithLoanBefore,
           imAfter > ewlBefore {
            marginRejectReason =
                "your equity with loan (\(KeelFormat.decimal(preview.equityWithLoanAfter ?? ewlBefore, decimals: 2)) USD) must exceed the initial margin (\(KeelFormat.decimal(imAfter, decimals: 2)) USD)"
        } else {
            marginRejectReason = nil
        }

        // Orders destined for IB margin rejection start in `.preSubmitted` and reject 1 tick later (`PLAN.md` T14).
        let placedStatus: IBOrderStatus = (marginRejectReason != nil)
            ? .preSubmitted
            : initial.initialStatus

        let parentIBId = allocateIBOrderId()
        let parentPermId = 100_000 + parentIBId
        let parentRecordId = allocateRecordId(prefix: "k")

        var algoParams: [String: String] = [:]
        if normalizedRequest.algoStrategy == "Adaptive" {
            algoParams["adaptivePriority"] = (normalizedRequest.adaptivePriority ?? .normal).rawValue
        } else if let prio = normalizedRequest.adaptivePriority {
            algoParams["adaptivePriority"] = prio.rawValue
        }

        // Route `.earlyVenueOnly` stock/ETF orders to venue `EARLY` with `outsideRth = false, includeEarly = false` (`HOURS-SPEC.md` §2).
        let routedContract: Contract
        if normalizedRequest.tradingHours == .earlyVenueOnly,
           normalizedRequest.comboLegs.isEmpty,
           normalizedRequest.contract.kind != .option,
           normalizedRequest.contract.exchange != "EARLY",
           let earlyContract = try? Contract(
            conId: normalizedRequest.contract.conId,
            symbol: normalizedRequest.contract.symbol,
            name: normalizedRequest.contract.name,
            kind: normalizedRequest.contract.kind,
            currency: normalizedRequest.contract.currency,
            exchange: "EARLY",
            primaryExchange: normalizedRequest.contract.primaryExchange,
            option: normalizedRequest.contract.option,
            minTick: normalizedRequest.contract.minTick,
            marketRuleIds: normalizedRequest.contract.marketRuleIds,
            tradingHours: normalizedRequest.contract.tradingHours,
            liquidHours: normalizedRequest.contract.liquidHours,
            supportedOrderTypes: normalizedRequest.contract.supportedOrderTypes,
            industry: normalizedRequest.contract.industry,
            category: normalizedRequest.contract.category,
            subcategory: normalizedRequest.contract.subcategory,
            dividend: normalizedRequest.contract.dividend,
            earnings: normalizedRequest.contract.earnings,
            proxyETFSymbol: normalizedRequest.contract.proxyETFSymbol
           ) {
            routedContract = earlyContract
        } else {
            routedContract = normalizedRequest.contract
        }

        let adj = normalizedRequest.adjustableStop
        let placedOrder: Order
        do {
            placedOrder = try Order(
                id: parentRecordId,
                orderId: parentIBId,
                permId: parentPermId,
                clientId: normalizedRequest.clientId,
                parentId: nil,
                parentPermId: nil,
                accountId: accountId,
                contract: routedContract,
                comboLegs: normalizedRequest.comboLegs,
                side: normalizedRequest.side,
                orderType: normalizedType,
                totalQuantity: Decimal(normalizedRequest.quantity),
                filledQuantity: 0,
                limitPrice: initial.limitPrice,
                auxPrice: normalizedRequest.auxPrice,
                trailingPercent: normalizedRequest.trailingPercent,
                trailStopPrice: initial.trailStopPrice,
                limitPriceOffset: normalizedRequest.limitPriceOffset,
                percentOffset: normalizedRequest.percentOffset,
                marketCapPrice: (normalizedType == "MIDPRICE" || normalizedType == "REL") ? normalizedRequest.limitPrice : nil,
                tif: normalizedRequest.tif,
                goodTillDate: normalizedRequest.tif == .gtd ? normalizedRequest.goodTillDate : nil,
                goodAfterTime: normalizedRequest.goodAfterTime,
                tradingHours: normalizedRequest.tradingHours.rawValue,
                outsideRth: normalizedRequest.tradingHours.outsideRth,
                includeEarly: normalizedRequest.tradingHours.includeEarly,
                displaySize: normalizedRequest.displaySize,
                allOrNone: normalizedRequest.allOrNone,
                ocaGroup: normalizedRequest.ocaGroup,
                ocaType: normalizedRequest.ocaGroup != nil ? 1 : nil,
                transmit: true,
                whatIf: false,
                algoStrategy: normalizedRequest.algoStrategy,
                algoParams: algoParams,
                conditions: normalizedRequest.conditions,
                conditionsCancelOrder: normalizedRequest.conditionsCancelOrder,
                conditionsIgnoreRth: normalizedRequest.conditionsIgnoreRth,
                adjustedOrderType: adj?.isConfigured == true ? "STP" : nil,
                adjustedTriggerPrice: adj?.triggerPrice,
                adjustedStopPrice: adj?.adjustedStopPrice,
                orderRef: normalizedRequest.orderRef,
                status: placedStatus,
                whyHeld: initial.whyHeld,
                rejectReason: nil
            )
        } catch {
            throw BrokerError.scopeViolation(error)
        }

        // A closing order leaves only when the orders it takes the place of are gone.
        var eventsToEmit = try cancelSuperseded(normalizedRequest.cancelsWorkingOrderIds, at: now)

        workingEntries.append(
            SimulatedWorkingOrderEntry(
                order: placedOrder,
                placedTick: currentTick,
                placedAt: now,
                pendingMarginRejectReason: marginRejectReason,
                isHeldForParent: false,
                closesPosition: normalizedRequest.closesPosition
            )
        )
        eventsToEmit.append(.orderUpdated(placedOrder))

        // Attach protective stop and profit-taker OCA child orders (`GATEWAY-FACTS.md` §Real orders, `core.js` lines 464–467).
        if normalizedRequest.comboLegs.isEmpty,
           let bracket = normalizedRequest.bracket,
           bracket.stopPrice != nil || bracket.targetPrice != nil {
            let ocaName = normalizedRequest.ocaGroup ?? "\(parentPermId)"
            let exitSide = normalizedRequest.side.opposite
            let childOutsideRth = normalizedRequest.tradingHours.outsideRth
            let childIncludeEarly = normalizedRequest.tradingHours.includeEarly

            if let stopPx = bracket.stopPrice, stopPx > 0 {
                let stopType = (bracket.stopOrderType == "STP") ? "STP" : "STP LMT"
                let stopLimitPx = (stopType == "STP LMT") ? (bracket.stopLimitPrice ?? stopPx) : nil
                let childIBId = allocateIBOrderId()
                let childId = allocateRecordId(prefix: "k")
                if let stopChild = try? Order(
                    id: childId,
                    orderId: childIBId,
                    permId: 100_000 + childIBId,
                    clientId: normalizedRequest.clientId,
                    parentId: parentIBId,
                    parentPermId: parentPermId,
                    accountId: accountId,
                    contract: normalizedRequest.contract,
                    side: exitSide,
                    orderType: stopType,
                    totalQuantity: Decimal(normalizedRequest.quantity),
                    filledQuantity: 0,
                    limitPrice: stopLimitPx,
                    auxPrice: stopPx,
                    tif: bracket.tif,
                    tradingHours: normalizedRequest.tradingHours.rawValue,
                    outsideRth: childOutsideRth,
                    includeEarly: childIncludeEarly,
                    ocaGroup: ocaName,
                    ocaType: 3,
                    status: .preSubmitted,
                    whyHeld: "child,trigger"
                ) {
                    workingEntries.append(
                        SimulatedWorkingOrderEntry(
                            order: stopChild,
                            placedTick: currentTick,
                            placedAt: now,
                            isHeldForParent: true
                        )
                    )
                    eventsToEmit.append(.orderUpdated(stopChild))
                }
            }

            if let targetPx = bracket.targetPrice, targetPx > 0 {
                let childIBId = allocateIBOrderId()
                let childId = allocateRecordId(prefix: "k")
                if let targetChild = try? Order(
                    id: childId,
                    orderId: childIBId,
                    permId: 100_000 + childIBId,
                    clientId: normalizedRequest.clientId,
                    parentId: parentIBId,
                    parentPermId: parentPermId,
                    accountId: accountId,
                    contract: normalizedRequest.contract,
                    side: exitSide,
                    orderType: "LMT",
                    totalQuantity: Decimal(normalizedRequest.quantity),
                    filledQuantity: 0,
                    limitPrice: targetPx,
                    tif: bracket.tif,
                    tradingHours: normalizedRequest.tradingHours.rawValue,
                    outsideRth: childOutsideRth,
                    includeEarly: childIncludeEarly,
                    ocaGroup: ocaName,
                    ocaType: 3,
                    status: .preSubmitted,
                    whyHeld: "child"
                ) {
                    workingEntries.append(
                        SimulatedWorkingOrderEntry(
                            order: targetChild,
                            placedTick: currentTick,
                            placedAt: now,
                            isHeldForParent: true
                        )
                    )
                    eventsToEmit.append(.orderUpdated(targetChild))
                }
            }
        }

        eventsToEmit.append(.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords))
        eventHub.publish(eventsToEmit)
        return placedOrder
    }

    /// Cancels the orders a closing order takes the place of and has them confirmed at once. Orders of other programs and those held
    /// for an entry stay (they go with their entry). One that filled since the closing order was made stops it: the position it was
    /// made for is not there any more.
    private func cancelSuperseded(_ names: [String], at now: Date) throws(BrokerError) -> [BrokerEvent] {
        let names = Set(names)
        guard !names.isEmpty else { return [] }
        func isNamed(_ order: Order) -> Bool {
            order.isPlacedByKeel(clientId: clientId) && (names.contains(order.id) || names.contains("\(order.orderId)"))
        }
        if let filled = completedOrderRecords.first(where: { isNamed($0.order) && $0.outcome == .filled }) {
            throw .closeStopped(blocking: filled.order, reason: nil, cancelled: [])
        }
        var events: [BrokerEvent] = []
        for place in workingEntries.indices {
            let order = workingEntries[place].order
            guard isNamed(order), order.status.isWorking, !workingEntries[place].isHeldForParent else { continue }
            let cancelled = SimulatedOrderMatcher.copyOrder(order, status: .cancelled, whyHeld: .some(nil))
            workingEntries[place].order = cancelled
            workingEntries[place].cancelRequestedTick = nil
            workingEntries[place].pendingMarginRejectReason = nil
            let words = "Cancelled by Trader"
            completedOrderRecords.removeAll { $0.id == order.id }
            completedOrderRecords.insert(CompletedOrder(order: cancelled, completedAt: now, outcome: .cancelled, statusText: words), at: 0)
            events += [
                .orderUpdated(SimulatedOrderMatcher.copyOrder(order, status: .pendingCancel)), .orderUpdated(cancelled),
                .orderCancelled(accountId: accountId, orderId: order.id, reason: words, timestamp: now)
            ]
        }
        return events
    }

    private func change(id: String, patch: BrokerOrderPatch) throws -> Order {
        catchUpAutomaticClockIfDue()

        guard let idx = findWorkingEntryIndex(matchingId: id) else {
            throw BrokerError.orderNotFound(id: id)
        }
        let existing = workingEntries[idx].order

        if !existing.isPlacedByKeel(clientId: clientId) {
            throw BrokerError.foreignClientOrderCannotModifyOrSingleCancel(
                orderId: existing.id,
                clientId: existing.clientId
            )
        }
        if workingEntries[idx].cancelRequestedTick != nil || existing.status == .pendingCancel {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: "Cancel requested. May still fill until IBKR confirms."
            )
        }
        if workingEntries[idx].isHeldForParent || OrderWaitingReason.hasChildHold(existing.whyHeld) {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: "Held at IBKR until its entry order fills. Cancel the entry order to cancel it."
            )
        }
        if patch.isEmpty {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: "No change: the order already has these values."
            )
        }

        let existingHours = SimulatedOrderMatcher.resolvedTradingHours(of: existing)
        if let nextHours = patch.tradingHours, nextHours != existingHours {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: HoursSentences.workingOrderKeepsHours
            )
        }

        let type = existing.orderType.uppercased()
        var resolvedTif = existing.tif
        var resolvedGtd = existing.goodTillDate
        if let nextTif = patch.tif, nextTif != existing.tif {
            if (type == "MOC" || type == "LOC") && nextTif != .day {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "\(type == "MOC" ? "Market on Close" : "Limit on Close") is a DAY order only."
                )
            }
            if existing.tif == .opg {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: HoursSentences.workingOrderTifChangeRule
                )
            }
            if existingHours.reachesEarlyVenue && nextTif != .day && nextTif != .gtc {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: HoursSentences.alwaysDayAndGTCOnly
                )
            }
            let allowedSwitch: Bool
            switch (existing.tif, nextTif) {
            case (.day, .gtc), (.gtc, .day), (.day, .ioc), (.gtc, .ioc), (.gtd, .ioc):
                allowedSwitch = true
            default:
                allowedSwitch = false
            }
            guard allowedSwitch else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: HoursSentences.workingOrderTifChangeRule
                )
            }
            resolvedTif = nextTif
            if resolvedTif != .gtd {
                resolvedGtd = nil
            }
        }
        if let nextGtd = patch.goodTillDate, nextGtd != existing.goodTillDate {
            guard existing.tif == .gtd && resolvedTif == .gtd else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: HoursSentences.workingOrderTifChangeRule
                )
            }
            let now = currentSimulationTimestamp(forTick: currentTick)
            guard let gtdDeadline = SimulatedOrderMatcher.resolveGoodTillDateDeadline(
                nextGtd,
                for: existing,
                hours: existingHours,
                referenceDate: now
            ), gtdDeadline > now else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "GTD needs a date in the future."
                )
            }
            resolvedGtd = nextGtd
        }

        var resolvedQuantity = existing.totalQuantity
        if let nextQty = patch.quantity {
            guard nextQty >= 1 else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "Order quantity must be at least 1."
                )
            }
            guard Decimal(nextQty) > existing.filledQuantity else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "The quantity must be more than the \(KeelFormat.quantity(existing.filledQuantity)) already filled."
                )
            }
            resolvedQuantity = Decimal(nextQty)
        }

        if type == "REL", let nextMode = patch.offsetMode {
            let currentMode: OrderOffsetMode = (existing.percentOffset ?? 0) > 0 ? .percent : .amount
            if nextMode != currentMode {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "Relative order offset mode cannot change on a working order (201)."
                )
            }
        }

        let isMarketPriced = (type == "MKT" || type == "MTL" || type == "MOC" || type == "SNAP MID" || type == "SNAP MKT")
            || (type == "MKT" && existing.tif == .opg)
        let attemptedPriceEdit = patch.limitPrice != nil
            || patch.stopPrice != nil
            || patch.triggerPrice != nil
            || patch.trailing != nil
            || patch.initialStop != nil
            || patch.limitPriceOffset != nil
            || patch.offsetValue != nil
            || patch.priceCap != nil
            || patch.removesPriceCap
        if isMarketPriced && attemptedPriceEdit {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: "The market sets this order\u{2019}s price: only its quantity can change here."
            )
        }

        let quote = resolveQuote(for: existing.contract, atTick: effectiveQuoteTick)
        let lastPrice = quote?.last ?? quote?.markPrice ?? quote?.midpoint
        let buy = existing.side == .buy

        func snapPositive(_ raw: Double, label: String) throws(BrokerError) -> Double {
            guard raw.isFinite, raw > 0 else {
                throw .orderNotModifiable(id: existing.id, reason: "Enter a \(label) above zero.")
            }
            let snapped = SimulatedOrderMatcher.snapPrice(for: existing.contract, rawPrice: raw)
            guard snapped > 0 else {
                throw .orderNotModifiable(id: existing.id, reason: "Enter a \(label) above zero.")
            }
            return snapped
        }

        func snapNonNegative(_ raw: Double, label: String) throws(BrokerError) -> Double {
            guard raw.isFinite, raw >= 0 else {
                throw .orderNotModifiable(id: existing.id, reason: "Enter \(label) of 0 or more.")
            }
            return SimulatedOrderMatcher.snapPrice(for: existing.contract, rawPrice: raw)
        }

        var nextLimit = existing.limitPrice
        var nextAux = existing.auxPrice
        var nextTrailPct = existing.trailingPercent
        var nextTrailStop = existing.trailStopPrice
        var nextLimitOffset = existing.limitPriceOffset
        var nextPercentOffset = existing.percentOffset
        var nextCap = existing.marketCapPrice

        switch type {
        case "LMT", "LOC":
            if let lim = patch.limitPrice {
                if existing.isCombo {
                    guard lim.isFinite else {
                        throw BrokerError.orderNotModifiable(id: existing.id, reason: "Enter a limit price.")
                    }
                    nextLimit = OrderPriceGrid.snap(lim, increment: 0.01)
                } else {
                    nextLimit = try snapPositive(lim, label: "limit price")
                }
            }
        case "STP":
            if let stp = patch.stopPrice ?? patch.limitPrice {
                let snappedStop = try snapPositive(stp, label: "stop price")
                if let last = lastPrice, last > 0, (buy ? snappedStop <= last : snappedStop >= last) {
                    throw BrokerError.orderNotModifiable(
                        id: existing.id,
                        reason: "A \(buy ? "buy" : "sell") stop must sit \(buy ? "above" : "below") the market (\(KeelFormat.price(last, isOption: existing.contract.kind == .option)))."
                    )
                }
                nextAux = snappedStop
            }
        case "STP LMT":
            if let stp = patch.stopPrice {
                let snappedStop = try snapPositive(stp, label: "stop price")
                if !workingEntries[idx].isStopTriggered,
                   let last = lastPrice, last > 0, (buy ? snappedStop <= last : snappedStop >= last) {
                    throw BrokerError.orderNotModifiable(
                        id: existing.id,
                        reason: "A \(buy ? "buy" : "sell") stop must sit \(buy ? "above" : "below") the market (\(KeelFormat.price(last, isOption: existing.contract.kind == .option)))."
                    )
                }
                nextAux = snappedStop
            }
            if let lim = patch.limitPrice {
                nextLimit = try snapPositive(lim, label: "limit price")
            }
        case "MIT":
            if let trg = patch.triggerPrice ?? patch.stopPrice {
                nextAux = try snapPositive(trg, label: "trigger price")
            }
        case "LIT":
            if let trg = patch.triggerPrice ?? patch.stopPrice {
                nextAux = try snapPositive(trg, label: "trigger price")
            }
            if let lim = patch.limitPrice {
                nextLimit = try snapPositive(lim, label: "limit price")
            }
        case "MIDPRICE":
            if patch.removesPriceCap {
                nextLimit = nil
                nextCap = nil
            } else if let cap = patch.priceCap ?? patch.limitPrice {
                let snappedCap = try snapPositive(cap, label: "price cap")
                nextLimit = snappedCap
                nextCap = snappedCap
            }
        case "REL":
            if patch.removesPriceCap {
                nextLimit = nil
                nextCap = nil
            } else if let cap = patch.priceCap ?? patch.limitPrice {
                let snappedCap = try snapPositive(cap, label: "price cap")
                nextLimit = snappedCap
                nextCap = snappedCap
            }
            if let off = patch.offsetValue {
                if (existing.percentOffset ?? 0) > 0 {
                    guard off.isFinite, off > 0, off < 100 else {
                        throw BrokerError.orderNotModifiable(id: existing.id, reason: "Enter a percentage above 0 and under 100.")
                    }
                    nextPercentOffset = KDMath.rd(off, 4)
                    nextAux = nil
                } else {
                    nextAux = try snapNonNegative(off, label: "an offset")
                    nextPercentOffset = nil
                }
            }
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            let last = lastPrice ?? 0.0
            let sitsAbove = (type == "TRAIL MIT") ? !buy : buy
            if let trailing = patch.trailing {
                switch trailing.mode {
                case .amount:
                    let snappedAmt = try snapPositive(trailing.value, label: "trailing amount")
                    if last > 0 && snappedAmt >= last {
                        throw BrokerError.orderNotModifiable(
                            id: existing.id,
                            reason: "The trail must be smaller than the last price (\(KeelFormat.price(last, isOption: existing.contract.kind == .option)))."
                        )
                    }
                    nextAux = snappedAmt
                    nextTrailPct = nil
                case .percent:
                    guard trailing.value.isFinite, trailing.value > 0, trailing.value < 100 else {
                        throw BrokerError.orderNotModifiable(
                            id: existing.id,
                            reason: "Enter a percentage above 0 and under 100."
                        )
                    }
                    nextAux = nil
                    nextTrailPct = KDMath.rd(trailing.value, 4)
                }
                if patch.initialStop == nil, last > 0 {
                    let dist = SimulatedOrderMatcher.trailingDollarDistance(
                        auxPrice: nextAux,
                        trailingPercent: nextTrailPct,
                        lastPrice: last
                    )
                    nextTrailStop = max(
                        0.01,
                        SimulatedOrderMatcher.snapPrice(
                            for: existing.contract,
                            rawPrice: last + (sitsAbove ? dist : -dist)
                        )
                    )
                }
            }
            if let initStp = patch.initialStop {
                let snappedStart = try snapPositive(initStp, label: "starting stop")
                if last > 0 && (sitsAbove ? snappedStart <= last : snappedStart >= last) {
                    let noun = (type == "TRAIL MIT") ? "trigger" : "trailing stop"
                    throw BrokerError.orderNotModifiable(
                        id: existing.id,
                        reason: "A \(buy ? "buy" : "sell") \(noun) must start \(sitsAbove ? "above" : "below") the market (\(KeelFormat.price(last, isOption: existing.contract.kind == .option)))."
                    )
                }
                nextTrailStop = snappedStart
            }
            if type == "TRAIL LIMIT", let lmtOff = patch.limitPriceOffset {
                nextLimitOffset = try snapNonNegative(lmtOff, label: "a limit offset")
            }
        default:
            if existing.isCombo, let lim = patch.limitPrice {
                guard lim.isFinite else {
                    throw BrokerError.orderNotModifiable(id: existing.id, reason: "Enter a limit price.")
                }
                nextLimit = OrderPriceGrid.snap(lim, increment: 0.01)
            }
        }

        let nextDisplaySize: Int?
        if let ds = patch.displaySize {
            guard type == "LMT" && !existing.isCombo else {
                throw BrokerError.orderNotModifiable(id: existing.id, reason: OrderValidator.icebergInertReason)
            }
            guard ds >= 1 && Decimal(ds) < resolvedQuantity else {
                let unitWord = existing.contract.kind == .option ? "contracts" : "shares"
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "Show fewer than the \(KeelFormat.quantity(resolvedQuantity)) \(unitWord) of the order."
                )
            }
            nextDisplaySize = ds
        } else {
            nextDisplaySize = existing.displaySize
        }

        let nextAdjTrig = try patch.adjustableStop?.triggerPrice.map { try snapPositive($0, label: "trigger price") }
            ?? existing.adjustedTriggerPrice
        let nextAdjStop = try patch.adjustableStop?.adjustedStopPrice.map { try snapPositive($0, label: "new stop") }
            ?? existing.adjustedStopPrice

        let hasActualChange = resolvedQuantity != existing.totalQuantity
            || nextLimit != existing.limitPrice
            || nextAux != existing.auxPrice
            || nextTrailPct != existing.trailingPercent
            || nextTrailStop != existing.trailStopPrice
            || nextLimitOffset != existing.limitPriceOffset
            || nextPercentOffset != existing.percentOffset
            || nextCap != existing.marketCapPrice
            || resolvedTif != existing.tif
            || resolvedGtd != existing.goodTillDate
            || nextDisplaySize != existing.displaySize
            || nextAdjTrig != existing.adjustedTriggerPrice
            || nextAdjStop != existing.adjustedStopPrice
        guard hasActualChange else {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: "No change: the order already has these values."
            )
        }

        // Evaluate whether the amended size/price exceeds available margin.
        let syntheticReq = BrokerOrderRequest(
            accountId: accountId,
            clientId: existing.clientId,
            contract: existing.contract,
            comboLegs: existing.comboLegs,
            side: existing.side,
            orderType: existing.orderType,
            quantity: (resolvedQuantity - existing.filledQuantity).wholeShares,
            limitPrice: nextLimit,
            auxPrice: nextAux,
            trailingPercent: nextTrailPct,
            trailStopPrice: nextTrailStop,
            limitPriceOffset: nextLimitOffset,
            percentOffset: nextPercentOffset,
            tif: resolvedTif,
            goodTillDate: resolvedGtd,
            tradingHours: existingHours
        )
        let preview = computeWhatIfPreview(for: syntheticReq)
        let marginRejectReason: String?
        if let imAfter = preview.initMarginAfter,
           let ewlBefore = preview.equityWithLoanBefore,
           imAfter > ewlBefore {
            marginRejectReason =
                "your equity with loan (\(KeelFormat.decimal(preview.equityWithLoanAfter ?? ewlBefore, decimals: 2)) USD) must exceed the initial margin (\(KeelFormat.decimal(imAfter, decimals: 2)) USD)"
        } else {
            marginRejectReason = nil
        }

        // What the order waits for (its auction, its time, its condition, its trigger, its hours) does not change with its figures.
        let nextStatus: IBOrderStatus
        if marginRejectReason != nil {
            nextStatus = .preSubmitted
        } else if workingEntries[idx].pendingMarginRejectReason == nil, [.preSubmitted, .submitted].contains(existing.status) {
            nextStatus = existing.status
        } else {
            nextStatus = SimulatedOrderMatcher.isTriggerHeldOrderType(type) && !workingEntries[idx].isStopTriggered ? .preSubmitted : .submitted
        }

        let modified = SimulatedOrderMatcher.copyOrder(
            existing,
            totalQuantity: resolvedQuantity,
            limitPrice: .some(nextLimit),
            auxPrice: .some(nextAux),
            trailingPercent: .some(nextTrailPct),
            trailStopPrice: .some(nextTrailStop),
            limitPriceOffset: .some(nextLimitOffset),
            percentOffset: .some(nextPercentOffset),
            marketCapPrice: .some(nextCap),
            tif: resolvedTif,
            goodTillDate: .some(resolvedGtd),
            displaySize: .some(nextDisplaySize),
            adjustedTriggerPrice: .some(nextAdjTrig),
            adjustedStopPrice: .some(nextAdjStop),
            status: nextStatus
        )

        workingEntries[idx].order = modified
        workingEntries[idx].placedTick = currentTick
        workingEntries[idx].pendingMarginRejectReason = marginRejectReason

        var eventsToEmit: [BrokerEvent] = [.orderUpdated(modified)]

        // Propagate amended quantity to still-held bracket child orders (`core.js` line 461).
        if resolvedQuantity != existing.totalQuantity, !partsKeepTheirSize {
            for childIdx in workingEntries.indices {
                if workingEntries[childIdx].isHeldForParent,
                   workingEntries[childIdx].order.parentId == existing.orderId,
                   workingEntries[childIdx].order.status.isWorking {
                    let updatedChild = SimulatedOrderMatcher.copyOrder(
                        workingEntries[childIdx].order,
                        totalQuantity: resolvedQuantity
                    )
                    workingEntries[childIdx].order = updatedChild
                    eventsToEmit.append(.orderUpdated(updatedChild))
                }
            }
        }

        eventsToEmit.append(.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords))
        eventHub.publish(eventsToEmit)
        return modified
    }

    public func cancelOrder(id: String, in account: AccountNumber) async throws {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed(in: account)

        guard let idx = findWorkingEntryIndex(matchingId: id) else {
            throw BrokerError.orderNotFound(id: id)
        }
        let target = workingEntries[idx].order

        if !target.isPlacedByKeel(clientId: clientId) {
            throw BrokerError.foreignClientOrderCannotModifyOrSingleCancel(
                orderId: target.id,
                clientId: target.clientId
            )
        }
        if workingEntries[idx].isHeldForParent || OrderWaitingReason.hasChildHold(target.whyHeld) {
            throw BrokerError.orderNotModifiable(
                id: target.id,
                reason: "Held at IBKR until its entry order fills. Cancel the entry order to cancel it."
            )
        }
        if workingEntries[idx].cancelRequestedTick != nil && target.status == .pendingCancel {
            return
        }

        if case .refused(let code, let reason)? = cancelMishaps[target.id] {
            cancelMishaps[target.id] = nil
            throw BrokerError.gatewayError(code: code, message: reason)
        }
        let pending = markCancelRequested(at: idx)

        eventHub.publish([
            .orderUpdated(pending),
            .ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords)
        ])
    }

    public func cancelAllOrders(in account: AccountNumber) async throws {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed(in: account)

        var eventsToEmit: [BrokerEvent] = []
        for idx in workingEntries.indices {
            guard workingEntries[idx].order.status.isWorking,
                  !workingEntries[idx].isHeldForParent,
                  workingEntries[idx].cancelRequestedTick == nil,
                  login.count <= 1 || workingEntries[idx].order.isPlacedByKeel(clientId: clientId) else {
                continue
            }
            let id = workingEntries[idx].order.id
            if case .refused(let code, let reason)? = cancelMishaps[id] {
                cancelMishaps[id] = nil
                eventsToEmit.append(.orderCancelRefused(accountId: accountId, orderId: id, code: code, reason: reason))
                continue
            }
            eventsToEmit.append(.orderUpdated(markCancelRequested(at: idx)))
        }

        if !eventsToEmit.isEmpty {
            eventsToEmit.append(.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords))
            eventHub.publish(eventsToEmit)
        }
    }

    public func exerciseOption(_ request: OptionExerciseRequest) async throws {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed(in: request.accountId)

        guard request.contract.kind == .option, let opt = request.contract.option else {
            throw BrokerError.exerciseNotAllowed(reason: "Only an option contract can be exercised.")
        }
        guard request.quantity >= 1 else {
            throw BrokerError.exerciseNotAllowed(reason: "Exercise quantity must be at least 1 contract.")
        }

        let key = SimulatedSubscriptionTracker.subscriptionKey(for: request.contract)
        let heldQty = holdingsByKey[key]?.quantity ?? 0
        if heldQty < 0 {
            throw BrokerError.exerciseNotAllowed(
                reason: "Only a long option can be exercised. You are short \(KeelFormat.quantity(abs(heldQty))) \(request.contract.displayLabel): the holder decides, and IBKR assigns you if it is exercised."
            )
        }
        guard heldQty >= Decimal(request.quantity) else {
            throw BrokerError.exerciseNotAllowed(
                reason: "Only a long option can be exercised. You hold \(KeelFormat.quantity(max(0, heldQty))) \(request.contract.displayLabel)."
            )
        }

        if case .late? = orderMishap {
            orderMishap = nil
            _ = await withCheckedContinuation { lateOrder = $0 }
        }
        if case .answerLost(false)? = orderMishap {
            orderMishap = nil
            await setConnectionUp(false)
            throw BrokerError.exerciseNotAllowed(reason: BrokerError.exerciseUnanswered)
        }
        let now = currentSimulationTimestamp(forTick: currentTick)
        guard var optHolding = holdingsByKey[key] else {
            throw BrokerError.exerciseNotAllowed(reason: "Option position not found.")
        }
        optHolding.margin = optHolding.margin - releasedMargin(of: optHolding, closing: Decimal(request.quantity))

        if request.action == .exercise {
            // Settle option contracts into underlying stock shares at strike (`review.js` line 99),
            // transferring option premium basis into the stock leg so `ΔNetLiq == ΔDayPnL` and margin/realized P&L stay exact.
            let optionAvgPerShare = optHolding.averagePrice
            optHolding.quantity -= Decimal(request.quantity)
            optHolding.deltaUnitsToday -= request.quantity
            optHolding.deltaCostToday = KDMath.rd(optHolding.deltaCostToday - Double(request.quantity) * optionAvgPerShare, 6)
            optHolding.wasTouchedThisSession = true
            if optHolding.quantity == 0 {
                optHolding.averagePrice = 0.0
            }
            holdingsByKey[key] = optHolding

            let stockShares = request.quantity * opt.multiplier
            let signedShares = (opt.right == .call) ? stockShares : -stockShares
            if let stockContract = CanonicalMarket.contract(for: request.contract.symbol) {
                let effectivePricePerShare = (opt.right == .call)
                    ? KDMath.rd(opt.strike + optionAvgPerShare, 6)
                    : KDMath.rd(opt.strike - optionAvgPerShare, 6)
                applyUnderlyingPositionAdjustment(
                    contract: stockContract,
                    signedQuantity: signedShares,
                    fillPrice: effectivePricePerShare
                )
            }
            let cashChange = (opt.right == .call ? -1.0 : 1.0) * Double(stockShares) * opt.strike
            sessionCashDelta = KDMath.r2(sessionCashDelta + cashChange)
            sessionFillCount += 1
        } else {
            // Lapse (`do not exercise`): long option expires worthless at `$0.00` (`review.js` line 99).
            let lostBasis = KDMath.r2(-Double(request.quantity * opt.multiplier) * optHolding.averagePrice)
            optHolding.quantity -= Decimal(request.quantity)
            optHolding.deltaUnitsToday -= request.quantity
            optHolding.sessionRealizedPnL = KDMath.r2(optHolding.sessionRealizedPnL + lostBasis)
            optHolding.wasTouchedThisSession = true
            if optHolding.quantity == 0 {
                optHolding.averagePrice = 0.0
            }
            holdingsByKey[key] = optHolding
            sessionRealizedTotal = KDMath.r2(sessionRealizedTotal + lostBasis)
            sessionFillCount += 1
        }

        let pos = buildPositions(atTick: effectiveQuoteTick)
        let acct = buildAccountFigures(atTick: effectiveQuoteTick, positions: pos)
        let actionWord = (request.action == .lapse) ? "Do-not-exercise (lapse)" : "Exercise"
        eventHub.publish([
            .positionsUpdated(accountId: accountId, positions: pos),
            .accountUpdated(acct),
            .accountPnLUpdated(
                accountId: accountId,
                pnl: LiveAccountPnLUpdate(
                    dayPnL: acct.dayPnL,
                    unrealizedPnL: acct.unrealizedPnL,
                    realizedPnL: acct.realizedPnL
                )
            ),
            .brokerNotice(
                code: 0,
                message: "\(actionWord) instruction processed for \(request.quantity) \(request.contract.displayLabel).",
                timestamp: now
            )
        ])
    }

    // MARK: - BrokerSimulationControl (`Simulate` Menu & Deterministic Stepping)

    public func stepTick() async {
        catchUpAutomaticClockIfDue()
        let nextTime = resolveNextManualStepTimestamp()
        advanceSingleTick(at: nextTime)
    }

    public func setHoldPrices(_ hold: Bool) async {
        // Settle any clock elapsed under the PREVIOUS `holdPrices` setting first.
        catchUpAutomaticClockIfDue()
        holdPrices = hold
    }

    public func setConnectionUp(_ up: Bool) async {
        catchUpAutomaticClockIfDue()
        if up {
            gatewayMishap = nil
            // The first connection is made by the app.
            guard hasEverConnected || !isExplicitlyDisconnected else { return }
            guard !isConnectionUp else { return }
            isExplicitlyDisconnected = false
            if outageLostTick != nil {
                await performOutageRecovery()
                resolveLostAnswers()
            } else {
                isConnectionUp = true
                takeSignedInAccount()
                let conn = buildConnectionState()
                let gw = buildGatewayInfoSnapshot()
                eventHub.publish(
                    [.connectionChanged(conn), .gatewayInfoUpdated(gw)] + listsOfAccount()
                        + currentStreamEvents(atTick: effectiveQuoteTick, at: currentSimulationTimestamp(forTick: currentTick))
                )
            }
        } else {
            guard isConnectionUp else { return }
            endWait(isAnswered: false)
            let lostAt = currentSimulationTimestamp(forTick: currentTick)
            isConnectionUp = false
            // What IBKR says now arrives nowhere.
            book.loseRefusals()
            isExplicitlyDisconnected = false
            outageLostTick = currentTick
            outageLostAt = lostAt
            outageRetryAttempts = 1
            outageFrozenOverrides = priceOverrides
            let conn = buildConnectionState()
            let gw = buildGatewayInfoSnapshot()
            eventHub.publish([
                .connectionChanged(conn),
                .gatewayInfoUpdated(gw),
                .brokerNotice(
                    code: 1_100,
                    message: "Connectivity between IBKR and Trader Workstation has been lost.",
                    timestamp: lostAt
                )
            ])
        }
    }

    public func setReadOnly(_ readOnly: Bool) async {
        catchUpAutomaticClockIfDue()
        guard isReadOnly != readOnly else { return }
        isReadOnly = readOnly
        let conn = buildConnectionState()
        let gw = buildGatewayInfoSnapshot()
        eventHub.publish([
            .connectionChanged(conn),
            .gatewayInfoUpdated(gw)
        ])
    }

    /// Simulates or clears IB error `10197` (`"Quotes paused: this IB login is active in another live session"`, `settings.js` line 161).
    public func setCompetingSessionPaused(_ paused: Bool) async {
        catchUpAutomaticClockIfDue()
        guard subscriptions.isPausedByCompetingSession != paused else { return }
        subscriptions.isPausedByCompetingSession = paused
        let now = currentSimulationTimestamp(forTick: currentTick)
        var eventsToEmit: [BrokerEvent] = [
            .gatewayInfoUpdated(buildGatewayInfoSnapshot()),
            .dataBudgetUpdated(subscriptions.budget(asOf: now))
        ]
        if paused {
            eventsToEmit.append(
                .brokerNotice(
                    code: 10_197,
                    message: "Quotes paused: this IB login is active in another live session (10197).",
                    timestamp: now
                )
            )
        } else if isConnectionUp && !isExplicitlyDisconnected {
            eventsToEmit.append(contentsOf: currentStreamEvents(atTick: effectiveQuoteTick, at: now))
        }
        eventHub.publish(eventsToEmit)
    }

    public func resetToCanonicalMoment() async {
        let wasTickerRunning = isTickerRunning
        if wasTickerRunning {
            stopTickerLoop()
        }

        let resetNow = clock.now
        let resetWall = EasternWallTime(date: resetNow)
        currentTick = 0
        holdPrices = false
        isConnectionUp = true
        isExplicitlyDisconnected = false
        isReadOnly = false
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil
        clockBaselineTimestamp = resetNow
        lastObservedClockNow = resetNow
        lastSimulationTimestamp = resetNow
        tickTimestamps = [0: resetNow]
        liveTape = SimulatedLiveTape(tick: 0, at: resetNow)
        lastBarsStreamedAt = nil
        lastEvaluatedTimestamp = resetNow
        lastEvaluatedDayOffset = resetWall.calendarDate.mockDayOffset
        lastEvaluatedMinuteET = resetWall.minuteOfDay

        subscriptions.reset()
        eventHub.forgetAllMarketLines()
        priceOverrides.removeAll()
        delayedNoticeEmittedSymbols.removeAll()

        // The invented day begins in its first account.
        book = SimulatedAccountBook(
            of: openingAccountId, host: host, port: port(of: openingAccountId), holding: heldQuantities, longExpiry: longExpiry, at: resetNow
        )
        (login, nextLogin, otherBooks) = ([openingAccountId], nil, [:])
        lostAnswers = []
        cancelMishaps = [:]
        nextSequenceNumber = 1
        nextIBOrderId = 4_201

        if wasTickerRunning {
            startTickerLoopIfNeeded()
        }

        let conn = buildConnectionState()
        let gw = buildGatewayInfoSnapshot()
        let pos = buildPositions(atTick: 0)
        let acct = buildAccountFigures(atTick: 0, positions: pos)
        eventHub.publish([
            .connectionChanged(conn),
            .gatewayInfoUpdated(gw),
            .accountUpdated(acct),
            .positionsUpdated(accountId: accountId, positions: pos),
            .ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords)
        ])
    }

    // MARK: - Private Clock Scheduling & Tick Advancement

    private var effectiveQuoteTick: Int {
        isConnectionUp ? currentTick : (outageLostTick ?? currentTick)
    }

    private func startTickerLoopIfNeeded() {
        guard !isTickerRunning else { return }
        isTickerRunning = true
        let initialDeadline = clock.now.addingTimeInterval(tickIntervalSeconds)
        nextScheduledClockDeadline = initialDeadline
        let activeClock = self.clock

        tickerTask = Task { [weak self] in
            var waitTarget = initialDeadline
            while !Task.isCancelled {
                do {
                    try await activeClock.sleep(until: waitTarget)
                } catch {
                    break
                }
                guard !Task.isCancelled, let self else { break }
                guard let nextTarget = await self.onAutomaticClockTimerWake() else {
                    break
                }
                waitTarget = nextTarget
            }
        }
    }

    private func stopTickerLoop() {
        isTickerRunning = false
        nextScheduledClockDeadline = nil
        tickerTask?.cancel()
        tickerTask = nil
    }

    private func onAutomaticClockTimerWake() -> Date? {
        guard isTickerRunning else { return nil }
        catchUpAutomaticClockIfDue()
        return nextScheduledClockDeadline
    }

    private func catchUpAutomaticClockIfDue() {
        let now = clock.now
        if now < lastObservedClockNow {
            // Clock was rewound via `TestClock.setNow`: realign baseline & schedule so future deadlines stay monotonic.
            let wall = EasternWallTime(date: now)
            lastObservedClockNow = now
            lastSimulationTimestamp = now
            clockBaselineTimestamp = now.addingTimeInterval(-KDMath.jsRound(Double(max(0, currentTick)) * tickIntervalSeconds))
            tickTimestamps[currentTick] = now
            liveTape = SimulatedLiveTape(tick: currentTick, at: now)
            lastBarsStreamedAt = nil
            lastEvaluatedTimestamp = now
            lastEvaluatedDayOffset = wall.calendarDate.mockDayOffset
            lastEvaluatedMinuteET = wall.minuteOfDay
            if isTickerRunning {
                stopTickerLoop()
                startTickerLoopIfNeeded()
            }
            return
        }
        lastObservedClockNow = now

        guard isTickerRunning, let deadline = nextScheduledClockDeadline else {
            if now > lastSimulationTimestamp {
                lastSimulationTimestamp = now
            }
            return
        }
        guard now >= deadline else { return }

        let delta = now.timeIntervalSince(deadline)
        let extraIntervals = max(0, Int(floor(delta / tickIntervalSeconds)))
        let totalIntervals = 1 + extraIntervals
        let rawNextDeadline = deadline.addingTimeInterval(Double(totalIntervals) * tickIntervalSeconds)
        // Guard against floating-point ULP drift ever leaving `nextScheduledClockDeadline <= now` (which would tight-spin `sleep(until:)`).
        nextScheduledClockDeadline = (rawNextDeadline > now)
            ? rawNextDeadline
            : now.addingTimeInterval(tickIntervalSeconds)

        guard !holdPrices && !isExplicitlyDisconnected else {
            if now > lastSimulationTimestamp {
                lastSimulationTimestamp = now
            }
            return
        }

        if totalIntervals <= Self.maxAutomaticCatchUpTicksPerWake {
            for step in 0..<totalIntervals {
                let stepTimestamp = deadline.addingTimeInterval(Double(step) * tickIntervalSeconds)
                let isFinalCatchUpStep = (step == totalIntervals - 1)
                advanceSingleTick(at: stepTimestamp, emitTransientStreams: isFinalCatchUpStep)
            }
        } else {
            // Multi-hour / multi-day `clock.setNow` jump: evaluate the target boundary moment directly in O(1).
            advanceSingleTick(at: now, emitTransientStreams: true)
        }
    }

    private func resolveNextManualStepTimestamp() -> Date {
        let now = clock.now
        if now > lastSimulationTimestamp {
            return now
        }
        return lastSimulationTimestamp.addingTimeInterval(tickIntervalSeconds)
    }

    private func recordTickTimestamp(_ timestamp: Date, forTick tick: Int) {
        lastSimulationTimestamp = timestamp
        tickTimestamps[tick] = timestamp
        liveTape.record(tick: tick, at: timestamp)
        if tickTimestamps.count > 4_096 {
            let cutoff = tick - 2_048
            tickTimestamps = tickTimestamps.filter { $0.key >= cutoff }
        }
    }

    private func advanceSingleTick(
        at explicitTimestamp: Date? = nil,
        emitTransientStreams: Bool = true
    ) {
        guard !isExplicitlyDisconnected else { return }
        currentTick += 1
        let tickTime = explicitTimestamp ?? resolveNextManualStepTimestamp()
        recordTickTimestamp(tickTime, forTick: currentTick)

        if !isConnectionUp {
            if emitTransientStreams, let lostTick = outageLostTick, let lostAt = outageLostAt {
                let nextAttempt = 1 + max(0, (currentTick - lostTick) / 2)
                if nextAttempt != outageRetryAttempts {
                    outageRetryAttempts = nextAttempt
                    eventHub.publish(
                        .connectionChanged(.reconnecting(lostAt: lostAt, attempt: outageRetryAttempts))
                    )
                }
            }
            return
        }

        var tickEvents: [BrokerEvent] = []

        // 1. Stream active quote, option greek, depth, tape, and keep-up-to-date bar updates.
        if emitTransientStreams && !subscriptions.isPausedByCompetingSession {
            for contract in subscriptions.quoteContracts {
                if let q = resolveQuote(for: contract, atTick: currentTick) {
                    tickEvents.append(.quoteUpdated(contractId: contract.id, quote: q))
                    if contract.kind == .option, let greeks = q.greeks {
                        tickEvents.append(.optionGreeksUpdated(contract: contract, greeks: greeks))
                    }
                }
            }
            for depthSub in subscriptions.depthSubscriptions {
                let book = ChainAndBookGenerator.orderBook(
                    contract: depthSub.contract,
                    tick: currentTick,
                    levels: depthSub.rows,
                    at: tickTime
                )
                tickEvents.append(.depthUpdated(contractId: depthSub.contract.id, book: book))
            }
            for tapeContract in subscriptions.timeAndSalesContracts {
                if let latestPrint = latestActiveTradePrint(
                    for: tapeContract,
                    atTick: currentTick,
                    timestamp: tickTime
                ) {
                    tickEvents.append(.tradePrint(contractId: tapeContract.id, print: latestPrint))
                }
            }
            for barSub in subscriptions.liveBarSubscriptions {
                for liveBar in runningBars(for: barSub, atTick: currentTick, now: tickTime) {
                    tickEvents.append(
                        .liveBarUpdated(
                            contract: barSub.contract,
                            interval: barSub.interval,
                            extendedHours: barSub.extendedHours,
                            bar: liveBar
                        )
                    )
                }
            }
            lastBarsStreamedAt = tickTime
        }

        // 2. Evaluate working orders on `currentTick`.
        let orderOutcome = evaluateOrdersAtTick(currentTick)
        tickEvents.append(contentsOf: orderOutcome.events)

        if !emitTransientStreams {
            if orderOutcome.fillsCount > 0 {
                let pos = buildPositions(atTick: currentTick)
                let acct = buildAccountFigures(atTick: currentTick, positions: pos)
                tickEvents.append(.positionsUpdated(accountId: accountId, positions: pos))
                tickEvents.append(.accountUpdated(acct))
                let currentOpen = currentOpenOrdersList()
                let currentCompleted = completedOrderRecords
                eventHub.modifyState { snapshot in
                    snapshot.account = acct
                    snapshot.positions = pos
                    snapshot.openOrders = currentOpen
                    snapshot.completedOrders = currentCompleted
                }
            } else if !orderOutcome.events.isEmpty {
                let currentOpen = currentOpenOrdersList()
                let currentCompleted = completedOrderRecords
                eventHub.modifyState { snapshot in
                    snapshot.openOrders = currentOpen
                    snapshot.completedOrders = currentCompleted
                }
            }
            if !tickEvents.isEmpty {
                eventHub.publish(tickEvents)
            }
            return
        }

        // 3. Emit live account and position P&L updates.
        let pos = buildPositions(atTick: currentTick)
        let lastSentAt = accountStanding?.figures.asOfTimestamp
        let acct = buildAccountFigures(atTick: currentTick, positions: pos)
        if orderOutcome.fillsCount > 0 { tickEvents.append(.positionsUpdated(accountId: accountId, positions: pos)) }
        if orderOutcome.fillsCount > 0 || acct.asOfTimestamp != lastSentAt { tickEvents.append(.accountUpdated(acct)) }
        tickEvents.append(
            .accountPnLUpdated(
                accountId: accountId,
                pnl: LiveAccountPnLUpdate(
                    dayPnL: acct.dayPnL,
                    unrealizedPnL: acct.unrealizedPnL,
                    realizedPnL: acct.realizedPnL
                )
            )
        )
        for p in pos {
            tickEvents.append(
                .positionPnLUpdated(
                    accountId: accountId,
                    positionId: p.id,
                    marketPrice: p.marketPrice,
                    dayPnL: p.dayPnL,
                    unrealizedPnL: p.unrealizedPnL,
                    realizedPnL: p.realizedPnL
                )
            )
        }

        let previousBudget = eventHub.stateSnapshot().gatewayInfo?.budget
        let currentGateway = buildGatewayInfoSnapshot()
        if let previousBudget, previousBudget != currentGateway.budget {
            tickEvents.append(.dataBudgetUpdated(currentGateway.budget))
        }
        let currentOpen = currentOpenOrdersList()
        let currentCompleted = completedOrderRecords
        eventHub.modifyState { snapshot in
            snapshot.gatewayInfo = currentGateway
            snapshot.account = acct
            snapshot.positions = pos
            snapshot.openOrders = currentOpen
            snapshot.completedOrders = currentCompleted
        }
        eventHub.publish(tickEvents)
    }

    /// The positions and the orders of now, as a Gateway sends them after a connection.
    private func listsOfAccount() -> [BrokerEvent] {
        [
            .positionsUpdated(accountId: accountId, positions: buildPositions(atTick: effectiveQuoteTick)),
            .ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords)
        ]
    }

    /// Everything that is subscribed as it stands now: a connection that comes back brings it without being asked.
    private func currentStreamEvents(atTick tick: Int, at now: Date) -> [BrokerEvent] {
        guard !subscriptions.isPausedByCompetingSession else { return [] }
        var events: [BrokerEvent] = []
        for contract in subscriptions.quoteContracts {
            guard let quote = resolveQuote(for: contract, atTick: tick) else { continue }
            events.append(.quoteUpdated(contractId: contract.id, quote: quote))
            if contract.kind == .option, let greeks = quote.greeks {
                events.append(.optionGreeksUpdated(contract: contract, greeks: greeks))
            }
        }
        for contract in subscriptions.deferredAlertContracts {
            if let quote = resolveQuote(for: contract, atTick: tick) {
                events.append(.quoteUpdated(contractId: contract.id, quote: quote.standing))
            }
            events.append(.marketLineChanged(contractId: contract.id, line: .quote, hasLine: false))
        }
        for book in subscriptions.depthSubscriptions {
            events.append(.depthUpdated(
                contractId: book.contract.id,
                book: ChainAndBookGenerator.orderBook(contract: book.contract, tick: tick, levels: book.rows, at: now)
            ))
        }
        for contract in subscriptions.timeAndSalesContracts {
            guard let print = latestActiveTradePrint(for: contract, atTick: tick, timestamp: now) else { continue }
            events.append(.tradePrint(contractId: contract.id, print: print))
        }
        for series in subscriptions.liveBarSubscriptions {
            for bar in runningBars(for: series, atTick: tick, now: now) {
                events.append(.liveBarUpdated(
                    contract: series.contract, interval: series.interval, extendedHours: series.extendedHours, bar: bar
                ))
            }
        }
        return events
    }

    private func performOutageRecovery() async {
        let lostTick = outageLostTick ?? currentTick
        let lostAt = outageLostAt ?? currentSimulationTimestamp(forTick: lostTick)
        let restoredAt = currentSimulationTimestamp(forTick: currentTick)
        let recordedRetries = max(1, outageRetryAttempts)

        let tickElapsedSeconds = Int(
            max(0.0, KDMath.jsRound(Double(currentTick) * 1.5) - KDMath.jsRound(Double(lostTick) * 1.5))
        )
        let wallElapsedSeconds = Int(max(0.0, restoredAt.timeIntervalSince(lostAt).rounded()))
        let downSeconds = max(tickElapsedSeconds, wallElapsedSeconds)
        let backfilledBars = downSeconds > 0 ? Int(ceil(Double(downSeconds) / 60.0)) : 0

        isConnectionUp = true
        takeSignedInAccount()
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil

        var recoveryEvents: [BrokerEvent] = [
            .connectionChanged(buildConnectionState()),
            .gatewayInfoUpdated(buildGatewayInfoSnapshot())
        ] + listsOfAccount()

        // Replay working orders across every tick that occurred at IBKR while Keel was disconnected (`core.js` line 631).
        var caughtUpFills = 0
        if currentTick > lostTick {
            for t in (lostTick + 1)...currentTick {
                let outcome = evaluateOrdersAtTick(t)
                caughtUpFills += outcome.fillsCount
                recoveryEvents.append(contentsOf: outcome.events)
            }
        } else {
            let outcome = evaluateOrdersAtTick(currentTick)
            caughtUpFills += outcome.fillsCount
            recoveryEvents.append(contentsOf: outcome.events)
        }

        // Refresh account, positions, orders, and preserved streaming subscriptions (`1102`).
        let pos = buildPositions(atTick: currentTick)
        let acct = buildAccountFigures(atTick: currentTick, positions: pos)
        recoveryEvents.append(.accountUpdated(acct))
        recoveryEvents.append(
            .accountPnLUpdated(
                accountId: accountId,
                pnl: LiveAccountPnLUpdate(
                    dayPnL: acct.dayPnL,
                    unrealizedPnL: acct.unrealizedPnL,
                    realizedPnL: acct.realizedPnL
                )
            )
        )
        recoveryEvents.append(.positionsUpdated(accountId: accountId, positions: pos))
        recoveryEvents.append(.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords))

        recoveryEvents.append(contentsOf: currentStreamEvents(atTick: currentTick, at: restoredAt))

        let summary = BrokerOutageRecoverySummary(
            lostAt: lostAt,
            restoredAt: restoredAt,
            downDurationSeconds: downSeconds,
            retryAttempts: recordedRetries,
            backfilledBarsCount: backfilledBars,
            missedFillsCount: caughtUpFills,
            subscriptionsPreservedByGateway: true
        )
        recoveryEvents.append(.outageRecovered(summary))
        recoveryEvents.append(
            .brokerNotice(
                code: 1_102,
                message: "Connectivity between IBKR and Trader Workstation has been restored - data maintained.",
                timestamp: restoredAt
            )
        )

        eventHub.publish(recoveryEvents)
    }

    // MARK: - Private Order Matching & Ledger Application

    private func evaluateOrdersAtTick(_ tick: Int) -> (fillsCount: Int, events: [BrokerEvent]) {
        let timestamp = currentSimulationTimestamp(forTick: tick)
        let wall = EasternWallTime(date: timestamp)
        let dayOffset = wall.calendarDate.mockDayOffset
        let minuteET = wall.minuteOfDay
        let prevTimestamp = lastEvaluatedTimestamp
        let prevDayOffset = lastEvaluatedDayOffset
        let prevMinute = lastEvaluatedMinuteET
        lastEvaluatedTimestamp = timestamp
        lastEvaluatedDayOffset = dayOffset
        lastEvaluatedMinuteET = minuteET
        let toldRefusals = putRefusedCancelsBackToWork()
        let hasActiveWorkingOrders = workingEntries.contains { $0.order.status.isWorking }
        guard hasActiveWorkingOrders else {
            return (0, [])
        }
        let session = BarGenerator.session(dayOffset: dayOffset, minuteET: minuteET)
        let isTrading = BarGenerator.isTradingDay(dayOffset: dayOffset)
        let closeMin = BarGenerator.closeMinuteET(dayOffset: dayOffset)

        let needsLiveMarginCushion = workingEntries.contains { entry in
            entry.order.status.isWorking && entry.order.conditions.contains { $0.kind == .margin }
        }
        let effectiveCushion: Double
        if needsLiveMarginCushion {
            let prePos = buildPositions(atTick: tick)
            let preAcct = buildAccountFigures(atTick: tick, positions: prePos)
            effectiveCushion = preAcct.computedCushion
        } else {
            effectiveCushion = eventHub.stateSnapshot().account?.computedCushion ?? 0.490511
        }
        let overridesSnapshot = priceOverrides

        let matchContext = SimulatedMatchContext(
            tick: tick,
            timestamp: timestamp,
            previousTimestamp: prevTimestamp,
            dayOffset: dayOffset,
            minuteET: minuteET,
            previousDayOffset: prevDayOffset,
            previousMinuteET: prevMinute,
            session: session,
            isTradingDay: isTrading,
            regularCloseMinuteET: closeMin,
            accountCushion: effectiveCushion,
            quoteForContract: { contract in
                Self.resolveQuoteStatic(for: contract, atTick: tick, overrides: overridesSnapshot, timestamp: timestamp)
            }
        )

        let outcome = SimulatedOrderMatcher.evaluateTick(
            entries: workingEntries,
            context: matchContext
        )
        workingEntries = outcome.entries

        var emitted: [BrokerEvent] = []

        var execTimestampByOrderId: [String: Date] = [:]
        for slice in outcome.fillSlices {
            let resolvedExecTs = slice.auctionTimestamp.map { min($0, timestamp) } ?? timestamp
            execTimestampByOrderId[slice.orderId] = resolvedExecTs
        }

        var cancelWordsByOrderId: [String: String] = [:]
        for cancellation in outcome.cancellations {
            let cancelledOrder = cancellation.order
            // IBKR's words do not say how much had filled; the order does (A106).
            cancelWordsByOrderId[cancelledOrder.id] = cancellation.reason
        }
        var rejectWordsByOrderId: [String: String] = [:]
        for rejection in outcome.rejections {
            rejectWordsByOrderId[rejection.order.id] = rejection.reason
        }

        for updatedOrder in outcome.updatedOrders {
            emitted.append(.orderUpdated(updatedOrder))
            if updatedOrder.status == .filled {
                completedOrderRecords.removeAll { $0.id == updatedOrder.id }
                completedOrderRecords.insert(
                    CompletedOrder(
                        order: updatedOrder,
                        completedAt: execTimestampByOrderId[updatedOrder.id] ?? timestamp,
                        outcome: .filled,
                        statusText: "Filled Size: \(updatedOrder.filledQuantity)"
                    ),
                    at: 0
                )
            } else if updatedOrder.status == .cancelled || updatedOrder.status == .apiCancelled {
                let words = cancelWordsByOrderId[updatedOrder.id] ?? "Cancelled by Trader"
                completedOrderRecords.removeAll { $0.id == updatedOrder.id }
                completedOrderRecords.insert(
                    CompletedOrder(
                        order: updatedOrder,
                        completedAt: timestamp,
                        outcome: CompletedOrderOutcome.infer(status: updatedOrder.status, statusText: words),
                        statusText: words
                    ),
                    at: 0
                )
            } else if updatedOrder.status == .inactive {
                let words = rejectWordsByOrderId[updatedOrder.id] ?? updatedOrder.rejectReason ?? "Rejected by IBKR"
                completedOrderRecords.removeAll { $0.id == updatedOrder.id }
                completedOrderRecords.insert(
                    CompletedOrder(
                        order: updatedOrder,
                        completedAt: timestamp,
                        outcome: .rejected,
                        statusText: words
                    ),
                    at: 0
                )
            }
        }

        // Record executions & update ledger.
        let tradeDayOffset = BarGenerator.tradeDateOffset(dayOffset: dayOffset, minuteET: minuteET)
        var orderCosts: [String: OptionOrderCost] = [:]
        for (place, slice) in outcome.fillSlices.enumerated() {
            if slice.contract.kind == .option || slice.isComboLeg, orderCosts[slice.orderId] == nil {
                let slices = outcome.fillSlices[place...].filter { $0.orderId == slice.orderId }
                let order = outcome.updatedOrders.first { $0.id == slice.orderId }
                orderCosts[slice.orderId] = optionOrderCost(of: slices, order: order, atTick: effectiveQuoteTick, now: timestamp)
            }
            let execTimestamp = slice.auctionTimestamp.map { min($0, timestamp) } ?? timestamp
            let fillSession: SessionKind
            let sliceTradeDayOffset: Int
            if let auctionSession = slice.auctionSession {
                fillSession = auctionSession
                let execWall = EasternWallTime(date: execTimestamp)
                sliceTradeDayOffset = BarGenerator.tradeDateOffset(
                    dayOffset: execWall.calendarDate.mockDayOffset,
                    minuteET: execWall.minuteOfDay
                )
            } else if slice.contract.kind == .option {
                fillSession = BarGenerator.sessionSchedule(for: slice.contract).session(at: execTimestamp)
                sliceTradeDayOffset = tradeDayOffset
            } else {
                fillSession = session
                sliceTradeDayOffset = tradeDayOffset
            }
            if let exec = applyFillSliceToLedger(
                slice,
                timestamp: execTimestamp,
                session: fillSession,
                tradeDayOffset: sliceTradeDayOffset,
                orderCost: orderCosts[slice.orderId]
            ) {
                emitted.append(.executionRecorded(exec))
            }
        }

        for rejection in outcome.rejections {
            emitted.append(
                .orderRejected(
                    accountId: accountId,
                    orderId: rejection.order.id,
                    code: rejection.code,
                    reason: rejection.reason
                )
            )
        }

        for cancellation in outcome.cancellations {
            let cancelledOrder = cancellation.order
            let fullReason = cancelWordsByOrderId[cancelledOrder.id] ?? cancellation.reason
            emitted.append(
                .orderCancelled(
                    accountId: accountId,
                    orderId: cancelledOrder.id,
                    reason: fullReason,
                    timestamp: timestamp
                )
            )
        }

        if !outcome.updatedOrders.isEmpty {
            emitted.append(.ordersSnapshot(accountId: accountId, open: currentOpenOrdersList(), completed: completedOrderRecords))
        }
        emitted += refusalEvents(toldRefusals)

        return (outcome.totalOrderFillEvents, emitted)
    }

    /// What a filled option order or combination costs: margin and commission as its preview said them.
    private struct OptionOrderCost {
        var commissionPerContract = 0.65
        /// A sale of one contract pays the SEC as well. The preview of a combination leaves the cents of its sold legs out, so its fills do.
        var hasSaleFees = true
        /// The new initial margin, shared out over the contracts that were opened.
        var marginByKey: [String: Double] = [:]
    }

    private func closedUnits(held: Decimal, by signedQuantity: Int) -> Decimal {
        held != 0 && (held > 0) != (signedQuantity > 0) ? min(Decimal(abs(signedQuantity)), abs(held)) : 0
    }

    /// The part of its margin that a position gives back when `units` of it are closed.
    private func releasedMargin(of entry: SessionPositionEntry?, closing units: Decimal) -> SimulatedMargin {
        guard let entry, units > 0, entry.quantity != 0 else { return SimulatedMargin() }
        return units >= abs(entry.quantity) ? entry.margin : entry.margin * (Double(units) / Double(abs(entry.quantity)))
    }

    /// What a trade in shares does to the margin: what it closes gives its part back, what it opens is margined at `price`.
    private func stockMarginChange(_ contract: Contract, by signedQuantity: Int, price: Double) -> SimulatedMargin {
        let entry = holdingsByKey[SimulatedSubscriptionTracker.subscriptionKey(for: contract)]
        let closed = closedUnits(held: entry?.quantity ?? 0, by: signedQuantity)
        // As one share at the price of all that is opened: what is left of an order that also closes a part of a share is no whole number.
        let opened = TicketCalculator.stockInitialMarginChange(
            contract: contract, side: .buy, heldQuantity: 0, orderQuantity: 1, price: price * Double(Decimal(abs(signedQuantity)) - closed)
        )
        return SimulatedMargin(opening: opened) - releasedMargin(of: entry, closing: closed)
    }

    private func optionOrderCost(of slices: [SimulatedFillSlice], order: Order?, atTick tick: Int, now: Date) -> OptionOrderCost {
        var cost = OptionOrderCost()
        let total = order.map { order in
            order.isCombo
                ? order.comboLegs.reduce(0) { $0 + ($1.contract?.kind == .option ? $1.ratio * order.totalQuantity.wholeShares : 0) }
                : order.totalQuantity.wholeShares
        } ?? 0
        cost.hasSaleFees = order?.isCombo != true
        if total > 0 { cost.commissionPerContract = TicketCalculator.optionCommission(contracts: total).low / Double(total) }

        guard let order, let first = slices.first else { return cost }
        let combinations = order.comboLegs.first { $0.contract?.id == first.contract.id }.map { first.quantity / max(1, $0.ratio) }
        var opening = computeOptionStrategyBuyingPower(
            for: BrokerOrderRequest(
                accountId: accountId, clientId: order.clientId, contract: order.contract, comboLegs: order.comboLegs,
                side: order.side, orderType: order.orderType, quantity: combinations ?? first.quantity,
                limitPrice: order.limitPrice, cancelsWorkingOrderIds: [order.id]
            ),
            referencePrice: order.isCombo ? 0 : order.limitPrice ?? first.price,
            atTick: tick,
            now: now,
            overrides: priceOverrides
        )
        // Shares in a combination are booked as shares are; the options carry the rest.
        var shares: [(key: String, units: Int)] = []
        for slice in slices {
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: slice.contract)
            let signed = slice.side == .buy ? slice.quantity : -slice.quantity
            let held = holdingsByKey[key]?.quantity ?? 0
            if slice.contract.kind == .option {
                let opened = slice.quantity - closedUnits(held: held, by: signed).wholeShares
                if opened > 0 { shares.append((key, signed > 0 ? opened : -opened)) }
            } else {
                opening -= max(0, TicketCalculator.stockInitialMarginChange(
                    contract: slice.contract, side: slice.side, heldQuantity: held, orderQuantity: slice.quantity, price: slice.price
                ))
            }
        }
        // What is sold needs the margin; without a short leg it is what the long ones cost.
        let carrying = shares.contains { $0.units < 0 } ? shares.filter { $0.units < 0 } : shares
        let count = carrying.reduce(0) { $0 + abs($1.units) }
        for item in carrying { cost.marginByKey[item.key, default: 0] += KDMath.r2(opening * Double(abs(item.units)) / Double(count)) }
        return cost
    }

    private func applyFillSliceToLedger(
        _ slice: SimulatedFillSlice,
        timestamp: Date,
        session: SessionKind,
        tradeDayOffset: Int,
        orderCost: OptionOrderCost?
    ) -> OrderExecution? {
        let contract = slice.contract
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        let mult = contract.multiplier
        let signedQty = (slice.side == .buy) ? slice.quantity : -slice.quantity
        let isOption = (contract.kind == .option)
        let quote = log.isSilent ? nil : resolveQuote(for: contract, atTick: effectiveQuoteTick)
        log.write(.broker, "sim-matched", LogFields(contract: contract).with([
            "id": slice.orderId, "orderId": slice.ibOrderId, "side": slice.side, "quantity": slice.quantity, "price": slice.price,
            "bid": quote?.bid, "ask": quote?.ask, "last": quote?.last, "auction": slice.auctionSession?.rawValue, "at": timestamp
        ]))

        let existing = holdingsByKey[key]
        let prevQty = existing?.quantity ?? 0
        let prevAvg = existing?.averagePrice ?? 0.0

        let commission: Double
        let marginChange: SimulatedMargin
        if isOption {
            let own = (orderCost?.commissionPerContract ?? 0.65) * Double(slice.quantity)
            let sale = orderCost?.hasSaleFees == false ? 0 : OrderEstimates.optionSaleFees(
                contracts: slice.quantity, price: slice.price, multiplier: mult, side: slice.side
            )
            commission = KDMath.r2(own + sale)
            marginChange = SimulatedMargin(opening: orderCost?.marginByKey[key] ?? 0)
                - releasedMargin(of: existing, closing: closedUnits(held: prevQty, by: signedQty))
        } else {
            commission = OrderEstimates.stockCommission(shares: slice.quantity, price: slice.price, side: slice.side).low
            marginChange = stockMarginChange(contract, by: signedQty, price: slice.price)
        }

        let closedUnits = closedUnits(held: prevQty, by: signedQty)
        let realized: Double?
        if closedUnits > 0 {
            let dir: Double = (prevQty > 0) ? 1.0 : -1.0
            let closeCommission: Double = (closedUnits == Decimal(slice.quantity))
                ? commission
                : (commission * Double(closedUnits) / Double(slice.quantity))
            realized = KDMath.r2((slice.price - prevAvg) * Double(closedUnits) * Double(mult) * dir - closeCommission)
        } else {
            realized = nil
        }

        let updatedBasis = Position.averagePriceAfterFill(
            previousQuantity: prevQty,
            previousAveragePrice: prevAvg,
            fillSide: slice.side,
            fillQuantity: Decimal(slice.quantity),
            fillPrice: slice.price,
            commission: commission,
            multiplier: mult
        )
        let newQty = updatedBasis.quantity
        let newAvg = updatedBasis.averagePrice

        if var entry = existing {
            entry.quantity = newQty
            entry.averagePrice = newAvg
            entry.deltaUnitsToday += signedQty
            entry.deltaCostToday = KDMath.rd(entry.deltaCostToday + Double(signedQty) * slice.price, 6)
            entry.sessionRealizedPnL = KDMath.r2(entry.sessionRealizedPnL + (realized ?? 0.0))
            entry.wasTouchedThisSession = true
            entry.margin = entry.margin + marginChange
            holdingsByKey[key] = entry
        } else {
            let posId = isOption ? contract.id : contract.symbol
            holdingsByKey[key] = SessionPositionEntry(
                id: posId,
                contract: contract,
                seedCanonicalDayPnL: nil,
                seedCanonicalMark: nil,
                seedPreviousClose: nil,
                seedInitialRealized: nil,
                isCanonicalHeldTSLAPut: false,
                quantity: newQty,
                averagePrice: newAvg,
                deltaUnitsToday: signedQty,
                deltaCostToday: KDMath.rd(Double(signedQty) * slice.price, 6),
                sessionRealizedPnL: realized ?? 0.0,
                wasTouchedThisSession: true,
                margin: marginChange
            )
            holdingKeyOrder.append(key)
        }
        countDayTrade(key: key, closed: closedUnits, opened: Decimal(slice.quantity) - closedUnits)

        sessionCashDelta = KDMath.r2(sessionCashDelta - Double(signedQty * mult) * slice.price - commission)
        sessionRealizedTotal = KDMath.r2(sessionRealizedTotal + (realized ?? 0.0))
        sessionFillCount += 1

        let execId = allocateRecordId(prefix: "x")
        guard let execution = try? OrderExecution(
            id: execId,
            execId: "exec-\(execId)",
            orderId: slice.ibOrderId,
            clientId: slice.clientId,
            accountId: accountId,
            contract: contract,
            side: slice.side,
            quantity: Decimal(slice.quantity),
            price: slice.price,
            venue: slice.venue,
            timestamp: timestamp,
            session: session.rawValue,
            tradeDayOffset: tradeDayOffset,
            commission: commission,
            realizedPnL: realized
        ) else {
            return nil
        }
        sessionExecutionsNewestFirst.insert(execution, at: 0)
        return execution
    }

    /// A day trade opens and closes the same contract on one day; closing in several parts what was opened once is one.
    private func countDayTrade(key: String, closed: Decimal, opened: Decimal) {
        guard var entry = holdingsByKey[key] else { return }
        if closed > 0, entry.hasOpenedToday {
            sessionDayTradeCount += 1
            entry.hasOpenedToday = false
        }
        if opened > 0 { entry.hasOpenedToday = true }
        holdingsByKey[key] = entry
    }

    private func applyUnderlyingPositionAdjustment(
        contract: Contract,
        signedQuantity: Int,
        fillPrice: Double
    ) {
        guard signedQuantity != 0 else { return }
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        let prevQty = holdingsByKey[key]?.quantity ?? 0
        let prevAvg = holdingsByKey[key]?.averagePrice ?? 0.0
        let side: OrderSide = (signedQuantity > 0) ? .buy : .sell
        let absShares = abs(signedQuantity)

        let marginChange = stockMarginChange(contract, by: signedQuantity, price: max(0.01, fillPrice))

        let closedUnits: Decimal
        if prevQty != 0 && ((prevQty > 0) != (signedQuantity > 0)) {
            closedUnits = min(Decimal(absShares), abs(prevQty))
        } else {
            closedUnits = 0
        }
        let realized: Double
        if closedUnits > 0 {
            let dir: Double = (prevQty > 0) ? 1.0 : -1.0
            realized = KDMath.r2((fillPrice - prevAvg) * Double(closedUnits) * Double(contract.multiplier) * dir)
            sessionRealizedTotal = KDMath.r2(sessionRealizedTotal + realized)
        } else {
            realized = 0.0
        }

        let storedFillCost = max(0.01, fillPrice)
        let updatedBasis = Position.averagePriceAfterFill(
            previousQuantity: prevQty,
            previousAveragePrice: prevAvg,
            fillSide: side,
            fillQuantity: Decimal(absShares),
            fillPrice: storedFillCost,
            commission: 0.0,
            multiplier: contract.multiplier
        )
        let newQty = updatedBasis.quantity
        let newAvg = updatedBasis.averagePrice

        if var entry = holdingsByKey[key] {
            entry.quantity = newQty
            entry.averagePrice = newAvg
            entry.deltaUnitsToday += signedQuantity
            entry.deltaCostToday = KDMath.rd(entry.deltaCostToday + Double(signedQuantity) * fillPrice, 6)
            entry.sessionRealizedPnL = KDMath.r2(entry.sessionRealizedPnL + realized)
            entry.wasTouchedThisSession = true
            entry.margin = entry.margin + marginChange
            holdingsByKey[key] = entry
        } else {
            holdingsByKey[key] = SessionPositionEntry(
                id: contract.symbol,
                contract: contract,
                seedCanonicalDayPnL: nil,
                seedCanonicalMark: nil,
                seedPreviousClose: nil,
                seedInitialRealized: nil,
                isCanonicalHeldTSLAPut: false,
                quantity: newQty,
                averagePrice: newAvg,
                deltaUnitsToday: signedQuantity,
                deltaCostToday: KDMath.rd(Double(signedQuantity) * fillPrice, 6),
                sessionRealizedPnL: realized,
                wasTouchedThisSession: true,
                margin: marginChange
            )
            holdingKeyOrder.append(key)
        }
    }

    // MARK: - Private Account, Positions, Preview, and Quote Builders

    private var activeClientOverrides: [String: Double] {
        isConnectionUp ? priceOverrides : (outageFrozenOverrides ?? priceOverrides)
    }

    private static func resolveUnderlyingSpotStatic(
        symbol: String,
        atTick tick: Int,
        clientOverrides: [String: Double],
        timestamp: Date
    ) -> Double {
        if let stockContract = CanonicalMarket.contract(for: symbol) {
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: stockContract)
            if let overridePx = clientOverrides[key] {
                return overridePx
            }
            if let q = resolveQuoteStatic(for: stockContract, atTick: tick, overrides: clientOverrides, timestamp: timestamp),
               let last = q.last {
                return last
            }
        }
        return BarGenerator.lastPrice(symbol: symbol, tick: tick)
            ?? CanonicalMarket.rawInstrumentSpec(for: symbol)?.last
            ?? 100.0
    }

    private static func evaluateHoldingEntryStatic(
        _ entry: SessionPositionEntry,
        key: String,
        atTick tick: Int,
        clientOverrides: [String: Double],
        timestamp: Date
    ) -> (markPrice: Double, quote: Quote?, greeks: OptionGreeks?, dayPnL: Double) {
        let mult = entry.contract.multiplier
        let underlyingLast = resolveUnderlyingSpotStatic(
            symbol: entry.contract.symbol,
            atTick: tick,
            clientOverrides: clientOverrides,
            timestamp: timestamp
        )
        let quote = resolveQuoteStatic(
            for: entry.contract,
            atTick: tick,
            overrides: clientOverrides,
            timestamp: timestamp
        )

        let markPrice: Double
        let greeks: OptionGreeks?
        if entry.isCanonicalHeldTSLAPut && clientOverrides[key] == nil {
            let tslaStockKey = CanonicalMarket.contract(for: "TSLA")?.id ?? "stock:TSLA"
            let hasUnderlyingOverride = clientOverrides[tslaStockKey] != nil
            let wall = EasternWallTime(date: timestamp)
            let isCanonicalTradeDay = (wall.calendarDate == .canonicalMockToday)
            if isCanonicalTradeDay {
                markPrice = (tick == 0 && !hasUnderlyingOverride && wall.minuteOfDay == BarGenerator.canonicalNowMinuteET)
                    ? (entry.seedCanonicalMark ?? ChainAndBookGenerator.heldOptionCanonicalMark)
                    : ChainAndBookGenerator.heldOptionLiveMark(spot: underlyingLast)
                greeks = OptionGreeks(
                    impliedVolatility: KDMath.rd(ChainAndBookGenerator.heldOptionSolvedIV, 4),
                    delta: ChainAndBookGenerator.heldOptionDelta,
                    gamma: ChainAndBookGenerator.heldOptionGamma,
                    theta: ChainAndBookGenerator.heldOptionTheta,
                    vega: ChainAndBookGenerator.heldOptionVega,
                    optionPrice: markPrice,
                    underlyingPrice: underlyingLast
                )
            } else {
                markPrice = quote?.markPrice ?? quote?.midpoint ?? quote?.last ?? ChainAndBookGenerator.heldOptionLiveMark(spot: underlyingLast)
                greeks = quote?.greeks ?? OptionGreeks(
                    impliedVolatility: KDMath.rd(ChainAndBookGenerator.heldOptionSolvedIV, 4),
                    delta: ChainAndBookGenerator.heldOptionDelta,
                    gamma: ChainAndBookGenerator.heldOptionGamma,
                    theta: ChainAndBookGenerator.heldOptionTheta,
                    vega: ChainAndBookGenerator.heldOptionVega,
                    optionPrice: markPrice,
                    underlyingPrice: underlyingLast
                )
            }
        } else if entry.contract.kind == .option {
            markPrice = quote?.markPrice ?? quote?.midpoint ?? quote?.last ?? entry.averagePrice
            greeks = quote?.greeks
        } else {
            markPrice = quote?.last ?? underlyingLast
            greeks = nil
        }

        let baseSeedPnL: Double
        if let seedDay = entry.seedCanonicalDayPnL, let seedMark = entry.seedCanonicalMark {
            let origQty = entry.quantity - Decimal(entry.deltaUnitsToday)
            baseSeedPnL = seedDay + Double(origQty) * Double(mult) * (markPrice - seedMark)
        } else {
            baseSeedPnL = 0.0
        }
        let intradayFillPnL = Double(mult) * (Double(entry.deltaUnitsToday) * markPrice - entry.deltaCostToday)
        let dayPnL = KDMath.r2(baseSeedPnL + intradayFillPnL)
        return (markPrice, quote, greeks, dayPnL)
    }

    private func evaluateHoldingEntry(
        _ entry: SessionPositionEntry,
        key: String,
        atTick tick: Int,
        clientOverrides: [String: Double]
    ) -> (markPrice: Double, quote: Quote?, greeks: OptionGreeks?, dayPnL: Double) {
        Self.evaluateHoldingEntryStatic(
            entry,
            key: key,
            atTick: tick,
            clientOverrides: clientOverrides,
            timestamp: currentSimulationTimestamp(forTick: tick)
        )
    }

    private static func buildPositionsStatic(
        holdingKeyOrder: [String],
        holdingsByKey: [String: SessionPositionEntry],
        accountId: AccountNumber,
        atTick tick: Int,
        clientOverrides: [String: Double],
        timestamp: Date
    ) -> [Position] {
        var result: [Position] = []
        result.reserveCapacity(holdingKeyOrder.count)
        for key in holdingKeyOrder {
            guard let entry = holdingsByKey[key], entry.quantity != 0 else { continue }
            let evaluated = evaluateHoldingEntryStatic(
                entry,
                key: key,
                atTick: tick,
                clientOverrides: clientOverrides,
                timestamp: timestamp
            )
            let mult = entry.contract.multiplier
            let unrealized = KDMath.r2((evaluated.markPrice - entry.averagePrice) * Double(entry.quantity) * Double(mult))

            let realizedToday: Double?
            if entry.seedInitialRealized != nil || abs(entry.sessionRealizedPnL) > 1e-9 {
                realizedToday = KDMath.r2((entry.seedInitialRealized ?? 0.0) + entry.sessionRealizedPnL)
            } else {
                realizedToday = nil
            }

            if let pos = try? Position(
                id: entry.id,
                accountId: accountId,
                contract: entry.contract,
                quantity: entry.quantity,
                averagePrice: entry.averagePrice,
                marketPrice: evaluated.markPrice,
                previousClose: entry.seedPreviousClose ?? evaluated.quote?.previousClose,
                dayPnL: evaluated.dayPnL,
                unrealizedPnL: unrealized,
                realizedPnL: realizedToday,
                greeks: evaluated.greeks
            ) {
                result.append(pos)
            }
        }
        return result
    }

    private func buildPositions(atTick tick: Int) -> [Position] {
        Self.buildPositionsStatic(
            holdingKeyOrder: holdingKeyOrder,
            holdingsByKey: holdingsByKey,
            accountId: accountId,
            atTick: tick,
            clientOverrides: activeClientOverrides,
            timestamp: currentSimulationTimestamp(forTick: tick)
        )
    }

    private static func buildAccountFiguresStatic(
        accountId: AccountNumber,
        accountMode: AccountMode,
        atTick tick: Int,
        positions: [Position],
        holdingKeyOrder: [String],
        holdingsByKey: [String: SessionPositionEntry],
        clientOverrides: [String: Double],
        timestamp: Date,
        asOf: Date,
        sessionFillCount: Int,
        sessionCashDelta: Double,
        sessionRealizedTotal: Double,
        sessionDayTradeCount: Int
    ) -> AccountFigures {
        let base = SimulatedAccountBook.openingFigures(of: accountId, tick: tick)

        // Include open positions plus closed (`quantity == 0`) session/seed entries so closing a winning or losing position never erases its today P&L (`core.js` line 712).
        let openDaySum = positions.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) }
        let closedDaySum: Double
        if sessionFillCount == 0 {
            closedDaySum = 0.0
        } else {
            closedDaySum = holdingKeyOrder.reduce(0.0) { sum, key in
                guard let entry = holdingsByKey[key], entry.quantity == 0 else { return sum }
                return sum + evaluateHoldingEntryStatic(
                    entry,
                    key: key,
                    atTick: tick,
                    clientOverrides: clientOverrides,
                    timestamp: timestamp
                ).dayPnL
            }
        }
        let liveDayPnL = KDMath.r2(openDaySum + closedDaySum)
        let liveUnrealized = KDMath.r2(positions.reduce(0.0) { $0 + ($1.unrealizedPnL ?? 0.0) })

        if sessionFillCount == 0, asOf == CanonicalMarket.accountAsOfTimestamp {
            if accountId == base.accountId
                && accountMode == base.mode
                && liveDayPnL == base.dayPnL
                && liveUnrealized == base.unrealizedPnL {
                return base
            }
            if let adjusted = try? AccountFigures(
                accountId: accountId,
                mode: accountMode,
                currency: "USD",
                netLiquidation: base.netLiquidation,
                dayPnL: liveDayPnL,
                unrealizedPnL: liveUnrealized,
                realizedPnL: base.realizedPnL,
                excessLiquidity: base.excessLiquidity,
                buyingPower: base.buyingPower,
                initialMargin: base.initialMargin,
                maintenanceMargin: base.maintenanceMargin,
                cash: base.cash,
                stockMarketValue: base.stockMarketValue,
                optionMarketValue: base.optionMarketValue,
                equityWithLoan: base.equityWithLoan,
                availableFunds: base.availableFunds,
                leverage: base.leverage,
                accruedDividends: base.accruedDividends,
                accruedInterest: base.accruedInterest,
                sma: base.sma,
                cushion: base.cushion,
                dayTradesRemaining: base.dayTradesRemaining,
                dayTradesRemainingWindow: base.dayTradesRemainingWindow,
                asOfLabel: base.asOfLabel,
                asOfMinuteET: base.asOfMinuteET,
                asOfTimestamp: base.asOfTimestamp,
                lookAhead: base.lookAhead,
                postExpiration: base.postExpiration
            ) {
                return adjusted
            }
            return base
        }

        let stockMV = KDMath.r2(
            positions.reduce(0.0) { sum, p in
                p.contract.kind == .option ? sum : (sum + (p.marketValue ?? 0.0))
            }
        )
        let optionMV = KDMath.r2(
            positions.reduce(0.0) { sum, p in
                p.contract.kind == .option ? (sum + (p.marketValue ?? 0.0)) : sum
            }
        )
        let cash = KDMath.r2(base.cash + sessionCashDelta)
        let ewl = KDMath.r2(cash + stockMV + optionMV)
        let netLiq = KDMath.r2(ewl + base.accruedDividends + base.accruedInterest)
        let held = holdingKeyOrder.compactMap { holdingsByKey[$0] }.filter { $0.quantity != 0 }
        let initMargin = KDMath.r2(held.reduce(0) { $0 + $1.margin.initial })
        let maintMargin = KDMath.r2(held.reduce(0) { $0 + $1.margin.maintenance })
        let excessLiq = KDMath.r2(ewl - maintMargin)
        let availFunds = KDMath.r2(ewl - initMargin)
        let buyingPower = KDMath.r2(max(0.0, 4.0 * availFunds))
        let realized = KDMath.r2(base.realizedPnL + sessionRealizedTotal)
        let leverage = netLiq > 0 ? KDMath.r2((abs(stockMV) + abs(optionMV)) / netLiq) : 0.0
        let cushion = AccountProjection.computeCushion(excessLiquidity: excessLiq, netLiquidation: netLiq)

        // At the next change the margins grow by the same part as at the start; what expires next gives its margin back.
        let lookAhead = base.lookAhead.map { start in
            let nextInit = start.initialMargin.map { KDMath.r2(initMargin * $0 / base.initialMargin) }
            let nextMaint = start.maintenanceMargin.map { KDMath.r2(maintMargin * $0 / base.maintenanceMargin) }
            return MarginLookAhead(
                atLabel: start.atLabel,
                atMinute: start.atMinute,
                initialMargin: nextInit,
                maintenanceMargin: nextMaint,
                excessLiquidity: nextMaint.map { KDMath.r2(netLiq - $0) },
                availableFunds: nextInit.map { KDMath.r2(ewl - $0) }
            )
        }
        let nextExpiry = held.compactMap { $0.contract.option.flatMap { TradeDate(yyyymmdd: $0.expiry) } }.min()
        let postExpiration = nextExpiry.map { expiry in
            let given = held.filter { $0.contract.option?.expiry == expiry.yyyymmdd }.reduce(0) { $0 + $1.margin.initial }
            let margin = KDMath.r2(initMargin - given)
            return PostExpirationOutlook(
                expiryLabel: expiry.shortLabel,
                expiryDate: expiry,
                margin: margin,
                excessLiquidity: KDMath.r2(netLiq - margin)
            )
        }
        let asOfMinute = EasternWallTime(date: asOf).minuteOfDay

        if let updated = try? AccountFigures(
            accountId: accountId,
            mode: accountMode,
            currency: "USD",
            netLiquidation: netLiq,
            dayPnL: liveDayPnL,
            unrealizedPnL: liveUnrealized,
            realizedPnL: realized,
            excessLiquidity: excessLiq,
            buyingPower: buyingPower,
            initialMargin: initMargin,
            maintenanceMargin: maintMargin,
            cash: cash,
            stockMarketValue: stockMV,
            optionMarketValue: optionMV,
            equityWithLoan: ewl,
            availableFunds: availFunds,
            leverage: leverage,
            accruedDividends: base.accruedDividends,
            accruedInterest: base.accruedInterest,
            sma: base.sma,
            cushion: cushion,
            dayTradesRemaining: max(0, base.dayTradesRemaining - sessionDayTradeCount),
            dayTradesRemainingWindow: base.dayTradesRemainingWindow.map { max(0, $0 - sessionDayTradeCount) },
            asOfLabel: KeelFormat.timeOfDay(minute: asOfMinute),
            asOfMinuteET: asOfMinute,
            asOfTimestamp: asOf,
            lookAhead: lookAhead,
            postExpiration: postExpiration
        ) {
            return updated
        }
        return base
    }

    /// The time of the newest regular update at `now`: IB sends the figures about every three minutes.
    private static func accountUpdateTime(at now: Date) -> Date {
        let start = CanonicalMarket.accountAsOfTimestamp
        return start.addingTimeInterval((now.timeIntervalSince(start) / 180).rounded(.down) * 180)
    }

    /// The profit and loss is live. Everything else is as IB sent it last: with the regular update, or after a fill.
    private func buildAccountFigures(atTick tick: Int, positions: [Position]) -> AccountFigures {
        let now = currentSimulationTimestamp(forTick: tick)
        let update = Self.accountUpdateTime(at: now)
        let isAfterFill = sessionFillCount != (accountStanding?.fillCount ?? 0)
        let sentAt = accountStanding?.figures.asOfTimestamp
        let isStanding = !isAfterFill && sentAt.map { $0 >= update && $0 <= now } == true
        let current = Self.buildAccountFiguresStatic(
            accountId: accountId,
            accountMode: accountMode,
            atTick: tick,
            positions: positions,
            holdingKeyOrder: holdingKeyOrder,
            holdingsByKey: holdingsByKey,
            clientOverrides: activeClientOverrides,
            timestamp: now,
            asOf: isAfterFill ? now : update,
            sessionFillCount: sessionFillCount,
            sessionCashDelta: sessionCashDelta,
            sessionRealizedTotal: sessionRealizedTotal,
            sessionDayTradeCount: sessionDayTradeCount
        )
        if isStanding, let standing = accountStanding {
            return standing.figures.withLive(dayPnL: current.dayPnL, unrealizedPnL: current.unrealizedPnL)
        }
        accountStanding = (current, sessionFillCount)
        return current
    }

    private func computeWhatIfPreview(for request: BrokerOrderRequest) -> OrderWhatIfPreview {
        let tick = effectiveQuoteTick
        let now = currentSimulationTimestamp(forTick: tick)
        let pos = buildPositions(atTick: tick)
        let acct = buildAccountFigures(atTick: tick, positions: pos)
        let overridesSnapshot = priceOverrides

        let px = SimulatedOrderMatcher.previewReferencePrice(for: request) { contract in
            Self.resolveQuoteStatic(for: contract, atTick: tick, overrides: overridesSnapshot, timestamp: now)
        }

        let imBefore = acct.initialMargin
        let mmBefore = acct.maintenanceMargin
        let ewlBefore = acct.equityWithLoan

        let di: Double
        let dm: Double
        let commMin: Double
        let commMax: Double
        var suggestedSize: Double?

        if !request.comboLegs.isEmpty {
            let optContracts = request.comboLegs.reduce(0) { sum, leg in
                sum + (leg.contract?.kind == .stock ? 0 : leg.ratio * request.quantity)
            }
            let stkShares = request.comboLegs.reduce(0) { sum, leg in
                sum + (leg.contract?.kind == .stock ? leg.ratio * request.quantity : 0)
            }
            let spot = resolveUnderlyingSpot(symbol: request.contract.symbol, atTick: tick)
            let stkMin = stkShares > 0 ? TicketCalculator.stockTieredCommission(shares: stkShares, price: spot) : 0.0
            let stkMax = stkShares > 0 ? KDMath.r2(stkMin + Double(stkShares) * 0.003) : 0.0
            let optCommission = TicketCalculator.optionCommission(contracts: optContracts)
            commMin = KDMath.r2(optCommission.low + stkMin)
            commMax = KDMath.r2(optCommission.high + stkMax)
            (di, dm) = optionMarginChange(
                for: request,
                referencePrice: px,
                atTick: tick,
                now: now,
                overrides: overridesSnapshot
            ).rounded
        } else if request.contract.kind == .option {
            let cost = OrderEstimates.optionCommission(
                contracts: request.quantity, price: px, multiplier: request.contract.multiplier, side: request.side
            )
            (commMin, commMax) = (cost.low, cost.high)
            (di, dm) = optionMarginChange(
                for: request,
                referencePrice: px,
                atTick: tick,
                now: now,
                overrides: overridesSnapshot
            ).rounded
        } else {
            (di, dm) = stockMarginChange(
                request.contract, by: request.side == .buy ? request.quantity : -request.quantity, price: px
            ).rounded
            let cost = OrderEstimates.stockCommission(shares: request.quantity, price: px, side: request.side)
            (commMin, commMax) = (cost.low, cost.high)

            // Large order suggested size (`review.js` lines 112–113: `> 25%` of `netLiq`).
            let notional = Double(request.quantity) * px
            if px > 0, notional > acct.netLiquidation * 0.25 {
                let capShares = max(1.0, floor((acct.netLiquidation * 0.25) / px))
                if capShares < Double(request.quantity) {
                    suggestedSize = capShares
                }
            }
        }

        let imAfter = KDMath.r2(imBefore + di)
        let mmAfter = KDMath.r2(mmBefore + dm)
        let ewlChange = KDMath.r2(-commMax)
        let ewlAfter = KDMath.r2(ewlBefore - commMax)

        let warningText: String? = (imAfter > ewlBefore)
            ? "Initial margin would exceed equity with loan: IBKR would reject this order."
            : nil

        // Extended-hours OutsideRTH preview figures (`review.js` line 35: `initMarginBefore + initMarginChange * 1.5`).
        let includeOutsideRth = (request.tradingHours == .extended && request.contract.kind != .option && request.comboLegs.isEmpty)
        let imOutChange = includeOutsideRth ? KDMath.r2(di * 1.5) : nil
        let imOutAfter = imOutChange.map { KDMath.r2(imBefore + $0) }
        let mmOutChange = includeOutsideRth ? KDMath.r2(dm * 1.5) : nil
        let mmOutAfter = mmOutChange.map { KDMath.r2(mmBefore + $0) }

        return OrderWhatIfPreview(
            initMarginBefore: imBefore,
            initMarginChange: di,
            initMarginAfter: imAfter,
            maintMarginBefore: mmBefore,
            maintMarginChange: dm,
            maintMarginAfter: mmAfter,
            equityWithLoanBefore: ewlBefore,
            equityWithLoanChange: ewlChange,
            equityWithLoanAfter: ewlAfter,
            initMarginBeforeOutsideRth: includeOutsideRth ? imBefore : nil,
            initMarginChangeOutsideRth: imOutChange,
            initMarginAfterOutsideRth: imOutAfter,
            maintMarginBeforeOutsideRth: includeOutsideRth ? mmBefore : nil,
            maintMarginChangeOutsideRth: mmOutChange,
            maintMarginAfterOutsideRth: mmOutAfter,
            equityWithLoanBeforeOutsideRth: includeOutsideRth ? ewlBefore : nil,
            equityWithLoanChangeOutsideRth: includeOutsideRth ? ewlChange : nil,
            equityWithLoanAfterOutsideRth: includeOutsideRth ? ewlAfter : nil,
            commission: commMin,
            commissionMin: commMin,
            commissionMax: commMax,
            suggestedSize: suggestedSize,
            warningText: warningText,
            rejectReason: nil
        )
    }

    private func resolveQuote(for contract: Contract, atTick tick: Int) -> Quote? {
        let now = currentSimulationTimestamp(forTick: tick)
        guard let quote = Self.resolveQuoteStatic(
            for: contract,
            atTick: tick,
            overrides: activeClientOverrides,
            timestamp: now
        ) else { return nil }
        guard contract.kind != .option, let range = liveTape.regularRange(of: contract, through: tick, price: {
            Self.tradedPrice(of: contract, atTick: $0, time: $1, overrides: $2)
        }) else { return quote }
        return quote.reaching(range)
    }

    private func resolveUnderlyingSpot(symbol: String, atTick tick: Int) -> Double {
        let clientOverrides = activeClientOverrides
        if let stockContract = CanonicalMarket.contract(for: symbol) {
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: stockContract)
            if let overridePx = clientOverrides[key] {
                return overridePx
            }
        }
        return BarGenerator.lastPrice(symbol: symbol, tick: tick)
            ?? CanonicalMarket.rawInstrumentSpec(for: symbol)?.last
            ?? 100.0
    }

    private static func resolveQuoteStatic(
        for contract: Contract,
        atTick tick: Int,
        overrides: [String: Double],
        timestamp: Date? = nil
    ) -> Quote? {
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)

        if contract.kind == .option, let opt = contract.option {
            let optSchedule = BarGenerator.sessionSchedule(for: contract)
            let effectiveTimestamp = timestamp ?? BarGenerator.easternTimestamp(
                dayOffset: 0,
                minuteET: BarGenerator.canonicalNowMinuteET,
                second: Int(KDMath.jsRound(Double(max(0, tick)) * 1.5))
            )
            let optSession = optSchedule.session(at: effectiveTimestamp)
            let isOptionMarketOpen = (optSession != .closed)
            let underlyingKey = CanonicalMarket.contract(for: contract.symbol)
                .map(SimulatedSubscriptionTracker.subscriptionKey(for:)) ?? "STK:\(contract.symbol)"
            let underlyingOverride = overrides[underlyingKey]

            if let directOptPx = overrides[key] {
                let inc = SimulatedOrderMatcher.priceIncrement(for: contract, at: directOptPx)
                let bid: Double? = isOptionMarketOpen ? max(0.01, KDMath.r2(directOptPx - inc)) : nil
                let ask: Double? = isOptionMarketOpen ? KDMath.r2(directOptPx + inc) : nil
                let spot = underlyingOverride
                    ?? BarGenerator.lastPrice(symbol: contract.symbol, tick: tick)
                    ?? 100.0
                let model = try? ChainAndBookGenerator.calculateOptionModel(
                    contract: contract,
                    optionPrice: directOptPx,
                    impliedVol: nil,
                    spot: spot
                )
                let feed = CanonicalMarket.rawInstrumentSpec(for: contract.symbol)?.feedKind ?? .live
                return Quote(
                    symbol: contract.symbol,
                    last: directOptPx,
                    bid: bid,
                    ask: ask,
                    bidSize: isOptionMarketOpen ? 10 : 0,
                    askSize: isOptionMarketOpen ? 10 : 0,
                    markPrice: directOptPx,
                    optionImpliedVolatility: model?.impliedVolatility,
                    greeks: model?.greeks,
                    feedKind: feed,
                    lastTradeTimestamp: effectiveTimestamp
                )
            }

            if let spotOverride = underlyingOverride,
               let model = try? ChainAndBookGenerator.calculateOptionModel(
                contract: contract,
                optionPrice: nil,
                impliedVol: nil,
                spot: spotOverride
               ) {
                let mid = max(0.01, KDMath.r2(model.optionPrice ?? 0.05))
                let sp = KDMath.clamp(KDMath.r2(mid * 0.02), 0.01, 0.30)
                let bidVal = max(0.01, KDMath.r2(mid - sp / 2.0))
                let askVal = max(KDMath.r2(bidVal + 0.01), KDMath.r2(mid + sp / 2.0))
                let feed = CanonicalMarket.rawInstrumentSpec(for: contract.symbol)?.feedKind ?? .live
                return Quote(
                    symbol: contract.symbol,
                    last: mid,
                    bid: isOptionMarketOpen ? bidVal : nil,
                    ask: isOptionMarketOpen ? askVal : nil,
                    bidSize: isOptionMarketOpen ? 10 : 0,
                    askSize: isOptionMarketOpen ? 10 : 0,
                    markPrice: mid,
                    optionImpliedVolatility: model.impliedVolatility,
                    greeks: model.greeks,
                    feedKind: feed,
                    lastTradeTimestamp: effectiveTimestamp
                )
            }

            if let chainQuote = ChainAndBookGenerator.optionQuote(
                underlying: contract.symbol,
                expiryId: opt.expiry,
                strike: opt.strike,
                right: opt.right,
                tick: tick,
                at: timestamp,
                schedule: optSchedule
            ) {
                return chainQuote
            }

            let spot = BarGenerator.lastPrice(symbol: contract.symbol, tick: tick) ?? 100.0
            if let fallbackModel = try? ChainAndBookGenerator.calculateOptionModel(
                contract: contract,
                optionPrice: nil,
                impliedVol: nil,
                spot: spot
            ) {
                let mid = max(0.01, KDMath.r2(fallbackModel.optionPrice ?? 0.05))
                let sp = KDMath.clamp(KDMath.r2(mid * 0.02), 0.01, 0.30)
                let bidVal = max(0.01, KDMath.r2(mid - sp / 2.0))
                let askVal = max(KDMath.r2(bidVal + 0.01), KDMath.r2(mid + sp / 2.0))
                let feed = CanonicalMarket.rawInstrumentSpec(for: contract.symbol)?.feedKind ?? .live
                return Quote(
                    symbol: contract.symbol,
                    last: mid,
                    bid: isOptionMarketOpen ? bidVal : nil,
                    ask: isOptionMarketOpen ? askVal : nil,
                    bidSize: isOptionMarketOpen ? 10 : 0,
                    askSize: isOptionMarketOpen ? 10 : 0,
                    markPrice: mid,
                    optionImpliedVolatility: fallbackModel.impliedVolatility,
                    greeks: fallbackModel.greeks,
                    feedKind: feed,
                    lastTradeTimestamp: effectiveTimestamp
                )
            }
            return nil
        }

        guard let base = BarGenerator.quote(symbol: contract.symbol, tick: tick) else {
            return nil
        }

        if let timestamp {
            let wall = EasternWallTime(date: timestamp)
            let d = wall.calendarDate.mockDayOffset
            let m = wall.minuteOfDay
            let equitySession = BarGenerator.session(of: contract, dayOffset: d, minuteET: m)

            if contract.kind == .index && equitySession != .regular && overrides[key] == nil {
                let closeDay = (BarGenerator.isTradingDay(dayOffset: d) && m >= 570)
                    ? d
                    : BarGenerator.previousTradingDay(before: d)
                let closeMin = BarGenerator.closeMinuteET(dayOffset: closeDay)
                let frozenClose = BarGenerator.price(symbol: contract.symbol, dayOffset: closeDay, minuteET: closeMin)
                    ?? base.last
                return Quote(
                    symbol: base.symbol,
                    last: frozenClose,
                    lastSize: 0,
                    bid: nil,
                    ask: nil,
                    bidSize: 0,
                    askSize: 0,
                    open: base.open,
                    high: base.high,
                    low: base.low,
                    previousClose: base.previousClose,
                    regularClose: frozenClose,
                    markPrice: frozenClose,
                    vwap: base.vwap,
                    volume: 0,
                    averageVolume: base.averageVolume,
                    week52High: base.week52High,
                    week52Low: base.week52Low,
                    historicalVolatility: base.historicalVolatility,
                    optionImpliedVolatility: base.optionImpliedVolatility,
                    isHalted: base.isHalted,
                    tickDirection: 0,
                    feedKind: base.feedKind,
                    lastTradeTimestamp: BarGenerator.easternTimestamp(dayOffset: closeDay, minuteET: closeMin)
                )
            }

            if contract.kind != .index && equitySession == .closed {
                let frozenPx = overrides[key]
                    .map { SimulatedOrderMatcher.snapPrice(for: contract, rawPrice: $0) }
                    ?? BarGenerator.price(symbol: contract.symbol, dayOffset: d, minuteET: m)
                    ?? base.last
                return Quote(
                    symbol: base.symbol,
                    last: frozenPx,
                    lastSize: 0,
                    bid: nil,
                    ask: nil,
                    bidSize: 0,
                    askSize: 0,
                    open: base.open,
                    high: base.high,
                    low: base.low,
                    previousClose: base.previousClose,
                    regularClose: base.regularClose,
                    markPrice: frozenPx,
                    vwap: base.vwap,
                    volume: base.volume,
                    averageVolume: base.averageVolume,
                    week52High: base.week52High,
                    week52Low: base.week52Low,
                    historicalVolatility: base.historicalVolatility,
                    optionImpliedVolatility: base.optionImpliedVolatility,
                    shortableShares: base.shortableShares,
                    shortableLevel: base.shortableLevel,
                    borrowFeeRate: base.borrowFeeRate,
                    indicativeNAV: base.indicativeNAV,
                    isHalted: base.isHalted,
                    tickDirection: 0,
                    feedKind: base.feedKind,
                    lastTradeTimestamp: base.lastTradeTimestamp,
                    optionVolumeToday: base.optionVolumeToday,
                    optionVolumeAverage: base.optionVolumeAverage
                ).with(base.extras)
            }
        }

        if contract.kind != .index, timestamp.map(isWeekend) == true {
            let price = overrides[key].map { SimulatedOrderMatcher.snapPrice(for: contract, rawPrice: $0) }
            return SimulatedWeekend.quote(of: contract, tick: tick, price: price)
        }

        guard let rawOverridePx = overrides[key] else {
            return base
        }
        let overridePx = SimulatedOrderMatcher.snapPrice(for: contract, rawPrice: rawOverridePx)
        let inc = contract.minTick > 0 ? contract.minTick : 0.01
        let bid = contract.kind == .index ? overridePx : max(0.01, KDMath.r2(overridePx - inc))
        let ask = contract.kind == .index ? overridePx : KDMath.r2(overridePx + inc)
        return Quote(
            symbol: base.symbol,
            last: overridePx,
            lastSize: base.lastSize,
            bid: bid,
            ask: ask,
            bidSize: base.bidSize,
            askSize: base.askSize,
            open: base.open,
            high: base.high.map { max($0, overridePx) } ?? overridePx,
            low: base.low.map { min($0, overridePx) } ?? overridePx,
            previousClose: base.previousClose,
            regularClose: base.regularClose,
            markPrice: overridePx,
            vwap: base.vwap,
            volume: base.volume,
            averageVolume: base.averageVolume,
            week52High: base.week52High,
            week52Low: base.week52Low,
            historicalVolatility: base.historicalVolatility,
            optionImpliedVolatility: base.optionImpliedVolatility,
            shortableShares: base.shortableShares,
            shortableLevel: base.shortableLevel,
            borrowFeeRate: base.borrowFeeRate,
            indicativeNAV: base.indicativeNAV,
            isHalted: base.isHalted,
            tickDirection: overridePx > (base.last ?? overridePx) ? 1 : (overridePx < (base.last ?? overridePx) ? -1 : 0),
            feedKind: base.feedKind,
            lastTradeTimestamp: base.lastTradeTimestamp,
            optionVolumeToday: base.optionVolumeToday,
            optionVolumeAverage: base.optionVolumeAverage
        ).with(base.extras)
    }

    /// The change of the initial margin: what the opened part needs, less what the closed part sets free.
    private func optionMarginChange(
        for request: BrokerOrderRequest,
        referencePrice: Double,
        atTick tick: Int,
        now: Date,
        overrides: [String: Double]
    ) -> SimulatedMargin {
        let opened = computeOptionStrategyBuyingPower(
            for: request, referencePrice: referencePrice, atTick: tick, now: now, overrides: overrides
        )
        let legs: [(contract: Contract, units: Int)] = request.comboLegs.isEmpty
            ? [(request.contract, request.side == .buy ? request.quantity : -request.quantity)]
            : request.comboLegs.compactMap { leg in
                leg.contract.map { ($0, (leg.side == .buy ? leg.ratio : -leg.ratio) * request.quantity) }
            }
        return legs.reduce(SimulatedMargin(opening: opened)) { sum, leg in
            let entry = holdingsByKey[SimulatedSubscriptionTracker.subscriptionKey(for: leg.contract)]
            return sum - releasedMargin(of: entry, closing: closedUnits(held: entry?.quantity ?? 0, by: leg.units))
        }
    }

    private func computeOptionStrategyBuyingPower(
        for request: BrokerOrderRequest,
        referencePrice px: Double,
        atTick tick: Int,
        now: Date,
        overrides: [String: Double]
    ) -> Double {
        struct RawOrderLeg {
            let contract: Contract
            let originalSignedUnits: Int
            let openingSignedUnits: Int
            let perLegPrice: Double?
        }

        var remainingHeldByKey: [String: Int] = [:]
        for (k, entry) in holdingsByKey where entry.quantity != 0 {
            remainingHeldByKey[k] = entry.quantity.wholeShares
        }

        let rawInputs: [(contract: Contract, signedUnits: Int, perLegPrice: Double?)]
        if !request.comboLegs.isEmpty {
            rawInputs = request.comboLegs.compactMap { leg in
                guard let c = leg.contract else { return nil }
                let units = leg.ratio * request.quantity
                let signed = (leg.side == .buy) ? units : -units
                return (c, signed, leg.perLegPrice)
            }
        } else {
            let signed = (request.side == .buy) ? request.quantity : -request.quantity
            rawInputs = [(request.contract, signed, nil)]
        }

        var rawLegs: [RawOrderLeg] = []
        var anyClosedPortion = false
        for item in rawInputs {
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: item.contract)
            let held = remainingHeldByKey[key] ?? 0
            let openingSigned: Int
            if held != 0 && ((held > 0) != (item.signedUnits > 0)) {
                let closed = min(abs(item.signedUnits), abs(held))
                anyClosedPortion = true
                remainingHeldByKey[key] = held + (item.signedUnits > 0 ? closed : -closed)
                openingSigned = item.signedUnits + (held > 0 ? closed : -closed)
            } else {
                openingSigned = item.signedUnits
            }
            rawLegs.append(
                RawOrderLeg(
                    contract: item.contract,
                    originalSignedUnits: item.signedUnits,
                    openingSignedUnits: openingSigned,
                    perLegPrice: item.perLegPrice
                )
            )
        }

        let openingLegs = rawLegs.filter { $0.openingSignedUnits != 0 }
        guard !openingLegs.isEmpty else {
            return 0.0
        }

        let underlyingSymbol = request.contract.symbol
        let spot = resolveUnderlyingSpot(symbol: underlyingSymbol, atTick: tick)
        let expiries = openingLegs.compactMap { $0.contract.option?.expiry }
        let leadingExpiryId = expiries.min()
        let leadingChain = leadingExpiryId.flatMap {
            ChainAndBookGenerator.optionChain(underlying: underlyingSymbol, expiryId: $0, tick: tick)?.chain
        }
        let underlyingQuote = CanonicalMarket.contract(for: underlyingSymbol).flatMap {
            Self.resolveQuoteStatic(for: $0, atTick: tick, overrides: overrides, timestamp: now)
        }
        let activeTradeDate = SessionSchedule.usEquities.tradeDate(at: now)
        let defaultIV = leadingChain?.impliedVolatility
            ?? underlyingQuote?.optionImpliedVolatility
            ?? 0.30
        let defaultDTE: Double
        if let chainDTE = leadingChain?.dte {
            defaultDTE = Double(chainDTE)
        } else if let leadExp = leadingExpiryId, let expDate = TradeDate(yyyymmdd: leadExp) {
            defaultDTE = Double(max(0, expDate.calendarDays(from: activeTradeDate)))
        } else {
            defaultDTE = 14.0
        }

        var strategyLegs: [StrategyLeg] = []
        strategyLegs.reserveCapacity(openingLegs.count + 1)
        for item in openingLegs {
            let quote = Self.resolveQuoteStatic(for: item.contract, atTick: tick, overrides: overrides, timestamp: now)
            if item.contract.kind == .option, let opt = item.contract.option {
                let optChain = ChainAndBookGenerator.optionChain(
                    underlying: underlyingSymbol,
                    expiryId: opt.expiry,
                    tick: tick
                )?.chain
                let chainRowQuote = optChain?.quote(strike: opt.strike, right: opt.right)
                let legMid: Double?
                if !request.comboLegs.isEmpty {
                    legMid = item.perLegPrice
                        ?? quote?.midpoint
                        ?? quote?.markPrice
                        ?? quote?.last
                        ?? chainRowQuote?.mid
                } else {
                    legMid = max(0.01, px)
                }
                let legDTE: Double?
                if let c = optChain {
                    legDTE = Double(c.dte)
                } else if let expDate = TradeDate(yyyymmdd: opt.expiry) {
                    legDTE = Double(max(0, expDate.calendarDays(from: activeTradeDate)))
                } else {
                    legDTE = nil
                }
                strategyLegs.append(
                    StrategyLeg.option(
                        right: opt.right,
                        strike: opt.strike,
                        quantity: item.openingSignedUnits,
                        price: legMid,
                        bid: quote?.bid ?? chainRowQuote?.bid,
                        ask: quote?.ask ?? chainRowQuote?.ask,
                        impliedVolatility: quote?.optionImpliedVolatility
                            ?? quote?.greeks?.impliedVolatility
                            ?? chainRowQuote?.impliedVolatility,
                        greeks: quote?.greeks,
                        dte: legDTE,
                        expiryId: opt.expiry,
                        symbol: item.contract.symbol,
                        multiplier: item.contract.multiplier
                    )
                )
            } else {
                let stkMid = item.perLegPrice ?? quote?.midpoint ?? quote?.last ?? spot
                strategyLegs.append(
                    StrategyLeg.stock(
                        quantity: item.openingSignedUnits,
                        price: stkMid,
                        isHeld: false,
                        bid: quote?.bid,
                        ask: quote?.ask,
                        symbol: item.contract.symbol
                    )
                )
            }
        }

        // Align multi-leg combination net cashflow with the order's limit price (`StrategyBuilderViewModel.summary(at:)`).
        if !request.comboLegs.isEmpty,
           !anyClosedPortion,
           let explicitLimit = request.limitPrice,
           explicitLimit.isFinite,
           let firstIdx = strategyLegs.firstIndex(where: { !$0.isHeld }) {
            let signedNetPerUnit = (request.side == .sell) ? -explicitLimit : explicitLimit
            let targetTotalNet = signedNetPerUnit * 100.0 * Double(request.quantity)
            let currentMidTotalNet = strategyLegs.reduce(0.0) { acc, leg in
                leg.isHeld ? acc : (acc + Double(leg.quantity * leg.multiplier) * (leg.price ?? spot))
            }
            let first = strategyLegs[firstIdx]
            let firstUnits = Double(first.quantity * first.multiplier)
            if abs(firstUnits) > 1e-9 {
                let basePx = first.price ?? spot
                let adjustedPx = basePx + (targetTotalNet - currentMidTotalNet) / firstUnits
                strategyLegs[firstIdx] = StrategyLeg(
                    kind: first.kind,
                    symbol: first.symbol,
                    right: first.right,
                    strike: first.strike,
                    expiryId: first.expiryId,
                    dte: first.dte,
                    quantity: first.quantity,
                    price: adjustedPx,
                    bid: first.bid,
                    ask: first.ask,
                    impliedVolatility: first.impliedVolatility,
                    greeks: first.greeks,
                    multiplier: first.multiplier,
                    isHeld: false
                )
            }
        }

        // The shares of the account that cover the short calls, as the builder and the warning count them.
        let needed = StrategyCalculator.sharesNeededToCover(strategyLegs, dte: defaultDTE)
        if needed > 0, let stockContract = CanonicalMarket.contract(for: underlyingSymbol) {
            let stockKey = SimulatedSubscriptionTracker.subscriptionKey(for: stockContract)
            let replaced = Set(request.cancelsWorkingOrderIds)
            let bought = rawLegs.filter { $0.originalSignedUnits > 0 && $0.contract.kind == .option }.map { leg in
                StrategyLeg.option(
                    right: leg.contract.option?.right ?? .call, strike: leg.contract.option?.strike ?? 0,
                    quantity: leg.originalSignedUnits, expiryId: leg.contract.option?.expiry
                )
            }
            let free = StrategyCalculator.freeShares(
                of: underlyingSymbol,
                positions: buildPositions(atTick: tick),
                workingOrders: currentOpenOrdersList().filter { !replaced.contains($0.id) },
                strategy: bought
            )
            let covering = min(needed, free, max(0, remainingHeldByKey[stockKey] ?? 0)) / 100 * 100
            if covering > 0 {
                strategyLegs.insert(.stock(quantity: covering, price: spot, isHeld: true, symbol: underlyingSymbol), at: 0)
            }
        }

        let summary = StrategyCalculator.evaluate(
            legs: strategyLegs,
            spot: spot,
            iv: defaultIV,
            dte: defaultDTE,
            currentMinuteET: EasternWallTime(date: now).minuteOfDay,
            now: now
        )
        return KDMath.r2(summary.buyingPower)
    }

    private func latestActiveTradePrint(
        for contract: Contract,
        atTick tick: Int,
        timestamp: Date
    ) -> TradePrint? {
        let session = BarGenerator.sessionSchedule(for: contract).session(at: timestamp)
        guard session != .closed, session != .weekend || SimulatedWeekend.isTrade(tick),
              contract.kind == .option || session != .early && session != .weekend
                || !SimulatedWeekend.regularStocks.contains(contract.symbol) else { return nil }
        guard let raw = ChainAndBookGenerator.timeAndSales(
            contract: contract,
            tick: tick,
            count: 1,
            at: timestamp
        ).first else {
            return nil
        }
        return TradePrint(
            timestamp: timestamp,
            price: raw.price,
            size: raw.size,
            venue: raw.venue,
            side: raw.side,
            session: session.rawValue,
            isPastLimit: raw.isPastLimit,
            isUnreported: raw.isUnreported
        )
    }

    private func isLiveBarSessionActive(
        contract: Contract,
        extendedHours: Bool,
        at timestamp: Date
    ) -> Bool {
        let session = BarGenerator.sessionSchedule(for: contract).session(at: timestamp)
        guard session != .closed else { return false }
        return extendedHours || session == .regular
    }

    /// The bars of a running series that changed since the last tick that was sent: the running one, and what ended in between.
    private func runningBars(for sub: SimulatedLiveBarSubscription, atTick tick: Int, now: Date) -> [Bar] {
        guard isLiveBarSessionActive(contract: sub.contract, extendedHours: sub.extendedHours, at: now) else {
            return []
        }
        let recent = BarGenerator.bars(
            contract: sub.contract,
            interval: sub.interval,
            query: .latest(count: 2),
            extendedHours: sub.extendedHours
        )
        guard now > Self.lastGeneratedMoment else {
            return recent.last.map { [adjustLatestBar($0, for: sub.contract, atTick: tick) ?? $0] } ?? []
        }
        let later = liveBars(
            of: sub.contract, interval: sub.interval, extendedHours: sub.extendedHours, since: lastBarsStreamedAt ?? now, now: now
        )
        guard let first = later.first else { return [] }
        return Self.joined(recent, later).filter { $0.timestamp >= first.timestamp }
    }

    private func syncEventHubValuationSnapshot() {
        let tick = effectiveQuoteTick
        let pos = buildPositions(atTick: tick)
        let acct = buildAccountFigures(atTick: tick, positions: pos)
        eventHub.modifyState { snapshot in
            snapshot.positions = pos
            snapshot.account = acct
        }
    }

    private func adjustLatestBar(_ bar: Bar, for contract: Contract, atTick tick: Int) -> Bar? {
        guard let q = resolveQuote(for: contract, atTick: tick),
              let livePx = q.last ?? q.markPrice else {
            return nil
        }
        log.writeWhenChanged(.broker, "sim-candle", of: "\(contract.id) \(bar.interval)", LogFields(contract: contract).with([
            "interval": String(describing: bar.interval), "candle": bar.timestamp, "session": bar.session
        ]))
        return Bar(
            timestamp: bar.timestamp,
            open: bar.open,
            high: max(bar.high, livePx),
            low: min(bar.low, livePx),
            close: livePx,
            volume: contract.kind == .index ? 0 : bar.volume + max(0, tick) * 100,
            vwap: bar.vwap,
            tradeCount: bar.tradeCount,
            interval: bar.interval,
            session: bar.session,
            tradeDayOffset: bar.tradeDayOffset
        )
    }

    // MARK: - Private Validation, Connection Snapshot, and ID Helpers

    private func requireConnectedForQuery() throws(BrokerError) {
        guard isConnectionUp && !isExplicitlyDisconnected else {
            throw .notConnected
        }
    }

    private func requireTradingAllowed(in account: AccountNumber) throws(BrokerError) {
        guard isConnectionUp && !isExplicitlyDisconnected else {
            throw .notConnected
        }
        guard account == accountId else {
            throw .anotherAccount(account)
        }
        guard !isReadOnly else {
            throw .readOnlyAPI()
        }
    }

    private func validateTradingGatesAndRequest(_ request: BrokerOrderRequest) throws(BrokerError) {
        try requireTradingAllowed(in: request.accountId)

        guard request.contract.isTradable else {
            throw .scopeViolation(.indexNotTradable(symbol: request.contract.symbol))
        }
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: request.contract.symbol) else {
            throw .unknownSymbol(request.contract.symbol)
        }
        if let ineligible = spec.ineligibilityReasons.first {
            let clean = ineligible.hasSuffix(".") ? ineligible : "\(ineligible)."
            throw .invalidOrderRequest("IB says your account cannot trade this: \(clean)")
        }
        guard request.quantity >= 1 else {
            throw .invalidOrderRequest("Order quantity must be at least 1.")
        }

        let normalizedType = OrderMenuEntryId.canonicalAPIOrderType(request.orderType)
        let now = currentSimulationTimestamp(forTick: currentTick)

        if !request.comboLegs.isEmpty {
            for leg in request.comboLegs {
                guard let legContract = leg.contract else {
                    throw .invalidOrderRequest("Every combination leg must specify a tradable US stock, ETF, or option contract.")
                }
                guard legContract.isTradable else {
                    throw .scopeViolation(.indexNotTradable(symbol: legContract.symbol))
                }
                guard CanonicalMarket.rawInstrumentSpec(for: legContract.symbol) != nil else {
                    throw .unknownSymbol(legContract.symbol)
                }
            }
            if request.tradingHours != .regular {
                throw .invalidOrderRequest(OrderValidator.comboRegularOnlyReason)
            }
            guard ComboOrderKind(rawValue: normalizedType) != nil else {
                throw .invalidOrderRequest(OrderValidator.comboAllowedTypesReason)
            }
            if request.tif == .fok {
                throw .invalidOrderRequest(OrderValidator.comboNoFokReason)
            }
            if request.tif == .opg {
                throw .invalidOrderRequest(OrderValidator.comboNoOpgReason)
            }
            if let bracket = request.bracket, (bracket.stopPrice != nil || bracket.targetPrice != nil) {
                throw .invalidOrderRequest(OrderValidator.comboNoBracketReason)
            }
            if !(request.ocaGroup?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                throw .invalidOrderRequest("SMART combination orders do not take One-Cancels-All groups.")
            }
            if request.allOrNone {
                throw .invalidOrderRequest("SMART combination orders do not take All or None.")
            }
            if !(request.algoStrategy?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                throw .invalidOrderRequest(OrderValidator.adaptiveInertReason + OrderValidator.removeOrChooseAnotherTypeSuffix)
            }
            if !request.conditions.isEmpty {
                let reason = request.conditionsCancelOrder
                    ? OrderValidator.optionCancelConditionInertReason
                    : OrderValidator.optionSendConditionInertReason
                throw .invalidOrderRequest(reason + OrderValidator.removeOrChooseAnotherTypeSuffix)
            }
            if (request.displaySize ?? 0) != 0 {
                throw .invalidOrderRequest(OrderValidator.icebergInertReason + OrderValidator.removeOrChooseAnotherTypeSuffix)
            }
            if request.adjustableStop?.isConfigured == true {
                throw .invalidOrderRequest(OrderValidator.adjustableStopInertReason + OrderValidator.removeOrChooseAnotherTypeSuffix)
            }
            if normalizedType == "LMT" {
                guard let lim = request.limitPrice, lim.isFinite else {
                    throw .invalidOrderRequest("Enter a limit price.")
                }
            }
            if let gat = request.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines), !gat.isEmpty {
                guard SimulatedOrderMatcher.parseEasternDateAndClock(gat) != nil else {
                    throw .invalidOrderRequest("Type a time such as 3:45 PM.")
                }
            }
            if request.tif == .gtd {
                try validateGoodTillDate(request.goodTillDate, contract: request.contract, comboLegs: request.comboLegs, hours: .regular, now: now)
            }
            return
        }

        let contractSchedule = BarGenerator.sessionSchedule(for: request.contract)
        if request.contract.kind == .option {
            if request.tradingHours.reachesEarlyVenue {
                throw .invalidOrderRequest(HoursSentences.optionsNotAroundTheClock)
            }
            if request.tradingHours == .extended && !contractSchedule.hasExtendedSessions {
                throw .invalidOrderRequest(HoursSentences.optionsRegularOnly)
            }
        }
        if request.tradingHours.reachesEarlyVenue && serverVersion < HoursSentences.aroundTheClockServerVersion {
            throw .invalidOrderRequest(HoursSentences.alwaysNeedsNewerGateway)
        }

        if let displaySize = request.displaySize {
            if displaySize <= 0 {
                throw .invalidOrderRequest("Show only size must be 1 or more.")
            }
            if displaySize >= request.quantity {
                let unitWord = request.contract.kind == .option ? (request.quantity == 1 ? "contract" : "contracts") : "shares"
                throw .invalidOrderRequest("Show fewer than the \(KeelFormat.integer(request.quantity)) \(unitWord) of the order.")
            }
        }
        if let gat = request.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines), !gat.isEmpty {
            guard SimulatedOrderMatcher.parseEasternDateAndClock(gat) != nil else {
                throw .invalidOrderRequest("Type a time such as 3:45 PM.")
            }
        }

        let hasBracket = (request.bracket?.stopPrice != nil || request.bracket?.targetPrice != nil)
        let sendConditions = request.conditionsCancelOrder ? [] : request.conditions
        let cancelCondition = request.conditionsCancelOrder ? request.conditions.first : nil
        let syntheticDraft = OrderDraft(
            contract: request.contract,
            side: request.side,
            orderType: normalizedType,
            quantity: request.quantity,
            limitPrice: request.limitPrice,
            stopPrice: (normalizedType == "STP" || normalizedType == "STP LMT") ? request.auxPrice : nil,
            triggerPrice: (normalizedType == "MIT" || normalizedType == "LIT") ? request.auxPrice : nil,
            trailing: request.trailingPercent.map { .percent($0) }
                ?? ((normalizedType.hasPrefix("TRAIL") && request.auxPrice != nil) ? .amount(request.auxPrice ?? 0) : nil),
            initialStop: request.trailStopPrice,
            limitOffset: request.limitPriceOffset,
            offsetValue: request.percentOffset ?? ((normalizedType == "REL" || normalizedType.hasPrefix("SNAP")) ? request.auxPrice : nil),
            offsetMode: request.percentOffset != nil ? .percent : .amount,
            priceCap: (normalizedType == "MIDPRICE" || normalizedType == "REL") ? request.limitPrice : nil,
            hasBracket: hasBracket,
            bracketStopPrice: request.bracket?.stopPrice,
            bracketTargetPrice: request.bracket?.targetPrice,
            tif: request.tif,
            goodTillDate: request.goodTillDate,
            tradingHours: request.tradingHours,
            algoStrategy: request.algoStrategy,
            adaptivePriority: request.adaptivePriority,
            conditions: sendConditions,
            cancelCondition: cancelCondition,
            goodAfterTime: request.goodAfterTime,
            displaySize: request.displaySize,
            adjustableStop: request.adjustableStop
        )
        let validation = OrderValidator.check(
            syntheticDraft,
            context: OrderValidationContext(
                serverVersion: serverVersion,
                supportedOrderTypes: request.contract.supportedOrderTypes.isEmpty ? nil : request.contract.supportedOrderTypes,
                ineligibilityReason: spec.ineligibilityReasons.first,
                schedule: contractSchedule,
                optionHasExtendedHours: request.contract.kind == .option ? contractSchedule.hasExtendedSessions : nil
            )
        )
        if let firstProblem = validation.problems.first {
            throw .invalidOrderRequest(firstProblem.text)
        }
        if hasBracket {
            if request.contract.kind == .option {
                throw .invalidOrderRequest("A stop and target cannot be attached to an option order.")
            }
            if let bracketTif = request.bracket?.tif, bracketTif.isRegularHoursOnly {
                throw .invalidOrderRequest(HoursSentences.bracketNoImmediateOrOpeningTif)
            }
        }
        if request.tradingHours.reachesEarlyVenue && request.allOrNone {
            throw .invalidOrderRequest("24/7 does not take All-or-None orders (10257).")
        }
        if !(request.algoStrategy?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            if request.algoStrategy != "Adaptive" {
                throw .invalidOrderRequest("Unsupported algorithm '\(request.algoStrategy ?? "")'.")
            }
            if request.tif == .gtd || request.tif == .ioc || request.tif == .opg || request.tif == .fok {
                throw .invalidOrderRequest(OrderValidator.adaptiveInertReason)
            }
            if !(request.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) || request.allOrNone {
                throw .invalidOrderRequest("IB Adaptive orders do not take All-or-None or good-after-time attributes.")
            }
        }
        if request.tif == .gtd {
            try validateGoodTillDate(request.goodTillDate, contract: request.contract, comboLegs: [], hours: request.tradingHours, now: now)
        }

        // Validate required numeric fields and stop/bracket side invariants (`ORDER-WINDOW-TYPES.md` §2.1).
        guard let entryId = validation.menuEntryId else {
            throw .invalidOrderRequest("Unknown order type \(normalizedType).")
        }
        let quote = resolveQuote(for: request.contract, atTick: effectiveQuoteTick)
        let lastPrice = quote?.last ?? quote?.markPrice ?? quote?.midpoint
        let buy = request.side == .buy

        switch entryId {
        case .limit, .limitOnOpen, .limitOnClose:
            guard let lim = request.limitPrice, lim.isFinite, lim > 0,
                  SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: lim) > 0 else {
                throw .invalidOrderRequest("Enter a limit price.")
            }

        case .market, .marketToLimit, .marketOnOpen, .marketOnClose:
            break

        case .midPrice:
            if let cap = request.limitPrice {
                guard cap.isFinite, cap > 0 else {
                    throw .invalidOrderRequest("Enter a limit price.")
                }
            }

        case .stop:
            guard let rawStop = request.auxPrice ?? request.limitPrice, rawStop.isFinite, rawStop > 0 else {
                throw .invalidOrderRequest("Enter a stop price.")
            }
            let snappedStop = SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: rawStop)
            guard snappedStop > 0 else {
                throw .invalidOrderRequest("Enter a stop price.")
            }
            if let last = lastPrice, last > 0, (buy ? snappedStop <= last : snappedStop >= last) {
                throw .invalidOrderRequest(
                    "A \(buy ? "buy" : "sell") stop must sit \(buy ? "above" : "below") the market (\(KeelFormat.price(last, isOption: request.contract.kind == .option))), or IBKR rejects it."
                )
            }

        case .stopLimit:
            guard let rawStop = request.auxPrice, rawStop.isFinite, rawStop > 0 else {
                throw .invalidOrderRequest("Enter a stop price.")
            }
            let snappedStop = SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: rawStop)
            guard snappedStop > 0 else {
                throw .invalidOrderRequest("Enter a stop price.")
            }
            if let last = lastPrice, last > 0, (buy ? snappedStop <= last : snappedStop >= last) {
                throw .invalidOrderRequest(
                    "A \(buy ? "buy" : "sell") stop must sit \(buy ? "above" : "below") the market (\(KeelFormat.price(last, isOption: request.contract.kind == .option))), or IBKR rejects it."
                )
            }
            guard let lim = request.limitPrice, lim.isFinite, lim > 0,
                  SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: lim) > 0 else {
                throw .invalidOrderRequest("Enter a limit price.")
            }

        case .marketIfTouched:
            guard let trg = request.auxPrice, trg.isFinite, trg > 0,
                  SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: trg) > 0 else {
                throw .invalidOrderRequest("Enter a trigger price.")
            }

        case .limitIfTouched:
            guard let trg = request.auxPrice, trg.isFinite, trg > 0,
                  SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: trg) > 0 else {
                throw .invalidOrderRequest("Enter a trigger price.")
            }
            guard let lim = request.limitPrice, lim.isFinite, lim > 0,
                  SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: lim) > 0 else {
                throw .invalidOrderRequest("Enter a limit price.")
            }

        case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
            if let pct = request.trailingPercent {
                guard pct.isFinite, pct > 0, pct < 100 else {
                    throw .invalidOrderRequest("Enter a percentage above 0 and under 100.")
                }
            } else if let amt = request.auxPrice {
                guard amt.isFinite, amt > 0 else {
                    throw .invalidOrderRequest("Enter a trailing amount above zero.")
                }
                if let last = lastPrice, last > 0, amt >= last {
                    throw .invalidOrderRequest("The trail must be smaller than the last price (\(KeelFormat.price(last, isOption: request.contract.kind == .option))).")
                }
            } else {
                throw .invalidOrderRequest("Enter a trailing amount above zero.")
            }
            if let rawStart = request.trailStopPrice {
                guard rawStart.isFinite, rawStart > 0 else {
                    throw .invalidOrderRequest("Enter a trailing amount above zero.")
                }
                let snappedStart = SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: rawStart)
                let sitsAbove = (entryId == .trailingMarketIfTouched) ? !buy : buy
                if let last = lastPrice, last > 0, (sitsAbove ? snappedStart <= last : snappedStart >= last) {
                    let noun = (entryId == .trailingMarketIfTouched) ? "trigger" : "trailing stop"
                    throw .invalidOrderRequest(
                        "A \(buy ? "buy" : "sell") \(noun) must start \(sitsAbove ? "above" : "below") the market (\(KeelFormat.price(last, isOption: request.contract.kind == .option)))."
                    )
                }
            }
            if entryId == .trailingStopLimit, let lmtOff = request.limitPriceOffset {
                guard lmtOff.isFinite, lmtOff >= 0 else {
                    throw .invalidOrderRequest("Enter a limit offset of 0 or more.")
                }
            }

        case .relative:
            if let pct = request.percentOffset {
                guard pct.isFinite, pct > 0, pct < 100 else {
                    throw .invalidOrderRequest("Enter a percentage above 0 and under 100.")
                }
            } else if let off = request.auxPrice {
                guard off.isFinite, off >= 0 else {
                    throw .invalidOrderRequest("Enter an offset of 0 or more.")
                }
            }
            if let cap = request.limitPrice {
                guard cap.isFinite, cap > 0 else {
                    throw .invalidOrderRequest("Enter a limit price.")
                }
            }

        case .snapToMidpoint, .snapToMarket:
            if request.percentOffset != nil {
                throw .invalidOrderRequest("Snap orders take a dollar offset of 0 or more.")
            }
            if let off = request.auxPrice {
                guard off.isFinite, off >= 0 else {
                    throw .invalidOrderRequest("Enter an offset of 0 or more.")
                }
            }
        }

        if hasBracket, let bracket = request.bracket {
            let overridesSnapshot = activeClientOverrides
            let quoteTick = effectiveQuoteTick
            let refPx = SimulatedOrderMatcher.previewReferencePrice(for: sanitizeAndSnapOrderRequest(request)) { c in
                Self.resolveQuoteStatic(for: c, atTick: quoteTick, overrides: overridesSnapshot, timestamp: now)
            }
            if let rawStop = bracket.stopPrice {
                guard rawStop.isFinite, rawStop > 0 else {
                    throw .invalidOrderRequest(TicketCalculator.stopWrongSideMessage)
                }
                let snappedStop = SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: rawStop)
                let levels = OrderLevels(
                    menuEntryId: OrderMenuEntryId.derive(orderType: request.orderType, tif: request.tif), referencePrice: refPx,
                    limit: request.limitPrice, stop: request.auxPrice, trigger: request.auxPrice
                )
                let quote = Self.resolveQuoteStatic(for: request.contract, atTick: quoteTick, overrides: overridesSnapshot, timestamp: now)
                if let problem = TicketCalculator.attachedStopProblem(snappedStop, side: request.side, levels: levels, quote: quote) {
                    throw .invalidOrderRequest(problem)
                }
            }
            if let rawTarget = bracket.targetPrice {
                guard rawTarget.isFinite, rawTarget > 0 else {
                    throw .invalidOrderRequest(TicketCalculator.targetWrongSideMessage)
                }
                let snappedTarget = SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: rawTarget)
                if refPx > 0 && (buy ? snappedTarget <= refPx : snappedTarget >= refPx) {
                    throw .invalidOrderRequest(TicketCalculator.targetWrongSideMessage)
                }
            }
        }

        if request.tradingHours.reachesEarlyVenue,
           SimulatedWeekend.regularStocks.union(SimulatedWeekend.refusedStocks).contains(request.contract.symbol) {
            throw .notTradedAroundTheClock()
        }
    }

    private func validateGoodTillDate(
        _ rawGtd: String?,
        contract: Contract,
        comboLegs: [ComboOrderLeg],
        hours: TradingHoursChoice,
        now: Date
    ) throws(BrokerError) {
        guard let trimmed = rawGtd?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              let probeOrder = try? Order(
                orderId: 1,
                accountId: accountId,
                contract: contract,
                comboLegs: comboLegs,
                side: .buy,
                orderType: "LMT",
                totalQuantity: 1,
                tif: .gtd,
                goodTillDate: trimmed,
                tradingHours: hours.rawValue
              ),
              let deadline = SimulatedOrderMatcher.resolveGoodTillDateDeadline(
                trimmed,
                for: probeOrder,
                hours: hours,
                referenceDate: now
              ) else {
            throw .invalidOrderRequest("GTD needs a date in the future, for example gtd fri or gtd dec 18.")
        }
        guard deadline > now else {
            throw .invalidOrderRequest("GTD needs a date in the future: \(trimmed) has passed.")
        }
    }

    private func sanitizeAndSnapOrderRequest(_ request: BrokerOrderRequest) -> BrokerOrderRequest {
        let normalizedType = OrderMenuEntryId.canonicalAPIOrderType(request.orderType)
        let isCombo = !request.comboLegs.isEmpty
        func snapOpt(_ raw: Double?) -> Double? {
            guard let raw, raw.isFinite else { return raw }
            if isCombo {
                return OrderPriceGrid.snap(raw, increment: 0.01)
            }
            return SimulatedOrderMatcher.snapPrice(for: request.contract, rawPrice: raw)
        }

        let snappedLimit = snapOpt(request.limitPrice)
        let rawAux: Double?
        if normalizedType == "STP" && request.auxPrice == nil {
            rawAux = request.limitPrice
        } else {
            rawAux = request.auxPrice
        }
        let snappedAux = snapOpt(rawAux)
        let snappedTrailStop = snapOpt(request.trailStopPrice)
        let snappedLimitOffset = snapOpt(request.limitPriceOffset)
        let snappedAdjustable: OneTimeStopAdjustment?
        if let adj = request.adjustableStop, adj.isConfigured {
            snappedAdjustable = OneTimeStopAdjustment(
                triggerPrice: snapOpt(adj.triggerPrice),
                adjustedStopPrice: snapOpt(adj.adjustedStopPrice)
            )
        } else {
            snappedAdjustable = request.adjustableStop
        }
        let snappedBracket: BrokerBracketAttachment?
        if let b = request.bracket {
            snappedBracket = BrokerBracketAttachment(
                stopPrice: snapOpt(b.stopPrice),
                stopLimitPrice: snapOpt(b.stopLimitPrice),
                stopOrderType: b.stopOrderType,
                targetPrice: snapOpt(b.targetPrice),
                tif: b.tif
            )
        } else {
            snappedBracket = nil
        }

        return BrokerOrderRequest(
            accountId: request.accountId,
            clientId: request.clientId,
            contract: request.contract,
            comboLegs: request.comboLegs,
            nonGuaranteedCombo: request.nonGuaranteedCombo,
            side: request.side,
            orderType: normalizedType,
            quantity: request.quantity,
            limitPrice: (normalizedType == "STP") ? nil : snappedLimit,
            auxPrice: snappedAux,
            trailingPercent: request.trailingPercent.map { KDMath.rd($0, 4) },
            trailStopPrice: snappedTrailStop,
            limitPriceOffset: snappedLimitOffset,
            percentOffset: request.percentOffset.map { KDMath.rd($0, 4) },
            tif: request.tif,
            goodTillDate: request.goodTillDate,
            goodAfterTime: request.goodAfterTime,
            tradingHours: request.tradingHours,
            displaySize: request.displaySize,
            allOrNone: request.allOrNone,
            algoStrategy: request.algoStrategy,
            adaptivePriority: request.adaptivePriority,
            conditions: request.conditions,
            conditionsCancelOrder: request.conditionsCancelOrder,
            conditionsIgnoreRth: request.conditionsIgnoreRth,
            adjustableStop: snappedAdjustable,
            bracket: snappedBracket,
            ocaGroup: request.ocaGroup,
            orderRef: request.orderRef,
            closesPosition: request.closesPosition,
            cancelsWorkingOrderIds: request.cancelsWorkingOrderIds
        )
    }

    private func buildFarmsSnapshot() -> [BrokerDataFarmStatus] {
        if isConnectionUp && !isExplicitlyDisconnected {
            return [
                BrokerDataFarmStatus(name: "usfarm", connectivity: .connected, statusCode: 2_104, detail: "Market data farm connection is OK:usfarm"),
                BrokerDataFarmStatus(name: "usopt", connectivity: .connected, statusCode: 2_104, detail: "Market data farm connection is OK:usopt"),
                BrokerDataFarmStatus(name: "ushmds", connectivity: .connected, statusCode: 2_106, detail: "HMDS data farm connection is OK:ushmds"),
                BrokerDataFarmStatus(name: "secdefil", connectivity: .connected, statusCode: 2_158, detail: "Sec-def data farm connection is OK:secdefil")
            ]
        } else {
            return [
                BrokerDataFarmStatus(name: "usfarm", connectivity: .broken, statusCode: 2_103, detail: "Market data farm connection is broken:usfarm"),
                BrokerDataFarmStatus(name: "usopt", connectivity: .broken, statusCode: 2_103, detail: "Market data farm connection is broken:usopt"),
                BrokerDataFarmStatus(name: "ushmds", connectivity: .broken, statusCode: 2_105, detail: "HMDS data farm connection is broken:ushmds"),
                BrokerDataFarmStatus(name: "secdefil", connectivity: .broken, statusCode: 2_157, detail: "Sec-def data farm connection is broken:secdefil")
            ]
        }
    }

    private func buildConnectionState() -> BrokerConnectionState {
        if isExplicitlyDisconnected {
            return .disconnected
        }
        if !isConnectionUp {
            let lostAt = outageLostAt ?? currentSimulationTimestamp(forTick: outageLostTick ?? currentTick)
            return .reconnecting(lostAt: lostAt, attempt: max(1, outageRetryAttempts))
        }
        return .connected(
            accountId: accountId,
            mode: accountMode,
            serverVersion: serverVersion,
            readOnly: isReadOnly,
            farms: buildFarmsSnapshot()
        )
    }

    private func buildGatewayInfoSnapshot() -> GatewayInfoSnapshot {
        let now = currentSimulationTimestamp(forTick: currentTick)
        subscriptions.pruneHistoryRequests(asOf: now)
        let permission: BrokerMarketDataPermission = subscriptions.isPausedByCompetingSession
            ? .competingSessionPaused
            : .streaming
        return GatewayInfoSnapshot(
            host: host,
            port: port,
            clientId: clientId,
            accountId: accountId,
            accountMode: accountMode,
            serverVersion: serverVersion,
            gatewayVersionLabel: gatewayVersionLabel,
            isReadOnlyAPI: isReadOnly,
            nightlyRestartMinuteET: GatewayInfoSnapshot.defaultNightlyRestartMinuteET,
            nightlyRestartLabel: "11:45 PM ET",
            autoReconnect: true,
            usEquitiesPermission: permission,
            usOptionsPermission: permission,
            delayedSymbols: ["F", "PFE"],
            farms: buildFarmsSnapshot(),
            budget: subscriptions.budget(asOf: now),
            dataSeen: BrokerDataSeen(
                liveIndexes: ["SPX", "NDX", "RUT", "VIX"], depthVenues: ["NASDAQ", "ARCA", "IEX"], missingDepthVenues: ["NYSE", "BATS", "BEX"]
            )
        )
    }

    private func emitBudgetSnapshot(asOf now: Date) {
        let budget = subscriptions.budget(asOf: now)
        eventHub.publish(.dataBudgetUpdated(budget))
        announceQuoteLines()
    }

    /// Says which quotes have lost their line and which have it again.
    private func announceQuoteLines() {
        let waiting = subscriptions.deferredAlertContracts
        let waitingIds = Set(waiting.map(\.id))
        for contract in waiting where !contractIdsWithoutLine.contains(contract.id) {
            if let quote = resolveQuote(for: contract, atTick: effectiveQuoteTick) {
                eventHub.publish(.quoteUpdated(contractId: contract.id, quote: quote.standing))
            }
            eventHub.publish(.marketLineChanged(contractId: contract.id, line: .quote, hasLine: false))
        }
        for id in contractIdsWithoutLine.subtracting(waitingIds).sorted() {
            eventHub.publish(.marketLineChanged(contractId: id, line: .quote, hasLine: true))
        }
        contractIdsWithoutLine = waitingIds
    }

    private func currentOpenOrdersList() -> [Order] {
        workingEntries
            .map(\.order)
            .filter { $0.status.isWorking } + (silentOrder.map { [$0] } ?? [])
    }

    private func findWorkingEntryIndex(matchingId id: String) -> Int? {
        if let exact = workingEntries.firstIndex(where: { $0.order.id == id && $0.order.status.isWorking }) {
            return exact
        }
        return workingEntries.firstIndex {
            "\($0.order.orderId)" == id && $0.order.status.isWorking
        }
    }

    private func currentSimulationTimestamp(forTick tick: Int) -> Date {
        if let recorded = tickTimestamps[tick] {
            if tick == currentTick && clock.now > recorded && (holdPrices || !isTickerRunning || isExplicitlyDisconnected) {
                return clock.now
            }
            return recorded
        }
        let clockNow = clock.now
        let tickSeconds = KDMath.jsRound(Double(max(0, tick)) * tickIntervalSeconds)
        if clockNow < clockBaselineTimestamp {
            clockBaselineTimestamp = clockNow.addingTimeInterval(-tickSeconds)
        }
        let tickDate = clockBaselineTimestamp.addingTimeInterval(tickSeconds)
        return max(clockNow, tickDate)
    }

    private func allocateRecordId(prefix: String) -> String {
        let n = nextSequenceNumber
        nextSequenceNumber += 1
        return "\(prefix)\(n)"
    }

    private func allocateIBOrderId() -> Int {
        let id = nextIBOrderId
        nextIBOrderId += 1
        return id
    }
}
