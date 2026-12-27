import Foundation

/// What day or weekend an intraday candle stands under on a chart (`PLAN.md` A196).
///
/// The trade date itself (`BarStatistics.barTradeDate`) never changes: fills, day's P&L,
/// volume profiles, VWAP, history, and alerts all keep the trade date. On an intraday chart,
/// a weekend session (`HOURS-SPEC`: Friday 8:00 PM to Sunday 9:00 PM ET, read from `SessionSchedule`)
/// is a block of its own labelled by its Saturday and Sunday (`Dec 26–27`, `Jan 30–31`,
/// `Oct 31–Nov 1`; short form `Dec 26`), and the trade date after it (`Dec 28`, or the next trade
/// date when Monday is a holiday) begins its own block at the first candle after the weekend.
public enum ChartDayBlock: Sendable, Hashable, Codable {
    /// A regular trading day block labelled by its trade date.
    case tradeDate(TradeDate)
    /// A weekend session block belonging to `tradeDate`, spanning `saturday` through `sunday`.
    case weekend(saturday: TradeDate, sunday: TradeDate, tradeDate: TradeDate)

    private static let enDash = "\u{2013}"
    private static let weekendKeyOffset = 10_000_000
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// The single canonical intraday block classification function for all chart surfaces (`PLAN.md` A196).
    ///
    /// Asks `schedule` directly — never decides by weekday alone. Charts without a weekend session
    /// (Extended Hours off, stocks without an `EARLY` contract, indices, options, or dates before
    /// weekend trading began) always return `.tradeDate`.
    public static func of(wallTime: EasternWallTime, schedule: SessionSchedule = .usEquities) -> ChartDayBlock {
        let td = schedule.tradeDate(wallTime: wallTime)
        guard schedule.profile == .usEquities, schedule.hasEarlySession, wallTime.calendarDate < td else {
            return .tradeDate(td)
        }
        return of(wallTime: wallTime, tradeDate: td, weekend: schedule.weekend(before: td))
    }

    /// The chart day block of `bar` under `schedule`. Daily and longer candles always return their
    /// Eastern calendar date as `.tradeDate`.
    public static func of(_ bar: Bar, schedule: SessionSchedule = .usEquities) -> ChartDayBlock {
        let wall = EasternWallTime(date: bar.timestamp)
        guard bar.interval.isIntraday else { return .tradeDate(wall.calendarDate) }
        return of(wallTime: wall, schedule: schedule)
    }

    /// Fast internal entry point when `tradeDate` and its optional `weekend` interval are already known.
    internal static func of(
        wallTime: EasternWallTime,
        tradeDate: TradeDate,
        weekend: HoursInterval?
    ) -> ChartDayBlock {
        if let weekend, weekend.contains(wallTime) {
            let sat = Self.saturday(of: weekend)
            return .weekend(saturday: sat, sunday: sat.addingCalendarDays(1), tradeDate: tradeDate)
        }
        return .tradeDate(tradeDate)
    }

    /// Extracts the Saturday calendar date spanned by a weekend `HoursInterval`.
    private static func saturday(of interval: HoursInterval) -> TradeDate {
        let startDay = interval.start.calendarDate
        let isAtMidnight = interval.start.minuteOfDay == 0 && interval.start.second == 0
        let firstFullDay = isAtMidnight ? startDay : startDay.addingCalendarDays(1)
        let delta = (TradeDate.Weekday.saturday.rawValue - firstFullDay.weekday.rawValue + 7) % 7
        return firstFullDay.addingCalendarDays(delta)
    }

    /// The trade date that owns this block (Monday for a normal weekend, Tuesday after a Monday holiday).
    public var tradeDate: TradeDate {
        switch self {
        case .tradeDate(let day): return day
        case .weekend(_, _, let day): return day
        }
    }

    /// True when this block represents a weekend session.
    public var isWeekend: Bool {
        if case .weekend = self { return true }
        return false
    }

    /// The representative date of this block for month/year boundaries and short-form fallback
    /// (Saturday for a weekend, the trade date otherwise).
    public var anchorDate: TradeDate {
        switch self {
        case .tradeDate(let day): return day
        case .weekend(let saturday, _, _): return saturday
        }
    }

    /// Stable integer key for `ChartFrameOptions.customDayLabels` (`ChartGeometry.dayLabelKey`).
    /// Trade dates keep their `epochDay` unchanged; a weekend uses a disjoint shifted key so it
    /// never collides with its Monday trade date or any valid Gregorian date (`0001`–`9999`).
    public var labelKey: Int {
        switch self {
        case .tradeDate(let day):
            return day.epochDay
        case .weekend(let saturday, _, _):
            return saturday.epochDay - Self.weekendKeyOffset
        }
    }

    /// Full English label: `"Dec 28"`, `"Dec 26–27"`, `"Jan 30–31"`, `"Oct 31–Nov 1"`, `"Dec 31–Jan 1"`.
    public var label: String {
        switch self {
        case .tradeDate(let day):
            return day.shortLabel
        case .weekend(let saturday, let sunday, _):
            if saturday.month == sunday.month {
                return "\(saturday.shortLabel)\(Self.enDash)\(sunday.day)"
            }
            return "\(saturday.shortLabel)\(Self.enDash)\(sunday.shortLabel)"
        }
    }

    /// Short English label used when only the compact form fits: `"Dec 28"`, `"Dec 26"`, `"Oct 31"`.
    public var shortLabel: String {
        switch self {
        case .tradeDate(let day):
            return day.shortLabel
        case .weekend(let saturday, _, _):
            return saturday.shortLabel
        }
    }

    /// English label including the year when displayed across a year boundary (`"Dec 26–27, 2026"`).
    public var labelWithYear: String {
        switch self {
        case .tradeDate(let day):
            return CandleDateWords.dateAndYear(day)
        case .weekend(let saturday, let sunday, _):
            if saturday.year == sunday.year {
                return "\(label), \(saturday.year)"
            }
            return "\(saturday.shortLabel), \(saturday.year)\(Self.enDash)\(sunday.shortLabel)"
        }
    }

    /// Short English label including the year (`"Dec 26, 2026"`).
    public var shortLabelWithYear: String {
        CandleDateWords.dateAndYear(anchorDate)
    }

    /// Parsed components of an English weekend range produced by `ChartDayBlock`
    /// (`"Dec 26–27"`, `"Oct 31–Nov 1"`, `"Dec 26–27, 2026"`, `"Oct 31–Nov 1, 2026"`).
    public struct ParsedWeekendRange: Sendable, Hashable {
        public let saturday: TradeDate
        public let sunday: TradeDate
        public let year: Int?
    }

    /// Parses an English weekend range label without using `DateFormatter` or `Calendar`.
    public static func parseWeekendRange(_ english: String) -> ParsedWeekendRange? {
        guard english.contains("\u{2013}") else { return nil }
        // 1. Same month: "Dec 26–27" or "Dec 26–27, 2026"
        if let m = english.wholeMatch(of: #/([A-Z][a-z]{2}) (\d{1,2})\u{2013}(\d{1,2})(?:, (\d{4}))?/#),
           let month = months.firstIndex(of: String(m.1)),
           let d1 = Int(m.2), let d2 = Int(m.3) {
            let year = m.4.flatMap { Int($0) }
            // Leap year 2028 validates every calendar month/day including Feb 29 when year is omitted.
            let y = year ?? 2_028
            guard let sat = TradeDate(validatingYear: y, month: month + 1, day: d1),
                  let sun = TradeDate(validatingYear: y, month: month + 1, day: d2) else {
                return nil
            }
            return ParsedWeekendRange(saturday: sat, sunday: sun, year: year)
        }
        // 2. Cross month: "Oct 31–Nov 1" or "Oct 31–Nov 1, 2026" or "Dec 31, 2033–Jan 1"
        if let m = english.wholeMatch(of: #/([A-Z][a-z]{2}) (\d{1,2})(?:, (\d{4}))?\u{2013}([A-Z][a-z]{2}) (\d{1,2})(?:, (\d{4}))?/#),
           let m1 = months.firstIndex(of: String(m.1)),
           let d1 = Int(m.2),
           let m2 = months.firstIndex(of: String(m.4)),
           let d2 = Int(m.5) {
            let explicitYear = m.3.flatMap { Int($0) } ?? m.6.flatMap { Int($0) }
            let y1 = explicitYear ?? 2_028
            let y2 = (m2 < m1) ? y1 + 1 : y1
            guard let sat = TradeDate(validatingYear: y1, month: m1 + 1, day: d1),
                  let sun = TradeDate(validatingYear: y2, month: m2 + 1, day: d2) else {
                return nil
            }
            return ParsedWeekendRange(saturday: sat, sunday: sun, year: explicitYear)
        }
        return nil
    }

    /// Shortens an already-formatted weekend range string (English or localized, e.g. `"Dec 26–27"` -> `"Dec 26"`,
    /// `"12\u{6708}26\u{2013}27\u{65E5}"` -> `"12\u{6708}26\u{65E5}"`,
    /// `"10\u{6708}31\u{65E5}\u{2013}11\u{6708}1\u{65E5}"` -> `"10\u{6708}31\u{65E5}"`) to its Saturday short form.
    /// Returns `nil` when `label` is not a weekend range.
    public static func shortenedRange(_ label: String) -> String? {
        guard let dashIdx = label.firstIndex(of: "\u{2013}") else { return nil }
        let left = String(label[..<dashIdx])
        let right = String(label[label.index(after: dashIdx)...])
        guard !left.isEmpty, !right.isEmpty else { return nil }
        // English with trailing ", YYYY"
        if let parsed = parseWeekendRange(label) {
            if let year = parsed.year {
                return "\(parsed.saturday.shortLabel), \(year)"
            }
            return parsed.saturday.shortLabel
        }
        // Localized range such as CJK "12M26-27D" or "10M31D-11M1D": preserve any trailing non-digit unit from `right`
        // when `left` ends with a digit.
        if left.last?.isNumber == true, let trailingUnit = right.last, !trailingUnit.isNumber, !trailingUnit.isASCII {
            return left + String(trailingUnit)
        }
        return left
    }
}
