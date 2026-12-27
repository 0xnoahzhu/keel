import Foundation
import KeelDomain
import KeelWire

// One question for the same candles (`PLAN.md` `A100`): the Early hour once a trade date, only the gap after an outage, and the candle
// that runs on the exchange that trades now.

struct EarlyCandlesKey: Hashable {
    let contractId: String
    let interval: BarInterval
}

/// What the exchange `EARLY` answered for one trade date.
struct EarlyCandles {
    let day: TradeDate
    /// The evening the answer reaches back to.
    let from: Date
    let answer: Task<[Bar]?, Never>
}

extension IBBroker {
    // MARK: - The Early Hour Once a Trade Date

    /// The candles of `EARLY` as far back as `plan` reaches. When its session of the running trade date is over they do not change any
    /// more until the next one, and whoever asks for them again, for a replay or another chart, gets the same answer.
    func earlyBarsOnce(of known: Contract, interval: BarInterval, plan: HistoryPlan, schedule: SessionSchedule) async -> [Bar]? {
        let now = clock.now
        // A little later than the end: the last candle needs its moment.
        let isOver = [now, now.addingTimeInterval(-120)].allSatisfy { !Self.isEarly(schedule.session(at: $0)) }
        guard interval.isIntraday, isOver, let days = Self.days(of: Self.earlyVenuePlan(plan, schedule: schedule, now: now)) else {
            return await askEarlyVenue(of: known, interval: interval, plan: plan, schedule: schedule)
        }
        let key = EarlyCandlesKey(contractId: known.id, interval: interval)
        let today = schedule.tradeDate(at: now)
        let from = (plan.end ?? now).addingTimeInterval(-86_400 * Double(days))
        if let kept = earlyCandles[key], kept.day == today, kept.from <= from.addingTimeInterval(3_600), let bars = await Self.wait(for: kept.answer) {
            // Those that wanted fewer days get fewer; more are left out by the first trade date of the answer they are joined with.
            return plan.end.map { end in bars.filter { $0.timestamp < end } } ?? bars
        }
        guard !Task.isCancelled else { return nil }
        guard plan.end == nil else { return await askEarlyVenue(of: known, interval: interval, plan: plan, schedule: schedule) }
        let attention = BrokerAsker.attention
        let answer = Task {
            await BrokerAsker.$attention.withValue(attention) {
                await self.askEarlyVenue(of: known, interval: interval, plan: plan, schedule: schedule)
            }
        }
        earlyCandles[key] = EarlyCandles(day: today, from: from, answer: answer)
        let bars = await Self.wait(for: answer)
        if bars == nil, !Task.isCancelled, earlyCandles[key]?.answer == answer { earlyCandles[key] = nil }
        return bars
    }

    /// The answer is there for others as well and goes on; whoever has left does not wait for it, or the lines he gives back would (`A110`).
    private static func wait(for answer: Task<[Bar]?, Never>) async -> [Bar]? {
        let (stream, continuation) = AsyncStream<[Bar]?>.makeStream()
        Task {
            continuation.yield(await answer.value)
            continuation.finish()
        }
        for await bars in stream { return bars }
        return nil
    }

    static func isEarly(_ session: SessionKind) -> Bool { session == .early || session == .weekend }

    private static func days(of plan: HistoryPlan) -> Int? {
        if plan.duration.hasSuffix(" D") { return Int(plan.duration.dropLast(2)) }
        if plan.duration.hasSuffix(" Y"), let years = Int(plan.duration.dropLast(2)) { return years * 365 }
        return nil
    }

    // MARK: - The Candle That Runs on `EARLY`

    /// The candles of a stock while only `EARLY` trades it: its own from there, with a line on that exchange when one is wanted, and those
    /// before from SMART. `nil` when they did not come from there: then SMART alone answers.
    func barsWhileEarly(
        _ contract: Contract, known: Contract, interval: BarInterval, plan: HistoryPlan, schedule: SessionSchedule, isGap: Bool, opensLine: Bool
    ) async throws -> BarAnswer? {
        let onEarly = Self.earlyVenuePlan(plan, schedule: schedule, now: clock.now)
        // A gap within these hours has nothing from SMART in it.
        let needsSmart = !(isGap && plan.duration.hasSuffix(" S"))
        async let smartAnswer = needsSmart
            ? history(IBContractMapper.wire(known), interval: interval, plan: plan, extendedHours: true, schedule: schedule) : []
        let all: [Bar]
        do {
            all = opensLine
                ? try await openLiveBars(
                    contract, known: known, venue: Self.earlyVenue, interval: interval, extendedHours: true, plan: onEarly, schedule: schedule
                )
                : try await history(
                    IBContractMapper.wire(known, exchange: Self.earlyVenue), interval: interval, plan: onEarly, extendedHours: true, schedule: schedule
                )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Not traded there, or no answer from there: SMART alone answers, and the caller hears that something is missing.
            log.failed("candles on EARLY", error, ["symbol": known.symbol])
            return nil
        }
        let early = all.filter { $0.session == SessionKind.early.rawValue || $0.session == SessionKind.weekend.rawValue }
        let bars = Self.joined(early, try await smartAnswer)
        return BarAnswer(bars: Self.keep(plan, of: bars, schedule: schedule, now: clock.now), misses: false)
    }

    /// Takes every running series to the exchange that trades now: to `EARLY` at 8:00 PM, back to SMART at 9:00 PM. It is asked for the
    /// last minutes only.
    func followBarVenues() async {
        guard connection.isConnected else { return }
        // One that waits to be asked for again, or whose answer is on its way, moves as well: nobody would come back to it (`A110`).
        for (key, line) in barLines where line.isComplete && isOnFormerVenue(key, line) {
            // One without a market data line moves when it has one.
            guard line.stoodStillAt == nil || line.isReplaying || line.waitsToAsk else { continue }
            await moveBars(key, line, since: line.stoodStillAt ?? clock.now.addingTimeInterval(-60))
        }
    }

    func isOnFormerVenue(_ key: IBLiveBarStreamKey, _ line: BarLine) -> Bool { barVenue(for: line) != Self.venue(of: key) }

    /// Ends a running series on the exchange where it ran, and asks for it on the one that trades now, from `moment` on.
    func moveBars(_ old: IBLiveBarStreamKey, _ line: BarLine, since moment: Date) async {
        guard !isHistoryAway else {
            // Its return asks, and moves it then.
            barLines[old]?.stoodStillAt = moment
            barLines[old]?.isReplaying = false
            barLines[old]?.waitsToAsk = true
            return
        }
        let client = self.client
        let key = gapKey(of: old, line, since: moment)
        guard key != old, barLines[old]?.id == line.id, barLines[key] == nil else { return }
        log.write(.line, "candles-move", LogFields(contract: line.contract).with([
            "interval": line.interval, "to": barVenue(for: line) ?? "SMART"
        ]))
        var moved = line
        moved.stoodStillAt = moment
        moved.isReplaying = true
        moved.waitsToAsk = false
        barLines[old] = nil
        barLines[key] = moved
        await log.attempt("end candles on the exchange before") { try await client.unsubscribeLiveBars(streamKey: old) }
        openAtClient(key, line: line.id) { broker, _ in broker.limitReplay(key, line: line.id) }
    }

    private static func venue(of key: IBLiveBarStreamKey) -> String? {
        key.target.wireContract.exchange == earlyVenue ? earlyVenue : nil
    }

    private func barVenue(for line: BarLine) -> String? {
        line.extendedHours && line.interval.isIntraday ? quoteVenue(for: line.contract) : nil
    }

    // MARK: - Only the Gap

    /// The key of a running series that is asked for again: on the exchange that trades now, and for the candles since `moment` only.
    func gapKey(of key: IBLiveBarStreamKey, _ line: BarLine, since moment: Date?) -> IBLiveBarStreamKey {
        var wire = key.target.wireContract
        let venue = barVenue(for: line)
        if venue != Self.venue(of: key) { wire.exchange = venue ?? "SMART" }
        let duration = moment.map { Self.gapDuration(since: $0, interval: line.interval, schedule: line.schedule, now: clock.now) }
        return IBLiveBarStreamKey(
            target: IBSubscriptionTarget(wireContract: wire, contractId: key.target.contractId), barSizeSetting: key.barSizeSetting,
            duration: duration ?? key.duration, useRTH: key.useRTH, whatToShow: key.whatToShow
        )
    }

    /// The duration that surely holds the bars since `moment`: seconds within one session of an exchange, whole trade dates otherwise.
    static func gapDuration(since moment: Date, interval: BarInterval, schedule: SessionSchedule, now: Date) -> String {
        let first = schedule.tradeDate(at: moment)
        let last = schedule.tradeDate(at: now)
        guard interval.isIntraday, let length = interval.durationSeconds else {
            return Self.daysDuration(max(2, last.calendarDays(from: first) + 2), isCalendarDays: true)
        }
        // Two bars more than the gap: IB cuts the first one where the seconds end.
        let seconds = Int(now.timeIntervalSince(moment).rounded(.up)) + 2 * length
        if first == last, length <= 1_800, seconds <= 28_800, isEarly(schedule.session(at: moment)) == isEarly(schedule.session(at: now)) {
            return "\((seconds + 1_799) / 1_800 * 1_800) S"
        }
        var (day, count) = (first, 1)
        while day < last, count < 30 {
            day = schedule.nextTradingDay(after: day)
            count += 1
        }
        return "\(count) D"
    }
}
