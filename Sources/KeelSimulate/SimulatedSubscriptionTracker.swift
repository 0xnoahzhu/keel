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

    /// A line that is taken away without a word stands in the log.
    var log = KeelLog.silent

    private struct WeightedHistoryStamp: Sendable, Hashable {
        let timestamp: Date
        let weight: Int
    }

    private struct LiveBarKey: Sendable, Hashable {
        let contractId: String
        let interval: BarInterval
        let extendedHours: Bool
    }

    private struct QuoteRoleCounts: Sendable, Hashable {
        var foreground: Int = 0
        var alert: Int = 0
        /// What an order is being written on: its line is never taken away.
        var order: Int = 0

        var total: Int {
            foreground + alert + order
        }

        var isAlertOnly: Bool {
            foreground == 0 && order == 0 && alert > 0
        }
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
    /// Quotes that are read and have no line, because `marketDataLinesLimit` is reached; the oldest first. Those of alerts only come last to a free line.
    public private(set) var deferredAlertContracts: [Contract] = []
    /// Active Level 2 order-book subscriptions in least-recently-used (`oldest -> newest`) order (`<= 3`).
    public private(set) var depthSubscriptions: [SimulatedDepthSubscription] = []
    /// Active Time & Sales tick-by-tick subscriptions in least-recently-used (`oldest -> newest`) order (`<= 5`).
    public private(set) var timeAndSalesContracts: [Contract] = []
    /// Active `keepUpToDate` bar subscriptions in least-recently-used (`oldest -> newest`) order.
    public private(set) var liveBarSubscriptions: [SimulatedLiveBarSubscription] = []
    /// Active market scanner codes in least-recently-used (`oldest -> newest`) order (`<= 10`).
    public private(set) var activeScannerCodes: [String] = []
    /// Whether quotes are paused due to a competing live session (`10197`).
    public var isPausedByCompetingSession: Bool = false

    private var quoteRoleCounts: [String: QuoteRoleCounts] = [:]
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

    // MARK: - Quotes (`<= 100` Shared Market Data Lines, Ref-Counted by `Contract.id` & `QuoteReaderRole`)

    /// Subscribes `contracts` to streaming quotes for `.foreground`, incrementing reader counts for already-active `Contract.id`s
    /// and shedding alert-only lines first when exceeding `marketDataLinesLimit`.
    @discardableResult
    public mutating func subscribeQuotes(_ contracts: [Contract]) -> [Contract] {
        subscribeQuotes(contracts, for: .foreground)
    }

    /// Subscribes `contracts` to streaming quotes under `role` (`.foreground` or `.alert`), sharing one line across concurrent
    /// readers of the same `Contract.id` and shedding alert-only lines first when `marketDataLinesLimit` is reached (`PLAN.md` `T26` §3).
    @discardableResult
    public mutating func subscribeQuotes(
        _ contracts: [Contract],
        for role: QuoteReaderRole
    ) -> [Contract] {
        var seenInCall = Set<String>()
        var activeBatch: [Contract] = []

        for contract in contracts {
            let key = Self.subscriptionKey(for: contract)
            guard seenInCall.insert(key).inserted else { continue }

            // 1. Already active on a shared line: increment role count and refresh LRU position.
            if let activeIdx = quoteContracts.firstIndex(where: { Self.subscriptionKey(for: $0) == key }) {
                var counts = quoteRoleCounts[key] ?? QuoteRoleCounts()
                incrementCount(&counts, for: role)
                quoteRoleCounts[key] = counts
                quoteContracts.remove(at: activeIdx)
                quoteContracts.append(contract)
                activeBatch.append(contract)
                continue
            }

            // 2. Currently deferred off-wire as an alert-only subscription.
            var counts = quoteRoleCounts[key] ?? QuoteRoleCounts()
            let wasDeferred = deferredAlertContracts.contains { Self.subscriptionKey(for: $0) == key }
            if wasDeferred {
                deferredAlertContracts.removeAll { Self.subscriptionKey(for: $0) == key }
            }
            incrementCount(&counts, for: role)
            quoteRoleCounts[key] = counts

            // If still alert-only while capacity is full with zero alert-only lines to rotate, defer without evicting foreground/live-bar lines.
            if counts.isAlertOnly,
               quoteContracts.count + liveBarSubscriptions.count >= marketDataLinesLimit,
               !quoteContracts.contains(where: { isAlertOnlyKey(Self.subscriptionKey(for: $0)) }) {
                deferredAlertContracts.append(contract)
                continue
            }

            quoteContracts.append(contract)
            activeBatch.append(contract)

            let evictedQuoteIds = enforceSharedMarketDataLineLimit(
                preferringQuotesOverLiveBars: true,
                protectedQuoteKey: key
            )
            if !evictedQuoteIds.isEmpty {
                activeBatch.removeAll { evictedQuoteIds.contains(Self.subscriptionKey(for: $0)) }
            }
        }
        return activeBatch
    }

    /// Decrements reader counts for `contracts` (preferring `.foreground`, falling back to `.alert` when no foreground lease is held),
    /// ending each quote subscription only when its last reader leaves and promoting any deferred alert lines that now fit.
    @discardableResult
    public mutating func unsubscribeQuotes(_ contracts: [Contract]) -> [Contract] {
        guard !contracts.isEmpty else { return [] }
        var seenInCall = Set<String>()
        for contract in contracts {
            let key = Self.subscriptionKey(for: contract)
            guard seenInCall.insert(key).inserted,
                  var counts = quoteRoleCounts[key] else {
                continue
            }
            if counts.foreground > 0 {
                counts.foreground -= 1
            } else if counts.alert > 0 {
                counts.alert -= 1
            }
            applyUpdatedQuoteCounts(counts, forKey: key)
        }
        return promoteDeferredAlertsIfPossible()
    }

    /// Decrements reader counts for `contracts` under `role`, ending each quote subscription only when its last reader leaves
    /// and returning any deferred alert contracts newly promoted onto active lines (`PLAN.md` `T26` §3).
    @discardableResult
    public mutating func unsubscribeQuotes(
        _ contracts: [Contract],
        for role: QuoteReaderRole
    ) -> [Contract] {
        guard !contracts.isEmpty else { return [] }
        var seenInCall = Set<String>()
        for contract in contracts {
            let key = Self.subscriptionKey(for: contract)
            guard seenInCall.insert(key).inserted,
                  var counts = quoteRoleCounts[key] else {
                continue
            }
            decrementCount(&counts, for: role)
            applyUpdatedQuoteCounts(counts, forKey: key)
        }
        return promoteDeferredAlertsIfPossible()
    }

    /// Current total reader count (`foreground + alert`) for `contract`'s quote subscription (`0` when unsubscribed).
    public func quoteReaderCount(for contract: Contract) -> Int {
        quoteRoleCounts[Self.subscriptionKey(for: contract)]?.total ?? 0
    }

    /// Current role-specific reader count for `contract`'s quote subscription (`0` when unsubscribed under `role`).
    public func quoteReaderCount(for contract: Contract, role: QuoteReaderRole) -> Int {
        guard let counts = quoteRoleCounts[Self.subscriptionKey(for: contract)] else {
            return 0
        }
        switch role {
        case .foreground: return counts.foreground
        case .order: return counts.order
        case .alert: return counts.alert
        }
    }

    /// True when `contract` is currently active on a shared market-data line and held exclusively by `.alert` readers.
    public func isAlertOnlyQuote(_ contract: Contract) -> Bool {
        let key = Self.subscriptionKey(for: contract)
        return isAlertOnlyKey(key) && quoteContracts.contains { Self.subscriptionKey(for: $0) == key }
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

    // MARK: - Time & Sales (`<= 5` Tick-by-Tick Streams, Ref-Counted + LRU Eviction)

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
            _ = enforceSharedMarketDataLineLimit(
                preferringQuotesOverLiveBars: false,
                protectedQuoteKey: nil
            )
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
        unregisterLiveBarsAndPromoteQuotes(
            contract: contract,
            interval: interval,
            extendedHours: extendedHours
        ).ended
    }

    /// Decrements a `keepUpToDate` live candlestick subscription's reader count, promoting any deferred alert quote lines if capacity frees up.
    public mutating func unregisterLiveBarsAndPromoteQuotes(
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) -> (ended: Bool, promotedQuotes: [Contract]) {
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
            return (false, [])
        }

        let current = liveBarSubscriptions[idx]
        if current.readerCount > 1 {
            liveBarSubscriptions[idx] = SimulatedLiveBarSubscription(
                contract: current.contract,
                interval: current.interval,
                extendedHours: current.extendedHours,
                readerCount: current.readerCount - 1
            )
            return (false, [])
        } else {
            liveBarSubscriptions.remove(at: idx)
            let promoted = promoteDeferredAlertsIfPossible()
            return (true, promoted)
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
        deferredAlertContracts.removeAll()
        quoteRoleCounts.removeAll()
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

    private func isAlertOnlyKey(_ key: String) -> Bool {
        quoteRoleCounts[key]?.isAlertOnly ?? false
    }

    private func incrementCount(_ counts: inout QuoteRoleCounts, for role: QuoteReaderRole) {
        switch role {
        case .foreground:
            counts.foreground += 1
        case .order:
            counts.order += 1
        case .alert:
            counts.alert += 1
        }
    }

    private func decrementCount(_ counts: inout QuoteRoleCounts, for role: QuoteReaderRole) {
        switch role {
        case .foreground:
            if counts.foreground > 0 {
                counts.foreground -= 1
            }
        case .order:
            if counts.order > 0 {
                counts.order -= 1
            }
        case .alert:
            if counts.alert > 0 {
                counts.alert -= 1
            }
        }
    }

    private mutating func applyUpdatedQuoteCounts(_ counts: QuoteRoleCounts, forKey key: String) {
        if counts.total > 0 {
            quoteRoleCounts[key] = counts
        } else {
            quoteRoleCounts.removeValue(forKey: key)
            quoteContracts.removeAll { Self.subscriptionKey(for: $0) == key }
            deferredAlertContracts.removeAll { Self.subscriptionKey(for: $0) == key }
        }
    }

    private mutating func promoteDeferredAlertsIfPossible() -> [Contract] {
        var promoted: [Contract] = []
        while quoteContracts.count + liveBarSubscriptions.count < marketDataLinesLimit,
              !deferredAlertContracts.isEmpty {
            // What is on the screen comes before what only an alert watches.
            let index = deferredAlertContracts.firstIndex { !isAlertOnlyKey(Self.subscriptionKey(for: $0)) } ?? 0
            let next = deferredAlertContracts.remove(at: index)
            let key = Self.subscriptionKey(for: next)
            guard (quoteRoleCounts[key]?.total ?? 0) > 0 else { continue }
            quoteContracts.append(next)
            promoted.append(next)
        }
        return promoted
    }

    private func tookLineAway(_ contract: Contract, _ why: String) {
        log.write(.broker, "sim-line-taken-away", LogFields(contract: contract).with([
            "why": why, "lines": quoteContracts.count + liveBarSubscriptions.count, "limit": marketDataLinesLimit
        ]))
    }

    private mutating func enforceSharedMarketDataLineLimit(
        preferringQuotesOverLiveBars: Bool,
        protectedQuoteKey: String?
    ) -> Set<String> {
        var evictedQuoteIds = Set<String>()
        while quoteContracts.count + liveBarSubscriptions.count > marketDataLinesLimit {
            // 1. Always shed the oldest alert-only quote line FIRST (`MarketDataBudget` parity, `PLAN.md` `T26` §3),
            //    parking it in `deferredAlertContracts` so it restores automatically when capacity frees up.
            if let alertIdx = quoteContracts.firstIndex(where: { contract in
                let key = Self.subscriptionKey(for: contract)
                return key != protectedQuoteKey && isAlertOnlyKey(key)
            }) {
                let shed = quoteContracts.remove(at: alertIdx)
                let key = Self.subscriptionKey(for: shed)
                if !deferredAlertContracts.contains(where: { Self.subscriptionKey(for: $0) == key }) {
                    deferredAlertContracts.append(shed)
                }
                tookLineAway(shed, "only an alert needs it")
                evictedQuoteIds.insert(key)
                continue
            }

            // The newly added quote stays, and so does one that an order is being written on.
            let oldest = quoteContracts.firstIndex { contract in
                let key = Self.subscriptionKey(for: contract)
                return key != protectedQuoteKey && quoteRoleCounts[key]?.order == 0
            }
            if let oldest {
                let evicted = quoteContracts.remove(at: oldest)
                deferredAlertContracts.append(evicted)
                tookLineAway(evicted, "it is the oldest")
                evictedQuoteIds.insert(Self.subscriptionKey(for: evicted))
            } else if liveBarSubscriptions.count > (preferringQuotesOverLiveBars ? 0 : 1) {
                let candles = liveBarSubscriptions.removeFirst()
                tookLineAway(candles.contract, "running candles come last")
            } else {
                break
            }
        }
        return evictedQuoteIds
    }
}
