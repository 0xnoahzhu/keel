import Foundation
import KeelDomain

/// Active keep-up-to-date candlestick subscription tracked by `SimulatedSubscriptionTracker`.
public struct SimulatedLiveBarSubscription: Sendable, Hashable, Codable {
    public let contract: Contract
    public let interval: BarInterval
    public let extendedHours: Bool

    public init(contract: Contract, interval: BarInterval, extendedHours: Bool) {
        self.contract = contract
        self.interval = interval
        self.extendedHours = extendedHours
    }
}

/// Active Level 2 market-depth book subscription tracked by `SimulatedSubscriptionTracker`.
public struct SimulatedDepthSubscription: Sendable, Hashable, Codable {
    public let contract: Contract
    public let rows: Int

    public init(contract: Contract, rows: Int) {
        self.contract = contract
        self.rows = max(1, rows)
    }
}

/// Tracks active quote, Level 2 depth, Time & Sales, scanner, keep-up-to-date bar, and 10-minute rolling history budgets for `SimulatedBroker` (`KD.BUDGET`, `settings.js`).
public struct SimulatedSubscriptionTracker: Sendable {
    public static let historyWindowSeconds: TimeInterval = 600.0

    private struct WeightedHistoryStamp: Sendable, Hashable {
        let timestamp: Date
        let weight: Int
    }

    public let marketDataLinesLimit: Int
    public let depthLinesLimit: Int
    public let tickByTickStreamsLimit: Int
    public let scannersLimit: Int
    public let scannerRowsLimit: Int
    public let historyRequestsPer10MinLimit: Int
    public let accountRefreshMinutes: Int

    /// Active streaming quote subscriptions in least-recently-used (`oldest -> newest`) order.
    public private(set) var quoteContracts: [Contract] = []
    /// Active Level 2 order-book subscriptions in least-recently-used (`oldest -> newest`) order (`<= 3`).
    public private(set) var depthSubscriptions: [SimulatedDepthSubscription] = []
    /// Active Time & Sales tick-by-tick subscriptions in least-recently-used (`oldest -> newest`) order (`<= 3`).
    public private(set) var timeAndSalesContracts: [Contract] = []
    /// Active `keepUpToDate` bar subscriptions.
    public private(set) var liveBarSubscriptions: [SimulatedLiveBarSubscription] = []
    /// Active market scanner codes in least-recently-used (`oldest -> newest`) order (`<= 10`).
    public private(set) var activeScannerCodes: [String] = []
    /// Whether quotes are paused due to a competing live session (`10197`).
    public var isPausedByCompetingSession: Bool = false

    private var historyStamps: [WeightedHistoryStamp] = []

    public init(
        marketDataLinesLimit: Int = BrokerDataBudget.defaultMarketDataLinesLimit,
        depthLinesLimit: Int = BrokerDataBudget.defaultDepthLinesLimit,
        tickByTickStreamsLimit: Int = BrokerDataBudget.defaultTickByTickStreamsLimit,
        scannersLimit: Int = BrokerDataBudget.defaultScannersLimit,
        scannerRowsLimit: Int = BrokerDataBudget.defaultScannerRowsLimit,
        historyRequestsPer10MinLimit: Int = BrokerDataBudget.defaultHistoryPer10MinLimit,
        accountRefreshMinutes: Int = BrokerDataBudget.defaultAccountRefreshMinutes
    ) {
        self.marketDataLinesLimit = max(1, marketDataLinesLimit)
        self.depthLinesLimit = max(1, depthLinesLimit)
        self.tickByTickStreamsLimit = max(1, tickByTickStreamsLimit)
        self.scannersLimit = max(1, scannersLimit)
        self.scannerRowsLimit = max(1, scannerRowsLimit)
        self.historyRequestsPer10MinLimit = max(1, historyRequestsPer10MinLimit)
        self.accountRefreshMinutes = max(1, accountRefreshMinutes)
    }

    // MARK: - Quotes (`<= 100` Shared Market Data Lines)

    /// Subscribes `contracts` to streaming quotes, refreshing recency and evicting the oldest lines when exceeding `marketDataLinesLimit`.
    @discardableResult
    public mutating func subscribeQuotes(_ contracts: [Contract]) -> [Contract] {
        var activeBatch: [Contract] = []
        for contract in contracts {
            let key = Self.subscriptionKey(for: contract)
            quoteContracts.removeAll { Self.subscriptionKey(for: $0) == key }
            quoteContracts.append(contract)
            activeBatch.append(contract)
            while quoteContracts.count > marketDataLinesLimit {
                let evicted = quoteContracts.removeFirst()
                let evictedKey = Self.subscriptionKey(for: evicted)
                activeBatch.removeAll { Self.subscriptionKey(for: $0) == evictedKey }
            }
        }
        return activeBatch
    }

    /// Unsubscribes `contracts` from streaming quotes.
    public mutating func unsubscribeQuotes(_ contracts: [Contract]) {
        guard !contracts.isEmpty else { return }
        let keys = Set(contracts.map(Self.subscriptionKey(for:)))
        quoteContracts.removeAll { keys.contains(Self.subscriptionKey(for: $0)) }
    }

    // MARK: - Level 2 Market Depth (`<= 3` Books, LRU Eviction)

    /// Subscribes `contract` to Level 2 depth, evicting the least-recently-used book when opening more than `depthLinesLimit` (`settings.js`).
    ///
    /// Indices do not have an order book and therefore do not consume a depth line.
    @discardableResult
    public mutating func subscribeDepth(_ contract: Contract, rows: Int) -> SimulatedDepthSubscription? {
        guard contract.kind.hasOrderBook else { return nil }
        let clampedRows = max(1, rows)
        let key = Self.subscriptionKey(for: contract)
        depthSubscriptions.removeAll { Self.subscriptionKey(for: $0.contract) == key }
        let sub = SimulatedDepthSubscription(contract: contract, rows: clampedRows)
        depthSubscriptions.append(sub)
        while depthSubscriptions.count > depthLinesLimit {
            depthSubscriptions.removeFirst()
        }
        return sub
    }

    /// Unsubscribes `contract` from Level 2 depth.
    public mutating func unsubscribeDepth(_ contract: Contract) {
        let key = Self.subscriptionKey(for: contract)
        depthSubscriptions.removeAll { Self.subscriptionKey(for: $0.contract) == key }
    }

    // MARK: - Time & Sales (`<= 3` Tick-by-Tick Streams, LRU Eviction)

    /// Subscribes `contract` to Time & Sales prints, replacing the oldest stream when exceeding `tickByTickStreamsLimit` (`settings.js`).
    ///
    /// Indices have no trade tape and do not consume a tick-by-tick stream.
    @discardableResult
    public mutating func subscribeTimeAndSales(_ contract: Contract) -> Bool {
        guard contract.kind != .index else { return false }
        let key = Self.subscriptionKey(for: contract)
        timeAndSalesContracts.removeAll { Self.subscriptionKey(for: $0) == key }
        timeAndSalesContracts.append(contract)
        while timeAndSalesContracts.count > tickByTickStreamsLimit {
            timeAndSalesContracts.removeFirst()
        }
        return true
    }

    /// Unsubscribes `contract` from Time & Sales prints.
    public mutating func unsubscribeTimeAndSales(_ contract: Contract) {
        let key = Self.subscriptionKey(for: contract)
        timeAndSalesContracts.removeAll { Self.subscriptionKey(for: $0) == key }
    }

    // MARK: - Keep-Up-To-Date Bars, Scanners, and 10-Minute Historical Pacing Window

    /// Registers a `keepUpToDate` live candlestick subscription.
    public mutating func registerLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) {
        let key = Self.subscriptionKey(for: contract)
        liveBarSubscriptions.removeAll {
            Self.subscriptionKey(for: $0.contract) == key
                && $0.interval == interval
                && $0.extendedHours == extendedHours
        }
        liveBarSubscriptions.append(
            SimulatedLiveBarSubscription(
                contract: contract,
                interval: interval,
                extendedHours: extendedHours
            )
        )
    }

    /// Records an active scanner subscription (`<= 10` active scanners, `settings.js`).
    public mutating func recordScannerRun(code rawCode: String) {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }
        activeScannerCodes.removeAll { $0 == code }
        activeScannerCodes.append(code)
        while activeScannerCodes.count > scannersLimit {
            activeScannerCodes.removeFirst()
        }
    }

    /// Records a historical data request against IB's 60-requests-per-10-minutes budget (`BID_ASK` ticks can pass `weight: 2`).
    public mutating func recordHistoryRequest(at timestamp: Date, weight: Int = 1) {
        pruneHistoryRequests(asOf: timestamp)
        historyStamps.append(WeightedHistoryStamp(timestamp: timestamp, weight: max(1, weight)))
    }

    /// Drops historical request entries older than 10 minutes (`600` seconds) relative to `now`.
    public mutating func pruneHistoryRequests(asOf now: Date) {
        historyStamps.removeAll { stamp in
            now.timeIntervalSince(stamp.timestamp) >= Self.historyWindowSeconds
        }
    }

    /// Builds the current `BrokerDataBudget` snapshot as of `now`.
    public func budget(asOf now: Date) -> BrokerDataBudget {
        let recentHistoryCount = historyStamps.reduce(0) { sum, stamp in
            let age = now.timeIntervalSince(stamp.timestamp)
            guard age < Self.historyWindowSeconds else { return sum }
            return sum + stamp.weight
        }
        return BrokerDataBudget(
            marketDataLinesUsed: quoteContracts.count,
            marketDataLinesLimit: marketDataLinesLimit,
            depthLinesUsed: depthSubscriptions.count,
            depthLinesLimit: depthLinesLimit,
            tickByTickStreamsUsed: timeAndSalesContracts.count,
            tickByTickStreamsLimit: tickByTickStreamsLimit,
            scannersUsed: activeScannerCodes.count,
            scannersLimit: scannersLimit,
            scannerRowsLimit: scannerRowsLimit,
            historyRequestsLast10Min: recentHistoryCount,
            historyRequestsPer10MinLimit: historyRequestsPer10MinLimit,
            accountRefreshMinutes: accountRefreshMinutes,
            depthSubscribedSymbols: depthSubscriptions.map(\.contract.symbol),
            isPausedByCompetingSession: isPausedByCompetingSession
        )
    }

    /// Resets all active subscriptions and rolling historical counters.
    public mutating func reset() {
        quoteContracts.removeAll()
        depthSubscriptions.removeAll()
        timeAndSalesContracts.removeAll()
        liveBarSubscriptions.removeAll()
        activeScannerCodes.removeAll()
        historyStamps.removeAll()
        isPausedByCompetingSession = false
    }

    // MARK: - Canonical Contract Keying

    public static func subscriptionKey(for contract: Contract) -> String {
        if contract.kind == .option, let opt = contract.option {
            return "OPT:\(contract.symbol):\(opt.expiry):\(opt.strikeLabel):\(opt.right.rawValue)"
        }
        return "\(contract.kind.rawValue.uppercased()):\(contract.symbol)"
    }
}
