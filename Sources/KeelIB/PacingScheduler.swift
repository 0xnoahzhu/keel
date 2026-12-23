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

    /// Maximum weighted historical requests permitted in any 10-minute rolling window (`60`; `BID_ASK` counts `2×`).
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

    public init(
        weight: Int = 1,
        sameTargetKey: String,
        identicalKey: String
    ) {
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
                identicalKey: "BARS|\(contractKey)|\(exch)|\(req.endDateTime)|\(req.duration)|\(req.barSizeSetting)|\(show)|\(req.useRTH)|\(req.keepUpToDate)"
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
                identicalKey: "HISTOGRAM|\(contractKey)|\(exch)|\(req.timePeriod)|\(req.useRTH)"
            )

        case .reqHistoricalNews(let req):
            let providers = Self.normalizedUpper(req.providerCodes, fallback: "ALL")
            self.init(
                weight: 1,
                sameTargetKey: "conId:\(req.conId)|NEWS|\(providers)",
                identicalKey: "NEWS|\(req.conId)|\(providers)|\(req.startDateTime)|\(req.endDateTime)|\(req.totalResults)"
            )

        default:
            return nil
        }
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

/// Deterministic `KeelClock`-driven outbound message, historical data, and symbol-search pacing actor (`PLAN.md` `T11`).
///
/// Enforces:
/// 1. `45 msg/s` general sliding-window ceiling, automatically halving on IB error `100`.
/// 2. `60` weighted historical requests per `10 min` (`600 s`) rolling window (`BID_ASK` weighted `2×`),
///    `15 s` identical-request cooldown, and `2 s` same-`(Contract, Exchange, whatToShow)` burst cap.
/// 3. `1 s` minimum spacing between `reqMatchingSymbols` symbol searches (`GATEWAY-FACTS.md` §Search).
public actor PacingScheduler {
    /// Told when a request has to wait, and for which limit (`A53`). The one who asks sets it around `acquire`.
    @TaskLocal static var whenItWaits: (@Sendable (_ limit: String, _ ahead: Int) -> Void)?

    /// Tolerance (`10 µs`) absorbing IEEE-754 `Date` epoch ULP rounding (`~0.12 µs` in 2026) so exact `TestClock.advance` steps never under-shoot by 1 ULP.
    private static let timeComparisonEpsilon: TimeInterval = 1e-5

    private struct GeneralWaiter {
        let id: UInt64
        let priority: IBPacingPriority
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct HistoricalStamp {
        let timestamp: Date
        let weight: Int
    }

    private struct HistoricalWaiter {
        let id: UInt64
        let descriptor: IBHistoricalPacingDescriptor
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct SymbolSearchWaiter {
        let id: UInt64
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
    private var sentGeneralTimestamps: [Date] = []
    private var criticalGeneralWaiters: [GeneralWaiter] = []
    private var standardGeneralWaiters: [GeneralWaiter] = []
    private var generalWakeTask: Task<Void, Never>?
    private var generalWakeDeadline: Date?
    private var generalWakeGeneration: UInt64 = 0

    // Historical limiter state
    private var historyStamps: [HistoricalStamp] = []
    private var lastIdenticalHistoryAt: [String: Date] = [:]
    private var sameTargetHistoryTimestamps: [String: [Date]] = [:]
    private var historicalBackoffUntil: Date?
    private var historicalWaiters: [HistoricalWaiter] = []
    private var historicalWakeTask: Task<Void, Never>?
    private var historicalWakeDeadline: Date?
    private var historicalWakeGeneration: UInt64 = 0

    // Symbol search limiter state
    private var lastSymbolSearchAt: Date?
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
        self.currentMaxMessagesPerSecond = configuration.initialMaxMessagesPerSecond
    }

    // MARK: - Unified Request Pacing Entry Point

    /// Acquires all applicable category and general wire-rate permits for `request`.
    public func acquire(for request: IBRequest) async throws {
        try Task.checkCancellation()
        if let historical = IBHistoricalPacingDescriptor(request: request) {
            try await acquireHistoricalSlot(historical)
            try await acquireGeneralSlot(priority: .standard)
        } else if case .reqMatchingSymbols = request {
            try await acquireSymbolSearchSlot()
            try await acquireGeneralSlot(priority: .standard)
        } else {
            try await acquireGeneralSlot(priority: IBPacingPriority(of: request))
        }
    }

    // MARK: - General Outbound Rate Limiter (`45 msg/s` + Error `100` Halving)

    /// Acquires one general outbound wire message permit within the rolling 1-second window.
    public func acquireGeneralSlot(priority: IBPacingPriority = .standard) async throws {
        try Task.checkCancellation()
        let now = clock.now
        pruneGeneralTimestamps(asOf: now)

        let hasWaitersAhead: Bool = switch priority {
        case .critical:
            !criticalGeneralWaiters.isEmpty
        case .standard:
            !criticalGeneralWaiters.isEmpty || !standardGeneralWaiters.isEmpty
        }

        if !hasWaitersAhead && sentGeneralTimestamps.count < currentMaxMessagesPerSecond {
            sentGeneralTimestamps.append(now)
            return
        }

        let waiterId = allocateWaiterId()
        Self.whenItWaits?("messages a second", criticalGeneralWaiters.count + standardGeneralWaiters.count)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if cancelledBeforePark.remove(waiterId) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let waiter = GeneralWaiter(id: waiterId, priority: priority, continuation: continuation)
                switch priority {
                case .critical:
                    criticalGeneralWaiters.append(waiter)
                case .standard:
                    standardGeneralWaiters.append(waiter)
                }
                drainGeneralAndScheduleWake(timerFired: false)
            }
        } onCancel: {
            Task { await self.cancelGeneralWaiter(id: waiterId) }
        }
    }

    /// Halves `currentMaxMessagesPerSecond` upon receiving IB error `100` (`Max rate of messages per second has been exceeded`). The
    /// errors of one burst come together and are about the same second: they halve it once.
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
        let halved = max(configuration.minimumMessagesPerSecond, currentMaxMessagesPerSecond / 2)
        currentMaxMessagesPerSecond = halved
        rateHalvingCount += 1
        drainGeneralAndScheduleWake(timerFired: true)
        return currentMaxMessagesPerSecond
    }

    /// Restores `currentMaxMessagesPerSecond` to `configuration.initialMaxMessagesPerSecond`.
    public func resetMessageRate() {
        rateChangedAt = nil
        rateHalvedAt = nil
        currentMaxMessagesPerSecond = configuration.initialMaxMessagesPerSecond
        drainGeneralAndScheduleWake(timerFired: true)
    }

    /// Clears per-session identical/same-target historical duplicate cooldowns after a socket reset or `1101` data-lost outage
    /// while preserving the account-wide 60-per-10-minute rolling HMDS window.
    public func resetSessionDuplicateCooldowns() {
        lastIdenticalHistoryAt.removeAll()
        sameTargetHistoryTimestamps.removeAll()
        drainHistoricalAndScheduleWake(timerFired: true)
    }

    // MARK: - Historical Data Limiter (`60 / 10 min`, `BID_ASK` 2×, `15 s` Identical, `2 s` Same-Target)

    /// Acquires a historical query permit respecting the 10-minute weighted budget, 15 s identical cooldown, and 2 s same-target rule.
    public func acquireHistoricalSlot(_ descriptor: IBHistoricalPacingDescriptor) async throws {
        try Task.checkCancellation()
        let clampedWeight = min(descriptor.weight, configuration.maxHistoryWeightPer10Min)
        let normalized = IBHistoricalPacingDescriptor(
            weight: clampedWeight,
            sameTargetKey: descriptor.sameTargetKey,
            identicalKey: descriptor.identicalKey
        )

        let now = clock.now
        pruneHistoricalState(asOf: now)

        if historicalWaiters.isEmpty && isHistoricalReadyNow(normalized, at: now) {
            recordHistoricalDispatch(normalized, at: now)
            return
        }

        let waiterId = allocateWaiterId()
        Self.whenItWaits?(historicalLimit(for: normalized, at: now), historicalWaiters.count)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if cancelledBeforePark.remove(waiterId) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                historicalWaiters.append(
                    HistoricalWaiter(
                        id: waiterId,
                        descriptor: normalized,
                        continuation: continuation
                    )
                )
                drainHistoricalAndScheduleWake(timerFired: false)
            }
        } onCancel: {
            Task { await self.cancelHistoricalWaiter(id: waiterId) }
        }
    }

    /// Applies a temporary historical cooldown if IB Gateway sends error `162` `"Historical data request pacing violation"`.
    public func noteHistoricalPacingViolation() {
        guard configuration.historicalViolationBackoffSeconds > 0 else { return }
        let candidate = clock.now.addingTimeInterval(configuration.historicalViolationBackoffSeconds)
        if let existing = historicalBackoffUntil, existing > candidate {
            return
        }
        historicalBackoffUntil = candidate
        drainHistoricalAndScheduleWake(timerFired: true)
    }

    // MARK: - Symbol Search Limiter (`1 s` Spacing)

    /// Acquires a `reqMatchingSymbols` permit enforcing `1.0 s` minimum spacing between consecutive searches.
    public func acquireSymbolSearchSlot() async throws {
        try Task.checkCancellation()
        let now = clock.now

        if symbolSearchWaiters.isEmpty && isSymbolSearchReady(at: now) {
            lastSymbolSearchAt = now
            return
        }

        let waiterId = allocateWaiterId()
        Self.whenItWaits?("one search a second", symbolSearchWaiters.count)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if cancelledBeforePark.remove(waiterId) != nil || Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                symbolSearchWaiters.append(SymbolSearchWaiter(id: waiterId, continuation: continuation))
                drainSymbolSearchAndScheduleWake(timerFired: false)
            }
        } onCancel: {
            Task { await self.cancelSymbolSearchWaiter(id: waiterId) }
        }
    }

    // MARK: - Inspection & Shutdown

    /// Current weighted historical request count inside the rolling 10-minute window.
    public func historyWeightUsedInWindow() -> Int {
        let now = clock.now
        return historyStamps.reduce(0) { sum, stamp in
            let elapsed = now.timeIntervalSince(stamp.timestamp)
            guard elapsed + Self.timeComparisonEpsilon < configuration.historyWindowSeconds else {
                return sum
            }
            return sum + stamp.weight
        }
    }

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
        let recentGeneral = sentGeneralTimestamps.filter {
            now.timeIntervalSince($0) + Self.timeComparisonEpsilon < configuration.generalWindowSeconds
        }.count
        let recentHistoryWeight = historyWeightUsedInWindow()
        return IBPacingMetrics(
            currentMaxMessagesPerSecond: currentMaxMessagesPerSecond,
            rateHalvingCount: rateHalvingCount,
            sentMessagesInLastSecond: recentGeneral,
            historyWeightLast10Min: recentHistoryWeight,
            maxHistoryWeightPer10Min: configuration.maxHistoryWeightPer10Min,
            queuedGeneralCount: queuedGeneralMessageCount,
            queuedHistoricalCount: historicalWaiters.count,
            queuedSymbolSearchCount: symbolSearchWaiters.count
        )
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

    private func allocateWaiterId() -> UInt64 {
        let id = nextWaiterId
        nextWaiterId += 1
        return id
    }

    private func recoverMessageRate(asOf now: Date) {
        while let since = rateChangedAt, now.timeIntervalSince(since) >= configuration.rateRecoverySeconds {
            currentMaxMessagesPerSecond = min(configuration.initialMaxMessagesPerSecond, currentMaxMessagesPerSecond * 2)
            let isFull = currentMaxMessagesPerSecond == configuration.initialMaxMessagesPerSecond
            rateChangedAt = isFull ? nil : since.addingTimeInterval(max(1, configuration.rateRecoverySeconds))
        }
    }

    private func pruneGeneralTimestamps(asOf now: Date) {
        recoverMessageRate(asOf: now)
        let window = configuration.generalWindowSeconds
        sentGeneralTimestamps.removeAll { stamp in
            now.timeIntervalSince(stamp) + Self.timeComparisonEpsilon >= window
        }
    }

    private func drainGeneralAndScheduleWake(timerFired: Bool) {
        let now = clock.now
        pruneGeneralTimestamps(asOf: now)

        var readyContinuations: [CheckedContinuation<Void, any Error>] = []
        while sentGeneralTimestamps.count < currentMaxMessagesPerSecond {
            if !criticalGeneralWaiters.isEmpty {
                let next = criticalGeneralWaiters.removeFirst()
                sentGeneralTimestamps.append(now)
                readyContinuations.append(next.continuation)
            } else if !standardGeneralWaiters.isEmpty {
                let next = standardGeneralWaiters.removeFirst()
                sentGeneralTimestamps.append(now)
                readyContinuations.append(next.continuation)
            } else {
                break
            }
        }

        for continuation in readyContinuations {
            continuation.resume()
        }

        guard !criticalGeneralWaiters.isEmpty || !standardGeneralWaiters.isEmpty else {
            generalWakeTask?.cancel()
            generalWakeTask = nil
            generalWakeDeadline = nil
            return
        }

        let releaseIndex = max(0, sentGeneralTimestamps.count - currentMaxMessagesPerSecond)
        let anchorStamp = sentGeneralTimestamps.indices.contains(releaseIndex)
            ? sentGeneralTimestamps[releaseIndex]
            : now
        let nextDeadline = anchorStamp.addingTimeInterval(configuration.generalWindowSeconds)
        scheduleGeneralTimer(deadline: nextDeadline, now: now, forceReplace: timerFired)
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

    private func pruneHistoricalState(asOf now: Date) {
        let histWindow = configuration.historyWindowSeconds
        historyStamps.removeAll { stamp in
            now.timeIntervalSince(stamp.timestamp) + Self.timeComparisonEpsilon >= histWindow
        }

        let identCooldown = configuration.identicalHistoryCooldownSeconds
        if identCooldown > 0 {
            lastIdenticalHistoryAt = lastIdenticalHistoryAt.filter { _, ts in
                now.timeIntervalSince(ts) + Self.timeComparisonEpsilon < identCooldown
            }
        } else {
            lastIdenticalHistoryAt.removeAll()
        }

        let targetWindow = configuration.sameTargetHistoryWindowSeconds
        if targetWindow > 0 {
            var updatedTargets: [String: [Date]] = [:]
            for (key, stamps) in sameTargetHistoryTimestamps {
                let kept = stamps.filter { ts in
                    now.timeIntervalSince(ts) + Self.timeComparisonEpsilon < targetWindow
                }
                if !kept.isEmpty {
                    updatedTargets[key] = kept
                }
            }
            sameTargetHistoryTimestamps = updatedTargets
        } else {
            sameTargetHistoryTimestamps.removeAll()
        }

        if let backoff = historicalBackoffUntil,
           now.timeIntervalSince(backoff) + Self.timeComparisonEpsilon >= 0
        {
            historicalBackoffUntil = nil
        }
    }

    private func historicalReadyDate(for descriptor: IBHistoricalPacingDescriptor, at now: Date) -> Date {
        var readyAt = now

        if let backoff = historicalBackoffUntil, backoff > readyAt {
            readyAt = backoff
        }

        if configuration.identicalHistoryCooldownSeconds > 0,
           let lastIdentical = lastIdenticalHistoryAt[descriptor.identicalKey]
        {
            let identReady = lastIdentical.addingTimeInterval(configuration.identicalHistoryCooldownSeconds)
            if identReady > readyAt {
                readyAt = identReady
            }
        }

        if configuration.sameTargetHistoryWindowSeconds > 0,
           let targetStamps = sameTargetHistoryTimestamps[descriptor.sameTargetKey],
           targetStamps.count >= configuration.maxSameTargetHistoryRequestsPerWindow
        {
            let idx = targetStamps.count - configuration.maxSameTargetHistoryRequestsPerWindow
            let burstReady = targetStamps[idx].addingTimeInterval(configuration.sameTargetHistoryWindowSeconds)
            if burstReady > readyAt {
                readyAt = burstReady
            }
        }

        let currentWeight = historyStamps.reduce(0) { $0 + $1.weight }
        if currentWeight + descriptor.weight > configuration.maxHistoryWeightPer10Min {
            var projectedWeight = currentWeight
            for stamp in historyStamps {
                projectedWeight -= stamp.weight
                if projectedWeight + descriptor.weight <= configuration.maxHistoryWeightPer10Min {
                    let windowReady = stamp.timestamp.addingTimeInterval(configuration.historyWindowSeconds)
                    if windowReady > readyAt {
                        readyAt = windowReady
                    }
                    break
                }
            }
        }

        return readyAt
    }

    /// Which of the limits holds a request up, for the log.
    private func historicalLimit(for descriptor: IBHistoricalPacingDescriptor, at now: Date) -> String {
        if let historicalBackoffUntil, historicalBackoffUntil > now { return "a pause after IBKR refused history" }
        if let last = lastIdenticalHistoryAt[descriptor.identicalKey],
           now.timeIntervalSince(last) < configuration.identicalHistoryCooldownSeconds { return "the same history again" }
        if historyStamps.reduce(0, { $0 + $1.weight }) + descriptor.weight > configuration.maxHistoryWeightPer10Min {
            return "history in ten minutes"
        }
        if sameTargetHistoryTimestamps[descriptor.sameTargetKey]?.isEmpty == false { return "history of one contract" }
        return "others are waiting"
    }

    private func isHistoricalReadyNow(_ descriptor: IBHistoricalPacingDescriptor, at now: Date) -> Bool {
        let readyAt = historicalReadyDate(for: descriptor, at: now)
        return now.timeIntervalSince(readyAt) + Self.timeComparisonEpsilon >= 0
    }

    private func recordHistoricalDispatch(_ descriptor: IBHistoricalPacingDescriptor, at now: Date) {
        historyStamps.append(HistoricalStamp(timestamp: now, weight: descriptor.weight))
        if configuration.identicalHistoryCooldownSeconds > 0 {
            lastIdenticalHistoryAt[descriptor.identicalKey] = now
        }
        if configuration.sameTargetHistoryWindowSeconds > 0 {
            sameTargetHistoryTimestamps[descriptor.sameTargetKey, default: []].append(now)
        }
    }

    private func drainHistoricalAndScheduleWake(timerFired: Bool) {
        let now = clock.now
        pruneHistoricalState(asOf: now)

        var readyContinuations: [CheckedContinuation<Void, any Error>] = []
        var idx = 0
        while idx < historicalWaiters.count {
            let candidate = historicalWaiters[idx]
            if isHistoricalReadyNow(candidate.descriptor, at: now) {
                historicalWaiters.remove(at: idx)
                recordHistoricalDispatch(candidate.descriptor, at: now)
                readyContinuations.append(candidate.continuation)
            } else {
                idx += 1
            }
        }

        for continuation in readyContinuations {
            continuation.resume()
        }

        guard !historicalWaiters.isEmpty else {
            historicalWakeTask?.cancel()
            historicalWakeTask = nil
            historicalWakeDeadline = nil
            return
        }

        var earliestDeadline = Date.distantFuture
        for waiter in historicalWaiters {
            let candidateDate = historicalReadyDate(for: waiter.descriptor, at: now)
            if candidateDate < earliestDeadline {
                earliestDeadline = candidateDate
            }
        }

        scheduleHistoricalTimer(deadline: earliestDeadline, now: now, forceReplace: timerFired)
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
            removed.continuation.resume(throwing: CancellationError())
            drainHistoricalAndScheduleWake(timerFired: false)
            return
        }
        cancelledBeforePark.insert(id)
    }

    // MARK: - Internal Symbol Search Queue Mechanics

    private func isSymbolSearchReady(at now: Date) -> Bool {
        guard configuration.symbolSearchSpacingSeconds > 0,
              let last = lastSymbolSearchAt
        else {
            return true
        }
        return now.timeIntervalSince(last) + Self.timeComparisonEpsilon >= configuration.symbolSearchSpacingSeconds
    }

    private func drainSymbolSearchAndScheduleWake(timerFired: Bool) {
        let now = clock.now
        if !symbolSearchWaiters.isEmpty && isSymbolSearchReady(at: now) {
            let next = symbolSearchWaiters.removeFirst()
            lastSymbolSearchAt = now
            next.continuation.resume()
        }

        guard !symbolSearchWaiters.isEmpty else {
            symbolSearchWakeTask?.cancel()
            symbolSearchWakeTask = nil
            symbolSearchWakeDeadline = nil
            return
        }

        let base = lastSymbolSearchAt ?? now
        let nextDeadline = base.addingTimeInterval(configuration.symbolSearchSpacingSeconds)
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
