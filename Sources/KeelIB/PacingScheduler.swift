import Foundation
import KeelDomain
import KeelWire

/// Priority lane for general outbound IB wire messages.
public enum IBPacingPriority: Sendable, Hashable {
    /// Orders, cancellations and exercises, and the liveness probes (`reqCurrentTime` / `reqCurrentTimeInMillis`): they go before
    /// everything that waits.
    case critical
    /// All other requests: market data, contracts, account.
    case standard

    public init(of request: IBRequest) {
        switch request {
        case .placeOrder, .cancelOrder, .reqGlobalCancel, .exerciseOptions, .reqCurrentTime, .reqCurrentTimeInMillis: self = .critical
        default: self = .standard
        }
    }
}

/// Configuration for `PacingScheduler` (`PLAN.md` §1.6, `T11`, `IB-INTERFACES.md` §3–4, `GATEWAY-FACTS.md`).
public struct IBPacingConfiguration: Sendable, Equatable {
    /// Default general message rate ceiling (`45 msg/s`, leaving safety margin below IB's `50 msg/s` limit).
    public var initialMaxMessagesPerSecond: Int
    /// Floor when halving `currentMaxMessagesPerSecond` on error `100`.
    public var minimumMessagesPerSecond: Int
    /// Sliding window length for the general message rate limiter (`1.0 s`).
    public var generalWindowSeconds: TimeInterval
    /// After so much time without an error `100` a halved rate doubles again, up to the initial one.
    public var rateRecoverySeconds: TimeInterval = 10

    /// What every length of IB gets on top: two questions move together on their way to the Gateway, which counts by its own clock (`A82`).
    /// In walks through the app a mock that was busy with an option chain heard a group 0.3 seconds late: with a quarter of a second it
    /// counted 51 to 56 messages in one second of its own, and the same history twice within 15.
    public var forgivenessSeconds: TimeInterval = 0.5

    /// Bars of a minute and more, daily bars, trading days, news and volume by price: IB names no number for them. Keel's own ceiling (`A82`).
    public var maxLargerHistoryPer10Min = 240
    /// So many of those may wait for their answer at the same time. Keel's own ceiling too.
    public var maxLargerHistoryAtOnce = 8
    /// As many of them stay free for what somebody looks at: what is out of sight does without.
    public var placesKeptForSight = 5
    /// Of the questions in ten minutes what is out of sight leaves this part: one third.
    public var partKeptForSight = 3
    /// The part of the ceiling of larger bars that only what is in front may use: one sixth (`A100`).
    public var partKeptForFront = 6
    /// After so long a question no longer counts as open, whatever became of its answer.
    public var openHistorySeconds: TimeInterval = 60

    /// IB takes one question for the tape of one contract in fifteen seconds. It counts from the arrival, Keel from the sending: a second more,
    /// so that a message that travelled faster than the one before is not too early.
    public var sameTapeSeconds: TimeInterval = 16

    /// Maximum weighted historical requests permitted in any 10-minute rolling window (`60`; `BID_ASK` counts `2×`): bars of 30 seconds or
    /// less, ticks of the past and questions for the earliest date.
    public var maxHistoryWeightPer10Min: Int
    /// Rolling historical pacing window (`600.0 s` = 10 minutes).
    public var historyWindowSeconds: TimeInterval
    /// Minimum spacing before repeating an identical historical data request (`15.0 s`).
    public var identicalHistoryCooldownSeconds: TimeInterval
    /// Sliding burst window for requests targeting the same `(Contract, Exchange, whatToShow)` (`2.0 s`).
    public var sameTargetHistoryWindowSeconds: TimeInterval
    /// Maximum historical requests allowed for the same `(Contract, Exchange, whatToShow)` within `sameTargetHistoryWindowSeconds` (`5`, preventing IB's `>= 6 in 2 s` violation).
    public var maxSameTargetHistoryRequestsPerWindow: Int
    /// Cooldown applied if IB Gateway still reports error `162` `"pacing violation"` (`15.0 s`).
    public var historicalViolationBackoffSeconds: TimeInterval

    /// Minimum spacing between consecutive `reqMatchingSymbols` requests (`1.0 s`; `GATEWAY-FACTS.md` §Search).
    public var symbolSearchSpacingSeconds: TimeInterval

    public init(
        initialMaxMessagesPerSecond: Int = 45,
        minimumMessagesPerSecond: Int = 1,
        generalWindowSeconds: TimeInterval = 1.0,
        maxHistoryWeightPer10Min: Int = BrokerDataBudget.defaultHistoryPer10MinLimit,
        historyWindowSeconds: TimeInterval = 600.0,
        identicalHistoryCooldownSeconds: TimeInterval = 15.0,
        sameTargetHistoryWindowSeconds: TimeInterval = 2.0,
        maxSameTargetHistoryRequestsPerWindow: Int = 5,
        historicalViolationBackoffSeconds: TimeInterval = 15.0,
        symbolSearchSpacingSeconds: TimeInterval = 1.0
    ) {
        self.initialMaxMessagesPerSecond = max(1, initialMaxMessagesPerSecond)
        self.minimumMessagesPerSecond = max(1, min(minimumMessagesPerSecond, max(1, initialMaxMessagesPerSecond)))
        self.generalWindowSeconds = max(0.001, generalWindowSeconds)
        self.maxHistoryWeightPer10Min = max(2, maxHistoryWeightPer10Min)
        self.historyWindowSeconds = max(1.0, historyWindowSeconds)
        self.identicalHistoryCooldownSeconds = max(0, identicalHistoryCooldownSeconds)
        self.sameTargetHistoryWindowSeconds = max(0, sameTargetHistoryWindowSeconds)
        self.maxSameTargetHistoryRequestsPerWindow = max(1, maxSameTargetHistoryRequestsPerWindow)
        self.historicalViolationBackoffSeconds = max(0, historicalViolationBackoffSeconds)
        self.symbolSearchSpacingSeconds = max(0, symbolSearchSpacingSeconds)
    }
}

/// Extracted pacing fingerprint of a historical IB request (`reqHistoricalData`, `reqHistoricalTicks`, `reqHeadTimestamp`, `reqHistogramData`, `reqHistoricalNews`).
public struct IBHistoricalPacingDescriptor: Sendable, Equatable, Hashable {
    /// Weight against the 60-per-10-minute rolling quota (`2` for `BID_ASK`, `1` for all other types).
    public let weight: Int
    /// Target key `(contract, exchange, tickType)` subject to the 2-second burst rule.
    public let sameTargetKey: String
    /// Full parameter key subject to the 15-second identical-request rule.
    public let identicalKey: String
    /// Whether it counts toward the 60 in ten minutes: bars of 30 seconds or less, ticks of the past, questions for the earliest date.
    public let isSmall: Bool
    /// Whether it counts toward Keel's own ceiling for larger candles. Volume by price does not (`A100`): IB names no number for it, and
    /// it must not cost a chart its candles.
    public let countsWithCandles: Bool

    public init(
        weight: Int = 1,
        sameTargetKey: String,
        identicalKey: String,
        isSmall: Bool = true,
        countsWithCandles: Bool = true
    ) {
        self.isSmall = isSmall
        self.countsWithCandles = isSmall || countsWithCandles
        self.weight = max(1, weight)
        self.sameTargetKey = sameTargetKey
        self.identicalKey = identicalKey
    }

    /// Creates a pacing descriptor if `request` is an HMDS historical query, or returns `nil` for non-historical requests and cancellations.
    public init?(request: IBRequest) {
        switch request {
        case .reqHistoricalData(let req):
            let show = Self.normalizedUpper(req.whatToShow, fallback: "TRADES")
            let contractKey = Self.contractIdentity(req.contract)
            let exch = Self.normalizedUpper(req.contract.exchange, fallback: "SMART")
            let weight = (show == "BID_ASK") ? 2 : 1
            self.init(
                weight: weight,
                sameTargetKey: "\(contractKey)|\(exch)|\(show)",
                identicalKey: "BARS|\(contractKey)|\(exch)|\(req.endDateTime)|\(req.duration)|\(req.barSizeSetting)|\(show)|\(req.useRTH)|\(req.keepUpToDate)",
                isSmall: show != "SCHEDULE" && Self.isSmallBar(req.barSizeSetting)
            )

        case .reqHistoricalTicks(let req):
            let show = Self.normalizedUpper(req.whatToShow, fallback: "TRADES")
            let contractKey = Self.contractIdentity(req.contract)
            let exch = Self.normalizedUpper(req.contract.exchange, fallback: "SMART")
            let weight = (show == "BID_ASK") ? 2 : 1
            self.init(
                weight: weight,
                sameTargetKey: "\(contractKey)|\(exch)|\(show)",
                identicalKey: "TICKS|\(contractKey)|\(exch)|\(req.startDateTime)|\(req.endDateTime)|\(req.numberOfTicks)|\(show)|\(req.useRTH)|\(req.ignoreSize)"
            )

        case .reqHeadTimestamp(let req):
            let show = Self.normalizedUpper(req.whatToShow, fallback: "TRADES")
            let contractKey = Self.contractIdentity(req.contract)
            let exch = Self.normalizedUpper(req.contract.exchange, fallback: "SMART")
            let weight = (show == "BID_ASK") ? 2 : 1
            self.init(
                weight: weight,
                sameTargetKey: "\(contractKey)|\(exch)|HEAD:\(show)",
                identicalKey: "HEAD|\(contractKey)|\(exch)|\(show)|\(req.useRTH)|\(req.formatDate)"
            )

        case .reqHistogramData(let req):
            let contractKey = Self.contractIdentity(req.contract)
            let exch = Self.normalizedUpper(req.contract.exchange, fallback: "SMART")
            self.init(
                weight: 1,
                sameTargetKey: "\(contractKey)|\(exch)|HISTOGRAM",
                identicalKey: "HISTOGRAM|\(contractKey)|\(exch)|\(req.timePeriod)|\(req.useRTH)",
                isSmall: false,
                countsWithCandles: false
            )

        case .reqHistoricalNews(let req):
            let providers = Self.normalizedUpper(req.providerCodes, fallback: "ALL")
            self.init(
                weight: 1,
                sameTargetKey: "conId:\(req.conId)|NEWS|\(providers)",
                identicalKey: "NEWS|\(req.conId)|\(providers)|\(req.startDateTime)|\(req.endDateTime)|\(req.totalResults)",
                isSmall: false
            )

        default:
            return nil
        }
    }

    /// "Small Bars (30 secs or less)" in IB's words.
    static func isSmallBar(_ size: String) -> Bool {
        let parts = size.lowercased().split(separator: " ")
        guard let number = parts.first.flatMap({ Int($0) }), let unit = parts.last else { return false }
        return unit.hasPrefix("sec") && number <= 30
    }

    private static func normalizedUpper(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func contractIdentity(_ contract: IBWireContract) -> String {
        if let conId = contract.conId, conId > 0 {
            return "conId:\(conId)"
        }
        let secType = normalizedUpper(contract.secType, fallback: "STK")
        let symbol = normalizedUpper(contract.symbol, fallback: "?")
        let expiry = contract.lastTradeDateOrContractMonth ?? contract.lastTradeDate ?? ""
        let strike = contract.strike.map { String($0) } ?? ""
        let right = normalizedUpper(contract.right ?? "", fallback: "")
        let tradingClass = normalizedUpper(contract.tradingClass ?? "", fallback: "")
        return "\(secType):\(symbol):\(expiry):\(strike):\(right):\(tradingClass)"
    }
}

/// Snapshot of `PacingScheduler` metrics for diagnostics, `BrokerDataBudget`, and tests.
public struct IBPacingMetrics: Sendable, Equatable {
    public let currentMaxMessagesPerSecond: Int
    public let rateHalvingCount: Int
    public let sentMessagesInLastSecond: Int
    public let historyWeightLast10Min: Int
    public let maxHistoryWeightPer10Min: Int
    public let queuedGeneralCount: Int
    public let queuedHistoricalCount: Int
    public let queuedSymbolSearchCount: Int
    /// Questions for larger bars in the last ten minutes, and how many of them wait for their answer.
    public var largerHistoryLast10Min = 0
    public var largerHistoryAnsweredLast10Min = 0
    public var openLargerHistory = 0

    public init(
        currentMaxMessagesPerSecond: Int,
        rateHalvingCount: Int,
        sentMessagesInLastSecond: Int,
        historyWeightLast10Min: Int,
        maxHistoryWeightPer10Min: Int,
        queuedGeneralCount: Int,
        queuedHistoricalCount: Int,
        queuedSymbolSearchCount: Int
    ) {
        self.currentMaxMessagesPerSecond = currentMaxMessagesPerSecond
        self.rateHalvingCount = rateHalvingCount
        self.sentMessagesInLastSecond = sentMessagesInLastSecond
        self.historyWeightLast10Min = historyWeightLast10Min
        self.maxHistoryWeightPer10Min = maxHistoryWeightPer10Min
        self.queuedGeneralCount = queuedGeneralCount
        self.queuedHistoricalCount = queuedHistoricalCount
        self.queuedSymbolSearchCount = queuedSymbolSearchCount
    }
}

/// The turn of one message. Whoever got it says `left` once the message was handed to the socket, or `didNotLeave`.
public struct IBPacingTurn: Sendable, Equatable {
    let id: UInt64
    var isHistory = false
    var isSearch = false
}

/// Deterministic `KeelClock`-driven outbound message, historical data, and symbol-search pacing actor (`PLAN.md` `T11`, `A82`).
///
/// 1. `45` messages a second. A message counts from the moment it was handed to the socket; while it is on its way there it holds its
///    place. After an error `100` the rate is halved, and after the second one of a session it does not come back for good.
/// 2. The history: `HistoryPacing`.
/// 3. `1 s` between two `reqMatchingSymbols` (`GATEWAY-FACTS.md` §Search).
///
/// Orders, cancellations and the heartbeat go first; then what is nearest to the person (`BrokerAttention`), and among those who came first.
public actor PacingScheduler {
    /// Told when a request has to wait, and for which limit (`A53`). The one who asks sets it around `acquire`.
    @TaskLocal static var whenItWaits: (@Sendable (_ limit: String, _ ahead: Int) -> Void)?

    /// Tolerance (`10 µs`) absorbing IEEE-754 `Date` epoch ULP rounding (`~0.12 µs` in 2026) so exact `TestClock.advance` steps never under-shoot by 1 ULP.
    private static let timeComparisonEpsilon: TimeInterval = 1e-5

    private struct GeneralPlace {
        let turn: UInt64
        /// `nil` while the message is on its way to the socket.
        var leftAt: Date?
    }

    private struct GeneralWaiter {
        /// The turn it waits for.
        let id: UInt64
        let leavesAtOnce: Bool
        let attention: BrokerAttention?
        let priority: IBPacingPriority
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct HistoricalWaiter {
        /// The turn it waits for.
        let id: UInt64
        let leavesAtOnce: Bool
        let request: Int32?
        let attention: BrokerAttention?
        let descriptor: IBHistoricalPacingDescriptor
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct SymbolSearchWaiter {
        let id: UInt64
        let leavesAtOnce: Bool
        let continuation: CheckedContinuation<Void, any Error>
    }

    public let configuration: IBPacingConfiguration
    private let clock: any KeelClock

    private var nextWaiterId: UInt64 = 1
    private var cancelledBeforePark: Set<UInt64> = []

    // General rate limiter state
    public private(set) var currentMaxMessagesPerSecond: Int
    public private(set) var rateHalvingCount: Int = 0
    /// When the rate was halved or doubled last. `nil` while it is the initial one.
    private var rateChangedAt: Date?
    private var rateHalvedAt: Date?
    /// Bursts of errors `100` in this session.
    public private(set) var refusalsInSession = 0
    /// Every message of the last second, and those on their way to the socket.
    private var generalPlaces: [GeneralPlace] = []
    private var criticalGeneralWaiters: [GeneralWaiter] = []
    private var standardGeneralWaiters: [GeneralWaiter] = []
    private var generalWakeTask: Task<Void, Never>?
    private var generalWakeDeadline: Date?
    private var generalWakeGeneration: UInt64 = 0

    // Historical limiter state
    private var history: HistoryPacing
    private var historicalWaiters: [HistoricalWaiter] = []
    private var historicalWakeTask: Task<Void, Never>?
    private var historicalWakeDeadline: Date?
    private var historicalWakeGeneration: UInt64 = 0

    // Symbol search limiter state
    private var lastSymbolSearchAt: Date?
    /// A search has its turn and has not left yet.
    private var searchOnItsWay: UInt64?
    private var symbolSearchWaiters: [SymbolSearchWaiter] = []
    private var symbolSearchWakeTask: Task<Void, Never>?
    private var symbolSearchWakeDeadline: Date?
    private var symbolSearchWakeGeneration: UInt64 = 0

    public init(
        configuration: IBPacingConfiguration = IBPacingConfiguration(),
        clock: any KeelClock = SystemClock()
    ) {
        self.configuration = configuration
        self.clock = clock
        self.history = HistoryPacing(configuration: configuration)
        self.currentMaxMessagesPerSecond = configuration.initialMaxMessagesPerSecond
    }

    // MARK: - The turn of a request

    /// Waits for the turn of `request` in every queue it belongs to. It holds its places until `left` or `didNotLeave` is called.
    public func turn(for request: IBRequest) async throws -> IBPacingTurn {
        try Task.checkCancellation()
        var turn = IBPacingTurn(id: allocateTurn())
        if let descriptor = IBHistoricalPacingDescriptor(request: request) {
            turn.isHistory = true
            try await takeHistoricalPlace(turn.id, descriptor, request: Self.number(ofHistory: request), leavesAtOnce: false)
        } else if case .reqMatchingSymbols = request {
            turn.isSearch = true
            try await takeSearchPlace(turn.id, leavesAtOnce: false)
        }
        do {
            try await takeGeneralPlace(turn.id, priority: IBPacingPriority(of: request), leavesAtOnce: false)
        } catch {
            didNotLeave(turn)
            throw error
        }
        return turn
    }

    /// The message was handed to the socket: from now on its places count down.
    public func left(_ turn: IBPacingTurn) {
        let now = clock.now
        if let place = generalPlaces.lastIndex(where: { $0.turn == turn.id }) { generalPlaces[place].leftAt = now }
        drainGeneralAndScheduleWake(timerFired: false)
        if turn.isHistory {
            history.left(turn.id, at: now)
            drainHistoricalAndScheduleWake(timerFired: false)
        }
        if turn.isSearch, searchOnItsWay == turn.id {
            searchOnItsWay = nil
            lastSymbolSearchAt = now
            drainSymbolSearchAndScheduleWake(timerFired: true)
        }
    }

    /// The message will not be sent after all: its places are free again.
    public func didNotLeave(_ turn: IBPacingTurn) {
        generalPlaces.removeAll { $0.turn == turn.id }
        drainGeneralAndScheduleWake(timerFired: false)
        if turn.isHistory {
            history.didNotLeave(turn.id)
            drainHistoricalAndScheduleWake(timerFired: false)
        }
        if turn.isSearch, searchOnItsWay == turn.id {
            searchOnItsWay = nil
            drainSymbolSearchAndScheduleWake(timerFired: true)
        }
    }

    /// Waits for the turn of `request`, which leaves in the same moment.
    public func acquire(for request: IBRequest) async throws { left(try await turn(for: request)) }

    private static func number(ofHistory request: IBRequest) -> Int32? {
        switch request {
        case .reqHistoricalData(let ask): ask.reqId
        case .reqHistoricalTicks(let ask): ask.reqId
        case .reqHeadTimestamp(let ask): ask.reqId
        case .reqHistogramData(let ask): ask.reqId
        case .reqHistoricalNews(let ask): ask.reqId
        default: nil
        }
    }

    // MARK: - Messages a second

    /// Acquires one message of the running second, which leaves in the same moment.
    public func acquireGeneralSlot(priority: IBPacingPriority = .standard) async throws {
        try await takeGeneralPlace(allocateTurn(), priority: priority, leavesAtOnce: true)
    }

    private func takeGeneralPlace(_ turn: UInt64, priority: IBPacingPriority, leavesAtOnce: Bool) async throws {
        try Task.checkCancellation()
        let now = clock.now
        pruneGeneralPlaces(asOf: now)

        let hasWaitersAhead: Bool = switch priority {
        case .critical:
            !criticalGeneralWaiters.isEmpty
        case .standard:
            !criticalGeneralWaiters.isEmpty || !standardGeneralWaiters.isEmpty
        }

        if !hasWaitersAhead && generalPlaces.count < currentMaxMessagesPerSecond {
            generalPlaces.append(GeneralPlace(turn: turn, leftAt: leavesAtOnce ? now : nil))
            return
        }

        Self.whenItWaits?("messages a second", criticalGeneralWaiters.count + standardGeneralWaiters.count)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if cancelledBeforePark.remove(turn) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let waiter = GeneralWaiter(
                    id: turn, leavesAtOnce: leavesAtOnce, attention: BrokerAsker.attention, priority: priority, continuation: continuation
                )
                switch priority {
                case .critical:
                    criticalGeneralWaiters.append(waiter)
                case .standard:
                    standardGeneralWaiters.append(waiter)
                }
                drainGeneralAndScheduleWake(timerFired: false)
            }
        } onCancel: {
            Task { await self.cancelGeneralWaiter(id: turn) }
        }
    }

    /// Halves `currentMaxMessagesPerSecond` upon receiving IB error `100` (`Max rate of messages per second has been exceeded`). The
    /// errors of one burst come together and are about the same second: they halve it once. At the third time IB ends the session: after
    /// the second one the rate comes back only to half of what it was, until the session ends.
    @discardableResult
    public func noteMaxRateExceeded() -> Int {
        let now = clock.now
        recoverMessageRate(asOf: now)
        if let rateHalvedAt, now.timeIntervalSince(rateHalvedAt) < configuration.generalWindowSeconds {
            rateChangedAt = now
            return currentMaxMessagesPerSecond
        }
        rateHalvedAt = now
        rateChangedAt = now
        refusalsInSession += 1
        let halved = max(configuration.minimumMessagesPerSecond, currentMaxMessagesPerSecond / 2)
        currentMaxMessagesPerSecond = halved
        rateHalvingCount += 1
        drainGeneralAndScheduleWake(timerFired: true)
        return currentMaxMessagesPerSecond
    }

    /// The rate that comes back after a quiet time.
    private var fullRate: Int {
        let halvings = min(16, max(0, refusalsInSession - 1))
        return max(configuration.minimumMessagesPerSecond, configuration.initialMaxMessagesPerSecond >> halvings)
    }

    /// A new session begins: at the full rate, and with IB's rules for the history as they are written.
    public func resetMessageRate() {
        refusalsInSession = 0
        history.beginSession()
        rateChangedAt = nil
        rateHalvedAt = nil
        currentMaxMessagesPerSecond = configuration.initialMaxMessagesPerSecond
        drainGeneralAndScheduleWake(timerFired: true)
    }

    /// After a lost connection or a `1101`: nothing that was asked before is still open. IB's rules go on counting it.
    public func forgetOpenHistory() {
        history.forgetSession()
        drainHistoricalAndScheduleWake(timerFired: true)
    }

    // MARK: - History (`HistoryPacing`)

    /// Acquires a place for a question of the history, which leaves in the same moment.
    public func acquireHistoricalSlot(_ descriptor: IBHistoricalPacingDescriptor) async throws {
        try await takeHistoricalPlace(allocateTurn(), descriptor, request: nil, leavesAtOnce: true)
    }

    private func takeHistoricalPlace(
        _ turn: UInt64, _ descriptor: IBHistoricalPacingDescriptor, request: Int32?, leavesAtOnce: Bool
    ) async throws {
        try Task.checkCancellation()
        let normalized = IBHistoricalPacingDescriptor(
            weight: min(descriptor.weight, configuration.maxHistoryWeightPer10Min),
            sameTargetKey: descriptor.sameTargetKey, identicalKey: descriptor.identicalKey, isSmall: descriptor.isSmall,
            countsWithCandles: descriptor.countsWithCandles
        )

        let now = clock.now
        history.prune(asOf: now)
        let ready = history.ready(normalized, rank: Self.rank(BrokerAsker.attention), at: now)
        if historicalWaiters.isEmpty, ready.limit == nil {
            history.take(normalized, turn: turn, request: request)
            if leavesAtOnce { history.left(turn, at: now) }
            return
        }

        Self.whenItWaits?(ready.limit?.rawValue ?? "others are waiting", historicalWaiters.count)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if cancelledBeforePark.remove(turn) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                historicalWaiters.append(HistoricalWaiter(
                    id: turn, leavesAtOnce: leavesAtOnce, request: request, attention: BrokerAsker.attention, descriptor: normalized,
                    continuation: continuation
                ))
                drainHistoricalAndScheduleWake(timerFired: false)
            }
        } onCancel: {
            Task { await self.cancelHistoricalWaiter(id: turn) }
        }
    }

    /// The history answers no more to `request`: whole, with an error, or because nobody waits for it.
    public func historyEnded(_ request: Int32, isAnswered: Bool) {
        if history.ended(request, isAnswered: isAnswered) { drainHistoricalAndScheduleWake(timerFired: false) }
    }

    /// Applies a pause after error `162` "Historical data request pacing violation" about `request`. Returns whether it shows a Gateway
    /// that counts larger bars like small ones: from then on every question counts toward the 60, for the rest of the session.
    @discardableResult
    public func noteHistoricalPacingViolation(request: Int32) -> Bool {
        let isNew = history.refused(request, at: clock.now)
        drainHistoricalAndScheduleWake(timerFired: true)
        return isNew
    }

    /// Whether every question for history counts toward the 60 of ten minutes.
    public var countsEveryHistory: Bool { history.countsEverything }

    // MARK: - Symbol Search Limiter (`1 s` Spacing)

    /// Acquires the place of a search, which leaves in the same moment.
    public func acquireSymbolSearchSlot() async throws { try await takeSearchPlace(allocateTurn(), leavesAtOnce: true) }

    private func takeSearchPlace(_ waiterId: UInt64, leavesAtOnce: Bool) async throws {
        try Task.checkCancellation()
        let now = clock.now

        if symbolSearchWaiters.isEmpty && isSymbolSearchReady(at: now) {
            if leavesAtOnce { lastSymbolSearchAt = now } else { searchOnItsWay = waiterId }
            return
        }

        Self.whenItWaits?("one search a second", symbolSearchWaiters.count)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if cancelledBeforePark.remove(waiterId) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                symbolSearchWaiters.append(SymbolSearchWaiter(id: waiterId, leavesAtOnce: leavesAtOnce, continuation: continuation))
                drainSymbolSearchAndScheduleWake(timerFired: false)
            }
        } onCancel: {
            Task { await self.cancelSymbolSearchWaiter(id: waiterId) }
        }
    }

    // MARK: - Inspection & Shutdown

    /// Questions that count toward the 60 of the last ten minutes, by their weight.
    public func historyWeightUsedInWindow() -> Int { history.weight(at: clock.now) }

    public var queuedGeneralMessageCount: Int {
        criticalGeneralWaiters.count + standardGeneralWaiters.count
    }

    public var queuedHistoricalRequestCount: Int {
        historicalWaiters.count
    }

    public var queuedSymbolSearchCount: Int {
        symbolSearchWaiters.count
    }

    public func metrics() -> IBPacingMetrics {
        let now = clock.now
        recoverMessageRate(asOf: now)
        let recentGeneral = generalPlaces.count {
            $0.leftAt.map { now.timeIntervalSince($0) + Self.timeComparisonEpsilon < configuration.generalWindowSeconds } ?? true
        }
        let recentHistoryWeight = historyWeightUsedInWindow()
        var metrics = IBPacingMetrics(
            currentMaxMessagesPerSecond: currentMaxMessagesPerSecond,
            rateHalvingCount: rateHalvingCount,
            sentMessagesInLastSecond: recentGeneral,
            historyWeightLast10Min: recentHistoryWeight,
            maxHistoryWeightPer10Min: configuration.maxHistoryWeightPer10Min,
            queuedGeneralCount: queuedGeneralMessageCount,
            queuedHistoricalCount: historicalWaiters.count,
            queuedSymbolSearchCount: symbolSearchWaiters.count
        )
        (metrics.largerHistoryLast10Min, metrics.largerHistoryAnsweredLast10Min) = history.largerCount(at: now)
        metrics.openLargerHistory = history.openCount
        return metrics
    }

    /// Cancels all queued waiters across general, historical, and symbol-search queues and stops any pending sleep timers.
    public func cancelAll() {
        generalWakeTask?.cancel()
        generalWakeTask = nil
        generalWakeDeadline = nil

        historicalWakeTask?.cancel()
        historicalWakeTask = nil
        historicalWakeDeadline = nil

        symbolSearchWakeTask?.cancel()
        symbolSearchWakeTask = nil
        symbolSearchWakeDeadline = nil

        let generalToCancel = criticalGeneralWaiters + standardGeneralWaiters
        criticalGeneralWaiters.removeAll()
        standardGeneralWaiters.removeAll()

        let historyToCancel = historicalWaiters
        historicalWaiters.removeAll()

        let searchToCancel = symbolSearchWaiters
        symbolSearchWaiters.removeAll()

        for waiter in generalToCancel {
            waiter.continuation.resume(throwing: CancellationError())
        }
        for waiter in historyToCancel {
            waiter.continuation.resume(throwing: CancellationError())
        }
        for waiter in searchToCancel {
            waiter.continuation.resume(throwing: CancellationError())
        }
    }

    // MARK: - Internal General Queue Mechanics

    private func allocateTurn() -> UInt64 {
        let id = nextWaiterId
        nextWaiterId += 1
        return id
    }

    /// The clock was set back: what lies later than now is taken for now, or everything would wait until the clock has caught up.
    private func followClock(to now: Date) {
        for place in generalPlaces.indices { generalPlaces[place].leftAt = generalPlaces[place].leftAt.map { min($0, now) } }
        rateChangedAt = rateChangedAt.map { min($0, now) }
        rateHalvedAt = rateHalvedAt.map { min($0, now) }
        lastSymbolSearchAt = lastSymbolSearchAt.map { min($0, now) }
    }

    private func recoverMessageRate(asOf now: Date) {
        followClock(to: now)
        while let since = rateChangedAt, now.timeIntervalSince(since) >= configuration.rateRecoverySeconds {
            currentMaxMessagesPerSecond = max(currentMaxMessagesPerSecond, min(fullRate, currentMaxMessagesPerSecond * 2))
            let isFull = currentMaxMessagesPerSecond >= fullRate
            rateChangedAt = isFull ? nil : since.addingTimeInterval(max(1, configuration.rateRecoverySeconds))
        }
    }

    /// How long a message counts after it left.
    private var countedSeconds: TimeInterval { configuration.generalWindowSeconds + configuration.forgivenessSeconds }

    private func pruneGeneralPlaces(asOf now: Date) {
        recoverMessageRate(asOf: now)
        generalPlaces.removeAll { place in
            place.leftAt.map { now.timeIntervalSince($0) + Self.timeComparisonEpsilon >= countedSeconds } ?? false
        }
    }

    /// Orders first, then what is nearest to the person, and among those who came first.
    private func nextGeneralWaiter() -> GeneralWaiter? {
        if !criticalGeneralWaiters.isEmpty { return criticalGeneralWaiters.removeFirst() }
        let ranks = standardGeneralWaiters.map { Self.rank($0.attention) }
        guard let nearest = ranks.min(), let place = ranks.firstIndex(of: nearest) else { return nil }
        return standardGeneralWaiters.remove(at: place)
    }

    private static func rank(_ attention: BrokerAttention?) -> BrokerAttention.Rank { attention?.rank ?? .inSight }

    private func drainGeneralAndScheduleWake(timerFired: Bool) {
        let now = clock.now
        pruneGeneralPlaces(asOf: now)

        var readyContinuations: [CheckedContinuation<Void, any Error>] = []
        while generalPlaces.count < currentMaxMessagesPerSecond, let next = nextGeneralWaiter() {
            generalPlaces.append(GeneralPlace(turn: next.id, leftAt: next.leavesAtOnce ? now : nil))
            readyContinuations.append(next.continuation)
        }

        for continuation in readyContinuations {
            continuation.resume()
        }

        // Of those on their way to the socket nobody knows the end yet: `left` asks again.
        let ends = generalPlaces.compactMap(\.leftAt).sorted()
        let place = max(0, generalPlaces.count - currentMaxMessagesPerSecond)
        guard queuedGeneralMessageCount > 0, ends.indices.contains(place) else {
            generalWakeTask?.cancel()
            generalWakeTask = nil
            generalWakeDeadline = nil
            return
        }
        scheduleGeneralTimer(deadline: ends[place].addingTimeInterval(countedSeconds), now: now, forceReplace: timerFired)
    }

    private func scheduleGeneralTimer(deadline: Date, now: Date, forceReplace: Bool) {
        if !forceReplace,
           generalWakeTask != nil,
           let existing = generalWakeDeadline,
           existing <= deadline.addingTimeInterval(Self.timeComparisonEpsilon)
        {
            return
        }
        generalWakeTask?.cancel()
        generalWakeGeneration += 1
        let gen = generalWakeGeneration
        generalWakeDeadline = deadline
        let sleepSeconds = max(1e-4, deadline.timeIntervalSince(now))
        let clock = self.clock
        generalWakeTask = Task {
            do {
                try await clock.sleep(seconds: sleepSeconds)
                self.onGeneralWakeTimer(generation: gen)
            } catch {
                // Cancelled when queue drains or resets.
            }
        }
    }

    private func onGeneralWakeTimer(generation: UInt64) {
        guard generation == generalWakeGeneration else { return }
        generalWakeTask = nil
        generalWakeDeadline = nil
        drainGeneralAndScheduleWake(timerFired: true)
    }

    private func cancelGeneralWaiter(id: UInt64) {
        if let idx = criticalGeneralWaiters.firstIndex(where: { $0.id == id }) {
            let removed = criticalGeneralWaiters.remove(at: idx)
            removed.continuation.resume(throwing: CancellationError())
            drainGeneralAndScheduleWake(timerFired: false)
            return
        }
        if let idx = standardGeneralWaiters.firstIndex(where: { $0.id == id }) {
            let removed = standardGeneralWaiters.remove(at: idx)
            removed.continuation.resume(throwing: CancellationError())
            drainGeneralAndScheduleWake(timerFired: false)
            return
        }
        cancelledBeforePark.insert(id)
    }

    // MARK: - Internal Historical Queue Mechanics

    private func drainHistoricalAndScheduleWake(timerFired: Bool) {
        let now = clock.now
        history.prune(asOf: now)

        // Who waits for a place in one of the shared ceilings keeps those behind from taking it.
        var held: Set<HistoryPacing.Limit> = []
        var kept: [HistoricalWaiter] = []
        var ready: [HistoricalWaiter] = []
        // What waits before the next one, of the smallest bars and of the larger ones.
        var ahead = [true: 0, false: 0]
        var earliest = Date.distantFuture
        let ranked = historicalWaiters.map { (waiter: $0, rank: Self.rank($0.attention)) }
        for rank in BrokerAttention.Rank.allCases {
            for (waiter, its) in ranked where its == rank {
                let answer = history.ready(waiter.descriptor, rank: rank, at: now)
                let isSmall = waiter.descriptor.isSmall || history.countsEverything
                let countsInCeiling = isSmall || waiter.descriptor.countsWithCandles
                let isOvertaking = isSmall ? held.contains(.smallBars)
                    : held.contains(.openAtOnce) || (countsInCeiling && held.contains(.largerBars))
                if answer.limit == nil, !isOvertaking {
                    history.take(waiter.descriptor, turn: waiter.id, request: waiter.request)
                    if waiter.leavesAtOnce { history.left(waiter.id, at: now) }
                    waiter.attention?.waits(until: nil)
                    ready.append(waiter)
                } else {
                    waiter.attention?.waits(until: history.leaves(waiter.descriptor, rank: rank, behind: ahead[isSmall, default: 0], at: now))
                    if countsInCeiling { ahead[isSmall, default: 0] += waiter.descriptor.weight }
                    if let limit = answer.limit {
                        if limit.isShared { held.insert(limit) }
                        earliest = min(earliest, answer.at)
                    }
                    kept.append(waiter)
                }
            }
        }
        historicalWaiters = kept.sorted { $0.id < $1.id }
        for waiter in ready { waiter.continuation.resume() }

        // `distantFuture`: the next one leaves when another has left or ended.
        guard !historicalWaiters.isEmpty, earliest < .distantFuture else {
            historicalWakeTask?.cancel()
            historicalWakeTask = nil
            historicalWakeDeadline = nil
            return
        }
        scheduleHistoricalTimer(deadline: earliest, now: now, forceReplace: timerFired)
    }

    private func scheduleHistoricalTimer(deadline: Date, now: Date, forceReplace: Bool) {
        if !forceReplace,
           historicalWakeTask != nil,
           let existing = historicalWakeDeadline,
           existing <= deadline.addingTimeInterval(Self.timeComparisonEpsilon)
        {
            return
        }
        historicalWakeTask?.cancel()
        historicalWakeGeneration += 1
        let gen = historicalWakeGeneration
        historicalWakeDeadline = deadline
        let sleepSeconds = max(1e-4, deadline.timeIntervalSince(now))
        let clock = self.clock
        historicalWakeTask = Task {
            do {
                try await clock.sleep(seconds: sleepSeconds)
                self.onHistoricalWakeTimer(generation: gen)
            } catch {
                // Cancelled when queue drains or resets.
            }
        }
    }

    private func onHistoricalWakeTimer(generation: UInt64) {
        guard generation == historicalWakeGeneration else { return }
        historicalWakeTask = nil
        historicalWakeDeadline = nil
        drainHistoricalAndScheduleWake(timerFired: true)
    }

    private func cancelHistoricalWaiter(id: UInt64) {
        if let idx = historicalWaiters.firstIndex(where: { $0.id == id }) {
            let removed = historicalWaiters.remove(at: idx)
            removed.attention?.waits(until: nil)
            removed.continuation.resume(throwing: CancellationError())
            drainHistoricalAndScheduleWake(timerFired: false)
            return
        }
        cancelledBeforePark.insert(id)
    }

    // MARK: - Internal Symbol Search Queue Mechanics

    private func isSymbolSearchReady(at now: Date) -> Bool {
        guard configuration.symbolSearchSpacingSeconds > 0 else { return true }
        guard searchOnItsWay == nil else { return false }
        guard let last = lastSymbolSearchAt else { return true }
        return now.timeIntervalSince(last) + Self.timeComparisonEpsilon >= configuration.symbolSearchSpacingSeconds + configuration.forgivenessSeconds
    }

    private func drainSymbolSearchAndScheduleWake(timerFired: Bool) {
        let now = clock.now
        followClock(to: now)
        if !symbolSearchWaiters.isEmpty && isSymbolSearchReady(at: now) {
            let next = symbolSearchWaiters.removeFirst()
            if next.leavesAtOnce { lastSymbolSearchAt = now } else { searchOnItsWay = next.id }
            next.continuation.resume()
        }

        guard !symbolSearchWaiters.isEmpty, searchOnItsWay == nil else {
            symbolSearchWakeTask?.cancel()
            symbolSearchWakeTask = nil
            symbolSearchWakeDeadline = nil
            return
        }

        let base = lastSymbolSearchAt ?? now
        let nextDeadline = base.addingTimeInterval(configuration.symbolSearchSpacingSeconds + configuration.forgivenessSeconds)
        scheduleSymbolSearchTimer(deadline: nextDeadline, now: now, forceReplace: timerFired)
    }

    private func scheduleSymbolSearchTimer(deadline: Date, now: Date, forceReplace: Bool) {
        if !forceReplace,
           symbolSearchWakeTask != nil,
           let existing = symbolSearchWakeDeadline,
           existing <= deadline.addingTimeInterval(Self.timeComparisonEpsilon)
        {
            return
        }
        symbolSearchWakeTask?.cancel()
        symbolSearchWakeGeneration += 1
        let gen = symbolSearchWakeGeneration
        symbolSearchWakeDeadline = deadline
        let sleepSeconds = max(1e-4, deadline.timeIntervalSince(now))
        let clock = self.clock
        symbolSearchWakeTask = Task {
            do {
                try await clock.sleep(seconds: sleepSeconds)
                self.onSymbolSearchWakeTimer(generation: gen)
            } catch {
                // Cancelled when queue drains or resets.
            }
        }
    }

    private func onSymbolSearchWakeTimer(generation: UInt64) {
        guard generation == symbolSearchWakeGeneration else { return }
        symbolSearchWakeTask = nil
        symbolSearchWakeDeadline = nil
        drainSymbolSearchAndScheduleWake(timerFired: true)
    }

    private func cancelSymbolSearchWaiter(id: UInt64) {
        if let idx = symbolSearchWaiters.firstIndex(where: { $0.id == id }) {
            let removed = symbolSearchWaiters.remove(at: idx)
            removed.continuation.resume(throwing: CancellationError())
            drainSymbolSearchAndScheduleWake(timerFired: false)
            return
        }
        cancelledBeforePark.insert(id)
    }
}
