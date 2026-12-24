import Foundation
import KeelDomain

/// What was asked of IB's history in the last ten minutes, and when the next question may leave (`A82`).
///
/// IB's documentation names three rules under "Pacing Violations for Small Bars (30 secs or less)": the same question within 15 seconds,
/// six for one contract, exchange and kind of price within two seconds, more than 60 within ten minutes. For larger bars it names no
/// number: they have a ceiling of Keel's own. A question counts from the moment it was handed to the socket; until then it counts as
/// asked, without an end.
struct HistoryPacing {
    enum Limit: String {
        case pause = "a pause after IBKR refused history"
        case same = "the same history again"
        case smallBars = "history in ten minutes"
        case largerBars = "Keel's own ceiling for larger candles in ten minutes"
        case openAtOnce = "Keel's own ceiling for larger candles at once"
        case oneContract = "history of one contract"

        /// Whoever waits for one of these may not be overtaken by those that would take the place away.
        var isShared: Bool { self == .smallBars || self == .largerBars || self == .openAtOnce }
    }

    private struct Asked {
        let turn: UInt64
        let descriptor: IBHistoricalPacingDescriptor
        /// By this number the answer comes. `nil`: nobody says when it has come.
        let request: Int32?
        var leftAt: Date?
        var isOpen: Bool
        var isAnswered = false
    }

    let configuration: IBPacingConfiguration
    /// The Gateway refused a larger bar for its pace: from then on every question counts toward the 60, for the rest of the session.
    private(set) var countsEverything = false
    private var asked: [Asked] = []
    private var pausesUntil: Date?

    init(configuration: IBPacingConfiguration) { self.configuration = configuration }

    // MARK: - The way of a question

    mutating func take(_ descriptor: IBHistoricalPacingDescriptor, turn: UInt64, request: Int32?) {
        asked.append(Asked(turn: turn, descriptor: descriptor, request: request, leftAt: nil, isOpen: request != nil && !descriptor.isSmall))
    }

    mutating func left(_ turn: UInt64, at now: Date) {
        guard let place = asked.lastIndex(where: { $0.turn == turn }) else { return }
        asked[place].leftAt = now
    }

    mutating func didNotLeave(_ turn: UInt64) { asked.removeAll { $0.turn == turn } }

    /// The answer has come, whole or as an error, or nobody waits for it any more. Returns whether a place became free.
    mutating func ended(_ request: Int32, isAnswered: Bool) -> Bool {
        guard let last = asked.lastIndex(where: { $0.request == request }) else { return false }
        asked[last].isAnswered = asked[last].isAnswered || isAnswered
        // Asked again after an error 100 it stands here twice under one number, and the answer ends both.
        let open = asked.indices.filter { asked[$0].request == request && asked[$0].isOpen }
        for place in open { asked[place].isOpen = false }
        return !open.isEmpty
    }

    /// Of a connection that is gone nothing is open. What was asked over it still counts, for the ten minutes and for the rules of 15 and
    /// of two seconds: behind the new socket is the same Gateway, and it refused what came again after four seconds.
    mutating func forgetSession() {
        for place in asked.indices where asked[place].leftAt != nil { asked[place].isOpen = false }
    }

    mutating func beginSession() {
        countsEverything = false
        forgetSession()
    }

    /// The Gateway has refused a question for its pace. Returns whether that shows a Gateway that counts larger bars as well.
    mutating func refused(_ request: Int32, at now: Date) -> Bool {
        let pause = now.addingTimeInterval(configuration.historicalViolationBackoffSeconds)
        pausesUntil = max(pausesUntil ?? pause, pause)
        guard !countsEverything, let place = asked.lastIndex(where: { $0.request == request }), !asked[place].descriptor.isSmall else { return false }
        // A question that was asked a short while before is refused for that, and says nothing about the ten minutes.
        let near = seconds(configuration.identicalHistoryCooldownSeconds) * 2
        let isRepeated = asked[..<place].contains { $0.descriptor.identicalKey == asked[place].descriptor.identicalKey && isWithin(near, $0, now) }
        guard !isRepeated else { return false }
        countsEverything = true
        return true
    }

    mutating func prune(asOf now: Date) {
        // The clock was set back: what lies later than now is taken for now.
        for place in asked.indices { asked[place].leftAt = asked[place].leftAt.map { min($0, now) } }
        pausesUntil = pausesUntil.map { min($0, now.addingTimeInterval(configuration.historicalViolationBackoffSeconds)) }
        let kept = max(window, seconds(configuration.identicalHistoryCooldownSeconds), seconds(configuration.sameTargetHistoryWindowSeconds))
        asked.removeAll { $0.leftAt.map { Self.isOver($0.addingTimeInterval(kept), at: now) } ?? false }
        if let until = pausesUntil, Self.isOver(until, at: now) { pausesUntil = nil }
    }

    // MARK: - What it says

    /// Questions toward the 60 of the last ten minutes, those on their way included.
    func weight(at now: Date) -> Int { counted(small: true, at: now).reduce(0) { $0 + $1.descriptor.weight } }

    func largerCount(at now: Date) -> (asked: Int, answered: Int) {
        let larger = asked.filter { !$0.descriptor.isSmall && isWithin(window, $0, now) }
        return (larger.count, larger.count(where: \.isAnswered))
    }

    var openCount: Int { asked.count(where: \.isOpen) }

    /// When a question may leave, and what holds it up longest. `distantFuture`: when another one has left or ended.
    func ready(
        _ descriptor: IBHistoricalPacingDescriptor, rank: BrokerAttention.Rank = .inFront, at now: Date
    ) -> (at: Date, limit: Limit?) {
        var result: (at: Date, limit: Limit?) = (now, nil)
        func wait(until moment: Date, for limit: Limit) {
            if !Self.isOver(moment, at: now), moment > result.at { result = (moment, limit) }
        }
        if let pausesUntil { wait(until: pausesUntil, for: .pause) }

        if configuration.identicalHistoryCooldownSeconds > 0,
           let last = asked.last(where: { $0.descriptor.identicalKey == descriptor.identicalKey }) {
            wait(until: end(of: last, after: seconds(configuration.identicalHistoryCooldownSeconds)), for: .same)
        }
        if configuration.sameTargetHistoryWindowSeconds > 0 {
            let length = seconds(configuration.sameTargetHistoryWindowSeconds)
            let same = asked.filter { $0.descriptor.sameTargetKey == descriptor.sameTargetKey && isWithin(length, $0, now) }
            wait(until: free(1, of: same.map { ($0, 1) }, limit: configuration.maxSameTargetHistoryRequestsPerWindow, after: length), for: .oneContract)
        }

        let isSmall = descriptor.isSmall || countsEverything
        let ceiling = isSmall ? configuration.maxHistoryWeightPer10Min : configuration.maxLargerHistoryPer10Min
        if isSmall || descriptor.countsWithCandles {
            wait(
                until: free(
                    descriptor.weight, of: counted(small: isSmall, at: now).map { ($0, $0.descriptor.weight) },
                    limit: share(of: ceiling, isSmall: isSmall, for: rank), after: window
                ),
                for: isSmall ? .smallBars : .largerBars
            )
        }
        if !descriptor.isSmall {
            // An answer that nobody heard of gives its place back after a while.
            let places = configuration.maxLargerHistoryAtOnce - (rank == .outOfSight ? configuration.placesKeptForSight : 0)
            let open = asked.filter { $0.isOpen && isWithin(configuration.openHistorySeconds, $0, now) }
            wait(until: free(1, of: open.map { ($0, 1) }, limit: max(1, places), after: configuration.openHistorySeconds), for: .openAtOnce)
        }
        return result
    }

    /// What is out of sight does not use the ten minutes up, and the rest of a page leaves a part for what is in front (`A100`): whoever
    /// looks at the next symbol then does not wait for them.
    private func share(of ceiling: Int, isSmall: Bool, for rank: BrokerAttention.Rank) -> Int {
        switch rank {
        case .inFront: ceiling
        case .inSight: isSmall ? ceiling : ceiling - ceiling / configuration.partKeptForFront
        case .outOfSight: ceiling - ceiling / configuration.partKeptForSight
        }
    }

    /// About when a question leaves that waits for the ten minutes behind others of the weight `ahead`; `nil` when it waits for something
    /// that is over in a moment.
    func leaves(_ descriptor: IBHistoricalPacingDescriptor, rank: BrokerAttention.Rank, behind ahead: Int, at now: Date) -> Date? {
        let isSmall = descriptor.isSmall || countsEverything
        guard isSmall || descriptor.countsWithCandles else { return nil }
        let ceiling = isSmall ? configuration.maxHistoryWeightPer10Min : configuration.maxLargerHistoryPer10Min
        let limit = share(of: ceiling, isSmall: isSmall, for: rank)
        let at = free(
            min(limit, descriptor.weight + ahead), of: counted(small: isSmall, at: now).map { ($0, $0.descriptor.weight) }, limit: limit, after: window
        )
        return at < .distantFuture && at.timeIntervalSince(now) > 5 ? at : nil
    }

    // MARK: - Arithmetic

    private var window: TimeInterval { seconds(configuration.historyWindowSeconds) }

    /// A length of IB, and what is forgiven on the way.
    private func seconds(_ length: TimeInterval) -> TimeInterval { length + configuration.forgivenessSeconds }

    private func counted(small: Bool, at now: Date) -> [Asked] {
        asked.filter { one in
            let isSmall = one.descriptor.isSmall || countsEverything
            return isSmall == small && (isSmall || one.descriptor.countsWithCandles) && isWithin(window, one, now)
        }
    }

    private func end(of one: Asked, after length: TimeInterval) -> Date { one.leftAt?.addingTimeInterval(length) ?? .distantFuture }

    private func isWithin(_ length: TimeInterval, _ one: Asked, _ now: Date) -> Bool { !Self.isOver(end(of: one, after: length), at: now) }

    /// When `weight` more fit under `limit`.
    private func free(_ weight: Int, of all: [(asked: Asked, weight: Int)], limit: Int, after length: TimeInterval) -> Date {
        var used = all.reduce(0) { $0 + $1.weight }
        guard used + weight > limit else { return .distantPast }
        for one in all.sorted(by: { end(of: $0.asked, after: length) < end(of: $1.asked, after: length) }) {
            used -= one.weight
            if used + weight <= limit { return end(of: one.asked, after: length) }
        }
        return .distantFuture
    }

    /// The tolerance takes in the rounding of a `Date`: a step of a test clock never falls short by a digit.
    static func isOver(_ moment: Date, at now: Date) -> Bool { now.timeIntervalSince(moment) + 1e-5 >= 0 }
}
