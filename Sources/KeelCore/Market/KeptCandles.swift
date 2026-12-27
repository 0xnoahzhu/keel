import Foundation
import KeelDomain
import KeelStorage

/// Which candles may be kept, and what an answer of the broker says about those that were (`PLAN.md` `A43`).
enum KeptCandles {
    /// Series under a minute never reach over a whole trade date, and lengths that Keel puts together are never asked for.
    static func keeps(_ interval: BarInterval) -> Bool {
        interval.composition == nil && (interval.durationSeconds ?? 60) >= 60
    }

    // MARK: - Trade dates

    /// `bars`, oldest first, by the trade date they belong to.
    static func byTradeDate(_ bars: [Bar], schedule: SessionSchedule) -> [(day: TradeDate, bars: ArraySlice<Bar>)] {
        var parts: [(day: TradeDate, bars: ArraySlice<Bar>)] = []
        var start = bars.startIndex
        var day: TradeDate?
        for index in bars.indices {
            let own = BarStatistics.barTradeDate(of: bars[index], schedule: schedule)
            guard own != day else { continue }
            if let day { parts.append((day, bars[start..<index])) }
            (start, day) = (index, own)
        }
        if let day { parts.append((day, bars[start...])) }
        return parts
    }

    /// Whether nothing is traded any more, at `moment`, that belongs to the candles of `day`: its last session is over, and for a week
    /// or a month that of its last trade date.
    static func isFinished(_ day: TradeDate, interval: BarInterval, at moment: Date, schedule: SessionSchedule) -> Bool {
        let last: TradeDate
        switch interval {
        case .week1:
            // Whichever day of its week names the candle.
            last = schedule.previousTradingDay(before: day.addingCalendarDays(8 - isoWeekday(day)))
        case .month1:
            let next = TradeDate(year: day.month == 12 ? day.year + 1 : day.year, month: day.month % 12 + 1, day: 1)
            last = schedule.previousTradingDay(before: next)
        default:
            last = day
        }
        if let end = schedule.segments(for: last).last(where: { $0.kind != .closed })?.end.toDate() { return end <= moment }
        // Not a trading day in Keel's calendar, but there are candles: it is over when the trade date is another one.
        return last < schedule.tradeDate(at: moment)
    }

    /// Monday 1 to Sunday 7.
    private static func isoWeekday(_ day: TradeDate) -> Int {
        // 1970-01-05 was a Monday.
        let days = day.calendarDays(from: TradeDate(year: 1970, month: 1, day: 5))
        return ((days % 7) + 7) % 7 + 1
    }

    /// The whole finished trade dates of `bars`, an unbroken row of candles of which the broker knew the end at `answeredAt`.
    /// The first trade date can have begun before the first candle, unless `startsWhole`.
    static func finishedDays(
        of bars: [Bar], answeredAt: Date, startsWhole: Bool, interval: BarInterval, schedule: SessionSchedule
    ) -> [CandleDay] {
        let parts = byTradeDate(bars, schedule: schedule)
        var days: [CandleDay] = []
        for (index, part) in parts.enumerated() {
            if index == 0, !startsWhole, interval.isIntraday { continue }
            guard isFinished(part.day, interval: interval, at: answeredAt, schedule: schedule) else { break }
            days.append(CandleDay(tradeDate: part.day, follows: index > 0 ? parts[index - 1].day : nil, bars: Array(part.bars)))
        }
        return days
    }

    /// The kept trade dates that hold candles without a session, with the names that the hours of their day give them (`A101`). An older Keel
    /// took the regular hours of a past day for all of them, and named its night, morning and evening `closed`.
    static func namedAgain(_ days: [CandleDay], interval: BarInterval, schedule: SessionSchedule) -> [CandleDay] {
        guard interval.isIntraday else { return [] }
        return days.compactMap { day in
            var isChanged = false
            let bars = day.bars.map { bar -> Bar in
                guard bar.session == SessionKind.closed.rawValue else { return bar }
                let session = schedule.session(at: bar.timestamp)
                guard session != .closed else { return bar }
                isChanged = true
                return Bar(
                    timestamp: bar.timestamp, open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume,
                    vwap: bar.vwap, tradeCount: bar.tradeCount, interval: bar.interval, session: session.rawValue,
                    tradeDayOffset: bar.tradeDayOffset
                )
            }
            return isChanged ? CandleDay(tradeDate: day.tradeDate, follows: day.follows, bars: bars) : nil
        }
    }

    /// Kept candles as an answer of now would bring them: IB's models count the trade dates from today's.
    static func bars(of days: [CandleDay], now: Date, schedule: SessionSchedule) -> [Bar] {
        let today = schedule.tradeDate(at: now)
        return days.flatMap { day in
            let offset = day.tradeDate.calendarDays(from: today)
            return day.bars.map { bar in
                Bar(
                    timestamp: bar.timestamp, open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume,
                    vwap: bar.vwap, tradeCount: bar.tradeCount, interval: bar.interval, session: bar.session, tradeDayOffset: offset
                )
            }
        }
    }

    /// The Monday of the week, or the first of the month, that `day` lies in; for every other length the day itself.
    private static func periodStart(of day: TradeDate, interval: BarInterval) -> TradeDate {
        switch interval {
        case .week1: day.addingCalendarDays(1 - isoWeekday(day))
        case .month1: TradeDate(year: day.year, month: day.month, day: 1)
        default: day
        }
    }

    /// The candles of an answer that lie before `edge`. A question that ends with the date of a week or month brings a part of that week
    /// or month again, under an earlier day of it: it is there already, and whole (`A205`).
    static func before(_ edge: Bar, in answer: [Bar], interval: BarInterval) -> [Bar] {
        let older = answer.filter { $0.timestamp < edge.timestamp }
        guard interval == .week1 || interval == .month1 else { return older }
        let start = periodStart(of: TradeDate(easternCalendarDateOf: edge.timestamp), interval: interval)
        return older.filter { TradeDate(easternCalendarDateOf: $0.timestamp) < start }
    }

    /// The weeks or months after the last kept one, put together from candles of a day, for as long as the broker does not answer (`A205`).
    /// The last one may still run: it reaches as far as the days do, and is dated on the last of them. Nothing comes back when the first
    /// day of the first such week or month is not there, for then its candle would leave trades out.
    static func periods(after last: Bar, of interval: BarInterval, from days: [Bar], schedule: SessionSchedule) -> [Bar] {
        guard interval == .week1 || interval == .month1 else { return [] }
        func start(_ day: TradeDate) -> TradeDate { periodStart(of: day, interval: interval) }
        func date(_ bar: Bar) -> TradeDate { TradeDate(easternCalendarDateOf: bar.timestamp) }

        let shown = start(date(last))
        // Eight days after a Monday, or thirty-two after the first of a month, lie in the next one.
        let next = start(shown.addingCalendarDays(interval == .week1 ? 8 : 32))
        let first = schedule.isTradingDay(next) ? next : schedule.nextTradingDay(after: next)
        guard let from = days.firstIndex(where: { date($0) >= next }), date(days[from]) == first else { return [] }

        var groups: [[Bar]] = []
        for day in days[from...] {
            if let open = groups.last?.last, start(date(open)) == start(date(day)) {
                groups[groups.count - 1].append(day)
            } else {
                groups.append([day])
            }
        }
        return groups.compactMap { group in
            guard let first = group.first, let last = group.last else { return nil }
            let trades = group.compactMap(\.tradeCount)
            return Bar(
                timestamp: last.timestamp, open: first.open, high: group.map(\.high).max() ?? first.high,
                low: group.map(\.low).min() ?? first.low, close: last.close, volume: group.reduce(0) { $0 + $1.volume },
                tradeCount: trades.count == group.count ? trades.reduce(0, +) : nil,
                interval: interval, session: last.session, tradeDayOffset: last.tradeDayOffset
            )
        }
    }

    // MARK: - What to ask for

    /// How far back a question reaches so that it brings the whole newest kept trade date again, and everything since: in trade
    /// dates, or in candles of the interval from a day on.
    static func reach(since newest: TradeDate, interval: BarInterval, now: Date, schedule: SessionSchedule) -> Int {
        let today = schedule.tradeDate(at: now)
        switch interval {
        case .week1: return max(0, today.calendarDays(from: newest)) / 7 + 1 + overlap
        case .month1: return max(0, (today.year - newest.year) * 12 + today.month - newest.month) + 1 + overlap
        default:
            var count = 1
            var day = newest
            // Ten years are more than any chart shows.
            while day < today, count < 2_600 {
                day = schedule.nextTradingDay(after: day)
                count += 1
            }
            return interval.isIntraday ? count : count + overlap
        }
    }

    /// Candles that a question brings again, to compare them.
    static let overlap = 5

    // MARK: - Comparison

    enum Comparison: Equatable {
        /// The candles that both have are the same, or a few were corrected: those trade dates.
        case fits(corrected: [TradeDate])
        /// The shares were split: all of them differ by the same factor.
        case split(Double)
        /// They have no candle in common, so something may be missing between them, or they are of two different things.
        case doesNotFit
    }

    /// Compares kept candles with an answer that reaches over their end.
    static func compare(_ kept: [CandleDay], with answer: [Bar], schedule: SessionSchedule? = nil) -> Comparison {
        guard let start = answer.first?.timestamp else { return .fits(corrected: []) }
        let found = Dictionary(answer.map { ($0.timestamp, $0) }) { _, last in last }
        let answerTimestampsByDay: [TradeDate: Set<Date>] = schedule.map { sched in
            var map: [TradeDate: Set<Date>] = [:]
            for bar in answer {
                map[BarStatistics.barTradeDate(of: bar, schedule: sched), default: []].insert(bar.timestamp)
            }
            return map
        } ?? [:]
        var common = 0
        var different = 0
        var factors: [Double] = []
        var pairs: [(old: Double, new: Double)] = []
        var corrected: [TradeDate] = []
        for day in kept {
            var isCorrected = false
            var matched = 0
            for bar in day.bars where bar.timestamp >= start {
                guard let new = found[bar.timestamp] else {
                    isCorrected = true
                    continue
                }
                matched += 1
                if hasSamePrices(bar, new) {
                    if bar.volume != new.volume { isCorrected = true }
                } else {
                    different += 1
                    isCorrected = true
                }
                if bar.close > 0 {
                    factors.append(new.close / bar.close)
                    pairs.append((bar.close, new.close))
                }
            }
            if !isCorrected, let answerTimes = answerTimestampsByDay[day.tradeDate] {
                let keptTimes = Set(day.bars.map(\.timestamp))
                if answerTimes.contains(where: { !keptTimes.contains($0) }) {
                    isCorrected = true
                }
            }
            common += matched
            if isCorrected { corrected.append(day.tradeDate) }
        }
        guard common > 0 else { return .doesNotFit }
        guard different * 2 > common, common >= 3 else { return .fits(corrected: corrected) }
        let factor = factors.sorted()[factors.count / 2]
        // Both prices are rounded to a cent.
        let alike = pairs.filter { abs($0.new - $0.old * factor) <= 0.006 * (1 + factor) }.count
        if abs(factor - 1) > 0.01, alike * 2 > common { return .split(factor) }
        // A correction moves a price by cents. When most of them are far away, these are not the same shares.
        let far = pairs.filter { abs($0.new - $0.old) > max(0.05, $0.old * 0.005) }.count
        return far * 2 > common ? .doesNotFit : .fits(corrected: corrected)
    }

    private static func hasSamePrices(_ one: Bar, _ other: Bar) -> Bool {
        func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }
        return same(one.open, other.open) && same(one.high, other.high) && same(one.low, other.low) && same(one.close, other.close)
    }

    /// The answer, with the kept candles from before its first one.
    static func joined(_ kept: [Bar], _ answer: [Bar]) -> [Bar] {
        guard let start = answer.first?.timestamp else { return kept }
        return kept.prefix { $0.timestamp < start } + answer
    }
}
