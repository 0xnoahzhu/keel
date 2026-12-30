import Foundation
import KeelDomain
import KeelWire

/// What a client has to know of its lines to bring them through an outage (`A96`).
struct IBOutageBook {
    /// The lines are being asked for again, and not all of those questions have left Keel yet.
    private var openReplay: Int?
    private var replays = 0
    /// IB's servers went away in the middle of it: what had not left was never asked for, and what left meanwhile was heard by nobody.
    private var wasBrokenOff = false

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

    mutating func serversLost() { if openReplay != nil { wasBrokenOff = true } }

    /// The servers are back. Returns whether a replay was broken off.
    mutating func serversBack() -> Bool {
        defer { (openReplay, wasBrokenOff) = (nil, false) }
        return wasBrokenOff
    }

    mutating func connectionEnded() { (openReplay, wasBrokenOff) = (nil, false) }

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
        marketDataBudget.lineNumbers.compactMap { owner, number -> IBRequest? in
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
    }
}
