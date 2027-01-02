import Foundation
import KeelDomain
import KeelWire

/// What a client has to know of its lines to bring them through an outage (`A96`, `A250`).
struct IBOutageBook {
    /// How long before `1100` a broken price farm still counts toward the outage (`A250`).
    static let priceFarmBeforeOutageSeconds: TimeInterval = 10
    /// How long after a kept `1102` or a `2104` without an outage Keel waits before checking whether prices came (`A250`).
    static let silentCheckDelaySeconds: TimeInterval = 60
    /// How far before the loss a quote line must have had a real price to be watched by the safety net (`A250`).
    static let recentPriceWindowSeconds: TimeInterval = 300

    /// Outcome of the safety net's check once its sixty seconds have elapsed.
    enum SilentCheckOutcome: Equatable {
        case alive(watchedCount: Int, reason: String)
        case renew(watchedCount: Int, lossAt: Date, reason: String)
    }

    struct SilentLineCheck: Equatable {
        var watchedReqIds: Set<Int32>
        var sawRealPrice = false
        let lossAt: Date
        let reason: String
    }

    /// The lines are being asked for again, and not all of those questions have left Keel yet.
    private var openReplay: Int?
    private var replays = 0
    /// IB's servers went away in the middle of it: what had not left was never asked for, and what left meanwhile was heard by nobody.
    private var wasBrokenOff = false
    /// Whether IB's servers are currently lost (`1100` / `2110` until `1101` / `1102` or connection end).
    private var inOutage = false
    /// Price farms currently reported broken, mapped to when each broke.
    private var brokenPriceFarms: [String: Date] = [:]
    /// When any price farm was most recently reported broken; cleared by `1101`, `1102` and connection end.
    private var lastPriceFarmBrokenAt: Date?
    /// Whether a price farm broke during (or right before) the active outage, so `1102` must treat the lines as lost.
    private var priceFarmBrokeInOutage = false
    /// Last time each subscribed quote target received a real price (bid, ask or last above zero, live or delayed).
    private var lastRealPriceAt: [String: Date] = [:]
    /// Pending safety-net check after a kept `1102` or a `2104` without an outage.
    private(set) var silentLineCheck: SilentLineCheck?

    /// Returns its number.
    mutating func beginReplay() -> Int {
        replays += 1
        openReplay = replays
        return replays
    }

    mutating func endReplay(_ number: Int) {
        // Broken off, it does not end by itself: the next word of the Gateway starts it anew.
        if openReplay == number, !wasBrokenOff { openReplay = nil }
    }

    mutating func serversLost(at now: Date) {
        if openReplay != nil { wasBrokenOff = true }
        inOutage = true
        if !brokenPriceFarms.isEmpty {
            priceFarmBrokeInOutage = true
        } else if let brokenAt = lastPriceFarmBrokenAt {
            let elapsed = now.timeIntervalSince(brokenAt)
            if elapsed >= 0, elapsed <= Self.priceFarmBeforeOutageSeconds {
                priceFarmBrokeInOutage = true
            }
        }
    }

    /// Notes a farm status report. Returns when the farm broke if a broken price farm just came back without an outage.
    @discardableResult
    mutating func farmStatus(_ status: BrokerDataFarmStatus, at now: Date, fromReturn: Bool = false) -> Date? {
        guard status.sendsPrices else { return nil }
        switch status.connectivity {
        case .broken:
            if brokenPriceFarms[status.name] == nil { brokenPriceFarms[status.name] = now }
            lastPriceFarmBrokenAt = now
            if inOutage || fromReturn { priceFarmBrokeInOutage = true }
            return nil
        case .connected:
            let brokeAt = brokenPriceFarms.removeValue(forKey: status.name)
            guard !inOutage, !fromReturn else { return nil }
            return brokeAt
        case .inactive:
            brokenPriceFarms.removeValue(forKey: status.name)
            return nil
        }
    }

    /// The servers are back (`1101` or `1102`). Returns whether a replay was broken off and whether a price farm broke.
    mutating func serversReturned() -> (wasBrokenOff: Bool, priceFarmBroke: Bool) {
        defer {
            (openReplay, wasBrokenOff) = (nil, false)
            (inOutage, priceFarmBrokeInOutage, lastPriceFarmBrokenAt) = (false, false, nil)
        }
        return (wasBrokenOff, priceFarmBrokeInOutage)
    }

    mutating func connectionEnded() {
        (openReplay, wasBrokenOff) = (nil, false)
        (inOutage, priceFarmBrokeInOutage, lastPriceFarmBrokenAt) = (false, false, nil)
        brokenPriceFarms.removeAll()
        silentLineCheck = nil
    }

    // MARK: - Safety net for silent lines (`A250`)

    mutating func noteRealPrice(targetKey: String, reqId: Int32, at now: Date) {
        lastRealPriceAt[targetKey] = now
        if silentLineCheck?.watchedReqIds.contains(reqId) == true {
            silentLineCheck?.sawRealPrice = true
        }
    }

    mutating func forgetLine(targetKey: String) {
        lastRealPriceAt.removeValue(forKey: targetKey)
    }

    mutating func clearRealPrices() {
        lastRealPriceAt.removeAll()
        silentLineCheck = nil
    }

    @discardableResult
    mutating func armSilentCheck(
        activeQuotes: [(targetKey: String, reqId: Int32)],
        lossAt: Date,
        reason: String
    ) -> Bool {
        let cutoff = lossAt.addingTimeInterval(-Self.recentPriceWindowSeconds)
        let watched = Set(activeQuotes.compactMap { line -> Int32? in
            guard let priceAt = lastRealPriceAt[line.targetKey], priceAt >= cutoff else { return nil }
            return line.reqId
        })
        guard !watched.isEmpty else {
            silentLineCheck = nil
            return false
        }
        silentLineCheck = SilentLineCheck(watchedReqIds: watched, lossAt: lossAt, reason: reason)
        return true
    }

    mutating func cancelSilentCheck() {
        silentLineCheck = nil
    }

    mutating func evaluateSilentCheck(openQuoteReqIds: Set<Int32>) -> SilentCheckOutcome? {
        guard let check = silentLineCheck else { return nil }
        silentLineCheck = nil
        let stillOpen = check.watchedReqIds.intersection(openQuoteReqIds)
        guard !stillOpen.isEmpty else { return nil }
        if check.sawRealPrice {
            return .alive(watchedCount: stillOpen.count, reason: check.reason)
        }
        return .renew(watchedCount: stillOpen.count, lossAt: check.lossAt, reason: check.reason)
    }

    // MARK: - Tapes

    /// When each tape was asked for last, by its contract. It outlives a connection: behind the new socket is the same Gateway.
    private var tapesAskedAt: [String: Date] = [:]

    mutating func tapeLeft(_ target: String, at now: Date) { tapesAskedAt[target] = now }

    mutating func clearTapes() { tapesAskedAt.removeAll() }

    /// How long a tape still has to wait: IB takes one question for one contract in fifteen seconds.
    mutating func pauseOfTape(_ target: String, seconds: TimeInterval, at now: Date) -> TimeInterval {
        guard seconds > 0, let last = tapesAskedAt[target] else { return 0 }
        // A clock that was set back makes nobody wait longer than the rule.
        return min(seconds, seconds - now.timeIntervalSince(last))
    }
}

extension IBClient {
    /// A tape that was asked for less than fifteen seconds ago is asked for later, beside everything else: nobody who is connected again
    /// waits for it. Returns whether that is so.
    func postponesTape(_ request: IBRequest) -> Bool {
        guard case .reqTickByTickData(let line) = request, let target = marketDataBudget.tickByTickEntry(forReqId: line.reqId)?.target.key
        else { return false }
        let pause = outages.pauseOfTape(target, seconds: configuration.pacing.sameTapeSeconds, at: clock.now)
        guard pause > 0 else { return false }
        log.write(.line, "tape-waits", LogFields.naming(request).fields.with(["pause": pause, "why": "asked for a moment ago"]))
        let clock = self.clock
        let generation = connectionGeneration
        Task { [weak self] in
            guard (try? await clock.sleep(seconds: pause)) != nil else { return }
            await self?.sendPostponed(request, generation: generation)
        }
        return true
    }

    private func sendPostponed(_ request: IBRequest, generation: UInt64) async {
        guard generation == connectionGeneration, state.isConnectedToGateway else { return }
        await log.attempt("ask for a tape again") { try await sendLine(request) }
    }

    func noteTape(_ request: IBRequest) {
        guard case .reqTickByTickData(let line) = request, let target = marketDataBudget.tickByTickEntry(forReqId: line.reqId)?.target.key
        else { return }
        outages.tapeLeft(target, at: clock.now)
    }

    /// The ends of the market data lines that the Gateway has under their present numbers. They are asked for under new ones next.
    func endsOfLines(isWritten: (Int32) -> Bool) -> [IBRequest] {
        let marketLines: [IBRequest] = marketDataBudget.lineNumbers.compactMap { owner, number -> IBRequest? in
            guard let number, isWritten(number) else { return nil }
            switch owner {
            case .quote: return .cancelMktData(IBCancelMarketDataRequest(reqId: number))
            case .depth:
                guard let line = marketDataBudget.depthEntry(forReqId: number) else { return nil }
                return .cancelMktDepth(IBCancelMarketDepthRequest(reqId: number, isSmartDepth: line.isSmartDepth))
            case .tape: return .cancelTickByTickData(IBCancelTickByTickRequest(reqId: number))
            case .bars: return .cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: number))
            case .position: return nil
            }
        }
        let scanners: [IBRequest] = marketDataBudget.activeScannerLines.compactMap { line in
            isWritten(line.reqId) ? .cancelScannerSubscription(IBCancelScannerSubscriptionRequest(reqId: line.reqId)) : nil
        }
        return marketLines + scanners
    }

    // MARK: - Safety net for silent lines (`A250`)

    func cancelSilentLineCheck() {
        silentLineCheckTask?.cancel()
        silentLineCheckTask = nil
        outages.cancelSilentCheck()
    }

    func scheduleSilentLineCheck(lossAt: Date, reason: String) {
        cancelSilentLineCheck()
        let active = marketDataBudget.activeQuoteLines.compactMap { line in
            line.reqId.map { (targetKey: line.target.key, reqId: $0) }
        }
        guard outages.armSilentCheck(activeQuotes: active, lossAt: lossAt, reason: reason) else { return }
        let clock = self.clock
        let generation = connectionGeneration
        silentLineCheckTask = Task { [weak self] in
            guard (try? await clock.sleep(seconds: IBOutageBook.silentCheckDelaySeconds)) != nil, !Task.isCancelled else { return }
            await self?.runSilentLineCheck(generation: generation)
        }
    }

    private func runSilentLineCheck(generation: UInt64) async {
        silentLineCheckTask = nil
        guard generation == connectionGeneration, case .connected = state else {
            outages.cancelSilentCheck()
            return
        }
        let openReqIds = Set(marketDataBudget.activeQuoteLines.compactMap(\.reqId))
        guard let outcome = outages.evaluateSilentCheck(openQuoteReqIds: openReqIds) else { return }
        switch outcome {
        case .alive(let watchedCount, let reason):
            log.write(.gateway, "lines-checked", [
                "connection": logbook.connection, "why": reason, "result": "alive", "watched": watchedCount
            ])
        case .renew(let watchedCount, let lossAt, let reason):
            log.write(.gateway, "lines-checked", [
                "connection": logbook.connection, "why": reason, "result": "asked-again",
                "watched": watchedCount, "lines": marketDataBudget.activeSharedLineCount
            ])
            await renewSilentMarketDataLines(since: lossAt)
        }
    }

    /// Ends and asks for the market data lines again once, leaving the session, orders, account and pending questions untouched.
    private func renewSilentMarketDataLines(since lossAt: Date) async {
        guard case .connected = state else { return }
        let generation = connectionGeneration
        let running = endsOfLines { writtenLines.contains($0) }
        writtenLines.removeAll()
        let replay = outages.beginReplay()
        let requests = marketDataBudget.buildFullRestoreReplayRequests(
            resetDynamicError101Ceiling: false,
            includeRefusedQuotes: false,
            allocateReqId: { self.allocateRequestId() }
        )
        announceLines()
        emit(.marketDataLinesRenewed(since: lossAt))
        restoreReplayTask?.cancel()
        restoreReplayTask = Task { [weak self] in
            await self?.sendRenewedMarketDataLines(
                cancels: running,
                requests: requests,
                generation: generation,
                replay: replay
            )
        }
    }

    private func sendRenewedMarketDataLines(
        cancels: [IBRequest],
        requests: [IBRequest],
        generation: UInt64,
        replay: Int
    ) async {
        for request in cancels {
            guard !Task.isCancelled, generation == connectionGeneration, state.isUpstreamHealthy else { return }
            try? await send(request)
        }
        guard !Task.isCancelled, generation == connectionGeneration, state.isUpstreamHealthy else { return }
        func isHistory(_ request: IBRequest) -> Bool { if case .reqHistoricalData = request { true } else { false } }
        for request in requests where !isHistory(request) && isStillWanted(request) {
            guard !Task.isCancelled, generation == connectionGeneration, state.isUpstreamHealthy else { return }
            try? await sendLine(request)
        }
        let candles = requests.filter(isHistory).map { request in
            Task { await log.attempt("ask for running candles again") { if isStillWanted(request) { try await sendLine(request) } } }
        }
        for question in candles { await question.value }
        outagesEndReplay(replay)
        guard !Task.isCancelled, generation == connectionGeneration else { return }
        await emitBudgetSnapshot()
    }
}
