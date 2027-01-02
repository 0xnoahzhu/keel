import Foundation
import KeelDomain
import KeelWire

/// Consumer priority role attached to a reference-counted market-data quote lease (`PLAN.md` `T11`, Risk #5).
public enum IBQuoteConsumerRole: String, Sendable, Hashable, Codable, CaseIterable {
    /// Active UI consumer (Portfolio, Watchlist, Trade chart, Multi-chart grid, Option Chain, Order Window, Peek, Market Strip).
    case foreground
    /// Background price/indicator alert watcher — shed first at the 95-line soft ceiling or upon IB error `101`.
    case alert
    /// The instrument an order is being written on, or a position being closed: its line is never taken away.
    case order
}

/// Canonical identity of a subscribed market-data contract stream (`ANSWERS.md` T13, `PLAN.md` `T21` §1 & `T11`).
public struct IBSubscriptionTarget: Sendable, Equatable, Hashable {
    /// Canonical key combining `Contract.id` / `conId` with routing venue (`SMART` vs `EARLY`).
    public let key: String
    /// Domain `Contract.id` if supplied by a domain caller.
    public let contractId: String?
    /// Ticker symbol for human-readable budget meters (`depthSubscribedSymbols`).
    public let symbol: String
    /// Wire contract sent to IB Gateway.
    public let wireContract: IBWireContract

    public init(
        wireContract: IBWireContract,
        contractId: String? = nil
    ) {
        self.wireContract = wireContract
        self.contractId = contractId
        let cleanSymbol = wireContract.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.symbol = cleanSymbol
        self.key = Self.makeKey(wireContract: wireContract, contractId: contractId)
    }

    public init(contract: Contract) {
        let wire = IBWireContract(domainContract: contract)
        self.init(wireContract: wire, contractId: contract.id)
    }

    public var isIndex: Bool {
        wireContract.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "IND"
    }

    public var isOption: Bool {
        wireContract.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "OPT"
    }

    public var isStockOrETF: Bool {
        wireContract.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "STK"
    }

    private static func makeKey(wireContract: IBWireContract, contractId: String?) -> String {
        let rawExchange = wireContract.exchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let venueScope = (rawExchange == "EARLY" || rawExchange == "OVERNIGHT") ? "EARLY" : "DEFAULT"
        if let conId = wireContract.conId, conId > 0 {
            return "\(venueScope)|conId:\(conId)"
        }
        if let contractId, !contractId.isEmpty {
            return "\(venueScope)|\(contractId)"
        }
        let secType = wireContract.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let sym = wireContract.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let expiry = wireContract.lastTradeDateOrContractMonth ?? wireContract.lastTradeDate ?? ""
        let strike = wireContract.strike.map { String(format: "%.4f", $0) } ?? ""
        let right = (wireContract.right ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let mult = wireContract.classicMultiplierString
        let tClass = (wireContract.tradingClass ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return "\(venueScope)|\(secType):\(sym):\(expiry):\(strike):\(right):\(mult):\(tClass)"
    }
}

/// Reason why a quote line was shed or deferred by `MarketDataBudget`.
public enum IBLineShedReason: String, Sendable, Hashable, Codable {
    /// Shed proactively when opening a line beyond `softLineLimit` (`95`).
    case softCeilingReached
    /// Shed reactively after IB Gateway returned error `101` (`Max number of tickers has been reached`).
    case gatewayMaxTickersError101
}

/// Active or deferred quote subscription entry managed by `MarketDataBudget`.
public struct IBQuoteLineEntry: Sendable, Equatable, Hashable {
    public let target: IBSubscriptionTarget
    /// Assigned wire `reqId` while active on IB Gateway (`nil` when deferred/shed off wire).
    public var reqId: Int32?
    public var genericTickList: String
    public var marketDataOptions: [String: String]
    public var foregroundReaderCount: Int
    public var alertReaderCount: Int
    public var orderReaderCount: Int

    public init(
        target: IBSubscriptionTarget,
        reqId: Int32?,
        genericTickList: String = "",
        marketDataOptions: [String: String] = [:],
        foregroundReaderCount: Int = 0,
        alertReaderCount: Int = 0,
        orderReaderCount: Int = 0
    ) {
        self.target = target
        self.reqId = reqId
        self.genericTickList = genericTickList
        self.marketDataOptions = marketDataOptions
        self.foregroundReaderCount = max(0, foregroundReaderCount)
        self.alertReaderCount = max(0, alertReaderCount)
        self.orderReaderCount = max(0, orderReaderCount)
    }

    public var totalReaderCount: Int {
        foregroundReaderCount + alertReaderCount + orderReaderCount
    }

    /// True when only `.alert` readers hold this line.
    public var isAlertOnly: Bool {
        foregroundReaderCount == 0 && orderReaderCount == 0 && alertReaderCount > 0
    }

    /// An order is being written on this instrument: nobody takes its line.
    public var isPinned: Bool { orderReaderCount > 0 }

    public var isActiveOnWire: Bool {
        reqId != nil
    }
}

/// Active Level 2 market-depth subscription entry (`<= 3` lines).
public struct IBDepthLineEntry: Sendable, Equatable, Hashable {
    public let target: IBSubscriptionTarget
    public var reqId: Int32
    public var numRows: Int32
    public var isSmartDepth: Bool
    public var marketDepthOptions: [String: String]
    public var readerCount: Int

    public init(
        target: IBSubscriptionTarget,
        reqId: Int32,
        numRows: Int32,
        isSmartDepth: Bool = true,
        marketDepthOptions: [String: String] = [:],
        readerCount: Int = 1
    ) {
        self.target = target
        self.reqId = reqId
        self.numRows = max(1, numRows)
        self.isSmartDepth = isSmartDepth
        self.marketDepthOptions = marketDepthOptions
        self.readerCount = max(1, readerCount)
    }
}

/// Active tick-by-tick Time & Sales stream entry (`<= 5` streams at 100 lines).
public struct IBTickByTickLineEntry: Sendable, Equatable, Hashable {
    public let target: IBSubscriptionTarget
    public var reqId: Int32
    public var tickType: String
    public var numberOfTicks: Int32
    public var ignoreSize: Bool
    public var readerCount: Int

    public init(
        target: IBSubscriptionTarget,
        reqId: Int32,
        tickType: String = "AllLast",
        numberOfTicks: Int32 = 0,
        ignoreSize: Bool = false,
        readerCount: Int = 1
    ) {
        self.target = target
        self.reqId = reqId
        self.tickType = tickType
        self.numberOfTicks = numberOfTicks
        self.ignoreSize = ignoreSize
        self.readerCount = max(1, readerCount)
    }
}

/// Canonical identity of a `keepUpToDate` live historical bar stream.
public struct IBLiveBarStreamKey: Sendable, Equatable, Hashable {
    public let target: IBSubscriptionTarget
    public let barSizeSetting: String
    public let duration: String
    public let useRTH: Bool
    public let whatToShow: String

    public init(
        target: IBSubscriptionTarget,
        barSizeSetting: String,
        duration: String = "1 D",
        useRTH: Bool = false,
        whatToShow: String = "TRADES"
    ) {
        self.target = target
        self.barSizeSetting = barSizeSetting.trimmingCharacters(in: .whitespacesAndNewlines)
        self.duration = duration.trimmingCharacters(in: .whitespacesAndNewlines)
        self.useRTH = useRTH
        self.whatToShow = whatToShow.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }
}

/// Active `keepUpToDate` live candlestick subscription entry.
public struct IBLiveBarLineEntry: Sendable, Equatable, Hashable {
    public let streamKey: IBLiveBarStreamKey
    public var reqId: Int32
    public var formatDate: Int32
    public var chartOptions: [String: String]
    public var readerCount: Int

    public init(
        streamKey: IBLiveBarStreamKey,
        reqId: Int32,
        formatDate: Int32 = 1,
        chartOptions: [String: String] = [:],
        readerCount: Int = 1
    ) {
        self.streamKey = streamKey
        self.reqId = reqId
        self.formatDate = formatDate
        self.chartOptions = chartOptions
        self.readerCount = max(1, readerCount)
    }
}

/// Priority for one-shot scanner slots under `MarketDataBudget`'s scanner limit (`10`; `A233`).
/// The person's own scans (watchlist scanners) always go ahead of background scans (A92 earnings searches).
public enum IBScannerPriority: Int, Sendable, Hashable, Comparable {
    /// Watchlist scanners and direct user-triggered scanner snapshots.
    case foreground = 0
    /// Background scans such as the A92 earnings bisection search.
    case background = 1

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Active market scanner subscription entry (`<= 10` active scanners, `<= 50` rows).
public struct IBScannerLineEntry: Sendable, Equatable, Hashable {
    public let key: String
    public var reqId: Int32
    public var subscription: IBScannerSubscription
    public var readerCount: Int

    public init(
        key: String,
        reqId: Int32,
        subscription: IBScannerSubscription,
        readerCount: Int = 1
    ) {
        self.key = key
        self.reqId = reqId
        self.subscription = subscription
        self.readerCount = max(1, readerCount)
    }
}

/// Record of an evicted or shed quote line emitted by `MarketDataBudget`.
public struct IBShedQuoteRecord: Sendable, Equatable, Hashable {
    public let target: IBSubscriptionTarget
    public let cancelledReqId: Int32
    public let wasAlertOnly: Bool
    public let reason: IBLineShedReason

    public init(
        target: IBSubscriptionTarget,
        cancelledReqId: Int32,
        wasAlertOnly: Bool,
        reason: IBLineShedReason
    ) {
        self.target = target
        self.cancelledReqId = cancelledReqId
        self.wasAlertOnly = wasAlertOnly
        self.reason = reason
    }
}

/// Result of acquiring or sharing a quote subscription in `MarketDataBudget`.
public struct IBQuoteAcquireOutcome: Sendable, Equatable {
    public let entry: IBQuoteLineEntry
    public let wasSharedExistingWireLine: Bool
    /// Wire requests that `IBClient` must send in order (`cancelMktData` for any shed line first, then `reqMktData` if newly opened).
    public let wireRequests: [IBRequest]
    /// Any lines shed to make room for this acquisition.
    public let shedLines: [IBShedQuoteRecord]

    public init(
        entry: IBQuoteLineEntry,
        wasSharedExistingWireLine: Bool,
        wireRequests: [IBRequest],
        shedLines: [IBShedQuoteRecord]
    ) {
        self.entry = entry
        self.wasSharedExistingWireLine = wasSharedExistingWireLine
        self.wireRequests = wireRequests
        self.shedLines = shedLines
    }
}

/// Result of handling IB error `101` (`Max number of tickers has been reached`) in `MarketDataBudget`.
public struct IBError101Resolution: Sendable, Equatable {
    public let wireRequests: [IBRequest]
    public let shedLines: [IBShedQuoteRecord]
    public let retriedEntry: IBQuoteLineEntry?

    public init(
        wireRequests: [IBRequest],
        shedLines: [IBShedQuoteRecord],
        retriedEntry: IBQuoteLineEntry?
    ) {
        self.wireRequests = wireRequests
        self.shedLines = shedLines
        self.retriedEntry = retriedEntry
    }
}

/// Configuration for `MarketDataBudget` (`PLAN.md` `T11`, `BrokerDataBudget`).
public struct IBMarketDataBudgetConfiguration: Sendable, Equatable {
    /// Soft ceiling on concurrent shared market-data lines opened by Keel (`95`, leaving headroom for TWS under IB's shared `100` limit).
    public var softMarketDataLinesLimit: Int
    /// Account's nominal hard market-data line limit (`100`) reported in `BrokerDataBudget`.
    public var hardMarketDataLinesLimit: Int
    /// Maximum concurrent Level 2 market-depth books (`3`).
    public var depthLinesLimit: Int
    /// Maximum concurrent tick-by-tick Time & Sales streams (`5` at 100 lines).
    public var tickByTickStreamsLimit: Int
    /// Maximum concurrent market scanner subscriptions (`10`).
    public var scannersLimit: Int
    /// Maximum rows per scanner subscription (`50`).
    public var scannerRowsLimit: Int
    /// Account summary refresh interval in minutes (`3`).
    public var accountRefreshMinutes: Int

    public init(
        softMarketDataLinesLimit: Int = BrokerDataBudget.defaultSoftMarketDataLinesCeiling,
        hardMarketDataLinesLimit: Int = BrokerDataBudget.defaultMarketDataLinesLimit,
        depthLinesLimit: Int = BrokerDataBudget.defaultDepthLinesLimit,
        tickByTickStreamsLimit: Int = BrokerDataBudget.defaultTickByTickStreamsLimit,
        scannersLimit: Int = BrokerDataBudget.defaultScannersLimit,
        scannerRowsLimit: Int = BrokerDataBudget.defaultScannerRowsLimit,
        accountRefreshMinutes: Int = BrokerDataBudget.defaultAccountRefreshMinutes
    ) {
        let clampedHard = max(1, hardMarketDataLinesLimit)
        self.hardMarketDataLinesLimit = clampedHard
        self.softMarketDataLinesLimit = max(1, min(softMarketDataLinesLimit, clampedHard))
        self.depthLinesLimit = max(1, depthLinesLimit)
        self.tickByTickStreamsLimit = max(1, tickByTickStreamsLimit)
        self.scannersLimit = max(1, scannersLimit)
        self.scannerRowsLimit = max(1, scannerRowsLimit)
        self.accountRefreshMinutes = max(1, accountRefreshMinutes)
    }
}

/// Reference-counted market-data line, depth, tick-by-tick, live-bar, and scanner budget manager (`PLAN.md` `T11`).
///
/// - Enforces the `95/100` shared line ceiling across quotes and `keepUpToDate` live bars.
/// - Shares one wire `reqId` across multiple readers of the same `IBSubscriptionTarget` (`conId` / `Contract.id`).
/// - Sheds `.alert`-only quote streams first when opening a `96th` line (or when IB Gateway sends error `101`), then the quote on
///   screen that was asked for longest ago, and never the one an order is written on.
/// - Enforces `<= 3` depth lines, `<= 5` tick-by-tick streams, and `<= 10` scanners (`<= 50` rows).
/// - Between quotes the places of `A97` decide (`QuotePlace`, `place(_:)`): no line is taken from a higher place for a lower one.
/// - Whoever loses a line waits with all its readers and gets one again as soon as one is free. `lineNumbers` tells who has one.
public struct MarketDataBudget: Sendable {
    public let configuration: IBMarketDataBudgetConfiguration

    /// Active wire quote subscriptions in least-recently-used (`oldest -> newest`) order.
    public private(set) var activeQuoteLines: [IBQuoteLineEntry] = []
    /// Quotes that IBKR has refused for good: they have readers and no line, and are asked for anew with a new reader and after a new
    /// connection (`JN4-L7`).
    private var refusedQuoteLines: [IBQuoteLineEntry] = []
    /// Quote subscriptions that have readers and no line, in the order they lost it.
    public private(set) var waitingQuoteLines: [IBQuoteLineEntry] = []
    /// The ones among them that only alerts read.
    public var deferredAlertLines: [IBQuoteLineEntry] { waitingQuoteLines.filter(\.isAlertOnly) }
    /// Books, tapes and running bars that have readers and no line. Their numbers count no more.
    public private(set) var waitingDepthLines: [IBDepthLineEntry] = []
    public private(set) var waitingTickByTickLines: [IBTickByTickLineEntry] = []
    public private(set) var waitingLiveBarLines: [IBLiveBarLineEntry] = []
    /// Active Level 2 market-depth subscriptions in LRU (`oldest -> newest`) order (`<= 3`).
    public private(set) var activeDepthLines: [IBDepthLineEntry] = []
    /// Active tick-by-tick Time & Sales subscriptions in LRU (`oldest -> newest`) order (`<= 5`).
    public private(set) var activeTickByTickLines: [IBTickByTickLineEntry] = []
    /// Active `keepUpToDate` live candlestick subscriptions in LRU (`oldest -> newest`) order.
    public private(set) var activeLiveBarLines: [IBLiveBarLineEntry] = []
    /// Active market scanner subscriptions in LRU (`oldest -> newest`) order (`<= 10`).
    public private(set) var activeScannerLines: [IBScannerLineEntry] = []
    /// Active one-shot scanner snapshot request IDs (`<= scannersLimit` combined with `activeScannerLines`; not replayed across reconnects).
    public private(set) var activeOneShotScannerReqIds: [Int32] = []

    /// Dynamic ceiling learned if IB Gateway reports error `101` below `softMarketDataLinesLimit` (because TWS is sharing lines).
    public private(set) var dynamicError101Ceiling: Int?
    /// The lines that were asked for above the ceiling, to see whether there are more by now.
    private var tries: Set<Int32> = []
    /// The place of a quote by the key of its target, as the app gave it.
    private var places: [String: QuotePlace] = [:]

    public init(configuration: IBMarketDataBudgetConfiguration = IBMarketDataBudgetConfiguration()) {
        self.configuration = configuration
    }

    /// Current effective ceiling on shared market-data lines (`95` unless lowered by an observed error `101`).
    public var effectiveSharedLineCeiling: Int {
        if let dynamicError101Ceiling {
            return max(1, min(configuration.softMarketDataLinesLimit, dynamicError101Ceiling))
        }
        return configuration.softMarketDataLinesLimit
    }

    /// Total active shared lines (`activeQuoteLines.count + activeLiveBarLines.count`).
    public var activeSharedLineCount: Int {
        activeQuoteLines.count + activeLiveBarLines.count
    }

    // MARK: - Quotes (`95 / 100` Shared Lines, Ref-Counted, Alert-First Shedding)

    /// Acquires or increments a reference-counted quote subscription for `target` under `role`.
    public mutating func acquireQuote(
        target: IBSubscriptionTarget,
        role: IBQuoteConsumerRole = .foreground,
        genericTickList: String = "",
        marketDataOptions: [String: String] = [:],
        allocateReqId: () -> Int32
    ) -> IBQuoteAcquireOutcome {
        // 1. Check if already active on the wire.
        if let existingIdx = activeQuoteLines.firstIndex(where: { $0.target.key == target.key }) {
            var entry = activeQuoteLines.remove(at: existingIdx)
            incrementCount(on: &entry, role: role)
            let mergedTicks = Self.mergeGenericTickLists(entry.genericTickList, genericTickList)
            let mergedOptions = entry.marketDataOptions.merging(marketDataOptions) { _, new in new }
            let needsResubscribe = (mergedTicks != entry.genericTickList)
            entry.genericTickList = mergedTicks
            entry.marketDataOptions = mergedOptions

            var wireRequests: [IBRequest] = []
            if needsResubscribe, let oldReqId = entry.reqId {
                let newReqId = allocateReqId()
                entry.reqId = newReqId
                wireRequests.append(.cancelMktData(IBCancelMarketDataRequest(reqId: oldReqId)))
                wireRequests.append(Self.makeQuoteRequest(for: entry, reqId: newReqId))
            }
            activeQuoteLines.append(entry)
            return IBQuoteAcquireOutcome(
                entry: entry,
                wasSharedExistingWireLine: !needsResubscribe,
                wireRequests: wireRequests,
                shedLines: []
            )
        }

        takeBackRefused(target)
        // 2. It may be waiting for a line; a new reader is a reason to give it one now.
        var entry: IBQuoteLineEntry
        if let place = waitingQuoteLines.firstIndex(where: { $0.target.key == target.key }) {
            entry = waitingQuoteLines.remove(at: place)
        } else {
            entry = IBQuoteLineEntry(target: target, reqId: nil)
        }
        incrementCount(on: &entry, role: role)
        entry.genericTickList = Self.mergeGenericTickLists(entry.genericTickList, genericTickList)
        entry.marketDataOptions.merge(marketDataOptions) { _, new in new }
        return openQuote(entry, reason: .softCeilingReached, allocateReqId: allocateReqId)
    }

    /// IBKR has refused this quote for good, and with it the line is free. Returns its number, and the requests of those who waited.
    mutating func refuseQuote(target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> (ended: Int32?, requests: [IBRequest]) {
        guard let place = activeQuoteLines.firstIndex(where: { $0.target.key == target.key }) else { return (nil, []) }
        let entry = activeQuoteLines.remove(at: place)
        // It keeps its number: a price that comes under it after all says that it is open.
        refusedQuoteLines.append(entry)
        return (entry.reqId, serveWaitingLines(allocateReqId: allocateReqId))
    }

    /// A price has come under the number of a quote that was refused: it has its line again. `false` when it was not refused.
    mutating func refusedQuoteGivesPrices(reqId: Int32) -> Bool {
        guard let place = refusedQuoteLines.firstIndex(where: { $0.reqId == reqId }) else { return false }
        activeQuoteLines.append(refusedQuoteLines.remove(at: place))
        return true
    }

    private mutating func takeBackRefused(_ target: IBSubscriptionTarget) {
        guard let place = refusedQuoteLines.firstIndex(where: { $0.target.key == target.key }) else { return }
        var entry = refusedQuoteLines.remove(at: place)
        entry.reqId = nil
        waitingQuoteLines.append(entry)
    }

    /// Gives an instrument that waits a line, at the cost of another one: somebody has just opened it.
    public mutating func claimQuote(target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> IBQuoteAcquireOutcome? {
        guard let place = waitingQuoteLines.firstIndex(where: { $0.target.key == target.key }), !waitingQuoteLines[place].isAlertOnly
        else { return nil }
        return openQuote(waitingQuoteLines.remove(at: place), reason: .softCeilingReached, allocateReqId: allocateReqId)
    }

    /// Opens a line for `entry`, or lets it wait when nobody may lose one for it.
    private mutating func openQuote(
        _ entry: IBQuoteLineEntry, reason: IBLineShedReason, allocateReqId: () -> Int32
    ) -> IBQuoteAcquireOutcome {
        var entry = entry
        var requests: [IBRequest] = []
        var shed: [IBShedQuoteRecord] = []
        entry.reqId = nil
        if activeSharedLineCount >= effectiveSharedLineCeiling {
            guard freeOneLine(for: entry, reason: reason, requests: &requests, shed: &shed) else {
                waitingQuoteLines.append(entry)
                return IBQuoteAcquireOutcome(entry: entry, wasSharedExistingWireLine: false, wireRequests: [], shedLines: [])
            }
        }
        let reqId = allocateReqId()
        entry.reqId = reqId
        activeQuoteLines.append(entry)
        requests.append(Self.makeQuoteRequest(for: entry, reqId: reqId))
        return IBQuoteAcquireOutcome(entry: entry, wasSharedExistingWireLine: false, wireRequests: requests, shedLines: shed)
    }

    /// The app has new places for the quotes. The lines go to the highest of them; the requests carry that out.
    mutating func rank(
        _ newPlaces: [String: QuotePlace], allocateReqId: () -> Int32
    ) -> (requests: [IBRequest], shed: [IBShedQuoteRecord]) {
        guard newPlaces != places else { return ([], []) }
        places = newPlaces
        var shed: [IBShedQuoteRecord] = []
        let requests = serveWaitingLines(shed: &shed, allocateReqId: allocateReqId)
        return (requests, shed)
    }

    /// The place the app gave a quote. Without one its readers say it: an order, the screen, an alert.
    func place(_ entry: IBQuoteLineEntry) -> QuotePlace {
        if let place = places[entry.target.key] { return entry.isPinned ? min(place, QuotePlace(.order)) : place }
        return QuotePlace(entry.isPinned ? .order : entry.isAlertOnly ? .left : .rows)
    }

    /// The quote that gives its line up first: the lowest place, and of equal ones the one that was asked for longest ago.
    private var lowestQuote: Int? {
        var lowest: (index: Int, place: QuotePlace)?
        for (index, entry) in activeQuoteLines.enumerated() where !entry.isPinned {
            let place = place(entry)
            if lowest.map({ $0.place < place }) ?? true { lowest = (index, place) }
        }
        return lowest?.index
    }

    /// The quote that gets the next line: the highest place, and of equal ones the one that waits longest.
    private var highestWaitingQuote: Int? {
        waitingQuoteLines.indices.min { place(waitingQuoteLines[$0]) < place(waitingQuoteLines[$1]) }
    }

    /// Takes a line for `claimant`, `nil` for the running bars of a chart: from the lowest quote, and when only quotes with an order
    /// are left, from the oldest running bars. Returns `false` when nobody may lose one for it.
    private mutating func freeOneLine(
        for claimant: IBQuoteLineEntry?, reason: IBLineShedReason, requests: inout [IBRequest], shed: inout [IBShedQuoteRecord]
    ) -> Bool {
        if let place = lowestQuote {
            // Somebody has just opened the claimant: of equal places the older one gives way. An alert takes no line of an equal.
            if let claimant {
                let (its, lowest) = (self.place(claimant), self.place(activeQuoteLines[place]))
                guard its < lowest || (its == lowest && !claimant.isAlertOnly) else { return false }
            }
            takeLine(ofQuoteAt: place, reason: reason, requests: &requests, shed: &shed)
            return true
        }
        guard claimant?.isAlertOnly != true, !activeLiveBarLines.isEmpty else { return false }
        let loser = activeLiveBarLines.removeFirst()
        requests.append(.cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: loser.reqId)))
        waitingLiveBarLines.append(loser)
        return true
    }

    private mutating func takeLine(
        ofQuoteAt place: Int, reason: IBLineShedReason, requests: inout [IBRequest], shed: inout [IBShedQuoteRecord]
    ) {
        var loser = activeQuoteLines.remove(at: place)
        if let reqId = loser.reqId {
            requests.append(.cancelMktData(IBCancelMarketDataRequest(reqId: reqId)))
            shed.append(IBShedQuoteRecord(target: loser.target, cancelledReqId: reqId, wasAlertOnly: loser.isAlertOnly, reason: reason))
        }
        loser.reqId = nil
        waitingQuoteLines.append(loser)
    }

    /// Releases one reader lease for `target` under `role`, closing the wire line only when the last reader leaves
    /// and restoring a deferred alert-only line if capacity becomes available.
    public mutating func releaseQuote(
        target: IBSubscriptionTarget,
        role: IBQuoteConsumerRole = .foreground,
        allocateReqId: () -> Int32
    ) -> [IBRequest] {
        if let place = refusedQuoteLines.firstIndex(where: { $0.target.key == target.key }) {
            decrementCount(on: &refusedQuoteLines[place], role: role)
            if refusedQuoteLines[place].totalReaderCount == 0 { refusedQuoteLines.remove(at: place) }
            return []
        }
        if let place = waitingQuoteLines.firstIndex(where: { $0.target.key == target.key }) {
            decrementCount(on: &waitingQuoteLines[place], role: role)
            if waitingQuoteLines[place].totalReaderCount == 0 { waitingQuoteLines.remove(at: place) }
            return []
        }

        guard let activeIdx = activeQuoteLines.firstIndex(where: { $0.target.key == target.key }) else {
            return []
        }

        var entry = activeQuoteLines[activeIdx]
        decrementCount(on: &entry, role: role)
        if entry.totalReaderCount > 0 {
            activeQuoteLines[activeIdx] = entry
            // With an alert as its last reader it may have to make way for something on screen that waits.
            return serveWaitingLines(allocateReqId: allocateReqId)
        }

        activeQuoteLines.remove(at: activeIdx)
        var requests: [IBRequest] = []
        if let reqId = entry.reqId {
            requests.append(.cancelMktData(IBCancelMarketDataRequest(reqId: reqId)))
        }
        requests.append(contentsOf: serveWaitingLines(allocateReqId: allocateReqId))
        return requests
    }

    /// Handles IB error `101` (`Max number of tickers has been reached`) on `failedReqId`: the Gateway is full at the lines that are
    /// open, which lowers the ceiling. A quote on screen takes the line of another one; everything else waits.
    ///
    /// A number that belongs to no standing line is a one-time question: its refusal says nothing about the lines.
    public mutating func handleMaxTickersError101(
        failedReqId: Int32,
        allocateReqId: () -> Int32
    ) -> IBError101Resolution {
        if let place = activeLiveBarLines.firstIndex(where: { $0.reqId == failedReqId }) {
            waitingLiveBarLines.append(activeLiveBarLines.remove(at: place))
            dynamicError101Ceiling = max(1, activeSharedLineCount)
            return IBError101Resolution(wireRequests: [], shedLines: [], retriedEntry: nil)
        }
        guard let place = activeQuoteLines.firstIndex(where: { $0.reqId == failedReqId }) else {
            return IBError101Resolution(wireRequests: [], shedLines: [], retriedEntry: nil)
        }
        let failed = activeQuoteLines.remove(at: place)
        dynamicError101Ceiling = max(1, activeSharedLineCount)
        // A try takes the line of nobody else.
        let isTry = tries.remove(failedReqId) != nil
        guard activeSharedLineCount > 0, !isTry else {
            // Other programs hold every line: the next attempt comes with the next reader, or with the next try.
            var waiting = failed
            waiting.reqId = nil
            waitingQuoteLines.append(waiting)
            return IBError101Resolution(wireRequests: [], shedLines: [], retriedEntry: nil)
        }
        let outcome = openQuote(failed, reason: .gatewayMaxTickersError101, allocateReqId: allocateReqId)
        return IBError101Resolution(
            wireRequests: outcome.wireRequests, shedLines: outcome.shedLines,
            retriedEntry: outcome.entry.isActiveOnWire ? outcome.entry : nil
        )
    }

    /// After an error 101 the ceiling rises by `linesTriedAtOnce` for every minute without another one.
    static let secondsUntilMoreLines: TimeInterval = 60
    private static let linesTriedAtOnce = 5

    /// One step up to the usual limit, with the requests of those who wait. The next 101 sets the ceiling again.
    mutating func raiseCeiling(allocateReqId: () -> Int32) -> [IBRequest] {
        guard let ceiling = dynamicError101Ceiling else { return [] }
        let next = ceiling + Self.linesTriedAtOnce
        dynamicError101Ceiling = next >= configuration.softMarketDataLinesLimit ? nil : next
        let requests = serveWaitingLines(allocateReqId: allocateReqId)
        tries = Set(requests.compactMap { if case .reqMktData(let line) = $0 { line.reqId } else { nil } })
        return requests
    }

    /// Gives an open quote line a new number and returns the request for it: the Gateway refused the one before. `nil` when nobody
    /// reads this instrument, or when its line has been given up.
    public mutating func renewQuote(target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> IBRequest? {
        if let place = refusedQuoteLines.firstIndex(where: { $0.target.key == target.key }), activeSharedLineCount < effectiveSharedLineCeiling {
            var entry = refusedQuoteLines.remove(at: place)
            let reqId = allocateReqId()
            entry.reqId = reqId
            activeQuoteLines.append(entry)
            return Self.makeQuoteRequest(for: entry, reqId: reqId)
        }
        guard let place = activeQuoteLines.firstIndex(where: { $0.target.key == target.key }), activeQuoteLines[place].reqId != nil
        else { return nil }
        let reqId = allocateReqId()
        activeQuoteLines[place].reqId = reqId
        return Self.makeQuoteRequest(for: activeQuoteLines[place], reqId: reqId)
    }

    /// The requests that give an open line these generic ticks and no others (`A92`). None while it has them, or has no line.
    public mutating func setQuoteTicks(_ ticks: String, target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> [IBRequest] {
        let list = Self.mergeGenericTickLists("", ticks)
        guard let place = activeQuoteLines.firstIndex(where: { $0.target.key == target.key }), let old = activeQuoteLines[place].reqId,
              activeQuoteLines[place].genericTickList != list else { return [] }
        let reqId = allocateReqId()
        activeQuoteLines[place].reqId = reqId
        activeQuoteLines[place].genericTickList = list
        return [.cancelMktData(IBCancelMarketDataRequest(reqId: old)), Self.makeQuoteRequest(for: activeQuoteLines[place], reqId: reqId)]
    }

    public func quoteEntry(for target: IBSubscriptionTarget) -> IBQuoteLineEntry? {
        if let active = activeQuoteLines.first(where: { $0.target.key == target.key }) {
            return active
        }
        return waitingQuoteLines.first(where: { $0.target.key == target.key })
    }

    public func quoteEntry(forReqId reqId: Int32) -> IBQuoteLineEntry? {
        activeQuoteLines.first(where: { $0.reqId == reqId }) ?? refusedQuoteLines.first(where: { $0.reqId == reqId })
    }

    // MARK: - Level 2 Market Depth (`<= 3` Lines, Ref-Counted + LRU Eviction)

    public mutating func acquireDepth(
        target: IBSubscriptionTarget,
        numRows: Int32 = 10,
        isSmartDepth: Bool = true,
        marketDepthOptions: [String: String] = [:],
        allocateReqId: () -> Int32
    ) -> (entry: IBDepthLineEntry?, wireRequests: [IBRequest]) {
        guard !target.isIndex else {
            return (nil, [])
        }
        let clampedRows = max(1, numRows)

        if let existingIdx = activeDepthLines.firstIndex(where: { $0.target.key == target.key }) {
            var existing = activeDepthLines.remove(at: existingIdx)
            existing.readerCount += 1
            if clampedRows > existing.numRows {
                let oldReqId = existing.reqId
                let oldSmart = existing.isSmartDepth
                let newReqId = allocateReqId()
                existing.reqId = newReqId
                existing.numRows = clampedRows
                existing.isSmartDepth = isSmartDepth
                existing.marketDepthOptions.merge(marketDepthOptions) { _, new in new }
                activeDepthLines.append(existing)
                return (
                    existing,
                    [
                        .cancelMktDepth(IBCancelMarketDepthRequest(reqId: oldReqId, isSmartDepth: oldSmart)),
                        Self.makeDepthRequest(for: existing)
                    ]
                )
            }
            activeDepthLines.append(existing)
            return (existing, [])
        }

        var wireRequests: [IBRequest] = []
        while activeDepthLines.count >= configuration.depthLinesLimit {
            let evicted = activeDepthLines.removeFirst()
            wireRequests.append(
                .cancelMktDepth(IBCancelMarketDepthRequest(reqId: evicted.reqId, isSmartDepth: evicted.isSmartDepth))
            )
            waitingDepthLines.append(evicted)
        }

        let newReqId = allocateReqId()
        var entry = IBDepthLineEntry(
            target: target,
            reqId: newReqId,
            numRows: clampedRows,
            isSmartDepth: isSmartDepth,
            marketDepthOptions: marketDepthOptions,
            readerCount: 1
        )
        if let place = waitingDepthLines.firstIndex(where: { $0.target.key == target.key }) {
            let waiting = waitingDepthLines.remove(at: place)
            entry.readerCount += waiting.readerCount
            entry.numRows = max(entry.numRows, waiting.numRows)
        }
        activeDepthLines.append(entry)
        wireRequests.append(Self.makeDepthRequest(for: entry))
        return (entry, wireRequests)
    }

    public mutating func releaseDepth(target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> [IBRequest] {
        if let place = waitingDepthLines.firstIndex(where: { $0.target.key == target.key }) {
            waitingDepthLines[place].readerCount -= 1
            if waitingDepthLines[place].readerCount <= 0 { waitingDepthLines.remove(at: place) }
            return []
        }
        guard let idx = activeDepthLines.firstIndex(where: { $0.target.key == target.key }) else {
            return []
        }
        if activeDepthLines[idx].readerCount > 1 {
            activeDepthLines[idx].readerCount -= 1
            return []
        }
        let removed = activeDepthLines.remove(at: idx)
        return [.cancelMktDepth(IBCancelMarketDepthRequest(reqId: removed.reqId, isSmartDepth: removed.isSmartDepth))]
            + serveWaitingDepth(allocateReqId: allocateReqId)
    }

    /// The Gateway refused a book: it holds no line. With `waits` it is asked for again as soon as another book closes, else it is
    /// given up, and its place goes to one that waits.
    public mutating func refuseDepth(reqId: Int32, waits: Bool, allocateReqId: () -> Int32) -> [IBRequest] {
        guard let place = activeDepthLines.firstIndex(where: { $0.reqId == reqId }) else { return [] }
        let refused = activeDepthLines.remove(at: place)
        guard waits else { return serveWaitingDepth(allocateReqId: allocateReqId) }
        waitingDepthLines.append(refused)
        return []
    }

    /// Gives an open book a new number and returns the request for it: IB stopped the one before.
    public mutating func renewDepth(target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> IBRequest? {
        guard let place = activeDepthLines.firstIndex(where: { $0.target.key == target.key }) else { return nil }
        activeDepthLines[place].reqId = allocateReqId()
        return Self.makeDepthRequest(for: activeDepthLines[place])
    }

    private mutating func serveWaitingDepth(allocateReqId: () -> Int32) -> [IBRequest] {
        var requests: [IBRequest] = []
        while activeDepthLines.count < configuration.depthLinesLimit, !waitingDepthLines.isEmpty {
            var next = waitingDepthLines.removeFirst()
            next.reqId = allocateReqId()
            activeDepthLines.append(next)
            requests.append(Self.makeDepthRequest(for: next))
        }
        return requests
    }

    public func depthEntry(forReqId reqId: Int32) -> IBDepthLineEntry? {
        activeDepthLines.first(where: { $0.reqId == reqId })
    }

    // MARK: - Tick-by-Tick Time & Sales (`<= 5` Streams, Ref-Counted + LRU Eviction)

    public mutating func acquireTickByTick(
        target: IBSubscriptionTarget,
        tickType: String = "AllLast",
        numberOfTicks: Int32 = 0,
        ignoreSize: Bool = false,
        allocateReqId: () -> Int32
    ) -> (entry: IBTickByTickLineEntry?, wireRequests: [IBRequest]) {
        // IB Gateway supports tick-by-tick Time & Sales on US stocks/ETFs (`STK`), not options or indices (`IB-INTERFACES.md` §2.4, §6).
        guard target.isStockOrETF else {
            return (nil, [])
        }

        if let existingIdx = activeTickByTickLines.firstIndex(where: {
            $0.target.key == target.key && $0.tickType == tickType
        }) {
            var existing = activeTickByTickLines.remove(at: existingIdx)
            existing.readerCount += 1
            activeTickByTickLines.append(existing)
            return (existing, [])
        }

        var wireRequests: [IBRequest] = []
        while activeTickByTickLines.count >= configuration.tickByTickStreamsLimit {
            let evicted = activeTickByTickLines.removeFirst()
            wireRequests.append(.cancelTickByTickData(IBCancelTickByTickRequest(reqId: evicted.reqId)))
            waitingTickByTickLines.append(evicted)
        }

        let newReqId = allocateReqId()
        var entry = IBTickByTickLineEntry(
            target: target,
            reqId: newReqId,
            tickType: tickType,
            numberOfTicks: numberOfTicks,
            ignoreSize: ignoreSize,
            readerCount: 1
        )
        if let place = waitingTickByTickLines.firstIndex(where: { $0.target.key == target.key && $0.tickType == tickType }) {
            entry.readerCount += waitingTickByTickLines.remove(at: place).readerCount
        }
        activeTickByTickLines.append(entry)
        wireRequests.append(Self.makeTickByTickRequest(for: entry))
        return (entry, wireRequests)
    }

    public mutating func releaseTickByTick(
        target: IBSubscriptionTarget,
        tickType: String = "AllLast",
        allocateReqId: () -> Int32
    ) -> [IBRequest] {
        if let place = waitingTickByTickLines.firstIndex(where: { $0.target.key == target.key && $0.tickType == tickType }) {
            waitingTickByTickLines[place].readerCount -= 1
            if waitingTickByTickLines[place].readerCount <= 0 { waitingTickByTickLines.remove(at: place) }
            return []
        }
        guard let idx = activeTickByTickLines.firstIndex(where: {
            $0.target.key == target.key && $0.tickType == tickType
        }) else {
            return []
        }
        if activeTickByTickLines[idx].readerCount > 1 {
            activeTickByTickLines[idx].readerCount -= 1
            return []
        }
        let removed = activeTickByTickLines.remove(at: idx)
        return [.cancelTickByTickData(IBCancelTickByTickRequest(reqId: removed.reqId))]
            + serveWaitingTapes(allocateReqId: allocateReqId)
    }

    /// The Gateway refused a tape; see `refuseDepth`.
    public mutating func refuseTickByTick(reqId: Int32, waits: Bool, allocateReqId: () -> Int32) -> [IBRequest] {
        guard let place = activeTickByTickLines.firstIndex(where: { $0.reqId == reqId }) else { return [] }
        let refused = activeTickByTickLines.remove(at: place)
        guard waits else { return serveWaitingTapes(allocateReqId: allocateReqId) }
        waitingTickByTickLines.append(refused)
        return []
    }

    /// Tapes that wait while there is a place for them: IBKR refused them because of streams that Keel does not have (`A110`).
    public var hasRefusedTapes: Bool { !waitingTickByTickLines.isEmpty && activeTickByTickLines.count < configuration.tickByTickStreamsLimit }

    public mutating func askForRefusedTapes(allocateReqId: () -> Int32) -> [IBRequest] { serveWaitingTapes(allocateReqId: allocateReqId) }

    private mutating func serveWaitingTapes(allocateReqId: () -> Int32) -> [IBRequest] {
        var requests: [IBRequest] = []
        while activeTickByTickLines.count < configuration.tickByTickStreamsLimit, !waitingTickByTickLines.isEmpty {
            var next = waitingTickByTickLines.removeFirst()
            next.reqId = allocateReqId()
            activeTickByTickLines.append(next)
            requests.append(Self.makeTickByTickRequest(for: next))
        }
        return requests
    }

    public func tickByTickEntry(forReqId reqId: Int32) -> IBTickByTickLineEntry? {
        activeTickByTickLines.first(where: { $0.reqId == reqId })
    }

    // MARK: - Keep-Up-To-Date Live Bars (Shared Market-Data Line Pool, Ref-Counted)

    public mutating func acquireLiveBars(
        streamKey: IBLiveBarStreamKey,
        formatDate: Int32 = 1,
        chartOptions: [String: String] = [:],
        allocateReqId: () -> Int32
    ) -> (entry: IBLiveBarLineEntry, wasSharedExisting: Bool, wireRequests: [IBRequest], shedLines: [IBShedQuoteRecord]) {
        if let existingIdx = activeLiveBarLines.firstIndex(where: { $0.streamKey == streamKey }) {
            var existing = activeLiveBarLines.remove(at: existingIdx)
            existing.readerCount += 1
            activeLiveBarLines.append(existing)
            return (existing, true, [], [])
        }

        var wireRequests: [IBRequest] = []
        var shedRecords: [IBShedQuoteRecord] = []
        var entry = IBLiveBarLineEntry(
            streamKey: streamKey, reqId: 0, formatDate: formatDate, chartOptions: chartOptions, readerCount: 1
        )
        if let place = waitingLiveBarLines.firstIndex(where: { $0.streamKey == streamKey }) {
            entry.readerCount += waitingLiveBarLines.remove(at: place).readerCount
        }
        if activeSharedLineCount >= effectiveSharedLineCeiling {
            // Even an order goes on without the running bars of a chart; a chart whose line cannot be paid for is refused by IB.
            _ = freeOneLine(for: nil, reason: .softCeilingReached, requests: &wireRequests, shed: &shedRecords)
        }
        entry.reqId = allocateReqId()
        activeLiveBarLines.append(entry)
        wireRequests.append(Self.makeLiveBarsRequest(for: entry))
        return (entry, false, wireRequests, shedRecords)
    }

    func hasLiveBar(streamKey: IBLiveBarStreamKey) -> Bool {
        waitingLiveBarLines.contains { $0.streamKey == streamKey }
            || activeLiveBarLines.contains { $0.streamKey == streamKey }
    }

    public mutating func releaseLiveBars(
        streamKey: IBLiveBarStreamKey,
        allocateReqId: () -> Int32
    ) -> [IBRequest] {
        if let place = waitingLiveBarLines.firstIndex(where: { $0.streamKey == streamKey }) {
            waitingLiveBarLines[place].readerCount -= 1
            if waitingLiveBarLines[place].readerCount <= 0 { waitingLiveBarLines.remove(at: place) }
            return []
        }
        guard let idx = activeLiveBarLines.firstIndex(where: { $0.streamKey == streamKey }) else {
            return []
        }
        if activeLiveBarLines[idx].readerCount > 1 {
            activeLiveBarLines[idx].readerCount -= 1
            return []
        }
        let removed = activeLiveBarLines.remove(at: idx)
        return [.cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: removed.reqId))]
            + serveWaitingLines(allocateReqId: allocateReqId)
    }

    /// Gives a running candle series a new number and returns the request for it: an error has ended the one before.
    mutating func renewLiveBars(streamKey: IBLiveBarStreamKey, allocateReqId: () -> Int32) -> IBRequest? {
        guard let place = activeLiveBarLines.firstIndex(where: { $0.streamKey == streamKey }) else { return nil }
        activeLiveBarLines[place].reqId = allocateReqId()
        return Self.makeLiveBarsRequest(for: activeLiveBarLines[place])
    }

    public func liveBarEntry(forReqId reqId: Int32) -> IBLiveBarLineEntry? {
        activeLiveBarLines.first(where: { $0.reqId == reqId })
    }

    /// Gives a running tape a new number and returns the request for it.
    mutating func renewTickByTick(target: IBSubscriptionTarget, allocateReqId: () -> Int32) -> IBRequest? {
        guard let place = activeTickByTickLines.firstIndex(where: { $0.target.key == target.key }) else { return nil }
        activeTickByTickLines[place].reqId = allocateReqId()
        return Self.makeTickByTickRequest(for: activeTickByTickLines[place])
    }

    // MARK: - Market Scanners (`<= 10` Active Scanners, `<= 50` Rows)

    /// Total active scanner slots (standing subscriptions plus open one-shot snapshots).
    public var activeScannerCount: Int {
        activeScannerLines.count + activeOneShotScannerReqIds.count
    }

    /// True when a scanner slot is available under `configuration.scannersLimit`.
    public var hasFreeScannerSlot: Bool {
        activeScannerCount < configuration.scannersLimit
    }

    /// Reserves a scanner slot for a one-shot `runScannerSnapshot` query while open (`A233`).
    @discardableResult
    public mutating func acquireOneShotScanner(reqId: Int32) -> Bool {
        if activeOneShotScannerReqIds.contains(reqId) { return true }
        guard hasFreeScannerSlot else { return false }
        activeOneShotScannerReqIds.append(reqId)
        return true
    }

    /// Releases a one-shot scanner slot previously reserved via `acquireOneShotScanner(reqId:)` (`A233`).
    @discardableResult
    public mutating func releaseOneShotScanner(reqId: Int32) -> Bool {
        guard let idx = activeOneShotScannerReqIds.firstIndex(of: reqId) else { return false }
        activeOneShotScannerReqIds.remove(at: idx)
        return true
    }

    public mutating func acquireScanner(
        subscription rawSubscription: IBScannerSubscription,
        allocateReqId: () -> Int32
    ) -> (entry: IBScannerLineEntry, wasSharedExisting: Bool, wireRequests: [IBRequest]) {
        var clamped = rawSubscription
        let requestedRows = Int(clamped.numberOfRows ?? Int32(configuration.scannerRowsLimit))
        clamped.numberOfRows = Int32(max(1, min(requestedRows, configuration.scannerRowsLimit)))
        let key = Self.scannerKey(for: clamped)

        if let existingIdx = activeScannerLines.firstIndex(where: { $0.key == key }) {
            var existing = activeScannerLines.remove(at: existingIdx)
            existing.readerCount += 1
            activeScannerLines.append(existing)
            return (existing, true, [])
        }

        var wireRequests: [IBRequest] = []
        while activeScannerCount >= configuration.scannersLimit, !activeScannerLines.isEmpty {
            let evicted = activeScannerLines.removeFirst()
            wireRequests.append(.cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: evicted.reqId)))
        }

        let newReqId = allocateReqId()
        let entry = IBScannerLineEntry(
            key: key,
            reqId: newReqId,
            subscription: clamped,
            readerCount: 1
        )
        activeScannerLines.append(entry)
        wireRequests.append(Self.makeScannerRequest(for: entry))
        return (entry, false, wireRequests)
    }

    public mutating func releaseScanner(subscription: IBScannerSubscription) -> [IBRequest] {
        let key = Self.scannerKey(for: subscription)
        return releaseScanner(key: key)
    }

    public mutating func releaseScanner(reqId: Int32) -> [IBRequest] {
        guard let entry = activeScannerLines.first(where: { $0.reqId == reqId }) else {
            return []
        }
        return releaseScanner(key: entry.key)
    }

    public mutating func releaseScanner(key: String) -> [IBRequest] {
        guard let idx = activeScannerLines.firstIndex(where: { $0.key == key }) else {
            return []
        }
        if activeScannerLines[idx].readerCount > 1 {
            activeScannerLines[idx].readerCount -= 1
            return []
        }
        let removed = activeScannerLines.remove(at: idx)
        return [.cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: removed.reqId))]
    }

    public func scannerEntry(forReqId reqId: Int32) -> IBScannerLineEntry? {
        activeScannerLines.first(where: { $0.reqId == reqId })
    }

    // MARK: - Reconnect Replay (`1101` Data Lost & Socket Reconnect vs `1102` Data Maintained)

    /// Reassigns fresh `reqId`s to all active subscriptions (and promotes any deferred alerts that now fit)
    /// and returns the ordered wire requests needed to restore every active stream after `1101` or a new socket handshake.
    ///
    /// Note: on `1102` (`Connectivity restored — data maintained`), callers MUST NOT call this method because
    /// IB Gateway kept all active subscriptions alive under their existing `reqId`s.
    public mutating func buildFullRestoreReplayRequests(
        resetDynamicError101Ceiling: Bool = true,
        includeRefusedQuotes: Bool = true,
        allocateReqId: () -> Int32
    ) -> [IBRequest] {
        if resetDynamicError101Ceiling {
            dynamicError101Ceiling = nil
        }

        var requests: [IBRequest] = []
        if includeRefusedQuotes {
            waitingQuoteLines += refusedQuoteLines.map { line in
                var line = line
                line.reqId = nil
                return line
            }
            refusedQuoteLines = []
        }

        // What is looked at is asked for first; the order of age stays as it is.
        for idx in activeQuoteLines.indices.sorted(by: { place(activeQuoteLines[$0]) < place(activeQuoteLines[$1]) }) {
            let newReqId = allocateReqId()
            activeQuoteLines[idx].reqId = newReqId
            requests.append(Self.makeQuoteRequest(for: activeQuoteLines[idx], reqId: newReqId))
        }

        for idx in activeDepthLines.indices {
            let newReqId = allocateReqId()
            activeDepthLines[idx].reqId = newReqId
            requests.append(Self.makeDepthRequest(for: activeDepthLines[idx]))
        }

        for idx in activeTickByTickLines.indices {
            let newReqId = allocateReqId()
            activeTickByTickLines[idx].reqId = newReqId
            requests.append(Self.makeTickByTickRequest(for: activeTickByTickLines[idx]))
        }

        for idx in activeLiveBarLines.indices {
            let newReqId = allocateReqId()
            activeLiveBarLines[idx].reqId = newReqId
            requests.append(Self.makeLiveBarsRequest(for: activeLiveBarLines[idx]))
        }

        for idx in activeScannerLines.indices {
            let newReqId = allocateReqId()
            activeScannerLines[idx].reqId = newReqId
            requests.append(Self.makeScannerRequest(for: activeScannerLines[idx]))
        }

        requests.append(contentsOf: serveWaitingLines(allocateReqId: allocateReqId))
        requests.append(contentsOf: serveWaitingDepth(allocateReqId: allocateReqId))
        requests.append(contentsOf: serveWaitingTapes(allocateReqId: allocateReqId))
        return requests
    }

    /// The number of the line of everything that is read; `nil` for what waits for one.
    var lineNumbers: [IBLineOwner: Int32?] {
        var numbers: [IBLineOwner: Int32?] = [:]
        for line in waitingQuoteLines { numbers.updateValue(nil, forKey: .quote(line.target)) }
        for line in waitingDepthLines { numbers.updateValue(nil, forKey: .depth(line.target)) }
        for line in waitingTickByTickLines { numbers.updateValue(nil, forKey: .tape(line.target)) }
        for line in waitingLiveBarLines { numbers.updateValue(nil, forKey: .bars(line.streamKey)) }
        for line in activeQuoteLines { numbers.updateValue(line.reqId, forKey: .quote(line.target)) }
        for line in activeDepthLines { numbers.updateValue(line.reqId, forKey: .depth(line.target)) }
        for line in activeTickByTickLines { numbers.updateValue(line.reqId, forKey: .tape(line.target)) }
        for line in activeLiveBarLines { numbers.updateValue(line.reqId, forKey: .bars(line.streamKey)) }
        return numbers
    }

    /// Snapshot of current telemetry in `KeelDomain.BrokerDataBudget` form (`Settings › Data Budget`).
    public func brokerDataBudget(
        historyRequestsLast10Min: Int = 0,
        historyRequestsPer10MinLimit: Int = BrokerDataBudget.defaultHistoryPer10MinLimit,
        isPausedByCompetingSession: Bool = false
    ) -> BrokerDataBudget {
        BrokerDataBudget(
            marketDataLinesUsed: min(configuration.hardMarketDataLinesLimit, activeSharedLineCount),
            // The ceiling that holds: whoever plans the lines reckons with it (`A97`).
            marketDataLinesLimit: effectiveSharedLineCeiling,
            depthLinesUsed: activeDepthLines.count,
            depthLinesLimit: configuration.depthLinesLimit,
            tickByTickStreamsUsed: activeTickByTickLines.count,
            tickByTickStreamsLimit: configuration.tickByTickStreamsLimit,
            scannersUsed: activeScannerCount,
            scannersLimit: configuration.scannersLimit,
            scannerRowsLimit: configuration.scannerRowsLimit,
            historyRequestsLast10Min: historyRequestsLast10Min,
            historyRequestsPer10MinLimit: historyRequestsPer10MinLimit,
            accountRefreshMinutes: configuration.accountRefreshMinutes,
            liveBarStreamsUsed: activeLiveBarLines.count,
            depthSubscribedSymbols: activeDepthLines.map(\.target.symbol),
            depthSubscribedContractIds: activeDepthLines.map { $0.target.contractId ?? $0.target.key },
            isPausedByCompetingSession: isPausedByCompetingSession
        )
    }

    /// Clears all tracked subscriptions and resets dynamic error-101 ceiling.
    public mutating func removeAll() {
        activeQuoteLines.removeAll()
        refusedQuoteLines.removeAll()
        waitingQuoteLines.removeAll()
        waitingDepthLines.removeAll()
        waitingTickByTickLines.removeAll()
        waitingLiveBarLines.removeAll()
        activeDepthLines.removeAll()
        activeTickByTickLines.removeAll()
        activeLiveBarLines.removeAll()
        activeScannerLines.removeAll()
        activeOneShotScannerReqIds.removeAll()
        dynamicError101Ceiling = nil
    }

    // MARK: - Private Helpers

    /// Gives free lines to those who wait: to the quotes by their places, to running bars after what is in sight and before the
    /// strikes of a chain. With no line free a quote takes that of a lower place, and running bars that of a strike or of less.
    private mutating func serveWaitingLines(allocateReqId: () -> Int32) -> [IBRequest] {
        var shed: [IBShedQuoteRecord] = []
        return serveWaitingLines(shed: &shed, allocateReqId: allocateReqId)
    }

    private mutating func serveWaitingLines(shed: inout [IBShedQuoteRecord], allocateReqId: () -> Int32) -> [IBRequest] {
        var requests: [IBRequest] = []
        let placeOfBars = QuotePlace(.strikes, order: .max)
        while true {
            let next = highestWaitingQuote
            let nextPlace = next.map { place(waitingQuoteLines[$0]) }
            let areBarsNext = !waitingLiveBarLines.isEmpty && nextPlace.map { placeOfBars < $0 } ?? true
            guard next != nil || areBarsNext else { break }
            if activeSharedLineCount >= effectiveSharedLineCeiling {
                guard let lowest = lowestQuote,
                      (areBarsNext ? placeOfBars : nextPlace ?? placeOfBars) < place(activeQuoteLines[lowest]) else { break }
                takeLine(ofQuoteAt: lowest, reason: .softCeilingReached, requests: &requests, shed: &shed)
            }
            if areBarsNext {
                var bars = waitingLiveBarLines.removeFirst()
                bars.reqId = allocateReqId()
                activeLiveBarLines.append(bars)
                requests.append(Self.makeLiveBarsRequest(for: bars))
            } else if let next {
                var quote = waitingQuoteLines.remove(at: next)
                let reqId = allocateReqId()
                quote.reqId = reqId
                activeQuoteLines.append(quote)
                requests.append(Self.makeQuoteRequest(for: quote, reqId: reqId))
            }
        }
        return requests
    }

    private func incrementCount(on entry: inout IBQuoteLineEntry, role: IBQuoteConsumerRole) {
        switch role {
        case .foreground:
            entry.foregroundReaderCount += 1
        case .alert:
            entry.alertReaderCount += 1
        case .order:
            entry.orderReaderCount += 1
        }
    }

    private func decrementCount(on entry: inout IBQuoteLineEntry, role: IBQuoteConsumerRole) {
        switch role {
        case .foreground:
            entry.foregroundReaderCount = max(0, entry.foregroundReaderCount - 1)
        case .alert:
            entry.alertReaderCount = max(0, entry.alertReaderCount - 1)
        case .order:
            entry.orderReaderCount = max(0, entry.orderReaderCount - 1)
        }
    }

    private static func mergeGenericTickLists(_ lhs: String, _ rhs: String) -> String {
        var seen = Set<String>()
        var ordered: [String] = []
        for source in [lhs, rhs] {
            for raw in source.split(separator: ",") {
                let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !token.isEmpty else { continue }
                if seen.insert(token).inserted {
                    ordered.append(token)
                }
            }
        }
        return ordered.joined(separator: ",")
    }

    private static func makeQuoteRequest(for entry: IBQuoteLineEntry, reqId: Int32) -> IBRequest {
        .reqMktData(
            IBMarketDataRequest(
                reqId: reqId,
                contract: entry.target.wireContract,
                genericTickList: entry.genericTickList,
                snapshot: false,
                regulatorySnapshot: false,
                marketDataOptions: entry.marketDataOptions
            )
        )
    }

    private static func makeDepthRequest(for entry: IBDepthLineEntry) -> IBRequest {
        .reqMktDepth(
            IBMarketDepthRequest(
                reqId: entry.reqId,
                contract: entry.target.wireContract,
                numRows: entry.numRows,
                isSmartDepth: entry.isSmartDepth,
                marketDepthOptions: entry.marketDepthOptions
            )
        )
    }

    private static func makeTickByTickRequest(for entry: IBTickByTickLineEntry) -> IBRequest {
        .reqTickByTickData(
            IBTickByTickRequest(
                reqId: entry.reqId,
                contract: entry.target.wireContract,
                tickType: entry.tickType,
                numberOfTicks: entry.numberOfTicks,
                ignoreSize: entry.ignoreSize
            )
        )
    }

    private static func makeLiveBarsRequest(for entry: IBLiveBarLineEntry) -> IBRequest {
        .reqHistoricalData(
            IBHistoricalDataRequest(
                reqId: entry.reqId,
                contract: entry.streamKey.target.wireContract,
                endDateTime: "",
                barSizeSetting: entry.streamKey.barSizeSetting,
                duration: entry.streamKey.duration,
                useRTH: entry.streamKey.useRTH,
                whatToShow: entry.streamKey.whatToShow,
                formatDate: entry.formatDate,
                keepUpToDate: true,
                chartOptions: entry.chartOptions
            )
        )
    }

    private static func makeScannerRequest(for entry: IBScannerLineEntry) -> IBRequest {
        .reqScannerSubscription(
            IBScannerSubscriptionRequest(
                reqId: entry.reqId,
                subscription: entry.subscription
            )
        )
    }

    public static func scannerKey(for sub: IBScannerSubscription) -> String {
        let inst = (sub.instrument ?? "STK").uppercased()
        let loc = (sub.locationCode ?? "STK.US.MAJOR").uppercased()
        let code = (sub.scanCode ?? "").uppercased()
        let rows = sub.numberOfRows ?? 50
        let abovePx = sub.abovePrice.map { String($0) } ?? ""
        let belowPx = sub.belowPrice.map { String($0) } ?? ""
        let aboveVol = sub.aboveVolume.map { String($0) } ?? ""
        let stockFilter = (sub.stockTypeFilter ?? "").uppercased()
        return "\(inst)|\(loc)|\(code)|\(rows)|\(abovePx)|\(belowPx)|\(aboveVol)|\(stockFilter)"
    }
}
