import Foundation
import KeelDomain

/// What the simulated market traded since 1:52 PM, tick by tick, and the bars that are cut from it. `BarGenerator` knows
/// the day up to that minute only; everything later comes from here, so that a new candle begins when its time has come.
internal struct SimulatedLiveTape {
    struct Trade {
        let time: Date
        let price: Double
        let volume: Int
    }

    /// Ticks that followed each other at the same distance; a pause or a jump of the clock begins a new run.
    private struct Run {
        let firstTick: Int
        var lastTick: Int
        let firstTime: Date
        var spacing: Double

        func time(of tick: Int) -> Date { firstTime.addingTimeInterval(Double(tick - firstTick) * spacing) }
    }

    /// Without one, a contract opened after a long time would be calculated tick by tick.
    private static let longestExactGap = 400

    private var runs: [Run]
    private var overrideChanges: [(tick: Int, prices: [String: Double])] = []
    private var tradesByKey: [String: (lastTick: Int, trades: [Trade])] = [:]
    private var rangesByKey: [String: (seen: Int, range: ClosedRange<Double>?)] = [:]

    init(tick: Int, at time: Date) {
        runs = [Run(firstTick: tick, lastTick: tick, firstTime: time, spacing: 0)]
    }

    // MARK: - What happened

    mutating func record(tick: Int, at time: Date) {
        guard var run = runs.last, tick == run.lastTick + 1 else {
            self = SimulatedLiveTape(tick: tick, at: time)
            return
        }
        let spacing = time.timeIntervalSince(run.time(of: run.lastTick))
        if run.lastTick == run.firstTick, spacing > 0, spacing < 60 {
            run.spacing = spacing
            run.lastTick = tick
            runs[runs.count - 1] = run
        } else if run.spacing > 0, abs(spacing - run.spacing) < 0.05 {
            run.lastTick = tick
            runs[runs.count - 1] = run
        } else {
            runs.append(Run(firstTick: tick, lastTick: tick, firstTime: time, spacing: 0))
        }
    }

    /// The prices that a test or a picture sets from `tick` on.
    mutating func setOverrides(_ prices: [String: Double], from tick: Int) {
        overrideChanges.removeAll { $0.tick == tick }
        overrideChanges.append((tick, prices))
    }

    /// The trades of a contract up to `tick`, oldest first. `price` is asked once for every tick.
    mutating func trades(
        of contract: Contract,
        through tick: Int,
        price: (_ tick: Int, _ time: Date, _ overrides: [String: Double]) -> Double?
    ) -> [Trade] {
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        var known = tradesByKey[key] ?? (lastTick: (runs.first?.firstTick ?? 0) - 1, trades: [])
        guard known.lastTick < tick else { return known.trades }
        let stride = contract.kind == .option && tick - known.lastTick > Self.longestExactGap ? 8 : 1
        for run in runs where run.lastTick > known.lastTick {
            var next = max(run.firstTick, known.lastTick + 1)
            while next <= min(run.lastTick, tick) {
                let time = run.time(of: next)
                if let value = price(next, time, overrideChanges.last { $0.tick <= next }?.prices ?? [:]) {
                    let before = known.trades.isEmpty ? next : known.lastTick
                    let volume = BarGenerator.volumeSinceNow(of: contract, tick: next)
                        - BarGenerator.volumeSinceNow(of: contract, tick: before)
                    known.trades.append(Trade(time: time, price: value, volume: max(0, volume)))
                }
                known.lastTick = next
                next += next + stride <= min(run.lastTick, tick) ? stride : 1
            }
        }
        tradesByKey[key] = known
        return known.trades
    }

    /// Between which prices the contract traded in the regular hours of December 4, up to `tick`.
    mutating func regularRange(
        of contract: Contract,
        through tick: Int,
        price: (_ tick: Int, _ time: Date, _ overrides: [String: Double]) -> Double?
    ) -> ClosedRange<Double>? {
        let trades = trades(of: contract, through: tick, price: price)
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
        var known = rangesByKey[key] ?? (seen: 0, range: nil)
        for trade in trades.dropFirst(known.seen) {
            let wall = EasternWallTime(date: trade.time)
            guard wall.calendarDate == .canonicalMockToday,
                  BarGenerator.session(dayOffset: 0, minuteET: wall.minuteOfDay) == .regular else { continue }
            known.range = min(known.range?.lowerBound ?? trade.price, trade.price)...max(known.range?.upperBound ?? trade.price, trade.price)
        }
        known.seen = trades.count
        rangesByKey[key] = known
        return known.range
    }

    // MARK: - Bars

    /// The time a bar covers.
    private struct Slot {
        let timestamp: Date
        let start: Date
        let end: Date
        let session: SessionKind
        let tradeDay: Int
    }

    /// The bars of `trades`; of the first one only the part that is in them. A time in which the contract does not trade has none.
    static func bars(
        of trades: ArraySlice<Trade>,
        openingAt openingPrice: Double?,
        contract: Contract,
        interval: BarInterval,
        extendedHours: Bool
    ) -> [Bar] {
        var out: [Bar] = []
        var slot: Slot?
        var closedUntil = Date.distantPast
        var last = openingPrice
        for trade in trades {
            if trade.time < closedUntil { continue }
            if slot.map({ trade.time >= $0.end || trade.time < $0.start }) ?? true {
                slot = self.slot(at: trade.time, contract: contract, interval: interval, extendedHours: extendedHours)
            }
            guard let slot else {
                closedUntil = trade.time.addingTimeInterval(60 - trade.time.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60))
                last = nil
                continue
            }
            if let bar = out.last, bar.timestamp == slot.timestamp {
                out[out.count - 1] = bar.taking(trade.price, volume: trade.volume)
            } else {
                let opens = last ?? trade.price
                out.append(
                    Bar(
                        timestamp: slot.timestamp,
                        open: opens,
                        high: max(opens, trade.price),
                        low: min(opens, trade.price),
                        close: trade.price,
                        volume: trade.volume,
                        interval: interval,
                        session: slot.session.rawValue,
                        tradeDayOffset: slot.tradeDay
                    )
                )
            }
            last = trade.price
        }
        return out
    }

    /// When the bar that is running at `time` began; `nil` while the contract does not trade.
    static func barStart(at time: Date, contract: Contract, interval: BarInterval, extendedHours: Bool) -> Date? {
        slot(at: time, contract: contract, interval: interval, extendedHours: extendedHours)?.start
    }

    private static func slot(at time: Date, contract: Contract, interval: BarInterval, extendedHours: Bool) -> Slot? {
        let wall = EasternWallTime(date: time)
        let day = wall.calendarDate.mockDayOffset
        let minute = wall.minuteOfDay
        guard let (tradeDay, segment) = BarGenerator.segment(
            of: contract, dayOffset: day, minuteET: minute, extendedHours: extendedHours
        ) else { return nil }
        guard interval.isIntraday, let seconds = interval.durationSeconds else {
            return Slot(
                timestamp: BarGenerator.easternTimestamp(dayOffset: BarGenerator.firstTradeDay(ofBarWith: tradeDay, interval: interval), minuteET: 570),
                start: BarGenerator.easternTimestamp(dayOffset: day, minuteET: segment.startMinute),
                end: BarGenerator.easternTimestamp(dayOffset: day, minuteET: segment.endMinute),
                session: .regular,
                tradeDay: tradeDay
            )
        }
        if interval == .hour1 {
            let segs: [BarGenerator.CalendarBarSegment]
            if contract.kind == .option {
                let schedule = BarGenerator.sessionSchedule(for: contract)
                let expiry = contract.option.flatMap { TradeDate(yyyymmdd: $0.expiry) }
                segs = schedule.segments(for: TradeDate(mockDayOffset: day)).compactMap { seg -> BarGenerator.CalendarBarSegment? in
                    guard seg.kind != .closed, extendedHours || seg.kind == .regular else { return nil }
                    var end = seg.end.minuteOfDay
                    if let expiry, day >= expiry.mockDayOffset {
                        guard day == expiry.mockDayOffset else { return nil }
                        end = min(end, BarGenerator.lastTrade(expiry: expiry, schedule: schedule).minuteOfDay)
                    }
                    guard seg.start.minuteOfDay < end else { return nil }
                    return BarGenerator.CalendarBarSegment(calendarDay: day, startMinute: seg.start.minuteOfDay, endMinute: end, session: seg.kind)
                }
            } else {
                segs = BarGenerator.barSegments(forTradeDay: tradeDay, extendedHours: extendedHours && contract.kind != .index)
                    .filter { $0.calendarDay == day }
            }
            var stretchStart = segment.startMinute
            var stretchEnd = segment.endMinute
            if let hit = segs.firstIndex(where: { $0.startMinute <= minute && minute < $0.endMinute }) {
                var lo = hit
                while lo > 0 && segs[lo - 1].endMinute == segs[lo].startMinute { lo -= 1 }
                var hi = hit
                while hi + 1 < segs.count && segs[hi + 1].startMinute == segs[hi].endMinute { hi += 1 }
                stretchStart = segs[lo].startMinute
                stretchEnd = segs[hi].endMinute
                let startMinute = max(stretchStart, (minute / 60) * 60)
                let endMinute = min(((minute / 60) + 1) * 60, stretchEnd)
                let startSession = segs[lo...hi].first { $0.startMinute <= startMinute && startMinute < $0.endMinute }?.session ?? segment.session
                let start = BarGenerator.easternTimestamp(dayOffset: day, minuteET: startMinute)
                let end = BarGenerator.easternTimestamp(dayOffset: day, minuteET: endMinute)
                return Slot(timestamp: start, start: start, end: end, session: startSession, tradeDay: tradeDay)
            }
        }
        let opened = BarGenerator.easternTimestamp(dayOffset: day, minuteET: segment.startMinute)
        let start = opened.addingTimeInterval((time.timeIntervalSince(opened) / Double(seconds)).rounded(.down) * Double(seconds))
        return Slot(
            timestamp: start,
            start: start,
            end: min(start.addingTimeInterval(Double(seconds)), BarGenerator.easternTimestamp(dayOffset: day, minuteET: segment.endMinute)),
            session: segment.session,
            tradeDay: tradeDay
        )
    }
}

internal extension Bar {
    /// The bar after another trade.
    func taking(_ price: Double, volume more: Int) -> Bar {
        Bar(
            timestamp: timestamp,
            open: open,
            high: max(high, price),
            low: min(low, price),
            close: price,
            volume: volume + more,
            vwap: vwap,
            tradeCount: tradeCount,
            interval: interval,
            session: session,
            tradeDayOffset: tradeDayOffset
        )
    }

    /// This bar, continued by the part of it that `later` holds.
    func continued(by later: Bar) -> Bar {
        Bar(
            timestamp: timestamp,
            open: open,
            high: max(high, later.high),
            low: min(low, later.low),
            close: later.close,
            volume: volume + later.volume,
            vwap: vwap,
            tradeCount: tradeCount,
            interval: interval,
            session: session,
            tradeDayOffset: tradeDayOffset
        )
    }
}

// MARK: - What the calendar and the volumes of the sample say about the time after its first moment

internal extension BarGenerator {
    /// The session of `contract` that runs at a minute, as its bars are cut, with its trade date.
    static func segment(
        of contract: Contract, dayOffset d: Int, minuteET m: Int, extendedHours: Bool
    ) -> (tradeDay: Int, segment: CalendarBarSegment)? {
        if contract.kind == .option {
            let schedule = sessionSchedule(for: contract)
            let expiry = contract.option.flatMap { TradeDate(yyyymmdd: $0.expiry) }
            guard let running = schedule.segments(for: TradeDate(mockDayOffset: d)).first(where: {
                $0.kind != .closed && $0.start.minuteOfDay <= m && m < $0.end.minuteOfDay
            }), extendedHours || running.kind == .regular else { return nil }
            var end = running.end.minuteOfDay
            if let expiry, d >= expiry.mockDayOffset {
                guard d == expiry.mockDayOffset else { return nil }
                end = min(end, lastTrade(expiry: expiry, schedule: schedule).minuteOfDay)
            }
            guard m < end else { return nil }
            return (d, CalendarBarSegment(calendarDay: d, startMinute: running.start.minuteOfDay, endMinute: end, session: running.kind))
        }
        guard contract.kind == .index || session(of: contract, dayOffset: d, minuteET: m) != .closed else { return nil }
        let tradeDay = tradeDateOffset(dayOffset: d, minuteET: m)
        return barSegments(forTradeDay: tradeDay, extendedHours: extendedHours && contract.kind != .index)
            .first { $0.calendarDay == d && $0.startMinute <= m && m < $0.endMinute }
            .map { (tradeDay, $0) }
    }

    /// The first trade date of the daily, weekly or monthly bar that holds `tradeDay`: the bar's own time.
    static func firstTradeDay(ofBarWith tradeDay: Int, interval: BarInterval) -> Int {
        guard interval == .week1 || interval == .month1 else { return tradeDay }
        let day = TradeDate(mockDayOffset: tradeDay)
        var first = tradeDay
        while true {
            let earlier = previousTradingDay(before: first)
            let isSame = interval == .week1
                ? tradeDay - earlier <= (weekdayIndex(dayOffset: tradeDay) + 6) % 7
                : TradeDate(mockDayOffset: earlier).month == day.month
            guard isSame, earlier < first else { return first }
            first = earlier
        }
    }

    /// Shares or contracts traded from 1:52 PM up to `tick`, the same number that the day's volume of the quote grows by.
    static func volumeSinceNow(of contract: Contract, tick: Int) -> Int {
        guard let average = CanonicalMarket.rawInstrumentSpec(for: contract.symbol)?.averageVolume, average > 0, contract.kind != .index else {
            return 0
        }
        let shares = volumeSinceNow(averageVolume: average, tick: tick)
        return Int((contract.kind == .option ? shares / 2_500 : shares).rounded(.down))
    }

    static func volumeSinceNow(averageVolume: Int, tick: Int) -> Double {
        let k = Double(max(0, tick))
        return (Double(averageVolume) / 15_600.0) * (k + 0.5 * (sin(k * 0.7 + 1.0) - sin(1.0)))
    }
}
