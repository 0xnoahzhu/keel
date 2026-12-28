import Foundation

/// Which candle of one hour and longer a moment belongs to (`design/docs/HOURS-SPEC.md` §3). This is the only place that says so.
///
/// Every session counts from its own beginning. A candle lasts as long as its name says, or until its session ends: the last one can be
/// short, and none lies in two sessions. Early and Overnight are one night, counted from 8:00 PM. IB's own hours stand on a fixed grid and
/// run across the opening bell, so Keel puts these candles together from half hours (`BarInterval.composition`).
public struct SessionCandles {
    public struct Slot: Sendable, Hashable {
        public let start: Date
        public let end: Date

        func contains(_ moment: Date) -> Bool { start <= moment && moment < end }
    }

    /// A session that is counted for itself, or the whole night.
    private struct Count {
        let time: DateInterval
        /// The candles count from here: 8:00 PM of the night, also when it is traded later only, and the half hour a session begins in.
        let origin: EasternWallTime
    }

    private let minutes: Int
    private let schedule: SessionSchedule
    private var counts: [TradeDate: [Count]] = [:]

    /// `nil` for lengths that do not begin anew with a session: 30 minutes and less, a day and longer.
    public init?(_ interval: BarInterval, schedule: SessionSchedule) {
        guard interval.isIntraday, let seconds = interval.durationSeconds else { return nil }
        self.init(seconds: seconds, schedule: schedule)
    }

    init?(seconds: Int, schedule: SessionSchedule) {
        guard seconds >= 3_600 else { return nil }
        minutes = seconds / 60
        self.schedule = schedule
    }

    /// The candle that holds `moment`; `nil` when nothing is traded then.
    public mutating func slot(at moment: Date) -> Slot? {
        guard let count = counts(of: schedule.tradeDate(at: moment)).first(where: { $0.time.start <= moment && moment < $0.time.end }) else { return nil }
        let start: Date, end: Date
        if minutes == 60 {
            // The clocks change by whole hours: a repeated hour is a candle of its own.
            let origin = count.origin.toDate()
            start = origin.addingTimeInterval((moment.timeIntervalSince(origin) / 3_600).rounded(.down) * 3_600)
            end = start.addingTimeInterval(3_600)
        } else {
            // The clock on the wall in New York decides: in the night in which the clocks change one candle is an hour longer or shorter.
            let place = (EasternWallTime(date: moment).linearMinute - count.origin.linearMinute).flooredQuotient(minutes)
            start = Self.date(count.origin, plus: place * minutes)
            end = Self.date(count.origin, plus: (place + 1) * minutes)
        }
        return Slot(start: max(start, count.time.start), end: min(end, count.time.end))
    }

    /// How many candles, and how many half hours, a normal trade date has.
    public static func perDay(_ interval: BarInterval, extendedHours: Bool, schedule: SessionSchedule) -> (candles: Int, halfHours: Int)? {
        guard interval.isIntraday, let seconds = interval.durationSeconds, seconds >= 3_600 else { return nil }
        let regular = schedule.defaultRegularCloseMinute - schedule.defaultRegularOpenMinute
        var lengths = [regular]
        if extendedHours {
            switch schedule.profile {
            case .regularHoursOnly: break
            case .usEquities, .extendedOptions:
                lengths += [
                    schedule.profile == .usEquities ? 480 : 0,
                    min(schedule.defaultPreMarketCloseMinute, schedule.defaultRegularOpenMinute) - schedule.defaultPreMarketOpenMinute,
                    schedule.defaultExtendedCloseMinute - schedule.defaultRegularCloseMinute,
                ]
            }
        }
        func count(_ length: Int) -> Int { lengths.reduce(0) { $0 + max(0, $1 + length - 1) / length } }
        return (max(1, count(seconds / 60)), max(1, count(30)))
    }

    private mutating func counts(of tradeDate: TradeDate) -> [Count] {
        if let known = counts[tradeDate] { return known }
        var built: [Count] = []
        // The Early hour goes along with the night behind it.
        var nightBegan: Date?
        for session in CandleDays.datedSessions(for: tradeDate, schedule: schedule) where session.kind != .closed {
            switch session.kind {
            case .early:
                nightBegan = session.time.start
            case .overnight:
                // Counted from 8:00 PM also when it begins at 9:00, on the Sunday behind a weekend.
                let wall = EasternWallTime(date: session.time.start)
                let evening = wall.minuteOfDay >= TradeDate.rollMinuteET ? wall.calendarDate : wall.calendarDate.addingCalendarDays(-1)
                built.append(Count(
                    time: DateInterval(start: nightBegan ?? session.time.start, end: session.time.end),
                    origin: EasternWallTime(calendarDate: evening, minuteOfDay: TradeDate.rollMinuteET)
                ))
            default:
                built.append(Count(time: session.time, origin: Self.halfHour(session.time.start)))
            }
        }
        counts[tradeDate] = built
        return built
    }

    private static func halfHour(_ start: Date) -> EasternWallTime {
        let wall = EasternWallTime(date: start)
        return EasternWallTime(calendarDate: wall.calendarDate, minuteOfDay: wall.minuteOfDay / 30 * 30)
    }

    private static func date(_ origin: EasternWallTime, plus minutes: Int) -> Date {
        let minute = origin.minuteOfDay + minutes, days = minute.flooredQuotient(1_440)
        return EasternWallTime(calendarDate: origin.calendarDate.addingCalendarDays(days), minuteOfDay: minute - days * 1_440).toDate()
    }
}

extension Int {
    fileprivate func flooredQuotient(_ divisor: Int) -> Int {
        let (quotient, rest) = quotientAndRemainder(dividingBy: divisor)
        return rest < 0 ? quotient - 1 : quotient
    }
}
