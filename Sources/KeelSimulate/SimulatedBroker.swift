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
    private static let maxAutomaticCatchUpTicksPerWake = 64

    // MARK: - Internal Session Ledger State

    private struct SessionPositionEntry: Sendable {
        let id: String
        let contract: Contract
        let seedCanonicalDayPnL: Double?
        let seedCanonicalMark: Double?
        let seedPreviousClose: Double?
        let seedInitialRealized: Double?
        let isCanonicalHeldTSLAPut: Bool
        var quantity: Int
        var averagePrice: Double
        var deltaUnitsToday: Int
        var deltaCostToday: Double
        var sessionRealizedPnL: Double
        var wasTouchedThisSession: Bool
    }

    // MARK: - Configuration & Clock

    private let clock: any KeelClock
    private let tickInterval: Duration
    private let tickIntervalSeconds: Double
    public let host: String
    public let port: Int
    public let clientId: Int
    public let accountId: String
    public let accountMode: AccountMode
    public let serverVersion: Int
    public let gatewayVersionLabel: String

    // MARK: - Mutable Actor State

    private let eventHub: BrokerEventHub
    private var tickerTask: Task<Void, Never>?
    private var isTickerRunning: Bool = false
    private var nextScheduledClockDeadline: Date?

    private var currentTick: Int = 0
    private var holdPrices: Bool = false
    private var isConnectionUp: Bool = true
    private var isExplicitlyDisconnected: Bool = false
    private var isReadOnly: Bool = false

    private var outageLostTick: Int?
    private var outageLostAt: Date?
    private var outageRetryAttempts: Int = 0
    private var outageFrozenOverrides: [String: Double]?
    private var clockBaselineTimestamp: Date
    private var lastEvaluatedMinuteET: Int = CanonicalMarket.canonicalMinuteET

    private var subscriptions = SimulatedSubscriptionTracker()
    private var priceOverrides: [String: Double] = [:]

    private var workingEntries: [SimulatedWorkingOrderEntry] = []
    private var completedOrderRecords: [CompletedOrder] = []
    private var sessionExecutionsNewestFirst: [OrderExecution] = []

    private var holdingsByKey: [String: SessionPositionEntry] = [:]
    private var holdingKeyOrder: [String] = []
    private var sessionCashDelta: Double = 0.0
    private var sessionCommissionTotal: Double = 0.0
    private var sessionRealizedTotal: Double = 0.0
    private var sessionInitMarginDelta: Double = 0.0
    private var sessionMaintMarginDelta: Double = 0.0
    private var sessionFillCount: Int = 0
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
        accountId: String = CanonicalMarket.accountId,
        accountMode: AccountMode? = nil,
        serverVersion: Int = GatewayInfoSnapshot.defaultMockServerVersion,
        gatewayVersionLabel: String? = nil
    ) {
        _ = accountMode
        self.clock = clock
        self.clockBaselineTimestamp = clock.now
        self.lastEvaluatedMinuteET = EasternWallTime(date: clock.now).minuteOfDay
        self.tickInterval = tickInterval
        let (sec, atto) = tickInterval.components
        let computedSeconds = Double(sec) + Double(atto) * 1e-18
        self.tickIntervalSeconds = computedSeconds > 0 ? computedSeconds : 1.5
        self.host = host
        self.port = port
        self.clientId = clientId
        let resolvedAccountId = (try? AccountMode.validateAccountId(accountId)) ?? CanonicalMarket.accountId
        let resolvedAccountMode = AccountMode.inferred(fromAccountId: resolvedAccountId)
        self.accountId = resolvedAccountId
        self.accountMode = resolvedAccountMode
        self.serverVersion = serverVersion
        self.gatewayVersionLabel = gatewayVersionLabel
            ?? (serverVersion >= 228 ? GatewayInfoSnapshot.defaultGatewayVersionLabel : "IB Gateway 10.50")

        // Seed canonical holdings, working orders, and today's completed orders.
        var initialHoldings: [String: SessionPositionEntry] = [:]
        var initialOrder: [String] = []
        for seed in CanonicalMarket.rawPositions {
            let posContract: Contract? = seed.isOption
                ? CanonicalMarket.heldTSLAPutContract
                : CanonicalMarket.contract(for: seed.symbol)
            guard let posContract else { continue }
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: posContract)
            initialHoldings[key] = SessionPositionEntry(
                id: seed.id,
                contract: posContract,
                seedCanonicalDayPnL: seed.canonicalDayPnL,
                seedCanonicalMark: seed.canonicalMark,
                seedPreviousClose: seed.previousClose,
                seedInitialRealized: seed.id == "AAPL" ? 412.60 : nil,
                isCanonicalHeldTSLAPut: seed.isOption,
                quantity: seed.quantity,
                averagePrice: seed.averagePrice,
                deltaUnitsToday: 0,
                deltaCostToday: 0.0,
                sessionRealizedPnL: 0.0,
                wasTouchedThisSession: false
            )
            initialOrder.append(key)
        }
        self.holdingsByKey = initialHoldings
        self.holdingKeyOrder = initialOrder
        let initialWorking = CanonicalMarket.openOrders.map { ord in
            SimulatedWorkingOrderEntry(order: ord, placedTick: -1)
        }
        self.workingEntries = initialWorking
        let initialCompleted = CanonicalMarket.completedOrdersToday
        self.completedOrderRecords = initialCompleted

        let resolvedGatewayLabel = gatewayVersionLabel
            ?? (serverVersion >= 228 ? GatewayInfoSnapshot.defaultGatewayVersionLabel : "IB Gateway 10.50")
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
        let seedPositions = CanonicalMarket.positions(tick: 0)
        let seedBaseAcct = CanonicalMarket.accountFigures(tick: 0)
        let seedAccount = (resolvedAccountId == seedBaseAcct.accountId && resolvedAccountMode == seedBaseAcct.mode)
            ? seedBaseAcct
            : ((try? AccountFigures(
                accountId: resolvedAccountId,
                mode: resolvedAccountMode,
                currency: "USD",
                netLiquidation: seedBaseAcct.netLiquidation,
                dayPnL: seedBaseAcct.dayPnL,
                unrealizedPnL: seedBaseAcct.unrealizedPnL,
                realizedPnL: seedBaseAcct.realizedPnL,
                excessLiquidity: seedBaseAcct.excessLiquidity,
                buyingPower: seedBaseAcct.buyingPower,
                initialMargin: seedBaseAcct.initialMargin,
                maintenanceMargin: seedBaseAcct.maintenanceMargin,
                cash: seedBaseAcct.cash,
                stockMarketValue: seedBaseAcct.stockMarketValue,
                optionMarketValue: seedBaseAcct.optionMarketValue,
                equityWithLoan: seedBaseAcct.equityWithLoan,
                availableFunds: seedBaseAcct.availableFunds,
                leverage: seedBaseAcct.leverage,
                accruedDividends: seedBaseAcct.accruedDividends,
                accruedInterest: seedBaseAcct.accruedInterest,
                sma: seedBaseAcct.sma,
                cushion: seedBaseAcct.cushion,
                dayTradesRemaining: seedBaseAcct.dayTradesRemaining,
                dayTradesRemainingWindow: seedBaseAcct.dayTradesRemainingWindow,
                asOfLabel: seedBaseAcct.asOfLabel,
                asOfMinuteET: seedBaseAcct.asOfMinuteET,
                asOfTimestamp: seedBaseAcct.asOfTimestamp,
                lookAhead: seedBaseAcct.lookAhead,
                postExpiration: seedBaseAcct.postExpiration
            )) ?? seedBaseAcct)

        self.eventHub = BrokerEventHub(
            initialState: BrokerStateSnapshot(
                connection: initialConnection,
                gatewayInfo: initialGateway,
                account: seedAccount,
                positions: seedPositions,
                openOrders: initialWorking.map(\.order).filter { $0.status.isWorking },
                completedOrders: initialCompleted
            )
        )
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

    /// Sets or clears an explicit price override for deterministic scenario testing (automatically cleared by `resetToCanonicalMoment()`).
    public func setPriceOverride(_ price: Double?, for contract: Contract) {
        catchUpAutomaticClockIfDue()
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        if let price, price.isFinite, price > 0 {
            priceOverrides[key] = KDMath.r2(price)
        } else {
            priceOverrides.removeValue(forKey: key)
        }
    }

    /// Clears all explicit test price overrides.
    public func clearPriceOverrides() {
        priceOverrides.removeAll()
    }

    // MARK: - KeelBroker: Connection & Event Stream

    public nonisolated func events() -> AsyncStream<BrokerEvent> {
        eventHub.subscribe()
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
        if !isConnectionUp && outageLostTick != nil && !isExplicitlyDisconnected {
            await performOutageRecovery()
            startTickerLoopIfNeeded()
            return
        }

        isExplicitlyDisconnected = false
        isConnectionUp = true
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
            .positionsUpdated(pos),
            .ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords)
        ])
    }

    public func disconnect() async {
        stopTickerLoop()
        isExplicitlyDisconnected = true
        isConnectionUp = false
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil
        let brokenGateway = buildGatewayInfoSnapshot()
        eventHub.modifyState { snapshot in
            snapshot.gatewayInfo = brokenGateway
        }
        eventHub.publish(.connectionChanged(.disconnected))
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

    public func accountFigures() async -> AccountFigures {
        catchUpAutomaticClockIfDue()
        let tick = effectiveQuoteTick
        let pos = buildPositions(atTick: tick)
        return buildAccountFigures(atTick: tick, positions: pos)
    }

    public func positions() async -> [Position] {
        catchUpAutomaticClockIfDue()
        return buildPositions(atTick: effectiveQuoteTick)
    }

    public func openOrders() async -> [Order] {
        catchUpAutomaticClockIfDue()
        return currentOpenOrdersList()
    }

    public func completedOrders() async -> [CompletedOrder] {
        catchUpAutomaticClockIfDue()
        return completedOrderRecords
    }

    public func executions(lastNDays: Int) async -> [OrderExecution] {
        catchUpAutomaticClockIfDue()
        let cutoff = -max(1, lastNDays)
        let combined = sessionExecutionsNewestFirst + CanonicalMarket.executions
        return combined.filter { ($0.tradeDayOffset ?? 0) > cutoff }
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
        catchUpAutomaticClockIfDue()
        guard !contracts.isEmpty else { return }
        let activeBatch = subscriptions.subscribeQuotes(contracts)
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)

        guard isConnectionUp, !subscriptions.isPausedByCompetingSession else { return }
        let tick = effectiveQuoteTick
        for contract in activeBatch {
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

    public func unsubscribeQuotes(_ contracts: [Contract]) async {
        catchUpAutomaticClockIfDue()
        guard !contracts.isEmpty else { return }
        subscriptions.unsubscribeQuotes(contracts)
        emitBudgetSnapshot(asOf: currentSimulationTimestamp(forTick: currentTick))
    }

    public func subscribeDepth(_ contract: Contract, rows: Int) async {
        catchUpAutomaticClockIfDue()
        let sub = subscriptions.subscribeDepth(contract, rows: rows)
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)

        guard isConnectionUp else { return }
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
        emitBudgetSnapshot(asOf: currentSimulationTimestamp(forTick: currentTick))
    }

    public func subscribeTimeAndSales(_ contract: Contract) async {
        catchUpAutomaticClockIfDue()
        let added = subscriptions.subscribeTimeAndSales(contract)
        let now = currentSimulationTimestamp(forTick: currentTick)
        emitBudgetSnapshot(asOf: now)

        guard added, isConnectionUp else { return }
        if let latest = ChainAndBookGenerator.timeAndSales(
            contract: contract,
            tick: effectiveQuoteTick,
            count: 1
        ).first {
            eventHub.publish(.tradePrint(contractId: contract.id, print: latest))
        }
    }

    public func unsubscribeTimeAndSales(_ contract: Contract) async {
        catchUpAutomaticClockIfDue()
        subscriptions.unsubscribeTimeAndSales(contract)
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

        let now = currentSimulationTimestamp(forTick: currentTick)
        if keepUpToDate {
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

        var series = BarGenerator.bars(
            contract: contract,
            interval: interval,
            query: query,
            extendedHours: extendedHours
        )
        if keepUpToDate,
           isLiveBarSessionOpen(for: contract, extendedHours: extendedHours, atTick: effectiveQuoteTick),
           query.tradeDate == nil,
           query.untilMinuteET == nil,
           query.endTimestamp == nil,
           let lastBar = series.last,
           let updatedLast = adjustLatestBar(lastBar, for: contract, atTick: effectiveQuoteTick) {
            series[series.count - 1] = updatedLast
        }
        return series
    }

    public func stopLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) async {
        catchUpAutomaticClockIfDue()
        _ = subscriptions.unregisterLiveBars(
            contract: contract,
            interval: interval,
            extendedHours: extendedHours
        )
        emitBudgetSnapshot(asOf: currentSimulationTimestamp(forTick: currentTick))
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
            symbol: contract.symbol,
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
        return ChainAndBookGenerator.expirations(underlying: spec.symbol, tick: effectiveQuoteTick)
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
        return CanonicalMarket.searchSymbols(query: query)
    }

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
        return computeWhatIfPreview(for: request)
    }

    public func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        catchUpAutomaticClockIfDue()
        try validateTradingGatesAndRequest(request)

        let preview = computeWhatIfPreview(for: request)
        let tick = effectiveQuoteTick
        let now = currentSimulationTimestamp(forTick: currentTick)
        let quote = resolveQuote(for: request.contract, atTick: tick)
        let normalizedType = request.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let activeSchedule = BarGenerator.sessionSchedule(for: request.contract)
        let currentSession = activeSchedule.session(at: now)
        let isActiveSession: Bool = {
            if !request.comboLegs.isEmpty {
                return currentSession == .regular
            }
            if request.tif == .opg || normalizedType == "MOC" || normalizedType == "LOC" {
                return false
            }
            switch normalizedType {
            case "MKT", "MTL", "MIDPRICE", "TRAIL MIT", "MIT", "SNAP MKT":
                return currentSession == .regular
            default:
                return request.tradingHours.covers(currentSession)
            }
        }()
        let initial = SimulatedOrderMatcher.initialPlacementPrices(
            for: request,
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
        if let prio = request.adaptivePriority {
            algoParams["adaptivePriority"] = prio.rawValue
        }

        let adj = request.adjustableStop
        let placedOrder: Order
        do {
            placedOrder = try Order(
                id: parentRecordId,
                orderId: parentIBId,
                permId: parentPermId,
                clientId: request.clientId,
                parentId: nil,
                parentPermId: nil,
                accountId: accountId,
                contract: request.contract,
                comboLegs: request.comboLegs,
                side: request.side,
                orderType: normalizedType,
                totalQuantity: request.quantity,
                filledQuantity: 0,
                limitPrice: initial.limitPrice,
                auxPrice: request.auxPrice,
                trailingPercent: request.trailingPercent,
                trailStopPrice: initial.trailStopPrice,
                limitPriceOffset: request.limitPriceOffset,
                percentOffset: request.percentOffset,
                marketCapPrice: (normalizedType == "MIDPRICE" || normalizedType == "REL") ? request.limitPrice : nil,
                tif: request.tif,
                goodTillDate: request.goodTillDate,
                goodAfterTime: request.goodAfterTime,
                tradingHours: request.tradingHours.rawValue,
                outsideRth: request.tradingHours == .extended || request.tradingHours == .earlyDay,
                includeEarly: request.tradingHours == .early || request.tradingHours == .earlyDay,
                displaySize: request.displaySize,
                allOrNone: request.allOrNone,
                ocaGroup: request.ocaGroup,
                ocaType: request.ocaGroup != nil ? 1 : nil,
                transmit: true,
                whatIf: false,
                algoStrategy: request.algoStrategy,
                algoParams: algoParams,
                conditions: request.conditions,
                conditionsCancelOrder: request.conditionsCancelOrder,
                conditionsIgnoreRth: request.conditionsIgnoreRth,
                adjustedOrderType: adj?.isConfigured == true ? "STP" : nil,
                adjustedTriggerPrice: adj?.triggerPrice,
                adjustedStopPrice: adj?.adjustedStopPrice,
                orderRef: request.orderRef,
                status: placedStatus,
                whyHeld: initial.whyHeld,
                rejectReason: nil
            )
        } catch {
            throw BrokerError.scopeViolation(error)
        }

        // Request cancellation of any working orders explicitly superseded by a close order (`core.js` line 468).
        var eventsToEmit: [BrokerEvent] = []
        if !request.cancelsWorkingOrderIds.isEmpty {
            let cancelIds = Set(request.cancelsWorkingOrderIds)
            for idx in workingEntries.indices {
                if cancelIds.contains(workingEntries[idx].order.id),
                   workingEntries[idx].order.status.isWorking,
                   workingEntries[idx].cancelRequestedTick == nil {
                    let pending = SimulatedOrderMatcher.copyOrder(
                        workingEntries[idx].order,
                        status: .pendingCancel
                    )
                    workingEntries[idx].order = pending
                    workingEntries[idx].cancelRequestedTick = currentTick
                    eventsToEmit.append(.orderUpdated(pending))
                }
            }
        }

        workingEntries.append(
            SimulatedWorkingOrderEntry(
                order: placedOrder,
                placedTick: currentTick,
                pendingMarginRejectReason: marginRejectReason,
                isHeldForParent: false,
                closesPosition: request.closesPosition
            )
        )
        eventsToEmit.append(.orderUpdated(placedOrder))

        // Attach protective stop and profit-taker OCA child orders (`GATEWAY-FACTS.md` §Real orders, `core.js` lines 464–467).
        if request.comboLegs.isEmpty,
           let bracket = request.bracket,
           bracket.stopPrice != nil || bracket.targetPrice != nil {
            let ocaName = request.ocaGroup ?? "\(parentPermId)"
            let exitSide = request.side.opposite
            let childOutsideRth = request.tradingHours == .extended || request.tradingHours == .earlyDay
            let childIncludeEarly = request.tradingHours == .early || request.tradingHours == .earlyDay

            if let stopPx = bracket.stopPrice, stopPx > 0 {
                let stopType = (bracket.stopOrderType == "STP") ? "STP" : "STP LMT"
                let stopLimitPx = (stopType == "STP LMT") ? (bracket.stopLimitPrice ?? stopPx) : nil
                let childIBId = allocateIBOrderId()
                let childId = allocateRecordId(prefix: "k")
                if let stopChild = try? Order(
                    id: childId,
                    orderId: childIBId,
                    permId: 100_000 + childIBId,
                    clientId: request.clientId,
                    parentId: parentIBId,
                    parentPermId: parentPermId,
                    accountId: accountId,
                    contract: request.contract,
                    side: exitSide,
                    orderType: stopType,
                    totalQuantity: request.quantity,
                    filledQuantity: 0,
                    limitPrice: stopLimitPx,
                    auxPrice: stopPx,
                    tif: bracket.tif,
                    tradingHours: request.tradingHours.rawValue,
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
                    clientId: request.clientId,
                    parentId: parentIBId,
                    parentPermId: parentPermId,
                    accountId: accountId,
                    contract: request.contract,
                    side: exitSide,
                    orderType: "LMT",
                    totalQuantity: request.quantity,
                    filledQuantity: 0,
                    limitPrice: targetPx,
                    tif: bracket.tif,
                    tradingHours: request.tradingHours.rawValue,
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
                            isHeldForParent: true
                        )
                    )
                    eventsToEmit.append(.orderUpdated(targetChild))
                }
            }
        }

        eventsToEmit.append(.ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords))
        eventHub.publish(eventsToEmit)
        return placedOrder
    }

    public func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed()

        guard let idx = findWorkingEntryIndex(matchingId: id) else {
            throw BrokerError.orderNotFound(id: id)
        }
        let existing = workingEntries[idx].order

        if existing.clientId != clientId {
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

        if let nextHours = patch.tradingHours, nextHours.rawValue != existing.tradingHours {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: HoursSentences.workingOrderKeepsHours
            )
        }

        var resolvedTif = existing.tif
        var resolvedGtd = existing.goodTillDate
        if let nextTif = patch.tif, nextTif != existing.tif {
            let allowedSwitch: Bool
            switch (existing.tif, nextTif) {
            case (.day, .gtc), (.gtc, .day), (_, .ioc):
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
            if (existing.orderType == "MOC" || existing.orderType == "LOC") && nextTif != .day {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "\(existing.orderType == "MOC" ? "Market on Close" : "Limit on Close") is a DAY order only."
                )
            }
            resolvedTif = nextTif
        }
        if let nextGtd = patch.goodTillDate, nextGtd != existing.goodTillDate {
            guard existing.tif == .gtd else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: HoursSentences.workingOrderTifChangeRule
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
            guard nextQty > existing.filledQuantity else {
                throw BrokerError.orderNotModifiable(
                    id: existing.id,
                    reason: "The quantity must be more than the \(KeelFormat.integer(existing.filledQuantity)) already filled."
                )
            }
            resolvedQuantity = nextQty
        }

        let type = existing.orderType.uppercased()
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
        if isMarketPriced && attemptedPriceEdit && patch.quantity == nil && patch.tif == nil {
            throw BrokerError.orderNotModifiable(
                id: existing.id,
                reason: "The market sets this order\u{2019}s price: only its quantity can change here."
            )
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
            if let lim = patch.limitPrice { nextLimit = lim }
        case "STP":
            if let stp = patch.stopPrice ?? patch.limitPrice { nextAux = stp }
        case "STP LMT":
            if let stp = patch.stopPrice { nextAux = stp }
            if let lim = patch.limitPrice { nextLimit = lim }
        case "MIT":
            if let trg = patch.triggerPrice ?? patch.stopPrice { nextAux = trg }
        case "LIT":
            if let trg = patch.triggerPrice ?? patch.stopPrice { nextAux = trg }
            if let lim = patch.limitPrice { nextLimit = lim }
        case "MIDPRICE":
            if let cap = patch.priceCap ?? patch.limitPrice {
                nextLimit = cap
                nextCap = cap
            }
        case "REL":
            if let cap = patch.priceCap ?? patch.limitPrice {
                nextLimit = cap
                nextCap = cap
            }
            if let off = patch.offsetValue {
                if (existing.percentOffset ?? 0) > 0 {
                    nextPercentOffset = off
                    nextAux = nil
                } else {
                    nextAux = off
                    nextPercentOffset = nil
                }
            }
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            let quote = resolveQuote(for: existing.contract, atTick: effectiveQuoteTick)
            let last = quote?.last ?? quote?.midpoint ?? 0.0
            if let trailing = patch.trailing {
                switch trailing.mode {
                case .amount:
                    nextAux = trailing.value
                    nextTrailPct = nil
                case .percent:
                    nextAux = nil
                    nextTrailPct = trailing.value
                }
                if patch.initialStop == nil, last > 0 {
                    let dist = SimulatedOrderMatcher.trailingDollarDistance(
                        auxPrice: nextAux,
                        trailingPercent: nextTrailPct,
                        lastPrice: last
                    )
                    let above = (type == "TRAIL MIT") ? (existing.side == .sell) : (existing.side == .buy)
                    nextTrailStop = SimulatedOrderMatcher.snapPrice(
                        for: existing.contract,
                        rawPrice: last + (above ? dist : -dist)
                    )
                }
            }
            if let initStp = patch.initialStop {
                nextTrailStop = initStp
            }
            if type == "TRAIL LIMIT", let lmtOff = patch.limitPriceOffset {
                nextLimitOffset = lmtOff
            }
        default:
            if existing.isCombo, let lim = patch.limitPrice {
                nextLimit = lim
            }
        }

        let nextDisplaySize = patch.displaySize ?? existing.displaySize
        let nextAdjTrig = patch.adjustableStop?.triggerPrice ?? existing.adjustedTriggerPrice
        let nextAdjStop = patch.adjustableStop?.adjustedStopPrice ?? existing.adjustedStopPrice

        // Evaluate whether the amended size/price exceeds available margin.
        let syntheticReq = BrokerOrderRequest(
            accountId: accountId,
            clientId: existing.clientId,
            contract: existing.contract,
            comboLegs: existing.comboLegs,
            side: existing.side,
            orderType: existing.orderType,
            quantity: resolvedQuantity - existing.filledQuantity,
            limitPrice: nextLimit,
            auxPrice: nextAux,
            trailingPercent: nextTrailPct,
            trailStopPrice: nextTrailStop,
            limitPriceOffset: nextLimitOffset,
            percentOffset: nextPercentOffset,
            tif: resolvedTif,
            goodTillDate: resolvedGtd,
            tradingHours: TradingHoursChoice(rawValue: existing.tradingHours) ?? .regular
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

        let nextStatus: IBOrderStatus = (marginRejectReason != nil)
            ? .preSubmitted
            : (SimulatedOrderMatcher.isTriggerHeldOrderType(type) && !workingEntries[idx].isStopTriggered ? .preSubmitted : .submitted)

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
        if resolvedQuantity != existing.totalQuantity {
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

        eventsToEmit.append(.ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords))
        eventHub.publish(eventsToEmit)
        return modified
    }

    public func cancelOrder(id: String) async throws {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed()

        guard let idx = findWorkingEntryIndex(matchingId: id) else {
            throw BrokerError.orderNotFound(id: id)
        }
        let target = workingEntries[idx].order

        if target.clientId != clientId {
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

        let pending = SimulatedOrderMatcher.copyOrder(target, status: .pendingCancel)
        workingEntries[idx].order = pending
        workingEntries[idx].cancelRequestedTick = currentTick
        workingEntries[idx].pendingMarginRejectReason = nil

        eventHub.publish([
            .orderUpdated(pending),
            .ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords)
        ])
    }

    public func cancelAllOrders() async throws {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed()

        var eventsToEmit: [BrokerEvent] = []
        for idx in workingEntries.indices {
            guard workingEntries[idx].order.status.isWorking,
                  !workingEntries[idx].isHeldForParent,
                  workingEntries[idx].cancelRequestedTick == nil else {
                continue
            }
            let pending = SimulatedOrderMatcher.copyOrder(workingEntries[idx].order, status: .pendingCancel)
            workingEntries[idx].order = pending
            workingEntries[idx].cancelRequestedTick = currentTick
            workingEntries[idx].pendingMarginRejectReason = nil
            eventsToEmit.append(.orderUpdated(pending))
        }

        if !eventsToEmit.isEmpty {
            eventsToEmit.append(.ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords))
            eventHub.publish(eventsToEmit)
        }
    }

    public func exerciseOption(_ request: OptionExerciseRequest) async throws {
        catchUpAutomaticClockIfDue()
        try requireTradingAllowed()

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
                reason: "Only a long option can be exercised. You are short \(KeelFormat.integer(abs(heldQty))) \(request.contract.displayLabel): the holder decides, and IBKR assigns you if it is exercised."
            )
        }
        guard heldQty >= request.quantity else {
            throw BrokerError.exerciseNotAllowed(
                reason: "Only a long option can be exercised. You hold \(KeelFormat.integer(max(0, heldQty))) \(request.contract.displayLabel)."
            )
        }

        let now = currentSimulationTimestamp(forTick: currentTick)
        guard var optHolding = holdingsByKey[key] else {
            throw BrokerError.exerciseNotAllowed(reason: "Option position not found.")
        }

        if request.action == .exercise {
            // Settle option contracts into underlying stock shares at strike (`review.js` line 99).
            let exercisedPremiumCost = Double(request.quantity * opt.multiplier) * optHolding.averagePrice
            optHolding.quantity -= request.quantity
            optHolding.wasTouchedThisSession = true
            if optHolding.quantity == 0 {
                optHolding.averagePrice = 0.0
            }
            holdingsByKey[key] = optHolding

            let stockShares = request.quantity * opt.multiplier
            let signedShares = (opt.right == .call) ? stockShares : -stockShares
            if let stockContract = CanonicalMarket.contract(for: request.contract.symbol) {
                let effectiveCostPerShare = (opt.right == .call)
                    ? KDMath.rd(opt.strike + (exercisedPremiumCost / Double(stockShares)), 4)
                    : KDMath.rd(max(0.01, opt.strike - (exercisedPremiumCost / Double(stockShares))), 4)
                applyUnderlyingPositionAdjustment(
                    contract: stockContract,
                    signedQuantity: signedShares,
                    fillPrice: effectiveCostPerShare
                )
            }
            let cashChange = (opt.right == .call ? -1.0 : 1.0) * Double(stockShares) * opt.strike
            sessionCashDelta = KDMath.r2(sessionCashDelta + cashChange)
            sessionFillCount += 1
        } else {
            // Lapse (`do not exercise`): long option expires worthless (`review.js` line 99).
            let lostBasis = KDMath.r2(-Double(request.quantity * opt.multiplier) * optHolding.averagePrice)
            optHolding.quantity -= request.quantity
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
            .positionsUpdated(pos),
            .accountUpdated(acct),
            .accountPnLUpdated(
                LiveAccountPnLUpdate(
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
        advanceSingleTick()
    }

    public func setHoldPrices(_ hold: Bool) async {
        // Settle any clock elapsed under the PREVIOUS `holdPrices` setting first.
        catchUpAutomaticClockIfDue()
        holdPrices = hold
    }

    public func setConnectionUp(_ up: Bool) async {
        catchUpAutomaticClockIfDue()
        if up {
            guard !isConnectionUp else { return }
            isExplicitlyDisconnected = false
            if outageLostTick != nil {
                await performOutageRecovery()
            } else {
                isConnectionUp = true
                let conn = buildConnectionState()
                let gw = buildGatewayInfoSnapshot()
                eventHub.publish([.connectionChanged(conn), .gatewayInfoUpdated(gw)])
            }
        } else {
            guard isConnectionUp else { return }
            let lostAt = currentSimulationTimestamp(forTick: currentTick)
            isConnectionUp = false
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

    public func resetToCanonicalMoment() async {
        currentTick = 0
        holdPrices = false
        isConnectionUp = true
        isExplicitlyDisconnected = false
        isReadOnly = false
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil
        clockBaselineTimestamp = clock.now
        lastEvaluatedMinuteET = EasternWallTime(date: clock.now).minuteOfDay

        subscriptions.reset()
        priceOverrides.removeAll()
        delayedNoticeEmittedSymbols.removeAll()

        sessionExecutionsNewestFirst.removeAll()
        sessionCashDelta = 0.0
        sessionCommissionTotal = 0.0
        sessionRealizedTotal = 0.0
        sessionInitMarginDelta = 0.0
        sessionMaintMarginDelta = 0.0
        sessionFillCount = 0
        nextSequenceNumber = 1
        nextIBOrderId = 4_201

        var resetHoldings: [String: SessionPositionEntry] = [:]
        var resetOrder: [String] = []
        for seed in CanonicalMarket.rawPositions {
            let posContract: Contract? = seed.isOption
                ? CanonicalMarket.heldTSLAPutContract
                : CanonicalMarket.contract(for: seed.symbol)
            guard let posContract else { continue }
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: posContract)
            resetHoldings[key] = SessionPositionEntry(
                id: seed.id,
                contract: posContract,
                seedCanonicalDayPnL: seed.canonicalDayPnL,
                seedCanonicalMark: seed.canonicalMark,
                seedPreviousClose: seed.previousClose,
                seedInitialRealized: seed.id == "AAPL" ? 412.60 : nil,
                isCanonicalHeldTSLAPut: seed.isOption,
                quantity: seed.quantity,
                averagePrice: seed.averagePrice,
                deltaUnitsToday: 0,
                deltaCostToday: 0.0,
                sessionRealizedPnL: 0.0,
                wasTouchedThisSession: false
            )
            resetOrder.append(key)
        }
        holdingsByKey = resetHoldings
        holdingKeyOrder = resetOrder
        workingEntries = CanonicalMarket.openOrders.map { ord in
            SimulatedWorkingOrderEntry(order: ord, placedTick: -1)
        }
        completedOrderRecords = CanonicalMarket.completedOrdersToday

        if isTickerRunning {
            nextScheduledClockDeadline = clock.now.addingTimeInterval(tickIntervalSeconds)
        }

        let conn = buildConnectionState()
        let gw = buildGatewayInfoSnapshot()
        let pos = buildPositions(atTick: 0)
        let acct = buildAccountFigures(atTick: 0, positions: pos)
        eventHub.publish([
            .connectionChanged(conn),
            .gatewayInfoUpdated(gw),
            .accountUpdated(acct),
            .positionsUpdated(pos),
            .ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords)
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
        guard isTickerRunning, let deadline = nextScheduledClockDeadline else { return }
        let now = clock.now
        guard now >= deadline else { return }

        let delta = now.timeIntervalSince(deadline)
        let extraIntervals = max(0, Int(floor(delta / tickIntervalSeconds)))
        let totalIntervals = 1 + extraIntervals
        nextScheduledClockDeadline = deadline.addingTimeInterval(Double(totalIntervals) * tickIntervalSeconds)

        guard !holdPrices && !isExplicitlyDisconnected else { return }
        let stepsToRun = min(totalIntervals, Self.maxAutomaticCatchUpTicksPerWake)
        for _ in 0..<stepsToRun {
            advanceSingleTick()
        }
    }

    private func advanceSingleTick() {
        guard !isExplicitlyDisconnected else { return }
        currentTick += 1

        if !isConnectionUp {
            if let lostTick = outageLostTick, let lostAt = outageLostAt {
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
        if !subscriptions.isPausedByCompetingSession {
            for contract in subscriptions.quoteContracts {
                if let q = resolveQuote(for: contract, atTick: currentTick) {
                    tickEvents.append(.quoteUpdated(contractId: contract.id, quote: q))
                    if contract.kind == .option, let greeks = q.greeks {
                        tickEvents.append(.optionGreeksUpdated(contract: contract, greeks: greeks))
                    }
                }
            }
            let tickNow = currentSimulationTimestamp(forTick: currentTick)
            for depthSub in subscriptions.depthSubscriptions {
                let book = ChainAndBookGenerator.orderBook(
                    contract: depthSub.contract,
                    tick: currentTick,
                    levels: depthSub.rows,
                    at: tickNow
                )
                tickEvents.append(.depthUpdated(contractId: depthSub.contract.id, book: book))
            }
            for tapeContract in subscriptions.timeAndSalesContracts {
                if tapeContract.kind == .option,
                   BarGenerator.sessionSchedule(for: tapeContract).session(at: tickNow) == .closed {
                    continue
                }
                if let latestPrint = ChainAndBookGenerator.timeAndSales(
                    contract: tapeContract,
                    tick: currentTick,
                    count: 1
                ).first {
                    tickEvents.append(.tradePrint(contractId: tapeContract.id, print: latestPrint))
                }
            }
            for barSub in subscriptions.liveBarSubscriptions {
                if let liveBar = latestLiveBar(for: barSub, atTick: currentTick) {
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
        }

        // 2. Evaluate working orders on `currentTick`.
        let orderOutcome = evaluateOrdersAtTick(currentTick)
        tickEvents.append(contentsOf: orderOutcome.events)

        // 3. Emit live account and position P&L updates.
        let pos = buildPositions(atTick: currentTick)
        let acct = buildAccountFigures(atTick: currentTick, positions: pos)
        if orderOutcome.fillsCount > 0 {
            tickEvents.append(.positionsUpdated(pos))
            tickEvents.append(.accountUpdated(acct))
        }
        tickEvents.append(
            .accountPnLUpdated(
                LiveAccountPnLUpdate(
                    dayPnL: acct.dayPnL,
                    unrealizedPnL: acct.unrealizedPnL,
                    realizedPnL: acct.realizedPnL
                )
            )
        )
        for p in pos {
            tickEvents.append(
                .positionPnLUpdated(
                    positionId: p.id,
                    marketPrice: p.marketPrice,
                    dayPnL: p.dayPnL,
                    unrealizedPnL: p.unrealizedPnL,
                    realizedPnL: p.realizedPnL
                )
            )
        }

        let currentGateway = buildGatewayInfoSnapshot()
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
        outageLostTick = nil
        outageLostAt = nil
        outageRetryAttempts = 0
        outageFrozenOverrides = nil

        var recoveryEvents: [BrokerEvent] = [
            .connectionChanged(buildConnectionState()),
            .gatewayInfoUpdated(buildGatewayInfoSnapshot())
        ]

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
                LiveAccountPnLUpdate(
                    dayPnL: acct.dayPnL,
                    unrealizedPnL: acct.unrealizedPnL,
                    realizedPnL: acct.realizedPnL
                )
            )
        )
        recoveryEvents.append(.positionsUpdated(pos))
        recoveryEvents.append(.ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords))

        if !subscriptions.isPausedByCompetingSession {
            for contract in subscriptions.quoteContracts {
                if let q = resolveQuote(for: contract, atTick: currentTick) {
                    recoveryEvents.append(.quoteUpdated(contractId: contract.id, quote: q))
                    if contract.kind == .option, let greeks = q.greeks {
                        recoveryEvents.append(.optionGreeksUpdated(contract: contract, greeks: greeks))
                    }
                }
            }
            for depthSub in subscriptions.depthSubscriptions {
                recoveryEvents.append(
                    .depthUpdated(
                        contractId: depthSub.contract.id,
                        book: ChainAndBookGenerator.orderBook(
                            contract: depthSub.contract,
                            tick: currentTick,
                            levels: depthSub.rows,
                            at: restoredAt
                        )
                    )
                )
            }
            for barSub in subscriptions.liveBarSubscriptions {
                if let liveBar = latestLiveBar(for: barSub, atTick: currentTick) {
                    recoveryEvents.append(
                        .liveBarUpdated(
                            contract: barSub.contract,
                            interval: barSub.interval,
                            extendedHours: barSub.extendedHours,
                            bar: liveBar
                        )
                    )
                }
            }
        }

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
        let prevMinute = lastEvaluatedMinuteET
        lastEvaluatedMinuteET = minuteET
        let session = BarGenerator.session(dayOffset: dayOffset, minuteET: minuteET)
        let isTrading = BarGenerator.isTradingDay(dayOffset: dayOffset)
        let closeMin = BarGenerator.closeMinuteET(dayOffset: dayOffset)

        let prePos = buildPositions(atTick: tick)
        let preAcct = buildAccountFigures(atTick: tick, positions: prePos)
        let overridesSnapshot = priceOverrides

        let matchContext = SimulatedMatchContext(
            tick: tick,
            timestamp: timestamp,
            dayOffset: dayOffset,
            minuteET: minuteET,
            previousMinuteET: prevMinute,
            session: session,
            isTradingDay: isTrading,
            regularCloseMinuteET: closeMin,
            accountCushion: preAcct.computedCushion,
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

        var cancelWordsByOrderId: [String: String] = [:]
        for cancellation in outcome.cancellations {
            let cancelledOrder = cancellation.order
            let reasonSuffix = cancelledOrder.filledQuantity > 0
                ? " (\(KeelFormat.integer(cancelledOrder.filledQuantity)) of \(KeelFormat.integer(cancelledOrder.totalQuantity)) had filled)"
                : ""
            cancelWordsByOrderId[cancelledOrder.id] = cancellation.reason + reasonSuffix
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
                        completedAt: timestamp,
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
        for slice in outcome.fillSlices {
            let fillSession: SessionKind
            if slice.contract.kind == .option {
                fillSession = BarGenerator.sessionSchedule(for: slice.contract).session(at: timestamp)
            } else {
                fillSession = session
            }
            if let exec = applyFillSliceToLedger(
                slice,
                timestamp: timestamp,
                session: fillSession,
                tradeDayOffset: tradeDayOffset
            ) {
                emitted.append(.executionRecorded(exec))
            }
        }

        for rejection in outcome.rejections {
            emitted.append(
                .orderRejected(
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
                    orderId: cancelledOrder.id,
                    reason: fullReason,
                    timestamp: timestamp
                )
            )
        }

        if !outcome.updatedOrders.isEmpty {
            emitted.append(.ordersSnapshot(open: currentOpenOrdersList(), completed: completedOrderRecords))
        }

        return (outcome.totalOrderFillEvents, emitted)
    }

    private func applyFillSliceToLedger(
        _ slice: SimulatedFillSlice,
        timestamp: Date,
        session: SessionKind,
        tradeDayOffset: Int
    ) -> OrderExecution? {
        let contract = slice.contract
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        let mult = contract.multiplier
        let signedQty = (slice.side == .buy) ? slice.quantity : -slice.quantity
        let isOption = (contract.kind == .option)

        let existing = holdingsByKey[key]
        let prevQty = existing?.quantity ?? 0
        let prevAvg = existing?.averagePrice ?? 0.0

        let commission: Double
        let initMarginChange: Double
        if isOption {
            commission = KDMath.r2(0.65 * Double(slice.quantity))
            let underlyingSpot = resolveUnderlyingSpot(symbol: contract.symbol, atTick: effectiveQuoteTick)
            let nextQty = prevQty + signedQty
            let prevShortUnits = max(0, -prevQty)
            let nextShortUnits = max(0, -nextQty)
            initMarginChange = KDMath.r2(Double(nextShortUnits - prevShortUnits) * Double(mult) * underlyingSpot * 0.20)
        } else {
            commission = TicketCalculator.stockTieredCommission(shares: slice.quantity, price: slice.price)
            initMarginChange = KDMath.r2(
                TicketCalculator.stockInitialMarginChange(
                    contract: contract,
                    side: slice.side,
                    heldQuantity: prevQty,
                    orderQuantity: slice.quantity,
                    price: slice.price
                )
            )
        }
        let maintMarginChange = KDMath.r2(initMarginChange * 0.8)

        let closedUnits: Int
        if prevQty != 0 && ((prevQty > 0) != (signedQty > 0)) {
            closedUnits = min(slice.quantity, abs(prevQty))
        } else {
            closedUnits = 0
        }
        let realized: Double?
        if closedUnits > 0 {
            let dir: Double = (prevQty > 0) ? 1.0 : -1.0
            let closeCommission: Double = (closedUnits == slice.quantity)
                ? commission
                : (commission * Double(closedUnits) / Double(slice.quantity))
            realized = KDMath.r2((slice.price - prevAvg) * Double(closedUnits * mult) * dir - closeCommission)
        } else {
            realized = nil
        }

        let updatedBasis = Position.averagePriceAfterFill(
            previousQuantity: prevQty,
            previousAveragePrice: prevAvg,
            fillSide: slice.side,
            fillQuantity: slice.quantity,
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
            entry.deltaCostToday = KDMath.r2(entry.deltaCostToday + Double(signedQty) * slice.price)
            entry.sessionRealizedPnL = KDMath.r2(entry.sessionRealizedPnL + (realized ?? 0.0))
            entry.wasTouchedThisSession = true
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
                deltaCostToday: KDMath.r2(Double(signedQty) * slice.price),
                sessionRealizedPnL: realized ?? 0.0,
                wasTouchedThisSession: true
            )
            holdingKeyOrder.append(key)
        }

        sessionCashDelta = KDMath.r2(sessionCashDelta - Double(signedQty * mult) * slice.price - commission)
        sessionCommissionTotal = KDMath.r2(sessionCommissionTotal + commission)
        sessionRealizedTotal = KDMath.r2(sessionRealizedTotal + (realized ?? 0.0))
        sessionInitMarginDelta = KDMath.r2(sessionInitMarginDelta + initMarginChange)
        sessionMaintMarginDelta = KDMath.r2(sessionMaintMarginDelta + maintMarginChange)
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
            quantity: slice.quantity,
            price: slice.price,
            venue: slice.venue,
            timestamp: timestamp,
            session: session.rawValue,
            tradeDayOffset: tradeDayOffset,
            commission: commission,
            realizedPnL: realized,
            source: .ibGateway
        ) else {
            return nil
        }
        sessionExecutionsNewestFirst.insert(execution, at: 0)
        return execution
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
        let newQty = prevQty + signedQuantity
        let newAvg: Double
        if newQty == 0 {
            newAvg = 0.0
        } else if prevQty == 0 || ((prevQty > 0) == (signedQuantity > 0)) {
            newAvg = KDMath.rd(
                (prevAvg * Double(abs(prevQty)) + fillPrice * Double(abs(signedQuantity))) / Double(abs(newQty)),
                4
            )
        } else if abs(signedQuantity) > abs(prevQty) {
            newAvg = fillPrice
        } else {
            newAvg = prevAvg
        }

        if var entry = holdingsByKey[key] {
            entry.quantity = newQty
            entry.averagePrice = newAvg
            entry.deltaUnitsToday += signedQuantity
            entry.deltaCostToday = KDMath.r2(entry.deltaCostToday + Double(signedQuantity) * fillPrice)
            entry.wasTouchedThisSession = true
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
                deltaCostToday: KDMath.r2(Double(signedQuantity) * fillPrice),
                sessionRealizedPnL: 0.0,
                wasTouchedThisSession: true
            )
            holdingKeyOrder.append(key)
        }
    }

    // MARK: - Private Account, Positions, Preview, and Quote Builders

    private var activeClientOverrides: [String: Double] {
        isConnectionUp ? priceOverrides : (outageFrozenOverrides ?? priceOverrides)
    }

    private func buildPositions(atTick tick: Int) -> [Position] {
        let clientOverrides = activeClientOverrides
        if sessionFillCount == 0 && clientOverrides.isEmpty {
            return CanonicalMarket.positions(tick: tick)
        }

        var result: [Position] = []
        for key in holdingKeyOrder {
            guard let entry = holdingsByKey[key], entry.quantity != 0 else { continue }
            let mult = entry.contract.multiplier
            let underlyingLast = resolveUnderlyingSpot(symbol: entry.contract.symbol, atTick: tick)
            let quote = resolveQuote(for: entry.contract, atTick: tick)

            let markPrice: Double
            let greeks: OptionGreeks?
            if entry.isCanonicalHeldTSLAPut && clientOverrides[key] == nil {
                let tslaStockKey = CanonicalMarket.contract(for: "TSLA")?.id ?? "stock:TSLA"
                let hasUnderlyingOverride = clientOverrides[tslaStockKey] != nil
                markPrice = (tick == 0 && !hasUnderlyingOverride)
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
            } else if entry.contract.kind == .option {
                markPrice = quote?.markPrice ?? quote?.midpoint ?? quote?.last ?? entry.averagePrice
                greeks = quote?.greeks
            } else {
                markPrice = quote?.last ?? underlyingLast
                greeks = nil
            }

            let baseSeedPnL: Double
            if let seedDay = entry.seedCanonicalDayPnL, let seedMark = entry.seedCanonicalMark {
                let origQty = entry.quantity - entry.deltaUnitsToday
                baseSeedPnL = seedDay + Double(origQty * mult) * (markPrice - seedMark)
            } else {
                baseSeedPnL = 0.0
            }
            let intradayFillPnL = Double(mult) * (Double(entry.deltaUnitsToday) * markPrice - entry.deltaCostToday)
            let dayPnL = KDMath.r2(baseSeedPnL + intradayFillPnL)
            let unrealized = KDMath.r2((markPrice - entry.averagePrice) * Double(entry.quantity * mult))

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
                marketPrice: markPrice,
                previousClose: entry.seedPreviousClose ?? quote?.previousClose,
                dayPnL: dayPnL,
                unrealizedPnL: unrealized,
                realizedPnL: realizedToday,
                greeks: greeks
            ) {
                result.append(pos)
            }
        }
        return result
    }

    private func buildAccountFigures(atTick tick: Int, positions: [Position]) -> AccountFigures {
        let base = CanonicalMarket.accountFigures(tick: tick)
        if sessionFillCount == 0 && activeClientOverrides.isEmpty {
            if accountId == base.accountId && accountMode == base.mode {
                return base
            }
        }

        let liveDayPnL = KDMath.r2(positions.reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) })
        let liveUnrealized = KDMath.r2(positions.reduce(0.0) { $0 + ($1.unrealizedPnL ?? 0.0) })

        if sessionFillCount == 0 {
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
        let initMargin = KDMath.r2(max(0.0, base.initialMargin + sessionInitMarginDelta))
        let maintMargin = KDMath.r2(max(0.0, base.maintenanceMargin + sessionMaintMarginDelta))
        let excessLiq = KDMath.r2(ewl - maintMargin)
        let availFunds = KDMath.r2(ewl - initMargin)
        let buyingPower = KDMath.r2(max(0.0, base.buyingPower - 4.0 * sessionInitMarginDelta - 4.0 * sessionCommissionTotal))
        let realized = KDMath.r2(base.realizedPnL + sessionRealizedTotal)
        let leverage = netLiq > 0 ? KDMath.r2((abs(stockMV) + abs(optionMV)) / netLiq) : 0.0
        let cushion = AccountProjection.computeCushion(excessLiquidity: excessLiq, netLiquidation: netLiq)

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
            dayTradesRemaining: base.dayTradesRemaining,
            dayTradesRemainingWindow: base.dayTradesRemainingWindow,
            asOfLabel: base.asOfLabel,
            asOfMinuteET: base.asOfMinuteET,
            asOfTimestamp: base.asOfTimestamp,
            lookAhead: base.lookAhead,
            postExpiration: base.postExpiration
        ) {
            return updated
        }
        return base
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
            commMin = KDMath.r2(0.65 * Double(optContracts) + stkMin)
            commMax = KDMath.r2(1.10 * Double(optContracts) + stkMax)
            let notional = KDMath.r2(Double(request.quantity) * 100.0 * abs(px))
            di = request.side == .buy
                ? notional
                : KDMath.r2(max(notional, Double(max(1, optContracts)) * 100.0 * spot * 0.10))
            dm = KDMath.r2(di * 0.8)
        } else if request.contract.kind == .option {
            commMin = KDMath.r2(0.65 * Double(request.quantity))
            commMax = KDMath.r2(1.10 * Double(request.quantity))
            let notional = KDMath.r2(Double(request.quantity * request.contract.multiplier) * max(0.01, px))
            let spot = resolveUnderlyingSpot(symbol: request.contract.symbol, atTick: tick)
            di = (request.side == .buy)
                ? notional
                : KDMath.r2(max(notional * 0.25, Double(request.quantity * request.contract.multiplier) * spot * 0.20))
            dm = KDMath.r2(di * 0.8)
        } else {
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: request.contract)
            let heldQty = holdingsByKey[key]?.quantity ?? 0
            di = KDMath.r2(
                TicketCalculator.stockInitialMarginChange(
                    contract: request.contract,
                    side: request.side,
                    heldQuantity: heldQty,
                    orderQuantity: request.quantity,
                    price: px
                )
            )
            dm = KDMath.r2(di * 0.8)
            commMin = TicketCalculator.stockTieredCommission(shares: request.quantity, price: px)
            commMax = KDMath.r2(commMin + Double(request.quantity) * 0.003)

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
        return Self.resolveQuoteStatic(
            for: contract,
            atTick: tick,
            overrides: activeClientOverrides,
            timestamp: now
        )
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
        guard let overridePx = overrides[key] else {
            return base
        }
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
            lastTradeTimestamp: base.lastTradeTimestamp
        )
    }

    private func isLiveBarSessionOpen(
        for contract: Contract,
        extendedHours: Bool,
        atTick tick: Int
    ) -> Bool {
        guard contract.kind == .option else {
            return true
        }
        let now = currentSimulationTimestamp(forTick: tick)
        let optSession = BarGenerator.sessionSchedule(for: contract).session(at: now)
        guard optSession != .closed else {
            return false
        }
        return extendedHours || optSession == .regular
    }

    private func latestLiveBar(for sub: SimulatedLiveBarSubscription, atTick tick: Int) -> Bar? {
        guard isLiveBarSessionOpen(for: sub.contract, extendedHours: sub.extendedHours, atTick: tick) else {
            return nil
        }
        let recent = BarGenerator.bars(
            contract: sub.contract,
            interval: sub.interval,
            query: .latest(count: 2),
            extendedHours: sub.extendedHours
        )
        guard let lastBar = recent.last else { return nil }
        return adjustLatestBar(lastBar, for: sub.contract, atTick: tick) ?? lastBar
    }

    private func adjustLatestBar(_ bar: Bar, for contract: Contract, atTick tick: Int) -> Bar? {
        guard let q = resolveQuote(for: contract, atTick: tick),
              let livePx = q.last ?? q.markPrice else {
            return nil
        }
        return Bar(
            timestamp: bar.timestamp,
            open: bar.open,
            high: max(bar.high, livePx),
            low: min(bar.low, livePx),
            close: livePx,
            volume: bar.volume + max(0, tick) * 100,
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

    private func requireTradingAllowed() throws(BrokerError) {
        guard isConnectionUp && !isExplicitlyDisconnected else {
            throw .notConnected
        }
        guard !isReadOnly else {
            throw .readOnlyAPI()
        }
    }

    private func validateTradingGatesAndRequest(_ request: BrokerOrderRequest) throws(BrokerError) {
        try requireTradingAllowed()

        guard request.contract.isTradable else {
            throw .scopeViolation(.indexNotTradable(symbol: request.contract.symbol))
        }
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: request.contract.symbol) else {
            throw .unknownSymbol(request.contract.symbol)
        }
        if let ineligible = spec.ineligibilityReasons.first {
            throw .invalidOrderRequest("IB says your account cannot trade this: \(ineligible)")
        }
        guard request.quantity >= 1 else {
            throw .invalidOrderRequest("Order quantity must be at least 1.")
        }
        for leg in request.comboLegs {
            if let legContract = leg.contract {
                guard legContract.isTradable else {
                    throw .scopeViolation(.indexNotTradable(symbol: legContract.symbol))
                }
                guard CanonicalMarket.rawInstrumentSpec(for: legContract.symbol) != nil else {
                    throw .unknownSymbol(legContract.symbol)
                }
            }
        }
        if !request.comboLegs.isEmpty && request.tradingHours != .regular {
            throw .invalidOrderRequest(OrderValidator.comboRegularOnlyReason)
        }
        if request.contract.kind == .option && request.comboLegs.isEmpty {
            if request.tradingHours.requiresEarlySession {
                throw .invalidOrderRequest(HoursSentences.earlyNotForOptions)
            }
            if request.tradingHours == .extended {
                let optSchedule = BarGenerator.sessionSchedule(for: request.contract)
                if !optSchedule.hasExtendedSessions {
                    throw .invalidOrderRequest(HoursSentences.optionsRegularOnly)
                }
            }
        }
        if (request.tradingHours == .early || request.tradingHours == .earlyDay)
            && serverVersion < HoursSentences.earlyMinimumServerVersion {
            throw .invalidOrderRequest(HoursSentences.earlyNeedsGateway1053)
        }
        if request.tradingHours == .earlyDay {
            throw .earlyDayUnsupported()
        }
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
            budget: subscriptions.budget(asOf: now)
        )
    }

    private func emitBudgetSnapshot(asOf now: Date) {
        let budget = subscriptions.budget(asOf: now)
        eventHub.publish(.dataBudgetUpdated(budget))
    }

    private func currentOpenOrdersList() -> [Order] {
        workingEntries
            .map(\.order)
            .filter { $0.status.isWorking }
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
        let clockNow = clock.now
        let tickSeconds = KDMath.jsRound(Double(max(0, tick)) * 1.5)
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
