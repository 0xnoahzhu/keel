import Foundation

/// The moment a person means with a time of day in an order (`Good after`, the time of a condition). The order window, its sentences
/// and what goes to IBKR all ask here (`A75`), so that the words and the order cannot say two different things.
public enum TypedTime: Sendable {
    /// Up to here a time belongs to the night, and is the coming one when it has passed today: 12:30 AM typed at 2 PM.
    static let endOfNight = 240

    /// The moment of `"9:35 AM"` or `"14:30"` typed at `now`; `nil` for text that is no time.
    /// - From 8 PM on it is tonight while that is still to come on the calendar in New York.
    /// - Every other time lies in the trade date that runs: from 8 PM on that is the next one, whose evening is the one before it.
    /// - With its day (`label(of:now:)`) it is that day, the nearest one of that name.
    public static func moment(of raw: String, now: Date) -> Date? {
        if let (month, day, clock) = dated(raw) {
            guard let minute = minuteOfDay(clock) else { return nil }
            let year = EasternWallTime(date: now).calendarDate.year
            return (year - 1...year + 1).compactMap { TradeDate(validatingYear: $0, month: month, day: day)?.easternDate(minuteOfDay: minute) }
                .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
        }
        guard let minute = minuteOfDay(raw) else { return nil }
        let wall = EasternWallTime(date: now)
        let today = wall.calendarDate
        if minute >= TradeDate.rollMinuteET {
            let tonight = today.easternDate(minuteOfDay: minute)
            if tonight > now { return tonight }
        }
        let tradeDate = SessionSchedule.usEquities.tradeDate(at: now)
        if minute < endOfNight, tradeDate == today, wall.minuteOfDay >= endOfNight {
            return today.addingCalendarDays(1).easternDate(minuteOfDay: minute)
        }
        return (minute >= TradeDate.rollMinuteET ? tradeDate.addingCalendarDays(-1) : tradeDate).easternDate(minuteOfDay: minute)
    }

    /// How `moment` is written at `now`: the time alone while that means this moment, and with its day otherwise (`"Dec 21, 9:30 PM"`).
    public static func label(of moment: Date, now: Date) -> String {
        let wall = EasternWallTime(date: moment)
        let clock = KeelFormat.timeOfDay(minute: wall.minuteOfDay)
        let meant = Self.moment(of: clock, now: now).map { abs($0.timeIntervalSince(moment)) < 60 } ?? false
        return meant ? clock : "\(wall.calendarDate.shortLabel), \(clock)"
    }

    /// Whether `raw` names a day beside its time.
    public static func namesDay(_ raw: String) -> Bool { dated(raw) != nil }

    /// `"Dec 21, 9:30 PM"` in its parts.
    public static func dated(_ raw: String) -> (month: Int, day: Int, clock: String)? {
        guard let match = raw.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/([A-Z][a-z]{2}) (\d{1,2}), (.+)/#),
              let month = months.firstIndex(of: String(match.1)), let day = Int(match.2) else { return nil }
        return (month + 1, day, String(match.3))
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// The minute of the day of `"9:35 AM"`, `"3:45pm"`, `"14:30"` or `"09:35:00"`.
    public static func minuteOfDay(_ raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacingOccurrences(of: "\u{202F}", with: " ")
        let isAfternoon = text.hasSuffix("PM"), isMorning = text.hasSuffix("AM")
        let clock = (isAfternoon || isMorning ? String(text.dropLast(2)) : text).trimmingCharacters(in: .whitespaces)
        let numbers = clock.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard (2...3).contains(numbers.count), let hour = numbers[0], let minute = numbers[1], (0..<60).contains(minute) else { return nil }
        if numbers.count == 3 {
            guard let second = numbers[2], (0..<60).contains(second) else { return nil }
        }
        guard isAfternoon || isMorning else { return (0..<24).contains(hour) ? hour * 60 + minute : nil }
        guard (1...12).contains(hour) else { return nil }
        return hour % 12 * 60 + minute + (isAfternoon ? 720 : 0)
    }

    // MARK: - Clock-Aware Typing & Stepping (`TIME.md` §5, A162)

    /// Parses user-typed clock text (`"10"`, `"9:45"`, `"3:45 pm"`, `"15:45"`, `"04:30"`, `"3p"`) in either 12-hour or 24-hour mode.
    ///
    /// - Accepts `15:45` in 12-hour mode and `3:45 pm` in 24-hour mode.
    /// - In 24-hour mode (or with an explicit leading zero like `"04:30"`), hours `0...23` without AM/PM are literal 24-hour.
    /// - In New York 12-hour mode, bare hours `1...7` without AM/PM keep the traditional afternoon heuristic (`"3:45"` -> `3:45 PM`).
    public static func parseMinute(_ text: String, clock: ShownClock) -> Int? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\u{202F}", with: " ")
        guard let match = cleaned.wholeMatch(of: #/(\d{1,2})(?::(\d{2}))? ?(am|pm|a|p)?/#),
              var hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        guard minute < 60 else { return nil }
        if let half = match.3 {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half.hasPrefix("p") ? 12 : 0)
        } else {
            let hasLeadingZero = match.1.count == 2 && match.1.hasPrefix("0")
            if !clock.is24Hour && !hasLeadingZero && clock.isNewYork && hour > 0 && hour < 8 {
                hour += 12
            }
        }
        guard hour < 24 else { return nil }
        return hour * 60 + minute
    }

    /// Steps a minute-of-day (`0..<1440`) by `step` minutes (`15` default), wrapping cleanly across midnight.
    public static func steppedMinute(from minute: Int, direction: Int, step: Int = 15) -> Int {
        let dir = direction.signum()
        guard dir != 0 else { return ((minute % 1_440) + 1_440) % 1_440 }
        let raw = minute + dir * step
        return ((raw % 1_440) + 1_440) % 1_440
    }

    /// Converts a local minute-of-day typed in `clock` at `now` into the canonical New York minute-of-day (`0..<1440`)
    /// whose `TypedTime.moment(of:now:)` lands at that exact local clock time (accounting for DST transitions between `now` and the target).
    public static func easternMinuteOfDay(forLocalMinute localMinute: Int, in clock: ShownClock, now: Date) -> Int {
        let normLocal = ((localMinute % 1_440) + 1_440) % 1_440
        guard !clock.isNewYork else { return normLocal }
        func offsetDiffMinutes(at date: Date) -> Int {
            let localOff = clock.offsetSeconds(at: date)
            let nyOff = ShownClock.default.offsetSeconds(at: date)
            return (localOff - nyOff) / 60
        }
        let delta0 = offsetDiffMinutes(at: now)
        let ny0 = ((normLocal - delta0) % 1_440 + 1_440) % 1_440
        guard let m0 = moment(of: KeelFormat.timeOfDay(minute: ny0), now: now) else { return ny0 }
        let delta1 = offsetDiffMinutes(at: m0)
        if delta1 == delta0 { return ny0 }
        let ny1 = ((normLocal - delta1) % 1_440 + 1_440) % 1_440
        if let m1 = moment(of: KeelFormat.timeOfDay(minute: ny1), now: now),
           clock.wallTime(of: m1).minuteOfDay == normLocal {
            return ny1
        }
        return ny1
    }

    /// Converts a local minute-of-day typed for an `At a Time` alert reminder in `clock` into the canonical New York minute-of-day
    /// (`0..<1440`) whose next scheduled due moment (`AlertReminderSpec.nextDue`) lands at `localMinute` in `clock`.
    public static func easternMinuteOfDay(
        forLocalReminderMinute localMinute: Int,
        in clock: ShownClock,
        now: Date,
        schedule: SessionSchedule = .usEquities
    ) -> Int {
        let normLocal = ((localMinute % 1_440) + 1_440) % 1_440
        guard !clock.isNewYork else { return normLocal }
        func offsetDiffMinutes(at date: Date) -> Int {
            (clock.offsetSeconds(at: date) - ShownClock.default.offsetSeconds(at: date)) / 60
        }
        let delta0 = offsetDiffMinutes(at: now)
        let ny0 = ((normLocal - delta0) % 1_440 + 1_440) % 1_440
        guard let due0 = AlertReminderSpec.atMinuteET(ny0).nextDue(after: now, schedule: schedule)?.due else { return ny0 }
        let delta1 = offsetDiffMinutes(at: due0)
        if delta1 == delta0 { return ny0 }
        let ny1 = ((normLocal - delta1) % 1_440 + 1_440) % 1_440
        return ny1
    }

    /// Resolves canonical Eastern `raw` text (such as `"3:30 PM"` or `"Dec 21, 9:30 PM"`) at `now` into `clock`'s wall time and exact `Date`.
    public static func resolved(
        easternText raw: String,
        in clock: ShownClock,
        now: Date
    ) -> (date: TradeDate, minuteOfDay: Int, moment: Date)? {
        guard let inst = moment(of: raw, now: now) else { return nil }
        let wall = clock.wallTime(of: inst)
        return (wall.date, wall.minuteOfDay, inst)
    }
}
