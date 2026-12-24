import Foundation

/// Errors thrown when parsing malformed IB `ContractDetails.tradingHours` or `liquidHours` schedule strings.
public enum HoursParseError: Error, Sendable, Hashable, Codable, CustomStringConvertible {
    case unknownTimeZone(String)
    case malformedEntry(String)
    case malformedTimestamp(String)
    case endBeforeStart(start: String, end: String)

    public var description: String {
        switch self {
        case .unknownTimeZone(let raw):
            return "Unrecognized IB time zone identifier '\(raw)'."
        case .malformedEntry(let entry):
            return "Malformed IB trading-hours entry '\(entry)'."
        case .malformedTimestamp(let token):
            return "Malformed IB schedule timestamp '\(token)'."
        case .endBeforeStart(let start, let end):
            return "IB schedule interval end '\(end)' precedes start '\(start)'."
        }
    }
}

extension TradeDate {
    /// This day, or the Monday after it when it is a Saturday or a Sunday.
    var onOrAfterWeekend: TradeDate {
        switch weekday {
        case .saturday: return addingCalendarDays(2)
        case .sunday: return addingCalendarDays(1)
        default: return self
        }
    }
}

extension TradeDate.Weekday {
    /// The evenings after which no trading day follows at once.
    var isFridayOrWeekend: Bool { self == .friday || !isWeekday }
}

/// Half-open Eastern-time trading interval `[start, end)` normalized from an IB `tradingHours` or `liquidHours` range.
public struct HoursInterval: Sendable, Hashable, Codable {
    public let start: EasternWallTime
    public let end: EasternWallTime

    public init(start: EasternWallTime, end: EasternWallTime) throws(HoursParseError) {
        guard end > start else {
            throw .endBeforeStart(
                start: "\(start.calendarDate.yyyymmdd):\(start.minuteOfDay)",
                end: "\(end.calendarDate.yyyymmdd):\(end.minuteOfDay)"
            )
        }
        self.start = start
        self.end = end
    }

    public var startDate: Date { start.toDate() }
    public var endDate: Date { end.toDate() }

    /// Duration in whole minutes across Eastern wall-clock days.
    public var durationMinutes: Int {
        end.linearMinute - start.linearMinute
    }

    /// Duration in hours.
    public var durationHours: Double {
        Double(durationMinutes) / 60.0
    }

    /// Whether this interval lasts over a whole Saturday: IBKR's weekend session, Friday 8:00 PM to Sunday 9:00 PM.
    public var isWeekend: Bool {
        let day = start.calendarDate
        let isAtMidnight = start.minuteOfDay == 0 && start.second == 0
        let first = isAtMidnight ? day : day.addingCalendarDays(1)
        let saturday = first.addingCalendarDays(TradeDate.Weekday.saturday.rawValue - first.weekday.rawValue)
        return end.calendarDate > saturday
    }

    /// Trade date to which this interval belongs: one that starts at or after 8:00 PM ET belongs to the next calendar date, one of a
    /// Saturday or a Sunday to Monday.
    public var associatedTradeDate: TradeDate {
        let day: TradeDate
        if start.minuteOfDay >= TradeDate.rollMinuteET {
            day = start.calendarDate.addingCalendarDays(1)
        } else {
            day = max(start.calendarDate, end.calendarDate)
        }
        return day.onOrAfterWeekend
    }

    public func contains(_ instant: EasternWallTime) -> Bool {
        instant >= start && instant < end
    }
}

/// Detected pause or closed gap within or between `tradingHours` intervals in Eastern time.
public struct HoursGap: Sendable, Hashable, Codable {
    public let start: EasternWallTime
    public let end: EasternWallTime

    public init(start: EasternWallTime, end: EasternWallTime) {
        self.start = start
        self.end = end
    }

    public var durationMinutes: Int {
        max(0, end.linearMinute - start.linearMinute)
    }

    /// Trade date to which this pause belongs: the one that begins at `20:00`, after a Friday Monday's.
    public var associatedTradeDate: TradeDate {
        let day = start.minuteOfDay >= TradeDate.rollMinuteET ? start.calendarDate.addingCalendarDays(1) : end.calendarDate
        return day.onOrAfterWeekend
    }

    /// True when this gap is the 1-hour weeknight `20:00`–`21:00` ET pause on SMART (where IBKR's `EARLY` venue trades).
    public var isWeekdayEarlyPause: Bool {
        start.calendarDate == end.calendarDate
            && start.calendarDate.weekday.isWeekday
            && start.minuteOfDay == TradeDate.rollMinuteET
            && end.minuteOfDay == 1_260
    }

    /// True when `SMART` pauses from the last session of a week to Sunday `21:00` ET: the time of the weekend session, if there is one.
    public var isWeekendPause: Bool {
        (try? HoursInterval(start: start, end: end))?.isWeekend == true
    }

    /// True when this gap is the Early hour that `SMART` leaves out of its `tradingHours`.
    public var isEarlySessionGap: Bool { isWeekdayEarlyPause }
}

/// Parsed per-trade-date summary derived from IB `ContractDetails.tradingHours` and `liquidHours`.
public struct ParsedTradeDayHours: Sendable, Hashable, Codable {
    public let tradeDate: TradeDate
    public let isClosed: Bool
    public let isHalfDay: Bool
    public let tradingIntervals: [HoursInterval]
    public let liquidIntervals: [HoursInterval]
    public let regularOpenMinute: Int?
    public let regularCloseMinute: Int?
    public let extendedCloseMinute: Int?
    /// True when `tradingHours` itself covered the Early hour of the evening before.
    public let includesEarlyInTradingHours: Bool
    /// True when `tradingHours` began at `21:00` ET the preceding evening, as `SMART` does: what was before stands on the exchange `EARLY`.
    public let hasEarlyPauseGap: Bool
    /// True when `liquidHours` returned IB's post-23x5 full-day span (`> 12` hours, e.g. `20261213:2100-20261214:2000`) rather than regular hours alone.
    public let liquidHoursIsFullDaySpan: Bool

    public init(
        tradeDate: TradeDate,
        isClosed: Bool,
        isHalfDay: Bool,
        tradingIntervals: [HoursInterval],
        liquidIntervals: [HoursInterval],
        regularOpenMinute: Int?,
        regularCloseMinute: Int?,
        extendedCloseMinute: Int?,
        includesEarlyInTradingHours: Bool,
        hasEarlyPauseGap: Bool,
        liquidHoursIsFullDaySpan: Bool
    ) {
        self.tradeDate = tradeDate
        self.isClosed = isClosed
        self.isHalfDay = isHalfDay
        self.tradingIntervals = tradingIntervals
        self.liquidIntervals = liquidIntervals
        self.regularOpenMinute = regularOpenMinute
        self.regularCloseMinute = regularCloseMinute
        self.extendedCloseMinute = extendedCloseMinute
        self.includesEarlyInTradingHours = includesEarlyInTradingHours
        self.hasEarlyPauseGap = hasEarlyPauseGap
        self.liquidHoursIsFullDaySpan = liquidHoursIsFullDaySpan
    }

    /// True when `tradingIntervals` extend before `regularOpenMinute` or after `regularCloseMinute` on `tradeDate`.
    public var hasExtendedHours: Bool {
        guard !isClosed, !tradingIntervals.isEmpty else { return false }
        let regOpen = regularOpenMinute ?? 570
        let regClose = regularCloseMinute ?? 960
        return tradingIntervals.contains { interval in
            let startsBeforeRegular = interval.start.calendarDate < tradeDate
                || (interval.start.calendarDate == tradeDate && interval.start.minuteOfDay < regOpen)
            let endsAfterRegular = interval.end.calendarDate > tradeDate
                || (interval.end.calendarDate == tradeDate && interval.end.minuteOfDay > regClose)
            return startsBeforeRegular || endsAfterRegular
        }
    }
}

/// Complete parsed schedule from IB `ContractDetails.tradingHours` and `liquidHours`, normalized to `America/New_York`.
public struct ParsedContractHours: Sendable, Hashable, Codable {
    public let sourceTimeZoneIdentifier: String
    public let tradingIntervals: [HoursInterval]
    public let liquidIntervals: [HoursInterval]
    public let closedDates: Set<TradeDate>
    public let gaps: [HoursGap]
    public let daysByTradeDate: [TradeDate: ParsedTradeDayHours]

    public init(
        sourceTimeZoneIdentifier: String,
        tradingIntervals: [HoursInterval],
        liquidIntervals: [HoursInterval],
        closedDates: Set<TradeDate>,
        gaps: [HoursGap],
        daysByTradeDate: [TradeDate: ParsedTradeDayHours]
    ) {
        self.sourceTimeZoneIdentifier = sourceTimeZoneIdentifier
        self.tradingIntervals = tradingIntervals
        self.liquidIntervals = liquidIntervals
        self.closedDates = closedDates
        self.gaps = gaps
        self.daysByTradeDate = daysByTradeDate
    }

    /// All Early hours (`20:00–21:00` ET) that `SMART` `tradingHours` leave out.
    public var earlySessionGaps: [HoursGap] {
        gaps.filter(\.isEarlySessionGap)
    }

    /// All weekday `20:00`–`21:00` ET pause gaps found in `SMART` trading-hours spans.
    public var weekdayEarlyPauseGaps: [HoursGap] {
        gaps.filter(\.isWeekdayEarlyPause)
    }

    /// True when any non-closed trading day includes intervals outside its regular trading session.
    public var hasExtendedHours: Bool {
        daysByTradeDate.values.contains(where: \.hasExtendedHours)
    }
}

/// Parser for IB `ContractDetails.tradingHours` and `liquidHours` strings (`HOURS-SPEC.md` §1, `IB-INTERFACES.md` §5).
public enum HoursParser: Sendable {
    private static let ibTimeZoneAliases: [String: String] = [
        "US/EASTERN": "America/New_York",
        "AMERICA/NEW_YORK": "America/New_York",
        "EST": "America/New_York",
        "EDT": "America/New_York",
        "EST5EDT": "America/New_York",
        "US/CENTRAL": "America/Chicago",
        "AMERICA/CHICAGO": "America/Chicago",
        "CST": "America/Chicago",
        "CDT": "America/Chicago",
        "CST6CDT": "America/Chicago",
        "US/MOUNTAIN": "America/Denver",
        "AMERICA/DENVER": "America/Denver",
        "MST": "America/Denver",
        "MDT": "America/Denver",
        "MST7MDT": "America/Denver",
        "US/PACIFIC": "America/Los_Angeles",
        "AMERICA/LOS_ANGELES": "America/Los_Angeles",
        "PST": "America/Los_Angeles",
        "PDT": "America/Los_Angeles",
        "PST8PDT": "America/Los_Angeles",
        "GMT": "GMT",
        "UTC": "GMT",
        "ETC/GMT": "GMT",
        "ETC/UTC": "GMT"
    ]

    /// Maps an IB `ContractDetails.timeZoneId` string (e.g. `"US/Eastern"`, `"US/Central"`) to a Foundation `TimeZone`.
    public static func resolveTimeZone(_ rawTimeZoneId: String?) throws(HoursParseError) -> TimeZone {
        guard let rawTimeZoneId else {
            return TradeDate.easternTimeZone
        }
        let trimmed = rawTimeZoneId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TradeDate.easternTimeZone
        }
        // Handle IB strings with descriptive suffixes such as "US/Eastern (EST)" or first token IANA IDs.
        let upper = trimmed.uppercased()
        if let mappedId = ibTimeZoneAliases[upper], let tz = TimeZone(identifier: mappedId) {
            return tz
        }
        if let direct = TimeZone(identifier: trimmed) {
            return direct
        }
        let firstToken = trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? trimmed
        if let mappedId = ibTimeZoneAliases[firstToken.uppercased()], let tz = TimeZone(identifier: mappedId) {
            return tz
        }
        if let directToken = TimeZone(identifier: firstToken) {
            return directToken
        }
        throw .unknownTimeZone(trimmed)
    }

    /// The ranges of one hours string in New York time, as they stand there.
    static func intervals(of raw: String?, timeZoneId: String?) throws(HoursParseError) -> [HoursInterval] {
        try parseScheduleList(raw, sourceTimeZone: resolveTimeZone(timeZoneId)).intervals
    }

    /// The same hours string written in New York time. A contract keeps its hours so: whoever reads them later needs no time zone
    /// (`A75`). A string in New York time, or one that cannot be read, stays as it is; of an unknown zone no hours are known.
    public static func inNewYorkTime(_ raw: String?, timeZoneId: String?) -> String? {
        guard let zone = try? resolveTimeZone(timeZoneId) else { return nil }
        guard let raw, zone.identifier != TradeDate.easternTimeZone.identifier,
              let hours = try? parseScheduleList(raw, sourceTimeZone: zone) else { return raw }
        func text(_ time: EasternWallTime) -> String {
            let clock = time.hour * 100 + time.minute
            return time.calendarDate.yyyymmdd + ":" + String(repeating: "0", count: 4 - String(clock).count) + String(clock)
        }
        let open = hours.intervals.map { ($0.start.calendarDate, "\(text($0.start))-\(text($0.end))") }
        let closed = hours.closedDates.map { ($0, "\($0.yyyymmdd):CLOSED") }
        return (open + closed).sorted { $0.0 < $1.0 }.map(\.1).joined(separator: ";")
    }

    /// Parses IB `tradingHours` and optional `liquidHours` strings, normalizing all times into `America/New_York`.
    public static func parse(
        tradingHours: String?,
        liquidHours: String? = nil,
        timeZoneId: String? = nil
    ) throws(HoursParseError) -> ParsedContractHours {
        let sourceTimeZone = try resolveTimeZone(timeZoneId)
        let parsedTrading = try parseScheduleList(tradingHours, sourceTimeZone: sourceTimeZone)
        let parsedLiquid = try parseScheduleList(liquidHours, sourceTimeZone: sourceTimeZone)

        let explicitClosedDates = parsedTrading.closedDates.union(parsedLiquid.closedDates)
        let rawSplitLiquid = splitAtTradeDateBoundaries(mergeAdjacentOrOverlapping(parsedLiquid.intervals))
        let liquidDates = Set(rawSplitLiquid.map(\.associatedTradeDate))

        // A weekend is one session and stays whole; before a Monday without trading it belongs to the day after (`20270115:2000-20270118:2100`).
        let weekends = parsedTrading.intervals.filter(\.isWeekend)
        // A range over a holiday inside a week (`20261125:2000-20261126:2100` across `20261126:CLOSED`) is no session Keel knows:
        // its part on a trade date marked `:CLOSED` with no `liquidHours` of its own is left out.
        let rawSplitTrading = splitAtTradeDateBoundaries(mergeAdjacentOrOverlapping(parsedTrading.intervals.filter { !$0.isWeekend }))
            .filter { slice in
                !(explicitClosedDates.contains(slice.associatedTradeDate) && !liquidDates.contains(slice.associatedTradeDate))
            }

        let mergedIntervals = (mergeAdjacentOrOverlapping(rawSplitTrading) + weekends).sorted { $0.start < $1.start }
        let mergedLiquid = mergeAdjacentOrOverlapping(rawSplitLiquid)

        var gapSet: Set<HoursGap> = []
        if let first = mergedIntervals.first, first.start.minuteOfDay == 1_260 {
            let eveDay = first.start.calendarDate
            if !eveDay.weekday.isFridayOrWeekend {
                let earlyStart = EasternWallTime(calendarDate: eveDay, minuteOfDay: TradeDate.rollMinuteET)
                gapSet.insert(HoursGap(start: earlyStart, end: first.start))
            }
        }
        if mergedIntervals.count >= 2 {
            for idx in 1..<mergedIntervals.count {
                let prevEnd = mergedIntervals[idx - 1].end
                let nextStart = mergedIntervals[idx].start
                guard nextStart > prevEnd else { continue }
                let eveDay = nextStart.calendarDate
                if nextStart.minuteOfDay == 1_260 && !eveDay.weekday.isFridayOrWeekend {
                    let earlyStart = EasternWallTime(calendarDate: eveDay, minuteOfDay: TradeDate.rollMinuteET)
                    if prevEnd < earlyStart {
                        gapSet.insert(HoursGap(start: prevEnd, end: earlyStart))
                        gapSet.insert(HoursGap(start: earlyStart, end: nextStart))
                        continue
                    }
                }
                gapSet.insert(HoursGap(start: prevEnd, end: nextStart))
            }
        }
        let gaps = gapSet.sorted { lhs, rhs in
            if lhs.start != rhs.start {
                return lhs.start < rhs.start
            }
            return lhs.end < rhs.end
        }

        let perDayTradingIntervals = splitAtTradeDateBoundaries(mergedIntervals.filter { !$0.isWeekend })
        let perDayLiquidIntervals = splitAtTradeDateBoundaries(mergedLiquid)

        var tradingByDay: [TradeDate: [HoursInterval]] = [:]
        for interval in perDayTradingIntervals {
            tradingByDay[interval.associatedTradeDate, default: []].append(interval)
        }

        for weekend in weekends {
            var date = weekend.associatedTradeDate
            while explicitClosedDates.contains(date), !liquidDates.contains(date) {
                date = date.addingCalendarDays(1).onOrAfterWeekend
            }
            tradingByDay[date, default: []].insert(weekend, at: 0)
        }

        var liquidByDay: [TradeDate: [HoursInterval]] = [:]
        for interval in perDayLiquidIntervals {
            liquidByDay[interval.associatedTradeDate, default: []].append(interval)
        }

        // Note: In post-23x5 schedules, an entry like `20261126:CLOSED;20261126:2100-20261127:1700` marks
        // calendar date 2026-11-26 (Thanksgiving) CLOSED, while the 21:00 range belongs to Friday 2026-11-27.
        var allClosedDates = explicitClosedDates
        for activeTradeDate in tradingByDay.keys {
            allClosedDates.remove(activeTradeDate)
        }
        for activeLiquidDate in liquidByDay.keys {
            allClosedDates.remove(activeLiquidDate)
        }

        // Precompute non-anomalous standard-day regular open & close across `liquidByDay` so a trailing
        // full-span `liquidHours` entry (`2100-2000` or `0730-0925;0930-1615`) inherits the contract's own
        // regular close (e.g. `960` for `AAPL`, `975` for `SPY`/`QQQ`).
        var standardLiquidOpens: Set<Int> = []
        var standardLiquidCloses: Set<Int> = []
        for (date, intervals) in liquidByDay where !intervals.isEmpty {
            let isPureDaytime = intervals.allSatisfy { interval in
                interval.start.calendarDate == date
                    && interval.end.calendarDate == date
                    && interval.start.minuteOfDay >= 480
                    && interval.end.minuteOfDay <= 1_020
            }
            if isPureDaytime,
               let first = intervals.first,
               let last = intervals.last,
               last.end.minuteOfDay > 810 {
                standardLiquidOpens.insert(first.start.minuteOfDay)
                standardLiquidCloses.insert(last.end.minuteOfDay)
            }
        }
        let contractStandardRegularOpen: Int? = (standardLiquidOpens.count == 1) ? standardLiquidOpens.first : nil
        let contractStandardRegularClose: Int? = (standardLiquidCloses.count == 1) ? standardLiquidCloses.first : nil

        var allDates = Set(tradingByDay.keys)
            .union(liquidByDay.keys)
            .union(allClosedDates)
        // Ensure dates touched by gaps are represented when flanked by parsed intervals.
        for gap in gaps where gap.isWeekdayEarlyPause {
            allDates.insert(gap.end.calendarDate.addingCalendarDays(1))
        }

        var daysByTradeDate: [TradeDate: ParsedTradeDayHours] = [:]
        for date in allDates.sorted() {
            let dayTrading = tradingByDay[date] ?? []
            let dayLiquid = liquidByDay[date] ?? []

            if dayTrading.isEmpty && dayLiquid.isEmpty {
                if allClosedDates.contains(date) {
                    daysByTradeDate[date] = ParsedTradeDayHours(
                        tradeDate: date,
                        isClosed: true,
                        isHalfDay: false,
                        tradingIntervals: [],
                        liquidIntervals: [],
                        regularOpenMinute: nil,
                        regularCloseMinute: nil,
                        extendedCloseMinute: nil,
                        includesEarlyInTradingHours: false,
                        hasEarlyPauseGap: false,
                        liquidHoursIsFullDaySpan: false
                    )
                }
                continue
            }

            let effectiveTrading = dayTrading.isEmpty ? dayLiquid : dayTrading
            let (includesEarly, hasEarlyGap) = earlySession(before: date, in: effectiveTrading)

            // Extended/day close on `date` itself (`<= 1200` on `date`).
            let sameDayEnds = effectiveTrading
                .filter { $0.end.calendarDate == date }
                .map(\.end.minuteOfDay)
            let extendedClose = sameDayEnds.max()

            // Determine regular open & close:
            // Per HOURS-SPEC §1 & GATEWAY-FACTS §Hours, the last listed day of `liquidHours` may repeat the whole
            // trading span (`2100-2000` for stocks or `0730-0925;0930-1615` for extended options). Treat `dayLiquid`
            // as regular hours strictly when ALL of its intervals lie within daytime regular bounds (`08:00`–`17:00` ET).
            let isPureDaytimeLiquid = !dayLiquid.isEmpty && dayLiquid.allSatisfy { interval in
                interval.start.calendarDate == date
                    && interval.end.calendarDate == date
                    && interval.start.minuteOfDay >= 480
                    && interval.end.minuteOfDay <= 1_020
            }
            let daytimeLiquid = isPureDaytimeLiquid ? dayLiquid : []
            let liquidAnomaly = !dayLiquid.isEmpty && daytimeLiquid.isEmpty

            let regularOpen: Int?
            let regularClose: Int?
            if let firstRegular = daytimeLiquid.first, let lastRegular = daytimeLiquid.last {
                regularOpen = firstRegular.start.calendarDate == date ? firstRegular.start.minuteOfDay : 570
                regularClose = lastRegular.end.minuteOfDay
            } else if effectiveTrading.allSatisfy({ $0.durationMinutes <= 720 && $0.start.calendarDate == date && $0.start.minuteOfDay >= 540 }) {
                // Regular-hours-only contract (such as an option or index without separate liquidHours).
                regularOpen = effectiveTrading.first?.start.minuteOfDay
                regularClose = effectiveTrading.last?.end.minuteOfDay
            } else if let extendedClose {
                regularOpen = contractStandardRegularOpen ?? 570
                let hasSameDayPreOpen = effectiveTrading.contains {
                    $0.start.calendarDate == date && $0.start.minuteOfDay < 540
                }
                if extendedClose <= 780 {
                    regularClose = extendedClose
                } else if extendedClose == 795 && hasSameDayPreOpen {
                    // 1:15 PM ET extended option close on a half day corresponds to 1:00 PM ET (780) regular close.
                    regularClose = 780
                } else if extendedClose == 1_020 {
                    // 5:00 PM ET extended close on a US half day corresponds to 1:00 PM ET (780) regular close.
                    regularClose = 780
                } else {
                    regularClose = min(contractStandardRegularClose ?? 960, extendedClose)
                }
            } else {
                regularOpen = nil
                regularClose = nil
            }

            let isHalfDay: Bool
            if let regularClose {
                isHalfDay = regularClose <= 810
            } else if let extendedClose {
                isHalfDay = extendedClose <= 1_020
            } else {
                isHalfDay = false
            }

            daysByTradeDate[date] = ParsedTradeDayHours(
                tradeDate: date,
                isClosed: false,
                isHalfDay: isHalfDay,
                tradingIntervals: effectiveTrading,
                liquidIntervals: dayLiquid,
                regularOpenMinute: regularOpen,
                regularCloseMinute: regularClose,
                extendedCloseMinute: extendedClose ?? regularClose,
                includesEarlyInTradingHours: includesEarly,
                hasEarlyPauseGap: hasEarlyGap,
                liquidHoursIsFullDaySpan: liquidAnomaly
            )
        }

        return ParsedContractHours(
            sourceTimeZoneIdentifier: sourceTimeZone.identifier,
            tradingIntervals: mergedIntervals,
            liquidIntervals: mergedLiquid,
            closedDates: allClosedDates,
            gaps: gaps,
            daysByTradeDate: daysByTradeDate
        )
    }

    // MARK: - Internal Token Parsers

    /// Whether the trading hours of `date` cover the Early session of the evening before, or begin at `21:00` and leave it out.
    internal static func earlySession(before date: TradeDate, in tradingIntervals: [HoursInterval]) -> (isIncluded: Bool, isLeftOut: Bool) {
        let previousEvening = date.addingCalendarDays(-1)
        let earlyStart = EasternWallTime(
            calendarDate: previousEvening,
            minuteOfDay: TradeDate.rollMinuteET
        )
        let ofEvening = tradingIntervals.filter { $0.start.calendarDate == previousEvening }
        let isIncluded = ofEvening.contains { $0.start <= earlyStart && $0.end > earlyStart }
        return (isIncluded, !isIncluded && ofEvening.contains { $0.start.minuteOfDay == 1_260 })
    }

    private static func parseScheduleList(
        _ raw: String?,
        sourceTimeZone: TimeZone
    ) throws(HoursParseError) -> (intervals: [HoursInterval], closedDates: Set<TradeDate>) {
        guard let raw else {
            return ([], [])
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ([], [])
        }

        var intervals: [HoursInterval] = []
        var closedDates: Set<TradeDate> = []

        let dayEntries = trimmed.split(separator: ";", omittingEmptySubsequences: true)
        for entrySub in dayEntries {
            let entry = entrySub.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entry.isEmpty else { continue }

            // Check `YYYYMMDD:CLOSED` or bare `CLOSED`
            if entry.uppercased() == "CLOSED" {
                continue
            }
            if let colonIdx = entry.firstIndex(of: ":") {
                let prefix = String(entry[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let suffix = String(entry[entry.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if suffix.uppercased() == "CLOSED" {
                    guard let closedDate = TradeDate(yyyymmdd: prefix) else {
                        throw .malformedEntry(entry)
                    }
                    closedDates.insert(closedDate)
                    continue
                }
            }

            // Comma-separated ranges within one semicolon entry.
            // Pre-969 IB strings may write `20261204:0400-0930,0930-1600`, inheriting the leading `YYYYMMDD`.
            var inheritedDatePrefix: String?
            let rangeTokens = entry.split(separator: ",", omittingEmptySubsequences: true)
            guard !rangeTokens.isEmpty else { continue }

            for rangeSub in rangeTokens {
                let rangeToken = rangeSub.trimmingCharacters(in: .whitespacesAndNewlines)
                let dashParts = rangeToken.split(separator: "-", omittingEmptySubsequences: false).map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                guard dashParts.count == 2, !dashParts[0].isEmpty, !dashParts[1].isEmpty else {
                    throw .malformedEntry(entry)
                }

                let startSpec = try resolveDateAndHHMM(dashParts[0], fallbackDateToken: inheritedDatePrefix)
                let endSpec = try resolveDateAndHHMM(dashParts[1], fallbackDateToken: startSpec.dateToken)

                let startSource = try parseSourceWallTime(dateToken: startSpec.dateToken, hhmm: startSpec.hhmm)
                var endSource = try parseSourceWallTime(dateToken: endSpec.dateToken, hhmm: endSpec.hhmm)
                // Pre-969 cross-midnight shorthand `20261207:2100-2000` without an explicit end date:
                if !dashParts[1].contains(":"), endSource <= startSource {
                    endSource = EasternWallTime(
                        calendarDate: endSource.calendarDate.addingCalendarDays(1),
                        minuteOfDay: endSource.minuteOfDay,
                        second: endSource.second
                    )
                }
                inheritedDatePrefix = endSource.calendarDate.yyyymmdd

                let startEastern = try convertSourceWallTimeToEastern(
                    startSource,
                    rawToken: "\(startSpec.dateToken):\(startSpec.hhmm)",
                    sourceTimeZone: sourceTimeZone
                )
                let endEastern = try convertSourceWallTimeToEastern(
                    endSource,
                    rawToken: "\(endSpec.dateToken):\(endSpec.hhmm)",
                    sourceTimeZone: sourceTimeZone
                )

                guard endEastern > startEastern else {
                    throw .endBeforeStart(
                        start: "\(startEastern.calendarDate.yyyymmdd):\(startEastern.minuteOfDay)",
                        end: "\(endEastern.calendarDate.yyyymmdd):\(endEastern.minuteOfDay)"
                    )
                }
                intervals.append(try HoursInterval(start: startEastern, end: endEastern))
            }
        }

        intervals.sort { lhs, rhs in
            if lhs.start != rhs.start {
                return lhs.start < rhs.start
            }
            return lhs.end < rhs.end
        }
        return (intervals, closedDates)
    }

    private static func resolveDateAndHHMM(
        _ token: String,
        fallbackDateToken: String?
    ) throws(HoursParseError) -> (dateToken: String, hhmm: String) {
        if let colonIndex = token.firstIndex(of: ":") {
            let datePart = String(token[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let timePart = String(token[token.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
            guard datePart.count == 8, timePart.count == 4 else {
                throw .malformedTimestamp(token)
            }
            return (datePart, timePart)
        }
        if token.count == 4, let fallbackDateToken {
            return (fallbackDateToken, token)
        }
        throw .malformedTimestamp(token)
    }

    private static func parseSourceWallTime(
        dateToken: String,
        hhmm: String
    ) throws(HoursParseError) -> EasternWallTime {
        guard let sourceDate = TradeDate(yyyymmdd: dateToken),
              hhmm.count == 4,
              hhmm.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }),
              let hour = Int(hhmm.prefix(2)),
              let minute = Int(hhmm.suffix(2)),
              (0...24).contains(hour),
              (0...59).contains(minute),
              !(hour == 24 && minute > 0) else {
            throw .malformedTimestamp("\(dateToken):\(hhmm)")
        }
        return EasternWallTime(calendarDate: sourceDate, minuteOfDay: hour * 60 + minute)
    }

    internal static func convertSourceWallTimeToEastern(
        _ normalizedSource: EasternWallTime,
        rawToken: String,
        sourceTimeZone: TimeZone
    ) throws(HoursParseError) -> EasternWallTime {
        if sourceTimeZone.identifier == TradeDate.easternTimeZone.identifier {
            return normalizedSource
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = sourceTimeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")

        var components = DateComponents()
        components.timeZone = sourceTimeZone
        components.year = normalizedSource.calendarDate.year
        components.month = normalizedSource.calendarDate.month
        components.day = normalizedSource.calendarDate.day
        components.hour = normalizedSource.hour
        components.minute = normalizedSource.minute
        components.second = 0

        guard let instant = calendar.date(from: components) else {
            throw .malformedTimestamp(rawToken)
        }
        return EasternWallTime(date: instant)
    }

    private static func splitAtTradeDateBoundaries(_ intervals: [HoursInterval]) -> [HoursInterval] {
        var result: [HoursInterval] = []
        for interval in intervals {
            var cursor = interval.start
            var day = interval.start.calendarDate
            while day <= interval.end.calendarDate {
                // No trade date ends on a Saturday or a Sunday.
                let boundary = EasternWallTime(calendarDate: day, minuteOfDay: TradeDate.rollMinuteET)
                if day.weekday.isWeekday && boundary > cursor && boundary < interval.end {
                    if let slice = try? HoursInterval(start: cursor, end: boundary) {
                        result.append(slice)
                    }
                    cursor = boundary
                }
                day = day.addingCalendarDays(1)
            }
            if cursor < interval.end, let tail = try? HoursInterval(start: cursor, end: interval.end) {
                result.append(tail)
            }
        }
        return result
    }

    private static func mergeAdjacentOrOverlapping(_ sortedIntervals: [HoursInterval]) -> [HoursInterval] {
        guard var current = sortedIntervals.first else { return [] }
        var result: [HoursInterval] = []
        for next in sortedIntervals.dropFirst() {
            if next.start <= current.end {
                let maxEnd = max(current.end, next.end)
                if let merged = try? HoursInterval(start: current.start, end: maxEnd) {
                    current = merged
                }
            } else {
                result.append(current)
                current = next
            }
        }
        result.append(current)
        return result
    }
}
