import Foundation
import KeelDomain
import Synchronization

/// Which hours an instrument has, in the groups a real Gateway showed (`GATEWAY-FACTS.md`, "Hours").
public enum WireHours: String, Sendable, Hashable, CaseIterable {
    /// Stocks and ETFs: 9:00 PM of the evening before to 8:00 PM, and the Early hour on its own venue.
    case stock
    /// 7:30 to 9:25 AM and 9:30 AM to 4:15 PM, regular until 4:00 PM (options on AAPL, NVDA, TSLA …).
    case optionLong
    /// The same, regular until 4:15 PM (options on SPY, QQQ, IWM, GLD).
    case optionLongFund
    /// 9:30 AM to 4:15 PM, all of it regular (options on DIA, TLT …).
    case optionFund
    /// 9:30 AM to 4:00 PM (all other options).
    case optionShort
    /// An index of Cboe with regular hours only, in Chicago time.
    case index
    /// An index of Cboe with overnight/pre-market and after-hours calculation (VIX: 2:15–8:15 AM & 8:30 AM–3:15 PM CT).
    case indexExtended

    var zone: String { (self == .index || self == .indexExtended) ? "US/Central" : "US/Eastern" }

    /// Spans of one normal day in minutes of the day, New York time, without the evening before.
    var spans: [ClosedRange<Int>] {
        switch self {
        case .stock: [240...1_200]
        case .optionLong, .optionLongFund: [450...565, 570...975]
        case .optionFund: [570...975]
        case .optionShort, .index: [570...960]
        case .indexExtended: [195...555, 570...975]
        }
    }

    var regular: ClosedRange<Int> {
        self == .optionLongFund || self == .optionFund ? 570...975 : 570...960
    }
}

/// The trading days a scenario knows, and the hour strings a Gateway writes from them.
public struct WireCalendar: Sendable, Hashable {
    /// Holidays on weekdays.
    public var holidays: Set<TradeDate>
    /// Days on which the regular session ends at 1:00 PM and the last one at 5:00 PM.
    public var halfDays: Set<TradeDate>
    /// The first trade date with the day of 23 hours. Before it a day begins at 4:00 AM. The real one began on Dec 7 2026.
    public var longDaysFrom: TradeDate
    /// The first Friday on whose evening a weekend session began; `nil` for a Gateway from before the upgrade of Dec 22 2026.
    public var weekendsFrom: TradeDate?

    public init(holidays: Set<TradeDate>, halfDays: Set<TradeDate>, longDaysFrom: TradeDate, weekendsFrom: TradeDate? = nil) {
        self.weekendsFrom = weekendsFrom
        self.holidays = holidays
        self.halfDays = halfDays
        self.longDaysFrom = longDaysFrom
    }

    /// Good Friday is the one holiday that follows no simple rule.
    private static let goodFridays = [
        20000421, 20010413, 20020329, 20030418, 20040409, 20050325, 20060414, 20070406, 20080321, 20090410, 20100402, 20110422, 20120406,
        20130329, 20140418, 20150403, 20160325, 20170414, 20180330, 20190419, 20200410, 20210402, 20220415, 20230407, 20240329, 20250418,
        20260403, 20270326, 20280414, 20290330, 20300419
    ].compactMap { TradeDate(yyyymmdd: String($0)) }

    /// The holidays and half days of the exchanges in New York by their rules, from 2000 to 2030.
    public static func usEquities(longDaysFrom: TradeDate) -> WireCalendar {
        var calendar = WireCalendar(holidays: Set(goodFridays), halfDays: [], longDaysFrom: longDaysFrom)
        for year in 2000...2030 {
            func date(_ month: Int, _ day: Int) -> TradeDate { TradeDate(year: year, month: month, day: day) }
            func first(_ weekday: TradeDate.Weekday, from day: TradeDate) -> TradeDate {
                var day = day
                while day.weekday != weekday { day = day.addingCalendarDays(1) }
                return day
            }
            /// A holiday on a Saturday is kept on the Friday before, one on a Sunday on the Monday after.
            func kept(_ day: TradeDate) -> TradeDate {
                switch day.weekday {
                case .saturday: day.addingCalendarDays(-1)
                case .sunday: day.addingCalendarDays(1)
                default: day
                }
            }
            let (independence, thanksgiving, christmas) = (date(7, 4), first(.thursday, from: date(11, 22)), date(12, 25))
            calendar.holidays.formUnion([
                first(.monday, from: date(1, 15)), first(.monday, from: date(2, 15)), first(.monday, from: date(5, 25)), kept(independence),
                first(.monday, from: date(9, 1)), thanksgiving, kept(christmas)
            ])
            // A New Year's Day on a Saturday is not kept at all.
            if date(1, 1).weekday != .saturday { calendar.holidays.insert(kept(date(1, 1))) }
            if year >= 2022 { calendar.holidays.insert(kept(date(6, 19))) }
            calendar.halfDays.insert(thanksgiving.addingCalendarDays(1))
            // The day before, when both it and the holiday are weekdays.
            for holiday in [independence, christmas] where ![.saturday, .sunday, .monday].contains(holiday.weekday) {
                calendar.halfDays.insert(holiday.addingCalendarDays(-1))
            }
        }
        return calendar
    }

    public func isTradingDay(_ day: TradeDate) -> Bool {
        !day.weekday.isWeekend && !holidays.contains(day)
    }

    /// The trade date an instant belongs to: from 8:00 PM on it is the next trading day.
    public func tradeDate(at instant: Date) -> TradeDate {
        let wall = EasternWallTime(date: instant)
        var day = wall.minuteOfDay >= 1_200 ? wall.calendarDate.addingCalendarDays(1) : wall.calendarDate
        while !isTradingDay(day) { day = day.addingCalendarDays(1) }
        return day
    }

    public func tradingDay(before day: TradeDate) -> TradeDate {
        var candidate = day.addingCalendarDays(-1)
        while !isTradingDay(candidate) { candidate = candidate.addingCalendarDays(-1) }
        return candidate
    }

    /// The last `count` trading days up to and with `day`, oldest first.
    public func tradingDays(_ count: Int, upTo day: TradeDate) -> [TradeDate] {
        var result: [TradeDate] = []
        var candidate = day
        while result.count < count {
            if isTradingDay(candidate) { result.append(candidate) }
            candidate = candidate.addingCalendarDays(-1)
        }
        return result.reversed()
    }

    // MARK: - Spans of a day

    /// The end of the last session and of the regular one, shortened on a half day.
    private func shortened(_ span: ClosedRange<Int>, on day: TradeDate) -> ClosedRange<Int> {
        guard halfDays.contains(day) else { return span }
        let end = switch span.upperBound {
        case 1_200: 1_020
        case 975: 795
        case 960: 780
        default: span.upperBound
        }
        return min(span.lowerBound, end)...end
    }

    /// The Friday on whose evening the weekend before a Monday began.
    private func weekendStart(before day: TradeDate) -> TradeDate? {
        guard let first = weekendsFrom, day.weekday == .monday else { return nil }
        let friday = day.addingCalendarDays(-3)
        return friday >= first ? friday : nil
    }

    /// Start and end of everything traded on `day` at the venue. `EARLY` and `OVERNIGHT` are names of the hour before 9:00 PM.
    public func sessions(of hours: WireHours, on day: TradeDate, venue: String = "SMART", regularOnly: Bool = false) -> [DateInterval] {
        guard isTradingDay(day) else { return [] }
        if hours == .stock, venue == "EARLY" || venue == "OVERNIGHT" {
            guard day >= longDaysFrom, !regularOnly else { return [] }
            let evening = day.addingCalendarDays(-1)
            let start = weekendStart(before: day) ?? evening
            return [DateInterval(start: start.easternDate(minuteOfDay: 1_200), end: evening.easternDate(minuteOfDay: 1_260))]
        }
        if regularOnly {
            var regular = shortened(hours.regular, on: day)
            // Options on funds trade until 4:15 PM; on a half day their regular session ends at 1:00 PM like all others.
            if halfDays.contains(day), hours == .optionLongFund { regular = 570...780 }
            return [interval(regular, on: day)]
        }
        if hours == .stock, day >= longDaysFrom {
            let end = halfDays.contains(day) ? 1_020 : 1_200
            return [DateInterval(
                start: day.addingCalendarDays(-1).easternDate(minuteOfDay: 1_260), end: day.easternDate(minuteOfDay: end)
            )]
        }
        return hours.spans.map { interval(shortened($0, on: day), on: day) }
    }

    private func interval(_ span: ClosedRange<Int>, on day: TradeDate) -> DateInterval {
        DateInterval(start: day.easternDate(minuteOfDay: span.lowerBound), end: day.easternDate(minuteOfDay: span.upperBound))
    }

    /// Whether the instrument trades at this moment at the venue.
    public func isOpen(_ hours: WireHours, at instant: Date, venue: String = "SMART", regularOnly: Bool = false) -> Bool {
        let day = tradeDate(at: instant)
        return sessions(of: hours, on: day, venue: venue, regularOnly: regularOnly).contains { $0.start <= instant && instant < $0.end }
    }

    /// The moment itself while the instrument trades, else the end of its last session: its quote stands still from there on.
    func lastOpen(_ hours: WireHours, at instant: Date) -> Date {
        if isOpen(hours, at: instant) { return instant }
        var day = tradeDate(at: instant)
        for _ in 0..<10 {
            if let end = sessions(of: hours, on: day).map(\.end).last(where: { $0 <= instant }) { return end }
            day = tradingDay(before: day)
        }
        return instant
    }

    /// The moment itself while the instrument is traded anywhere, its Early hour and the weekend among them, else the end of its last session.
    func lastTraded(_ hours: WireHours, isTradedEarly: Bool, at instant: Date) -> Date {
        if isTradedEarly, isOpen(hours, at: instant, venue: "EARLY") { return instant }
        return lastOpen(hours, at: instant)
    }

    // MARK: - Hour strings

    /// `tradingHours` as a Gateway writes them for a request at `instant`.
    ///
    /// Stocks: one entry for each of the next seven days, a closed day as `CLOSED`, but not a Sunday on whose evening the next
    /// trading day begins. Options and indices: the trading days up to the next holiday; whether a real list goes on behind the
    /// holiday is not recorded.
    public func tradingHours(_ hours: WireHours, at instant: Date, venue: String = "SMART") -> String {
        guard hours == .stock else {
            return listedDays(from: instant).flatMap { day in
                sessions(of: hours, on: day).map { entry($0, zone: hours.zone) }
            }.joined(separator: ";")
        }
        let isEarly = venue == "EARLY" || venue == "OVERNIGHT"
        return stockDays(from: instant).compactMap { day -> String? in
            // Since the upgrade the exchange `EARLY` has no rows for closed days.
            guard isTradingDay(day) else { return isEarly && weekendsFrom != nil ? nil : "\(day.yyyymmdd):CLOSED" }
            guard isEarly else { return sessions(of: .stock, on: day).first.map { entry($0, zone: hours.zone) } }
            // A Monday's Early hour is written as one long span from Friday 8:00 PM on.
            let evening = day.addingCalendarDays(-1)
            let start = day.weekday == .monday ? day.addingCalendarDays(-3) : evening
            return "\(start.yyyymmdd):2000-\(evening.yyyymmdd):2100"
        }.joined(separator: ";")
    }

    /// `liquidHours`: the regular session, but the last listed day of a stock repeats its whole trading span.
    public func liquidHours(_ hours: WireHours, at instant: Date, venue: String = "SMART") -> String {
        guard hours == .stock else {
            return listedDays(from: instant).flatMap { day in
                sessions(of: hours, on: day, regularOnly: true).map { entry($0, zone: hours.zone) }
            }.joined(separator: ";")
        }
        if venue == "EARLY" || venue == "OVERNIGHT" { return tradingHours(hours, at: instant, venue: venue) }
        let days = stockDays(from: instant)
        return days.compactMap { day -> String? in
            guard isTradingDay(day) else { return "\(day.yyyymmdd):CLOSED" }
            return sessions(of: .stock, on: day, regularOnly: day != days.last).first.map { entry($0, zone: hours.zone) }
        }.joined(separator: ";")
    }

    private func stockDays(from instant: Date) -> [TradeDate] {
        let first = tradeDate(at: instant)
        return (0..<7).map { first.addingCalendarDays($0) }.filter { day in
            !(day.weekday == .sunday && isTradingDay(day.addingCalendarDays(1)))
        }
    }

    private func listedDays(from instant: Date) -> [TradeDate] {
        var day = tradeDate(at: instant)
        var result: [TradeDate] = []
        for _ in 0..<7 where !holidays.contains(day) {
            if isTradingDay(day) { result.append(day) }
            day = day.addingCalendarDays(1)
        }
        return result
    }

    private func entry(_ span: DateInterval, zone: String) -> String {
        "\(WireTime.compact(span.start, zone: zone))-\(WireTime.compact(span.end, zone: zone))"
    }
}

/// How a Gateway writes and reads moments.
public enum WireTime {
    /// `20261222:0930`
    static func compact(_ date: Date, zone: String) -> String {
        text(date, "yyyyMMdd:HHmm", zone)
    }

    /// `20261222 09:30:11 US/Eastern`
    public static func stamp(_ date: Date, zone: String = "US/Eastern") -> String {
        "\(text(date, "yyyyMMdd HH:mm:ss", zone)) \(zone)"
    }

    /// `20261222-14:30:11`, always UTC
    public static func utcStamp(_ date: Date) -> String {
        text(date, "yyyyMMdd-HH:mm:ss", "GMT")
    }

    /// One formatter for each format and zone: an answer with five thousand bars must not make five thousand of them.
    private static let formatters = Mutex<[String: DateFormatter]>([:])

    static func text(_ date: Date, _ format: String, _ zone: String) -> String {
        formatters.withLock { all in
            let key = "\(format) \(zone)"
            if let known = all[key] { return known.string(from: date) }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = TimeZone(identifier: zone) ?? .gmt
            formatter.dateFormat = format
            all[key] = formatter
            return formatter.string(from: date)
        }
    }

    /// Reads the two forms a request may use: with the name of a zone, or with a dash in UTC. `nil` when neither fits;
    /// a time without a zone is one of those (a real Gateway warns about it with 2174).
    public static func date(from text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        let words = text.split(separator: " ").map(String.init)
        if words.count == 3, let zone = TimeZone(identifier: words[2]) {
            formatter.timeZone = zone
            formatter.dateFormat = "yyyyMMdd HH:mm:ss"
            return formatter.date(from: "\(words[0]) \(words[1])")
        }
        // The formatter would take a blank for the dash as well.
        guard words.count == 1, text.dropFirst(8).first == "-" else { return nil }
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyyMMdd-HH:mm:ss"
        return formatter.date(from: text)
    }
}
