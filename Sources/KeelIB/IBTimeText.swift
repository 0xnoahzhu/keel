import Foundation
import KeelDomain

/// The time texts of IB: `"20261222 03:20:41 US/Eastern"`, `"20261222-08:20:41"` (UTC), `"20261216"` (a trade date), seconds since
/// 1970. Everything Keel sends is in New York time and says so.
public enum IBTimeText {
    /// A moment. `nil` for a day without a time and for text that is not a time.
    public static func moment(_ raw: String) -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 8, let seconds = Int64(text) { return Date(timeIntervalSince1970: TimeInterval(seconds)) }
        guard let day = TradeDate(yyyymmdd: String(text.prefix(8))) else { return nil }
        let rest = text.dropFirst(8)
        let isUTC = rest.hasPrefix("-")
        let parts = rest.drop { $0 == " " || $0 == "-" }.split(separator: " ", omittingEmptySubsequences: true)
        guard let clock = parts.first, let (minute, second) = clockParts(clock) else { return nil }
        let zone = parts.count > 1 ? parts[1...].joined(separator: " ") : (isUTC ? "UTC" : "US/Eastern")
        if zone == "US/Eastern" || zone == "America/New_York" || zone == "EST" || zone == "EDT" {
            return day.easternDate(minuteOfDay: minute, second: second)
        }
        guard let timeZone = TimeZone(identifier: zone) ?? TimeZone(abbreviation: zone) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(
            year: day.year, month: day.month, day: day.day, hour: minute / 60, minute: minute % 60, second: second
        ))
    }

    /// `"20261222 03:20:41 US/Eastern"`.
    public static func eastern(_ date: Date) -> String {
        let wall = EasternWallTime(date: date)
        return "\(wall.calendarDate.yyyymmdd) \(twoDigits(wall.minuteOfDay / 60)):\(twoDigits(wall.minuteOfDay % 60)):"
            + "\(twoDigits(wall.second)) US/Eastern"
    }

    /// The moment a person means with a time of day (`"9:35 AM"`, `"14:30"`) on the trade date that runs at `now`: from 8:00 PM on
    /// that is the evening before. A text with a date is that date.
    public static func moment(typed raw: String, now: Date) -> Date? {
        if let full = moment(raw) { return full }
        guard let minute = minuteOfDay(typed: raw) else { return nil }
        let tradeDate = SessionSchedule.usEquities.tradeDate(at: now)
        let evening = SessionSchedule.usEquities.tradeDate(at: tradeDate.easternDate(minuteOfDay: 1_200)) > tradeDate ? 1_200 : 1_440
        return (minute >= evening ? tradeDate.addingCalendarDays(-1) : tradeDate).easternDate(minuteOfDay: minute)
    }

    public static func minuteOfDay(typed raw: String) -> Int? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().replacingOccurrences(of: "\u{202F}", with: " ")
        let isAfternoon = text.hasSuffix("PM")
        let isMorning = text.hasSuffix("AM")
        let clock = (isAfternoon || isMorning ? String(text.dropLast(2)) : text).trimmingCharacters(in: .whitespaces)
        guard let (minute, _) = clockParts(clock[...]) else { return nil }
        guard isAfternoon || isMorning else { return minute }
        guard (60..<780).contains(minute) else { return nil }
        return minute % 720 + (isAfternoon ? 720 : 0)
    }

    /// The day in `"20261211"`, `"20261211 16:00:00 US/Eastern"`, `"2026-12-11"`, `"Dec 11"`, `"Fri, Dec 11"` or `"Dec 11 2027"`. A day without a
    /// year is the next one of that name.
    public static func day(typed raw: String, today: TradeDate) -> TradeDate? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let day = TradeDate(yyyymmdd: String(text.prefix(8))) { return day }
        let dashes = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        if dashes.count == 3 { return TradeDate(validatingYear: dashes[0], month: dashes[1], day: dashes[2]) }
        var words = text.replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
        if let first = words.first, months.firstIndex(of: String(first.prefix(3)).capitalized) == nil { words.removeFirst() }
        guard words.count >= 2, let month = months.firstIndex(of: String(words[0].prefix(3)).capitalized), let number = Int(words[1])
        else { return nil }
        if words.count > 2, let year = Int(words[2]) { return TradeDate(validatingYear: year, month: month + 1, day: number) }
        guard let thisYear = TradeDate(validatingYear: today.year, month: month + 1, day: number) else { return nil }
        return thisYear >= today ? thisYear : TradeDate(validatingYear: today.year + 1, month: month + 1, day: number)
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    private static func clockParts(_ text: Substring) -> (minute: Int, second: Int)? {
        let numbers = text.split(separator: ":").map { Int($0) }
        guard numbers.count >= 2, let hour = numbers[0], let minute = numbers[1], (0..<24).contains(hour), (0..<60).contains(minute)
        else { return nil }
        let second = numbers.count > 2 ? numbers[2] ?? 0 : 0
        return (0..<60).contains(second) ? (hour * 60 + minute, second) : nil
    }

    private static func twoDigits(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
}
