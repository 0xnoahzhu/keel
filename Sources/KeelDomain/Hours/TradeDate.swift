import Foundation

/// A calendar/trade date in New York time (`America/New_York`), where US stock and ETF trade dates start at 8:00 PM ET of the preceding evening (Sunday 6:00 PM ET for a trading Monday).
public struct TradeDate: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    /// Day of the week in the Gregorian calendar, matching `HOURS-SPEC.md` and `DATA-KIT` (`Sunday == 0 ... Saturday == 6`).
    public enum Weekday: Int, Sendable, Hashable, Codable, CaseIterable {
        case sunday = 0
        case monday = 1
        case tuesday = 2
        case wednesday = 3
        case thursday = 4
        case friday = 5
        case saturday = 6

        public var fullName: String {
            switch self {
            case .sunday: return "Sunday"
            case .monday: return "Monday"
            case .tuesday: return "Tuesday"
            case .wednesday: return "Wednesday"
            case .thursday: return "Thursday"
            case .friday: return "Friday"
            case .saturday: return "Saturday"
            }
        }

        public var shortName: String {
            switch self {
            case .sunday: return "Sun"
            case .monday: return "Mon"
            case .tuesday: return "Tue"
            case .wednesday: return "Wed"
            case .thursday: return "Thu"
            case .friday: return "Fri"
            case .saturday: return "Sat"
            }
        }

        public var isWeekend: Bool {
            self == .sunday || self == .saturday
        }

        public var isWeekday: Bool {
            !isWeekend
        }
    }

    private static let monthAbbreviations = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    /// Canonical `DATA-KIT` v1.1 trade date (`day 0`): Friday, December 4, 2026.
    public static let canonicalMockToday = TradeDate(year: 2026, month: 12, day: 4)

    /// New York (`America/New_York`) time zone used for all US equity and option schedule math.
    public static let easternTimeZone: TimeZone =
        TimeZone(identifier: "America/New_York")
        ?? TimeZone(identifier: "US/Eastern")
        ?? TimeZone(secondsFromGMT: -18_000)
        ?? .gmt

    /// Standard 8:00 PM ET (`20:00`, minute `1200`) trade-date boundary.
    public static let rollMinuteET: Int = 1_200

    /// Standard Sunday 6:00 PM ET (`18:00`, minute `1080`) Early-session start for a trading Monday.
    public static let sundayEarlyStartMinuteET: Int = 1_080

    /// Four-digit Gregorian year.
    public let year: Int
    /// Month of year (`1...12`).
    public let month: Int
    /// Day of month (`1...31`).
    public let day: Int
    /// Proleptic Gregorian days since `1970-01-01` for O(1) comparison and offset arithmetic.
    internal let epochDay: Int

    /// Creates a `TradeDate`, normalizing any out-of-range month/day offsets via proleptic Gregorian arithmetic.
    public init(year: Int, month: Int, day: Int) {
        var adjustedYear = year
        var adjustedMonth = month
        while adjustedMonth < 1 {
            adjustedMonth += 12
            adjustedYear -= 1
        }
        while adjustedMonth > 12 {
            adjustedMonth -= 12
            adjustedYear += 1
        }
        let firstOfMonthEpoch = Self.daysFromCivil(year: adjustedYear, month: adjustedMonth, day: 1)
        let resolvedEpoch = firstOfMonthEpoch + (day - 1)
        let civil = Self.civilFromDays(resolvedEpoch)
        self.year = civil.year
        self.month = civil.month
        self.day = civil.day
        self.epochDay = resolvedEpoch
    }

    /// Creates a `TradeDate` only when `(year, month, day)` is a strictly valid Gregorian calendar date.
    public init?(validatingYear year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year),
              (1...12).contains(month),
              (1...Self.daysInMonth(year: year, month: month)).contains(day) else {
            return nil
        }
        self.year = year
        self.month = month
        self.day = day
        self.epochDay = Self.daysFromCivil(year: year, month: month, day: day)
    }

    /// Parses an 8-digit IB `YYYYMMDD` date token (e.g. `"20261204"`).
    public init?(yyyymmdd: String) {
        let trimmed = yyyymmdd.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 8,
              trimmed.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }),
              let year = Int(trimmed.prefix(4)),
              let month = Int(trimmed.dropFirst(4).prefix(2)),
              let day = Int(trimmed.suffix(2)) else {
            return nil
        }
        self.init(validatingYear: year, month: month, day: day)
    }

    /// Creates a `TradeDate` from a calendar-day offset relative to `canonicalMockToday` (`2026-12-04`).
    public init(mockDayOffset: Int) {
        self.init(epochDay: Self.canonicalMockToday.epochDay + mockDayOffset)
    }

    /// Extracts the Eastern calendar date of `date` (without applying the 8:00 PM trade-date roll; use `SessionSchedule.tradeDate(at:)` for trade-date roll).
    public init(easternCalendarDateOf date: Date) {
        self = EasternWallTime(date: date).calendarDate
    }

    internal init(epochDay: Int) {
        let civil = Self.civilFromDays(epochDay)
        self.year = civil.year
        self.month = civil.month
        self.day = civil.day
        self.epochDay = epochDay
    }

    private enum CodingKeys: String, CodingKey {
        case year
        case month
        case day
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let year = try container.decode(Int.self, forKey: .year)
        let month = try container.decode(Int.self, forKey: .month)
        let day = try container.decode(Int.self, forKey: .day)
        guard let validated = TradeDate(validatingYear: year, month: month, day: day) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Invalid Gregorian calendar date \(year)-\(month)-\(day)."
                )
            )
        }
        self = validated
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(year, forKey: .year)
        try container.encode(month, forKey: .month)
        try container.encode(day, forKey: .day)
    }

    public static func < (lhs: TradeDate, rhs: TradeDate) -> Bool {
        lhs.epochDay < rhs.epochDay
    }

    /// Calendar-day offset relative to `canonicalMockToday` (`2026-12-04` -> `0`).
    public var mockDayOffset: Int {
        calendarDays(from: .canonicalMockToday)
    }

    /// Day of the week for this calendar date.
    public var weekday: Weekday {
        // 1970-01-01 (epochDay 0) was a Thursday (4).
        let raw = (((epochDay + 4) % 7) + 7) % 7
        return Weekday(rawValue: raw) ?? .thursday
    }

    /// Eight-digit `YYYYMMDD` representation used by IB wire strings (e.g. `"20261204"`).
    public var yyyymmdd: String {
        let y = String(format: "%04d", year)
        let m = String(format: "%02d", month)
        let d = String(format: "%02d", day)
        return "\(y)\(m)\(d)"
    }

    /// ISO-8601 `YYYY-MM-DD` string (e.g. `"2026-12-04"`).
    public var isoDateString: String {
        let y = String(format: "%04d", year)
        let m = String(format: "%02d", month)
        let d = String(format: "%02d", day)
        return "\(y)-\(m)-\(d)"
    }

    /// Short month-and-day label matching `DATA-KIT` `fmt.dayShort` (e.g. `"Dec 4"`).
    public var shortLabel: String {
        "\(Self.monthAbbreviations[month - 1]) \(day)"
    }

    /// Weekday and short-date label matching `DATA-KIT` `fmt.dayLabel` (e.g. `"Fri, Dec 4"`).
    public var label: String {
        "\(weekday.shortName), \(shortLabel)"
    }

    /// Full label including the 4-digit year (e.g. `"Fri, Dec 4 2026"`).
    public var fullLabel: String {
        "\(label) \(year)"
    }

    /// Formats the date omitting `year` when it matches `referenceYear`, and appending `year` otherwise (`"Fri, Jan 15 2027"`).
    public func label(relativeToYear referenceYear: Int) -> String {
        year == referenceYear ? label : fullLabel
    }

    /// A day as an order carries it (`"20261211"`) in the words of `label(relativeToYear:)`; any other text stays as it is.
    public static func words(for orderDay: String, relativeToYear referenceYear: Int) -> String {
        TradeDate(yyyymmdd: orderDay)?.label(relativeToYear: referenceYear) ?? orderDay
    }

    public var description: String {
        isoDateString
    }

    /// Returns a new `TradeDate` offset by `days` calendar days.
    public func addingCalendarDays(_ days: Int) -> TradeDate {
        TradeDate(epochDay: epochDay + days)
    }

    /// Signed number of calendar days `self - other`.
    public func calendarDays(from other: TradeDate) -> Int {
        epochDay - other.epochDay
    }

    /// Builds a `Date` at the specified wall-clock hour, minute, and second in `America/New_York`.
    public func easternDate(hour: Int, minute: Int, second: Int = 0) -> Date {
        EasternWallTime(
            calendarDate: self,
            minuteOfDay: hour * 60 + minute,
            second: second
        ).toDate()
    }

    /// Builds a `Date` at `minuteOfDay` (`0..<1440`, or normalized across midnight) in `America/New_York`.
    public func easternDate(minuteOfDay: Int, second: Int = 0) -> Date {
        EasternWallTime(
            calendarDate: self,
            minuteOfDay: minuteOfDay,
            second: second
        ).toDate()
    }

    // MARK: - Civil calendar arithmetic (Howard Hinnant proleptic Gregorian)

    public static func isLeapYear(_ year: Int) -> Bool {
        (year.isMultiple(of: 4) && !year.isMultiple(of: 100)) || year.isMultiple(of: 400)
    }

    public static func daysInMonth(year: Int, month: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            return 31
        case 4, 6, 9, 11:
            return 30
        case 2:
            return isLeapYear(year) ? 29 : 28
        default:
            return 0
        }
    }

    internal static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mPrime = month + (month > 2 ? -3 : 9)
        let doy = (153 * mPrime + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    internal static func civilFromDays(_ zInput: Int) -> (year: Int, month: Int, day: Int) {
        let z = zInput + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp + (mp < 10 ? 3 : -9)
        let finalYear = y + (m <= 2 ? 1 : 0)
        return (finalYear, m, d)
    }

    internal static func makeEasternCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = easternTimeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }
}

/// Decomposed wall-clock instant in New York time (`America/New_York`), supporting deterministic minute-of-day math across midnight and DST boundaries.
public struct EasternWallTime: Sendable, Hashable, Comparable, Codable {
    public let calendarDate: TradeDate
    /// Minute since `00:00` ET (`0..<1440`).
    public let minuteOfDay: Int
    /// Second within the minute (`0..<60`).
    public let second: Int

    /// Normalizes arbitrary `minuteOfDay` and `second` values (including negative or `>= 1440`) onto the corresponding Eastern calendar date.
    public init(calendarDate: TradeDate, minuteOfDay: Int, second: Int = 0) {
        let totalSeconds = minuteOfDay * 60 + second
        let secondsPerDay = 86_400
        var dayDelta = totalSeconds / secondsPerDay
        var remainder = totalSeconds % secondsPerDay
        if remainder < 0 {
            remainder += secondsPerDay
            dayDelta -= 1
        }
        self.calendarDate = calendarDate.addingCalendarDays(dayDelta)
        self.minuteOfDay = remainder / 60
        self.second = remainder % 60
    }

    /// Converts an absolute `Date` into its `America/New_York` wall-clock components, with plain arithmetic: every candle of a chart
    /// and every price asks for this, and a calendar of Foundation takes more than a hundred times as long.
    public init(date: Date) {
        guard let offset = EasternOffsets.shared.offset(at: date) else {
            self.init(byCalendar: date)
            return
        }
        // The general initializer carries whole days into the date, backwards too.
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + offset
        self.init(calendarDate: TradeDate(epochDay: 0), minuteOfDay: 0, second: seconds)
    }

    /// The same by a calendar of Foundation: for moments that the table of offsets does not hold, and for the tests.
    internal init(byCalendar date: Date) {
        let calendar = TradeDate.makeEasternCalendar()
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let cDate = TradeDate(
            year: parts.year ?? 1970,
            month: parts.month ?? 1,
            day: parts.day ?? 1
        )
        let hour = parts.hour ?? 0
        let minute = parts.minute ?? 0
        let second = parts.second ?? 0
        self.init(calendarDate: cDate, minuteOfDay: hour * 60 + minute, second: second)
    }

    public var hour: Int { minuteOfDay / 60 }
    public var minute: Int { minuteOfDay % 60 }

    /// Continuous minute index relative to `1970-01-01 00:00` ET (`epochDay * 1440 + minuteOfDay`).
    public var linearMinute: Int {
        calendarDate.epochDay * 1_440 + minuteOfDay
    }

    /// Continuous second index relative to `1970-01-01 00:00:00` ET.
    public var linearSecond: Int {
        linearMinute * 60 + second
    }

    /// Formatted 12-hour clock label (e.g. `"1:52 PM"`).
    public var timeLabel: String {
        KeelFormat.timeOfDay(minute: minuteOfDay)
    }

    /// Converts these Eastern wall-clock components back into an absolute `Date` in `America/New_York`.
    public func toDate() -> Date {
        let local = Double(linearSecond)
        if let offset = EasternOffsets.shared.offset(aroundLocalSecond: local) {
            return Date(timeIntervalSince1970: local - Double(offset))
        }
        // The clocks change within a day: Foundation decides about the hour that is missing or there twice.
        return toDateByCalendar()
    }

    internal func toDateByCalendar() -> Date {
        let calendar = TradeDate.makeEasternCalendar()
        var components = DateComponents()
        components.timeZone = TradeDate.easternTimeZone
        components.year = calendarDate.year
        components.month = calendarDate.month
        components.day = calendarDate.day
        components.hour = hour
        components.minute = minute
        components.second = second
        if let resolved = calendar.date(from: components) {
            return resolved
        }
        // Fallback using fixed EST (-05:00) offset only if Foundation fails to construct DateComponents.
        let unixSeconds = Double(calendarDate.epochDay * 86_400 + minuteOfDay * 60 + second + 18_000)
        return Date(timeIntervalSince1970: unixSeconds)
    }

    public static func < (lhs: EasternWallTime, rhs: EasternWallTime) -> Bool {
        lhs.linearSecond < rhs.linearSecond
    }
}

/// How far New York is from UTC at any moment: the changes between summer and winter time as Foundation knows them, asked once.
internal struct EasternOffsets: Sendable {
    static let shared = EasternOffsets()

    /// Unix time of each change, and the offset in seconds that holds from there on; the first entry is the beginning of the table.
    private let changes: [Double]
    private let offsets: [Int]
    /// From here on the table says nothing.
    private let end: Double

    init(zone: TimeZone = TradeDate.easternTimeZone, from start: Date = Date(timeIntervalSince1970: 0), years: Int = 100) {
        let last = start.addingTimeInterval(Double(years) * 365.25 * 86_400)
        var changes = [start.timeIntervalSince1970]
        var offsets = [zone.secondsFromGMT(for: start)]
        var moment = start
        while let next = zone.nextDaylightSavingTimeTransition(after: moment), next > moment, next < last {
            changes.append(next.timeIntervalSince1970)
            offsets.append(zone.secondsFromGMT(for: next))
            moment = next
        }
        self.changes = changes
        self.offsets = offsets
        self.end = last.timeIntervalSince1970
    }

    /// nil for a moment that the table does not hold (before 1970, and from 2070 on).
    func offset(at date: Date) -> Int? {
        place(of: date.timeIntervalSince1970).map { offsets[$0] }
    }

    /// The offset for a time on a clock in New York; nil within a day of a change, where the hour can be missing or there twice.
    func offset(aroundLocalSecond local: Double) -> Int? {
        guard let before = place(of: local - 86_400), let after = place(of: local + 2 * 86_400), before == after else { return nil }
        return offsets[before]
    }

    private func place(of seconds: Double) -> Int? {
        guard seconds >= changes[0], seconds < end else { return nil }
        var low = 0, high = changes.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if changes[middle] <= seconds { low = middle } else { high = middle - 1 }
        }
        return low
    }
}
