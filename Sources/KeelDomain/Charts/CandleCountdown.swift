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

    /// When the candle ends in which `now` lies, using the single candle-end rule (`PLAN.md` A156).
    static func endOfCandle(
        _ bars: [Bar], interval: BarInterval, extendedHours: Bool, at now: Date, schedule: SessionSchedule
    ) -> Date? {
        guard let last = bars.last, let seconds = interval.durationSeconds, seconds > 0, last.timestamp <= now else { return nil }
        let days = CandleDays.of(bars, interval: interval, extendedHours: extendedHours, schedule: schedule)
        let nowStretch = CandleDays.openStretches(for: schedule.tradeDate(at: now), kinds: days.kinds, schedule: schedule)
            .first { $0.start <= now && now < $0.end }
        let lastStretch = CandleDays.openStretches(for: schedule.tradeDate(at: last.timestamp), kinds: days.kinds, schedule: schedule)
            .first { $0.start <= last.timestamp && last.timestamp < $0.end }
        // Without a candle from the currently running trading stretch, nothing is counted.
        guard let nowStretch, let lastStretch, nowStretch == lastStretch else { return nil }
        guard let slot = candleSlot(
            containing: now, after: bars, interval: interval, extendedHours: extendedHours, schedule: schedule
        ), slot.end > now else { return nil }
        return slot.end
    }
}
