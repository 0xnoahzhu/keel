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
}
