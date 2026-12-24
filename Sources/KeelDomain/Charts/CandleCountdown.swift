import Foundation

// The time left in the candle that runs, counted from the last candle that is there and not from the opening bell: IB's candles of an hour
// begin at 9:30 and then on every full hour, those of four hours reach over the bell (`PLAN.md` `A102`, point 4).

extension ChartGeometry {
    /// `"21:34"` for the last of `bars`, `"2h 08m"` for a daily one. Empty for longer candles, while nothing trades, and where the last
    /// candle belongs to another session than the one that runs: then no candle of now is there.
    public static func countdown(
        of bars: [Bar], interval: BarInterval, extendedHours: Bool, at now: Date, schedule: SessionSchedule = .usEquities
    ) -> String {
        guard interval.isIntraday else { return interval == .day1 ? countdown(interval: interval, at: now, schedule: schedule) : "" }
        guard let end = endOfCandle(bars, interval: interval, extendedHours: extendedHours, at: now, schedule: schedule) else { return "" }
        let left = max(1, Int(end.timeIntervalSince(now).rounded(.up)))
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        let minutes = left % 3_600 / 60
        return left >= 3_600 ? "\(left / 3_600):\(two(minutes)):\(two(left % 60))" : "\(minutes):\(two(left % 60))"
    }

    /// When the candle ends in which `now` lies.
    static func endOfCandle(
        _ bars: [Bar], interval: BarInterval, extendedHours: Bool, at now: Date, schedule: SessionSchedule
    ) -> Date? {
        let wall = EasternWallTime(date: now)
        guard let last = bars.last, let seconds = interval.durationSeconds, seconds > 0, last.timestamp <= now else { return nil }
        let kind = schedule.session(wallTime: wall)
        guard kind.isOpen, extendedHours || kind == .regular, let session = sessionTimes(at: wall, schedule: schedule) else { return nil }
        let start = last.timestamp
        let length = TimeInterval(seconds)
        let whole = start.addingTimeInterval(length)
        let first = sessionTimes(at: EasternWallTime(date: start), schedule: schedule)

        // As long as the candle of the same hour was before: the first hour of the day has only thirty minutes.
        var end = min(whole, first?.end ?? whole)
        if seconds > 1_800, let before = lengthOfCandleBefore(bars) {
            if before < length { end = start.addingTimeInterval(before) } else if before == length { end = whole }
        }
        if end > now { return end }
        // It has gone on over the bell all the same.
        if extendedHours, whole > now, first?.start != session.start { return min(whole, session.end) }
        // The next one has not come yet: its place is known.
        guard first?.start == session.start else { return nil }
        let next = end.addingTimeInterval((floor(now.timeIntervalSince(end) / length) + 1) * length)
        return min(next, session.end)
    }

    /// The time from the candle that began at the same time of an earlier day to the one after it.
    private static func lengthOfCandleBefore(_ bars: [Bar]) -> TimeInterval? {
        guard let last = bars.last else { return nil }
        let time = EasternWallTime(date: last.timestamp).minuteOfDay
        // Candles of more than half an hour: three days of them are not many.
        for index in bars.indices.dropLast().suffix(150).reversed() where EasternWallTime(date: bars[index].timestamp).minuteOfDay == time {
            return bars[index + 1].timestamp.timeIntervalSince(bars[index].timestamp)
        }
        return nil
    }

    private static func sessionTimes(at wall: EasternWallTime, schedule: SessionSchedule) -> (start: Date, end: Date)? {
        guard let segment = schedule.segments(for: schedule.tradeDate(wallTime: wall)).first(where: { $0.start <= wall && wall < $0.end }) else {
            return nil
        }
        return (segment.start.calendarDate.easternDate(minuteOfDay: segment.start.minuteOfDay), segment.end.calendarDate.easternDate(minuteOfDay: segment.end.minuteOfDay))
    }
}
