import Foundation
import KeelDomain

/// Active keep-up-to-date candlestick subscription tracked by `SimulatedSubscriptionTracker` (`PLAN.md` `T21` §2).
public struct SimulatedLiveBarSubscription: Sendable, Hashable, Codable {
    public let contract: Contract
    public let interval: BarInterval
    public let extendedHours: Bool
    public let readerCount: Int

    public init(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool,
        readerCount: Int = 1
    ) {
        self.contract = contract
        self.interval = interval
        self.extendedHours = extendedHours
        self.readerCount = max(1, readerCount)
    }
}

/// Active Level 2 market-depth book subscription tracked by `SimulatedSubscriptionTracker` (`PLAN.md` `T21` §2).
public struct SimulatedDepthSubscription: Sendable, Hashable, Codable {
    public let contract: Contract
    public let rows: Int
    public let readerCount: Int

    public init(
        contract: Contract,
        rows: Int,
        readerCount: Int = 1
    ) {
        self.contract = contract
        self.rows = max(1, rows)
        self.readerCount = max(1, readerCount)
    }
}

/// Reference-counted subscription and rolling 10-minute history budget tracker for `SimulatedBroker` (`KD.BUDGET`, `settings.js`, `PLAN.md` `T21` §1–2).
///
/// Quotes, Level 2 depth books, Time & Sales streams, and `keepUpToDate` live bars are keyed by `Contract.id`
/// (never bare symbol) and reference-counted: two readers of the same stream share one subscription and one
/// line of the budget, and only the last reader to leave ends the subscription and frees its line.
public struct SimulatedSubscriptionTracker: Sendable {
    public static let historyWindowSeconds: TimeInterval = 600.0

    private struct WeightedHistoryStamp: Sendable, Hashable {
        let timestamp: Date
        let weight: Int
    }

    private struct LiveBarKey: Sendable, Hashable {
        let contractId: String
        let interval: BarInterval
        let extendedHours: Bool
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
    /// Active `keepUpToDate` bar subscriptions in least-recently-used (`oldest -> newest`) order.
    public private(set) var liveBarSubscriptions: [SimulatedLiveBarSubscription] = []
    /// Active market scanner codes in least-recently-used (`oldest -> newest`) order (`<= 10`).
    public private(set) var activeScannerCodes: [String] = []
    /// Whether quotes are paused due to a competing live session (`10197`).
    public var isPausedByCompetingSession: Bool = false

    private var quoteReaderCounts: [String: Int] = [:]
    private var timeAndSalesReaderCounts: [String: Int] = [:]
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

    // MARK: - Quotes (`<= 100` Shared Market Data Lines, Ref-Counted by `Contract.id`)

    /// Subscribes `contracts` to streaming quotes, incrementing reader counts for already-active `Contract.id`s
    /// and evicting the oldest shared market-data lines when exceeding `marketDataLinesLimit`.
    @discardableResult
    public mutating func subscribeQuotes(_ contracts: [Contract]) -> [Contract] {
        var seenInCall = Set<String>()
        var activeBatch: [Contract] = []

        for contract in contracts {
            let key = Self.subscriptionKey(for: contract)
            guard seenInCall.insert(key).inserted else { continue }

            let nextCount = (quoteReaderCounts[key] ?? 0) + 1
            quoteReaderCounts[key] = nextCount
            quoteContracts.removeAll { Self.subscriptionKey(for: $0) == key }
            quoteContracts.append(contract)
            activeBatch.append(contract)

            let evictedQuoteIds = enforceSharedMarketDataLineLimit(preferringQuotesOverLiveBars: true)
            if !evictedQuoteIds.isEmpty {
                activeBatch.removeAll { evictedQuoteIds.contains(Self.subscriptionKey(for: $0)) }
            }
        }
        return activeBatch
    }

    /// Decrements reader counts for `contracts`, ending each quote subscription only when its last reader leaves.
    public mutating func unsubscribeQuotes(_ contracts: [Contract]) {
        guard !contracts.isEmpty else { return }
        var seenInCall = Set<String>()
        for contract in contracts {
            let key = Self.subscriptionKey(for: contract)
            guard seenInCall.insert(key).inserted,
                  let existing = quoteReaderCounts[key] else {
                continue
            }
            if existing > 1 {
                quoteReaderCounts[key] = existing - 1
            } else {
                quoteReaderCounts.removeValue(forKey: key)
                quoteContracts.removeAll { Self.subscriptionKey(for: $0) == key }
            }
        }
    }

    /// Current active reader count for `contract`'s quote subscription (`0` when unsubscribed).
    public func quoteReaderCount(for contract: Contract) -> Int {
        quoteReaderCounts[Self.subscriptionKey(for: contract)] ?? 0
    }

    // MARK: - Level 2 Market Depth (`<= 3` Books, Ref-Counted + LRU Eviction)

    /// Subscribes `contract` to Level 2 depth, sharing one book line across concurrent readers and evicting
    /// the least-recently-used book when opening more than `depthLinesLimit` (`settings.js`).
    ///
    /// Indices do not have an order book and therefore do not consume a depth line.
    @discardableResult
    public mutating func subscribeDepth(_ contract: Contract, rows: Int) -> SimulatedDepthSubscription? {
        guard contract.kind.hasOrderBook else { return nil }
        let clampedRows = max(1, rows)
        let key = Self.subscriptionKey(for: contract)

        let existing = depthSubscriptions.first { Self.subscriptionKey(for: $0.contract) == key }
        depthSubscriptions.removeAll { Self.subscriptionKey(for: $0.contract) == key }

        let sub = SimulatedDepthSubscription(
            contract: contract,
            rows: max(existing?.rows ?? 0, clampedRows),
            readerCount: (existing?.readerCount ?? 0) + 1
        )
        depthSubscriptions.append(sub)
        while depthSubscriptions.count > depthLinesLimit {
            depthSubscriptions.removeFirst()
        }
        return depthSubscriptions.first { Self.subscriptionKey(for: $0.contract) == key }
    }

    /// Decrements `contract`'s Level 2 depth reader count, freeing the depth line when the last reader leaves.
    public mutating func unsubscribeDepth(_ contract: Contract) {
        let key = Self.subscriptionKey(for: contract)
        guard let idx = depthSubscriptions.firstIndex(where: { Self.subscriptionKey(for: $0.contract) == key }) else {
            return
        }
        let current = depthSubscriptions[idx]
        if current.readerCount > 1 {
            depthSubscriptions[idx] = SimulatedDepthSubscription(
                contract: current.contract,
                rows: current.rows,
                readerCount: current.readerCount - 1
            )
        } else {
            depthSubscriptions.remove(at: idx)
        }
    }

    /// Current active reader count for `contract`'s Level 2 depth book (`0` when unsubscribed).
    public func depthReaderCount(for contract: Contract) -> Int {
        let key = Self.subscriptionKey(for: contract)
        return depthSubscriptions.first(where: { Self.subscriptionKey(for: $0.contract) == key })?.readerCount ?? 0
    }

    // MARK: - Time & Sales (`<= 3` Tick-by-Tick Streams, Ref-Counted + LRU Eviction)

    /// Subscribes `contract` to Time & Sales prints, sharing one stream across concurrent readers and replacing
    /// the oldest stream when exceeding `tickByTickStreamsLimit` (`settings.js`).
    ///
    /// Indices have no trade tape and do not consume a tick-by-tick stream.
    @discardableResult
    public mutating func subscribeTimeAndSales(_ contract: Contract) -> Bool {
        guard contract.kind != .index else { return false }
        let key = Self.subscriptionKey(for: contract)
        let nextCount = (timeAndSalesReaderCounts[key] ?? 0) + 1
        timeAndSalesReaderCounts[key] = nextCount
        timeAndSalesContracts.removeAll { Self.subscriptionKey(for: $0) == key }
        timeAndSalesContracts.append(contract)
        while timeAndSalesContracts.count > tickByTickStreamsLimit {
            let evicted = timeAndSalesContracts.removeFirst()
            timeAndSalesReaderCounts.removeValue(forKey: Self.subscriptionKey(for: evicted))
        }
        return timeAndSalesReaderCounts[key] != nil
    }

    /// Decrements `contract`'s Time & Sales reader count, freeing the stream when the last reader leaves.
    public mutating func unsubscribeTimeAndSales(_ contract: Contract) {
        let key = Self.subscriptionKey(for: contract)
        guard let existing = timeAndSalesReaderCounts[key] else { return }
        if existing > 1 {
            timeAndSalesReaderCounts[key] = existing - 1
        } else {
            timeAndSalesReaderCounts.removeValue(forKey: key)
            timeAndSalesContracts.removeAll { Self.subscriptionKey(for: $0) == key }
        }
    }

    /// Current active reader count for `contract`'s Time & Sales stream (`0` when unsubscribed).
    public func timeAndSalesReaderCount(for contract: Contract) -> Int {
        timeAndSalesReaderCounts[Self.subscriptionKey(for: contract)] ?? 0
    }

    // MARK: - Keep-Up-To-Date Live Bars (`bars(..., keepUpToDate: true)` / `stopLiveBars`)

    /// Registers or increments a `keepUpToDate` live candlestick subscription, sharing one shared market-data line across readers (`T21` §2).
    @discardableResult
    public mutating func registerLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) -> (subscription: SimulatedLiveBarSubscription, isNewSubscription: Bool) {
        let key = LiveBarKey(
            contractId: Self.subscriptionKey(for: contract),
            interval: interval,
            extendedHours: extendedHours
        )
        let existing = liveBarSubscriptions.first {
            LiveBarKey(
                contractId: Self.subscriptionKey(for: $0.contract),
                interval: $0.interval,
                extendedHours: $0.extendedHours
            ) == key
        }
        liveBarSubscriptions.removeAll {
            LiveBarKey(
                contractId: Self.subscriptionKey(for: $0.contract),
                interval: $0.interval,
                extendedHours: $0.extendedHours
            ) == key
        }

        let updated = SimulatedLiveBarSubscription(
            contract: contract,
            interval: interval,
            extendedHours: extendedHours,
            readerCount: (existing?.readerCount ?? 0) + 1
        )
        liveBarSubscriptions.append(updated)
        if existing == nil {
            _ = enforceSharedMarketDataLineLimit(preferringQuotesOverLiveBars: false)
        }
        return (updated, existing == nil)
    }

    /// Decrements a `keepUpToDate` live candlestick subscription's reader count, ending it and freeing its line when the last reader leaves (`T21` §2).
    ///
    /// Returns `true` when the subscription was completely ended (`readerCount` dropped to `0`).
    @discardableResult
    public mutating func unregisterLiveBars(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) -> Bool {
        let key = LiveBarKey(
            contractId: Self.subscriptionKey(for: contract),
            interval: interval,
            extendedHours: extendedHours
        )
        guard let idx = liveBarSubscriptions.firstIndex(where: {
            LiveBarKey(
                contractId: Self.subscriptionKey(for: $0.contract),
                interval: $0.interval,
                extendedHours: $0.extendedHours
            ) == key
        }) else {
            return false
        }

        let current = liveBarSubscriptions[idx]
        if current.readerCount > 1 {
            liveBarSubscriptions[idx] = SimulatedLiveBarSubscription(
                contract: current.contract,
                interval: current.interval,
                extendedHours: current.extendedHours,
                readerCount: current.readerCount - 1
            )
            return false
        } else {
            liveBarSubscriptions.remove(at: idx)
            return true
        }
    }

    /// Current active reader count for `(contract, interval, extendedHours)` live bars (`0` when stopped).
    public func liveBarReaderCount(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) -> Int {
        let key = LiveBarKey(
            contractId: Self.subscriptionKey(for: contract),
            interval: interval,
            extendedHours: extendedHours
        )
        return liveBarSubscriptions.first(where: {
            LiveBarKey(
                contractId: Self.subscriptionKey(for: $0.contract),
                interval: $0.interval,
                extendedHours: $0.extendedHours
            ) == key
        })?.readerCount ?? 0
    }

    // MARK: - Scanners & 10-Minute Historical Pacing Window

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
        let sharedLinesUsed = min(
            marketDataLinesLimit,
            quoteContracts.count + liveBarSubscriptions.count
        )
        return BrokerDataBudget(
            marketDataLinesUsed: sharedLinesUsed,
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
            liveBarStreamsUsed: liveBarSubscriptions.count,
            depthSubscribedSymbols: depthSubscriptions.map(\.contract.symbol),
            depthSubscribedContractIds: depthSubscriptions.map(\.contract.id),
            isPausedByCompetingSession: isPausedByCompetingSession
        )
    }

    /// Resets all active subscriptions and rolling historical counters.
    public mutating func reset() {
        quoteContracts.removeAll()
        quoteReaderCounts.removeAll()
        depthSubscriptions.removeAll()
        timeAndSalesContracts.removeAll()
        timeAndSalesReaderCounts.removeAll()
        liveBarSubscriptions.removeAll()
        activeScannerCodes.removeAll()
        historyStamps.removeAll()
        isPausedByCompetingSession = false
    }

    // MARK: - Canonical Contract Identity (`Contract.id`)

    public static func subscriptionKey(for contract: Contract) -> String {
        contract.id
    }

    private mutating func enforceSharedMarketDataLineLimit(preferringQuotesOverLiveBars: Bool) -> Set<String> {
        var evictedQuoteIds = Set<String>()
        while quoteContracts.count + liveBarSubscriptions.count > marketDataLinesLimit {
            if preferringQuotesOverLiveBars {
                // Keep the newly added/promoted quote (`quoteContracts.last`) alive:
                // evict older quotes first when available, otherwise evict the oldest live-bar stream.
                if quoteContracts.count > 1 {
                    let evicted = quoteContracts.removeFirst()
                    let key = Self.subscriptionKey(for: evicted)
                    quoteReaderCounts.removeValue(forKey: key)
                    evictedQuoteIds.insert(key)
                } else if !liveBarSubscriptions.isEmpty {
                    liveBarSubscriptions.removeFirst()
                } else if !quoteContracts.isEmpty {
                    let evicted = quoteContracts.removeFirst()
                    let key = Self.subscriptionKey(for: evicted)
                    quoteReaderCounts.removeValue(forKey: key)
                    evictedQuoteIds.insert(key)
                } else {
                    break
                }
            } else {
                if !quoteContracts.isEmpty {
                    let evicted = quoteContracts.removeFirst()
                    let key = Self.subscriptionKey(for: evicted)
                    quoteReaderCounts.removeValue(forKey: key)
                    evictedQuoteIds.insert(key)
                } else if liveBarSubscriptions.count > 1 {
                    liveBarSubscriptions.removeFirst()
                } else {
                    break
                }
            }
        }
        return evictedQuoteIds
    }
}
