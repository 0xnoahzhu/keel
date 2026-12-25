import Foundation

/// The candles of a replayed day, up to the replayed moment and not a minute further.
public enum ReplayBars {
    /// `bars` cut at `moment`. The candle that was running then is built from the minutes (or days) that were over.
    public static func cut(
        _ bars: [Bar],
        at moment: Date,
        minutes: [Bar],
        dailyBars: [Bar] = [],
        regularHoursOnly: Bool,
        schedule: SessionSchedule
    ) -> [Bar] {
        var kept = bars
        while let last = kept.last, periodStart(of: last, schedule: schedule) >= moment { kept.removeLast() }
        guard let running = kept.last else { return [] }
        let end = endTime(of: running, schedule: schedule)
        guard !BarStatistics.isOver(end, at: moment) else { return kept }
        kept.removeLast()

        var parts: [Bar] = []
        let start = periodStart(of: running, schedule: schedule)
        switch running.interval {
        case .week1, .month1:
            let today = schedule.tradeDate(at: moment)
            let first = periodStartDate(of: running)
            parts = dailyBars.filter {
                let day = TradeDate(easternCalendarDateOf: $0.timestamp)
                return day >= first && day < today
            }
            parts += regular(minutes, from: today.easternDate(minuteOfDay: 0), to: moment, schedule: schedule)
        case .day1:
            parts = regular(minutes, from: start, to: moment, schedule: schedule)
        default:
            parts = minutes.filter { $0.timestamp >= start && $0.timestamp < moment }
            if regularHoursOnly { parts = parts.filter { $0.session == SessionKind.regular.rawValue } }
        }
        if let merged = merge(parts, into: running) { kept.append(merged) }
        return kept
    }

    private static func periodStartDate(of bar: Bar) -> TradeDate {
        let day = TradeDate(easternCalendarDateOf: bar.timestamp)
        switch bar.interval {
        case .week1: return day.addingCalendarDays(-day.weekdayIndexFromMonday)
        case .month1: return TradeDate(year: day.year, month: day.month, day: 1)
        default: return day
        }
    }

    /// Beginning of `bar`: IBKR may date a weekly or monthly candle on its first or last trading day (`A156`).
    private static func periodStart(of bar: Bar, schedule: SessionSchedule) -> Date {
        guard bar.interval == .week1 || bar.interval == .month1 else {
            return BarStatistics.startTime(of: bar, schedule: schedule)
        }
        var day = periodStartDate(of: bar)
        if !schedule.isTradingDay(day) { day = schedule.nextTradingDay(after: day) }
        return schedule.regularOpenMinute(on: day).map { day.easternDate(minuteOfDay: $0) } ?? day.easternDate(minuteOfDay: 570)
    }

    private static func regular(_ minutes: [Bar], from start: Date, to end: Date, schedule: SessionSchedule) -> [Bar] {
        minutes.filter {
            $0.timestamp >= start && $0.timestamp < end && schedule.session(at: $0.timestamp) == .regular
        }
    }

    private static func endTime(of bar: Bar, schedule: SessionSchedule) -> Date {
        guard bar.interval == .week1 || bar.interval == .month1 else {
            return BarStatistics.endTime(of: bar, next: nil, schedule: schedule)
        }
        // A week or month is over with the close of its last trading day.
        let first = periodStartDate(of: bar)
        var last = first
        var day = first
        while bar.interval == .week1 ? day.calendarDays(from: first) < 7 : day.month == first.month {
            if schedule.regularCloseMinute(on: day) != nil { last = day }
            day = day.addingCalendarDays(1)
        }
        return last.easternDate(minuteOfDay: schedule.regularCloseMinute(on: last) ?? 960)
    }

    private static func merge(_ parts: [Bar], into running: Bar) -> Bar? {
        guard let first = parts.first, let last = parts.last else { return nil }
        return Bar(
            timestamp: running.timestamp,
            open: first.open,
            high: parts.map(\.high).max() ?? first.high,
            low: parts.map(\.low).min() ?? first.low,
            close: last.close,
            volume: parts.reduce(0) { $0 + $1.volume },
            interval: running.interval,
            session: running.session,
            tradeDayOffset: running.tradeDayOffset
        )
    }
}

extension TradeDate {
    fileprivate var weekdayIndexFromMonday: Int { (weekday.rawValue + 6) % 7 }
}
