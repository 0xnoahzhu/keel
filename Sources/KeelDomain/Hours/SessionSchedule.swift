import Foundation
import Synchronization

/// Market session classification across a 24-hour US equity trade date (`HOURS-SPEC.md` §1).
public enum SessionKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// IBKR's weekend session on one venue: Friday `8:00 PM` to Sunday `9:00 PM` ET, all of it Monday's trade date.
    case weekend = "weekend"
    /// IBKR's Early session on alternative venues (`IBEOS`) while exchanges pause: `8:00 PM` to `9:00 PM` ET, Monday to Thursday.
    case early = "early"
    /// Exchanges' overnight session: `9:00 PM` to `4:00 AM` ET (no 3:50 AM break).
    case overnight = "overnight"
    /// Pre-market session: `4:00 AM` to `9:30 AM` ET.
    case pre = "pre"
    /// Regular session: `9:30 AM` to `4:00 PM` ET (`1:00 PM` ET on a half day; `4:15 PM` ET for certain ETF options).
    case regular = "regular"
    /// After-hours session: `4:00 PM` to `8:00 PM` ET (`1:00 PM` to `5:00 PM` ET on a half day).
    case after = "after"
    /// Closed market: holidays, the evening of a half day, and a weekend or an Early hour that the hours do not name.
    case closed = "closed"

    /// Descriptive alias for `.pre`.
    public static let preMarket: SessionKind = .pre
    /// Descriptive alias for `.after`.
    public static let afterHours: SessionKind = .after

    /// The active sessions of a US stock/ETF trade date in chronological order; a Monday begins with the weekend, the other days with Early.
    public static let orderedTradingSessions: [SessionKind] = [
        .weekend, .early, .overnight, .pre, .regular, .after
    ]

    /// Human-readable session name (`HOURS-SPEC.md` §1).
    public var label: String {
        switch self {
        case .weekend: return "Weekend"
        case .early: return "Early"
        case .overnight: return "Overnight"
        case .pre: return "Pre-market"
        case .regular: return "Regular"
        case .after: return "After-hours"
        case .closed: return "Closed"
        }
    }

    public var isOpen: Bool {
        self != .closed
    }

    /// True when the market is open outside regular trading hours (`weekend`, `early`, `overnight`, `pre`, or `after`).
    public var isExtendedSession: Bool {
        switch self {
        case .weekend, .early, .overnight, .pre, .after:
            return true
        case .regular, .closed:
            return false
        }
    }

    /// Standard weekday start minute in Eastern time (`nil` for `.closed`).
    public var standardStartMinuteET: Int? {
        switch self {
        case .early, .weekend: return 1_200
        case .overnight: return 1_260
        case .pre: return 240
        case .regular: return 570
        case .after: return 960
        case .closed: return nil
        }
    }

    /// Standard weekday end minute in Eastern time (`nil` for `.closed`).
    public var standardEndMinuteET: Int? {
        switch self {
        case .early, .weekend: return 1_260
        case .overnight: return 240
        case .pre: return 570
        case .regular: return 960
        case .after: return 1_200
        case .closed: return nil
        }
    }
}

/// The trading hours of a stock or ETF order (`HOURS-SPEC.md` §2). `allCases` are the three that IBKR offers, in their order.
public enum TradingHoursChoice: String, CaseIterable, Sendable, Hashable, Codable {
    case regular = "regular"
    case extended = "extended"
    /// 24/7: day and night, weekends too.
    case always = "always"
    /// The Early hour and the weekend alone: an order that another program sent to the exchange `EARLY`. No menu offers it.
    case earlyVenueOnly = "earlyVenueOnly"

    public static let allCases: [TradingHoursChoice] = [.regular, .extended, .always]

    /// Choices permitted in `Settings › Trading › Default trading hours`: 24/7 is chosen on each order.
    public static let allowedDefaultChoices: [TradingHoursChoice] = [.regular, .extended]

    /// Exact UI label (`HOURS-SPEC.md` §2).
    public var label: String {
        switch self {
        case .regular: return "Regular hours"
        case .extended: return "Extended hours"
        case .always: return "24/7"
        case .earlyVenueOnly: return "Early hour and weekend only"
        }
    }

    /// Exact hint line (`HOURS-SPEC.md` §2).
    public var hint: String {
        switch self {
        case .regular:
            return "Regular hours only, 9:30 AM to 4:00 PM ET."
        case .extended:
            return "Outside regular hours too: Sunday 9:00 PM to Friday 8:00 PM ET, with a pause from 8:00 to 9:00 PM."
        case .always:
            return "Day and night, weekends too. Limit orders only. At the weekend IBKR sends them to one venue, where few trade."
        case .earlyVenueOnly:
            return "Another program sent this order to IBKR’s Early venue alone."
        }
    }

    /// Sessions of a trade date covered by this choice, in chronological order.
    public var coveredSessions: [SessionKind] {
        SessionKind.orderedTradingSessions.filter(covers)
    }

    public func covers(_ session: SessionKind) -> Bool {
        switch self {
        case .regular:
            return session == .regular
        case .extended:
            return session == .overnight || session == .pre || session == .regular || session == .after
        case .always:
            return session != .closed
        case .earlyVenueOnly:
            return session == .early || session == .weekend
        }
    }

    /// IB `Contract.exchange` destination for orders placed with this choice.
    public var ibExchange: String {
        self == .earlyVenueOnly ? "EARLY" : "SMART"
    }

    /// IB `Order.outsideRth` flag value (`true` for `.extended`, `false` otherwise).
    public var outsideRth: Bool {
        self == .extended
    }

    /// IB `Order.includeEarly` flag value (`true` for `.always`, `false` otherwise).
    public var includeEarly: Bool {
        self == .always
    }

    /// True where the order reaches the hours that IBKR fills itself: it takes limit orders only, with DAY or GTC.
    public var reachesEarlyVenue: Bool {
        self == .always || self == .earlyVenueOnly
    }

    /// Minimum IB server version required (`228` for `includeEarly`; `nil` otherwise).
    public var minimumServerVersion: Int? {
        reachesEarlyVenue ? HoursSentences.aroundTheClockServerVersion : nil
    }

    /// Whether this choice may be selected as the user's default trading hours in Settings.
    public var canBeDefault: Bool {
        self == .regular || self == .extended
    }

    /// Compact row/chip mark for working orders (`""`, `"EXT"`, `"24/7"`, `"EARLY"`).
    public var badgeMark: String {
        switch self {
        case .regular: return ""
        case .extended: return "EXT"
        case .always: return "24/7"
        case .earlyVenueOnly: return "EARLY"
        }
    }

    /// Words used inside review-sheet order sentences (`"regular hours"`, `"extended hours"`, `"24/7"`).
    public var reviewWords: String {
        switch self {
        case .regular: return "regular hours"
        case .extended: return "extended hours"
        case .always: return "24/7"
        case .earlyVenueOnly: return "Early hour and weekend only"
        }
    }

    /// Closing minute of this choice on `tradeDate` according to `schedule` (e.g. `780`/`1020` on a half day, `960`/`975`/`1200` on a normal day).
    public func closingMinute(on tradeDate: TradeDate, schedule: SessionSchedule = .usEquities) -> Int {
        switch self {
        case .regular:
            return schedule.regularCloseMinute(on: tradeDate) ?? schedule.defaultRegularCloseMinute
        case .extended, .always:
            if let afterClose = schedule.afterHoursCloseMinute(on: tradeDate) {
                return afterClose
            }
            switch schedule.profile {
            case .regularHoursOnly:
                return schedule.defaultRegularCloseMinute
            case .extendedOptions:
                return schedule.defaultExtendedCloseMinute
            case .usEquities:
                return min(TradeDate.rollMinuteET, schedule.defaultRegularCloseMinute + schedule.afterHoursDurationMinutes)
            }
        case .earlyVenueOnly:
            return SessionSchedule.overnightStartMinute
        }
    }
}

/// Concrete time span of one session within a specific `TradeDate`.
public struct SessionSegment: Sendable, Hashable, Codable {
    public let kind: SessionKind
    public let tradeDate: TradeDate
    public let start: EasternWallTime
    public let end: EasternWallTime

    public init(
        kind: SessionKind,
        tradeDate: TradeDate,
        start: EasternWallTime,
        end: EasternWallTime
    ) {
        self.kind = kind
        self.tradeDate = tradeDate
        self.start = start
        self.end = end
    }

    public var label: String { kind.label }

    public var durationMinutes: Int {
        max(0, end.linearMinute - start.linearMinute)
    }

    /// A weekend in which the clocks change lasts 48 or 50 hours.
    public var hoursLong: Double {
        kind == .weekend ? end.toDate().timeIntervalSince(start.toDate()) / 3_600 : Double(durationMinutes) / 60.0
    }

    /// Formatted span such as `"8:00 PM – 9:00 PM"` or `"9:30 AM – 1:00 PM"`.
    public var timeRangeLabel: String {
        "\(startLabel) \u{2013} \(endLabel)"
    }

    /// True when a span from `start` to `end` lasts more than a day (`> 24h`, e.g. a weekend from Friday to Sunday or Monday),
    /// so both edges carry their weekday (`A198`).
    public static func spansMoreThanADay(from start: EasternWallTime, to end: EasternWallTime) -> Bool {
        end.linearMinute - start.linearMinute > 1_440
    }

    /// Formats one session edge (`"8:00 PM"`, or `"Fri 8:00 PM"` when `namesDay` is true) (`A198`).
    public static func edgeLabel(of time: EasternWallTime, namesDay: Bool) -> String {
        namesDay ? "\(time.calendarDate.weekday.shortName) \(time.timeLabel)" : time.timeLabel
    }

    /// True when this session lasts more than a day (`A198`).
    public var spansMoreThanADay: Bool {
        Self.spansMoreThanADay(from: start, to: end)
    }

    /// `"8:00 PM"`, and when the session spans more than a day, with its weekday: `"Fri 8:00 PM"`.
    public var startLabel: String { Self.edgeLabel(of: start, namesDay: spansMoreThanADay) }
    public var endLabel: String { Self.edgeLabel(of: end, namesDay: spansMoreThanADay) }
}

/// Live session state and next-transition summary used by the toolbar and status lines (`HOURS-SPEC.md` §3).
public struct SessionInfo: Sendable, Hashable, Codable {
    public let kind: SessionKind
    public let label: String
    public let tradeDate: TradeDate
    /// The day and minute `closesAtLabel` was made from: a weekend and a closed session can end on another day (`"Sun 9:00 PM"`).
    public let closesAt: EasternWallTime?
    public let closesAtLabel: String
    public let closesAtMinute: Int
    public let nextKind: SessionKind
    public let nextLabel: String
    public let toolbarText: String

    public init(
        kind: SessionKind,
        label: String,
        tradeDate: TradeDate,
        closesAt: EasternWallTime? = nil,
        closesAtLabel: String,
        closesAtMinute: Int,
        nextKind: SessionKind,
        nextLabel: String,
        toolbarText: String
    ) {
        self.kind = kind
        self.label = label
        self.tradeDate = tradeDate
        self.closesAt = closesAt
        self.closesAtLabel = closesAtLabel
        self.closesAtMinute = closesAtMinute
        self.nextKind = nextKind
        self.nextLabel = nextLabel
        self.toolbarText = toolbarText
    }
}

/// One historical trading day's open/close schedule (from IB `reqHistoricalData(whatToShow: "SCHEDULE")` or `BarGenerator`'s calendar, `T21` §4).
public struct HistoricalDaySchedule: Sendable, Hashable, Codable {
    public let tradeDate: TradeDate
    public let tradingIntervals: [HoursInterval]
    public let liquidIntervals: [HoursInterval]
    public let regularOpenMinute: Int?
    public let regularCloseMinute: Int?
    public let extendedCloseMinute: Int?
    public let includesEarlyInTradingHours: Bool
    public let hasEarlyPauseGap: Bool

    /// What is not said about the Early session of the evening before follows from the intervals: SCHEDULE gives past days from
    /// 9:00 PM since the 23-hour day began on Dec 7 2026, and from 4:00 AM before it, when there was none (`GATEWAY-FACTS.md` §Hours).
    public init(
        tradeDate: TradeDate,
        tradingIntervals: [HoursInterval] = [],
        liquidIntervals: [HoursInterval] = [],
        regularOpenMinute: Int? = 570,
        regularCloseMinute: Int? = 960,
        extendedCloseMinute: Int? = nil,
        includesEarlyInTradingHours: Bool? = nil,
        hasEarlyPauseGap: Bool? = nil
    ) {
        let early = HoursParser.earlySession(before: tradeDate, in: tradingIntervals)
        self.tradeDate = tradeDate
        self.tradingIntervals = tradingIntervals
        self.liquidIntervals = liquidIntervals
        self.regularOpenMinute = regularOpenMinute
        self.regularCloseMinute = regularCloseMinute
        self.extendedCloseMinute = extendedCloseMinute
        self.includesEarlyInTradingHours = includesEarlyInTradingHours ?? early.isIncluded
        self.hasEarlyPauseGap = hasEarlyPauseGap ?? early.isLeftOut
    }
}

/// Data-driven US trading-hours and trade-date schedule engine (`HOURS-SPEC.md`).
///
/// Supports standard 23h + Early 24h US stocks/ETFs, extended-session options (`7:30–9:25 AM` and `9:30 AM–4:15 PM` / `1:15 PM` half day), regular-hours-only US options and indices, NYSE holiday and 1:00 PM half-day calendars, and per-contract overrides parsed from IB `ContractDetails.tradingHours` and `liquidHours`.
public struct SessionSchedule: Sendable, Hashable, Codable {
    /// Schedule profile distinguishing 24-hour US stocks/ETFs, extended-session US options, and regular-hours-only options and indices.
    public enum Profile: String, Sendable, Hashable, Codable {
        case usEquities
        case extendedOptions
        case regularHoursOnly
    }

    /// Default US stock & ETF schedule (5 sessions + `closed`, NYSE holidays & half-days, Early session enabled).
    public static let usEquities = SessionSchedule(profile: .usEquities, hasEarlySession: true)

    /// Default US equity/ETF option schedule when no contract details are known (regular hours only, `9:30 AM – 4:00 PM` ET).
    public static let usOptions = SessionSchedule(profile: .regularHoursOnly, hasEarlySession: false)

    /// Default US market index schedule (regular hours only, `9:30 AM – 4:00 PM` ET).
    public static let usIndices = SessionSchedule(profile: .regularHoursOnly, hasEarlySession: false)

    public let profile: Profile
    public let hasEarlySession: Bool
    public let defaultPreMarketOpenMinute: Int
    public let defaultPreMarketCloseMinute: Int
    public let defaultRegularOpenMinute: Int
    public let defaultRegularCloseMinute: Int
    public let defaultExtendedCloseMinute: Int
    public let afterHoursDurationMinutes: Int
    public let customHolidays: [TradeDate: String]
    public let customHalfDays: Set<TradeDate>
    public let parsedOverrides: [TradeDate: ParsedTradeDayHours]
    /// What IBKR said about this stock on the exchange `EARLY`; `nil` until it was asked.
    public let aroundTheClock: AroundTheClockHours?
    /// `nil` in a schedule stored before there were weekends.
    let ownWeekendTrading: WeekendTrading?

    /// Since when there are weekends, for the days no hours name.
    public var weekendTrading: WeekendTrading { ownWeekendTrading ?? .ibkr }

    /// True when this schedule includes sessions outside regular trading hours (`.usEquities` or `.extendedOptions`).
    public var hasExtendedSessions: Bool {
        profile != .regularHoursOnly
    }

    public init(
        profile: Profile = .usEquities,
        hasEarlySession: Bool = true,
        defaultPreMarketOpenMinute: Int? = nil,
        defaultPreMarketCloseMinute: Int? = nil,
        defaultRegularOpenMinute: Int = 570,
        defaultRegularCloseMinute: Int = 960,
        defaultExtendedCloseMinute: Int? = nil,
        afterHoursDurationMinutes: Int = 240,
        customHolidays: [TradeDate: String] = [:],
        customHalfDays: Set<TradeDate> = [],
        parsedOverrides: [TradeDate: ParsedTradeDayHours] = [:],
        aroundTheClock: AroundTheClockHours? = nil,
        weekendTrading: WeekendTrading? = nil
    ) {
        self.aroundTheClock = profile == .usEquities ? aroundTheClock : nil
        ownWeekendTrading = weekendTrading
        self.profile = profile
        self.hasEarlySession = (profile == .usEquities) ? hasEarlySession : false
        self.defaultRegularOpenMinute = defaultRegularOpenMinute
        self.defaultRegularCloseMinute = defaultRegularCloseMinute
        self.afterHoursDurationMinutes = afterHoursDurationMinutes
        switch profile {
        case .usEquities:
            self.defaultPreMarketOpenMinute = defaultPreMarketOpenMinute ?? 240
            self.defaultPreMarketCloseMinute = defaultPreMarketCloseMinute ?? defaultRegularOpenMinute
            self.defaultExtendedCloseMinute = defaultExtendedCloseMinute
                ?? min(TradeDate.rollMinuteET, defaultRegularCloseMinute + afterHoursDurationMinutes)
        case .extendedOptions:
            self.defaultPreMarketOpenMinute = defaultPreMarketOpenMinute ?? 450
            self.defaultPreMarketCloseMinute = defaultPreMarketCloseMinute ?? 565
            self.defaultExtendedCloseMinute = defaultExtendedCloseMinute ?? max(defaultRegularCloseMinute, 975)
        case .regularHoursOnly:
            self.defaultPreMarketOpenMinute = defaultPreMarketOpenMinute ?? defaultRegularOpenMinute
            self.defaultPreMarketCloseMinute = defaultPreMarketCloseMinute ?? defaultRegularOpenMinute
            self.defaultExtendedCloseMinute = defaultExtendedCloseMinute ?? defaultRegularCloseMinute
        }
        self.customHolidays = customHolidays
        self.customHalfDays = customHalfDays
        self.parsedOverrides = parsedOverrides
    }

    private struct ContractHoursText: Hashable {
        let trading: String?
        let liquid: String?
        let timeZoneId: String?
    }

    /// What was read out of the texts of IBKR: a page asks for the hours of each of its orders at every new price.
    private static let readHours = Mutex<[ContractHoursText: ParsedContractHours?]>([:])

    private static func parsedHours(_ text: ContractHoursText) -> ParsedContractHours? {
        if let known = readHours.withLock({ $0[text] }) { return known }
        let parsed = try? HoursParser.parse(tradingHours: text.trading, liquidHours: text.liquid, timeZoneId: text.timeZoneId)
        readHours.withLock {
            // The texts of a day; those of the day before are not asked for again.
            if $0.count >= 400 { $0.removeAll() }
            $0[text] = .some(parsed)
        }
        return parsed
    }

    /// Builds a contract-specific `SessionSchedule`, parsing `contract.tradingHours` and `contract.liquidHours` when available.
    public static func schedule(
        for contract: Contract,
        timeZoneId: String? = nil,
        hasEarlySession: Bool? = nil
    ) -> SessionSchedule {
        let base: SessionSchedule
        switch contract.kind {
        case .stock, .etf:
            base = SessionSchedule(
                profile: .usEquities,
                hasEarlySession: hasEarlySession ?? true
            )
        case .option:
            base = .usOptions
        case .index:
            base = .usIndices
        }

        guard contract.tradingHours != nil || contract.liquidHours != nil,
              let parsed = parsedHours(ContractHoursText(trading: contract.tradingHours, liquid: contract.liquidHours, timeZoneId: timeZoneId)) else {
            return base
        }
        return base.applying(
            parsedHours: parsed,
            hasEarlySession: hasEarlySession,
            allowExtendedUpgrade: true
        )
    }

    /// Returns a copy of this schedule overlaid with parsed IB `ContractDetails` schedule data.
    public func applying(
        parsedHours: ParsedContractHours,
        hasEarlySession overrideEarly: Bool? = nil,
        allowExtendedUpgrade: Bool = true
    ) -> SessionSchedule {
        var mergedOverrides = parsedOverrides
        for (date, summary) in parsedHours.daysByTradeDate {
            mergedOverrides[date] = summary
        }

        let resolvedProfile: Profile
        if profile == .regularHoursOnly && allowExtendedUpgrade && parsedHours.hasExtendedHours {
            resolvedProfile = .extendedOptions
        } else {
            resolvedProfile = profile
        }

        let standardSummaries = parsedHours.daysByTradeDate.values.filter {
            !$0.isClosed && !$0.isHalfDay
        }
        let activeSummaries = standardSummaries.isEmpty
            ? parsedHours.daysByTradeDate.values.filter { !$0.isClosed }
            : standardSummaries

        let parsedOpens = Set(standardSummaries.compactMap(\.regularOpenMinute))
        let parsedCloses = Set(standardSummaries.compactMap(\.regularCloseMinute))
        let resolvedDefaultOpen = (parsedOpens.count == 1)
            ? (parsedOpens.first ?? defaultRegularOpenMinute)
            : defaultRegularOpenMinute
        let resolvedDefaultClose = (parsedCloses.count == 1)
            ? (parsedCloses.first ?? defaultRegularCloseMinute)
            : defaultRegularCloseMinute

        let resolvedPreOpen: Int?
        let resolvedPreClose: Int?
        let resolvedExtClose: Int?
        if resolvedProfile == .extendedOptions {
            var preOpens: Set<Int> = []
            var preCloses: Set<Int> = []
            for summary in activeSummaries {
                let regOpen = summary.regularOpenMinute ?? resolvedDefaultOpen
                let preIntervals = summary.tradingIntervals.filter {
                    $0.start.calendarDate == summary.tradeDate
                        && $0.end.calendarDate == summary.tradeDate
                        && $0.start.minuteOfDay < regOpen
                }
                if let firstPre = preIntervals.first, let lastPre = preIntervals.last {
                    preOpens.insert(firstPre.start.minuteOfDay)
                    preCloses.insert(min(lastPre.end.minuteOfDay, regOpen))
                }
            }
            if preOpens.isEmpty {
                resolvedPreOpen = (profile == .extendedOptions) ? defaultPreMarketOpenMinute : resolvedDefaultOpen
                resolvedPreClose = (profile == .extendedOptions) ? defaultPreMarketCloseMinute : resolvedDefaultOpen
            } else {
                resolvedPreOpen = (preOpens.count == 1) ? preOpens.first : 450
                resolvedPreClose = (preCloses.count == 1) ? preCloses.first : 565
            }
            let extCloses = Set(standardSummaries.compactMap(\.extendedCloseMinute))
            if extCloses.count == 1, let onlyExt = extCloses.first {
                resolvedExtClose = onlyExt
            } else {
                resolvedExtClose = (profile == .extendedOptions) ? defaultExtendedCloseMinute : max(resolvedDefaultClose, 975)
            }
        } else if resolvedProfile == .regularHoursOnly {
            resolvedPreOpen = resolvedDefaultOpen
            resolvedPreClose = resolvedDefaultOpen
            resolvedExtClose = resolvedDefaultClose
        } else {
            resolvedPreOpen = defaultPreMarketOpenMinute
            resolvedPreClose = resolvedDefaultOpen
            resolvedExtClose = min(TradeDate.rollMinuteET, resolvedDefaultClose + afterHoursDurationMinutes)
        }

        return SessionSchedule(
            profile: resolvedProfile,
            hasEarlySession: overrideEarly ?? hasEarlySession,
            defaultPreMarketOpenMinute: resolvedPreOpen,
            defaultPreMarketCloseMinute: resolvedPreClose,
            defaultRegularOpenMinute: resolvedDefaultOpen,
            defaultRegularCloseMinute: resolvedDefaultClose,
            defaultExtendedCloseMinute: resolvedExtClose,
            afterHoursDurationMinutes: afterHoursDurationMinutes,
            customHolidays: customHolidays,
            customHalfDays: customHalfDays,
            parsedOverrides: mergedOverrides,
            aroundTheClock: aroundTheClock,
            weekendTrading: ownWeekendTrading
        )
    }

    /// Date span explicitly backed by `parsedOverrides` (`ContractDetails` + historical `SCHEDULE` / `BarGenerator` calendar).
    public var coveredOverrideRange: ClosedRange<TradeDate>? {
        guard let earliest = parsedOverrides.keys.min(),
              let latest = parsedOverrides.keys.max() else {
            return nil
        }
        return earliest...latest
    }

    /// Returns a copy of this schedule populated with historical trading-day schedules across `coveredRange` (`T21` §4).
    ///
    /// Weekdays inside `coveredRange` that do not appear in `days` are recorded as closed holidays (using `holidays[date]`,
    /// `standardNYSEHolidayName(on: date)`, or `"Market Holiday"`), and active days whose regular close is `<= 810` (`1:30 PM` ET)
    /// are recorded as half days. Existing non-historical `parsedOverrides` (e.g. from `ContractDetails`) take precedence if already present;
    /// only the regular session of a day whose `liquidHours` repeat the whole span comes from `days` (`ANSWERS.md`, T02).
    public func applyingHistoricalSchedule(
        days: [HistoricalDaySchedule],
        coveredRange: ClosedRange<TradeDate>,
        holidays: [TradeDate: String] = [:]
    ) -> SessionSchedule {
        var mergedOverrides = parsedOverrides
        var mergedHolidays = customHolidays
        var mergedHalfDays = customHalfDays

        var activeByDate: [TradeDate: HistoricalDaySchedule] = [:]
        activeByDate.reserveCapacity(days.count)
        for day in days {
            activeByDate[day.tradeDate] = day
        }

        for (holidayDate, name) in holidays {
            mergedHolidays[holidayDate] = name
        }

        var cursor = coveredRange.lowerBound
        while cursor <= coveredRange.upperBound {
            if let active = activeByDate[cursor] {
                let regOpen = active.regularOpenMinute ?? defaultRegularOpenMinute
                let regClose = active.regularCloseMinute ?? defaultRegularCloseMinute
                let isHalf = regClose <= 810
                let extClose: Int?
                if let explicitExt = active.extendedCloseMinute {
                    extClose = explicitExt
                } else if profile == .regularHoursOnly {
                    extClose = regClose
                } else if profile == .extendedOptions {
                    extClose = isHalf ? min(defaultExtendedCloseMinute, regClose + 15) : max(regClose, defaultExtendedCloseMinute)
                } else {
                    extClose = min(TradeDate.rollMinuteET, regClose + afterHoursDurationMinutes)
                }
                let contractDay = mergedOverrides[cursor]
                if contractDay == nil || contractDay?.liquidHoursIsFullDaySpan == true {
                    if isHalf {
                        mergedHalfDays.insert(cursor)
                    } else {
                        mergedHalfDays.remove(cursor)
                    }
                    mergedOverrides[cursor] = ParsedTradeDayHours(
                        tradeDate: cursor,
                        isClosed: false,
                        isHalfDay: isHalf,
                        tradingIntervals: contractDay?.tradingIntervals ?? active.tradingIntervals,
                        liquidIntervals: active.liquidIntervals,
                        regularOpenMinute: regOpen,
                        regularCloseMinute: regClose,
                        extendedCloseMinute: contractDay?.extendedCloseMinute ?? extClose,
                        includesEarlyInTradingHours: contractDay?.includesEarlyInTradingHours ?? active.includesEarlyInTradingHours,
                        hasEarlyPauseGap: contractDay?.hasEarlyPauseGap ?? active.hasEarlyPauseGap,
                        liquidHoursIsFullDaySpan: false
                    )
                } else if let known = contractDay, !known.isClosed, known.tradingIntervals.isEmpty, !active.tradingIntervals.isEmpty {
                    // Only the regular session of this day was known (the answer of `SCHEDULE` for regular hours).
                    mergedOverrides[cursor] = ParsedTradeDayHours(
                        tradeDate: cursor,
                        isClosed: false,
                        isHalfDay: known.isHalfDay,
                        tradingIntervals: active.tradingIntervals,
                        liquidIntervals: known.liquidIntervals,
                        regularOpenMinute: known.regularOpenMinute,
                        regularCloseMinute: known.regularCloseMinute,
                        extendedCloseMinute: extClose,
                        includesEarlyInTradingHours: active.includesEarlyInTradingHours,
                        hasEarlyPauseGap: active.hasEarlyPauseGap,
                        liquidHoursIsFullDaySpan: false
                    )
                }
            } else if mergedOverrides[cursor]?.isClosed != false {
                if cursor.weekday.isWeekday {
                    let resolvedName = mergedHolidays[cursor]
                        ?? Self.standardNYSEHolidayName(on: cursor)
                        ?? "Market Holiday"
                    mergedHolidays[cursor] = resolvedName
                }
                if mergedOverrides[cursor] == nil {
                    mergedOverrides[cursor] = ParsedTradeDayHours(
                        tradeDate: cursor,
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
            }
            cursor = cursor.addingCalendarDays(1)
        }

        return SessionSchedule(
            profile: profile,
            hasEarlySession: hasEarlySession,
            defaultPreMarketOpenMinute: defaultPreMarketOpenMinute,
            defaultPreMarketCloseMinute: defaultPreMarketCloseMinute,
            defaultRegularOpenMinute: defaultRegularOpenMinute,
            defaultRegularCloseMinute: defaultRegularCloseMinute,
            defaultExtendedCloseMinute: defaultExtendedCloseMinute,
            afterHoursDurationMinutes: afterHoursDurationMinutes,
            customHolidays: mergedHolidays,
            customHalfDays: mergedHalfDays,
            parsedOverrides: mergedOverrides,
            aroundTheClock: aroundTheClock,
            weekendTrading: ownWeekendTrading
        )
    }

    // MARK: - Calendar & Day Classification

    /// NYSE holiday name on `date`, if `date` is an observed US market holiday.
    public func holidayName(on date: TradeDate) -> String? {
        let parsed = parsedOverrides[date]
        if parsed?.isClosed == false {
            return nil
        }
        return customHolidays[date]
            ?? Self.standardNYSEHolidayName(on: date)
            ?? ((parsed != nil && date.weekday.isWeekday) ? "Market Holiday" : nil)
    }

    /// Whether `date` is an active US trading day.
    public func isTradingDay(_ date: TradeDate) -> Bool {
        if let parsed = parsedOverrides[date] {
            return !parsed.isClosed
        }
        guard date.weekday.isWeekday else {
            return false
        }
        return holidayName(on: date) == nil
    }

    /// Whether `date` is an early-close trading day (such as Black Friday, Christmas Eve, or July 3).
    public func isHalfDay(_ date: TradeDate) -> Bool {
        guard isTradingDay(date) else { return false }
        let parsed = parsedOverrides[date]
        if let parsed, !parsed.liquidHoursIsFullDaySpan {
            return parsed.isHalfDay
        }
        if customHalfDays.contains(date) {
            return true
        }
        return parsed?.isHalfDay ?? Self.isStandardNYSEHalfDay(date)
    }

    /// Pre-market opening minute in Eastern time (`240` = `4:00 AM` ET for stocks/ETFs, `450` = `7:30 AM` ET for extended-hours options; `nil` when closed or regular-only).
    public func preMarketOpenMinute(on date: TradeDate) -> Int? {
        guard isTradingDay(date), profile != .regularHoursOnly else { return nil }
        let regOpen = regularOpenMinute(on: date) ?? defaultRegularOpenMinute
        if profile == .extendedOptions {
            if let parsed = parsedOverrides[date], !parsed.isClosed, !parsed.tradingIntervals.isEmpty {
                let preIntervals = parsed.tradingIntervals.filter {
                    $0.start.calendarDate == date && $0.start.minuteOfDay < regOpen
                }
                return preIntervals.first?.start.minuteOfDay
            }
            return (defaultPreMarketOpenMinute < regOpen) ? defaultPreMarketOpenMinute : nil
        }
        return defaultPreMarketOpenMinute
    }

    /// Pre-market closing minute in Eastern time (`570` = `9:30 AM` ET for stocks/ETFs, `565` = `9:25 AM` ET for extended-hours options; `nil` when closed or regular-only).
    public func preMarketCloseMinute(on date: TradeDate) -> Int? {
        guard isTradingDay(date), profile != .regularHoursOnly else { return nil }
        let regOpen = regularOpenMinute(on: date) ?? defaultRegularOpenMinute
        if profile == .extendedOptions {
            if let parsed = parsedOverrides[date], !parsed.isClosed, !parsed.tradingIntervals.isEmpty {
                let preIntervals = parsed.tradingIntervals.filter {
                    $0.start.calendarDate == date && $0.start.minuteOfDay < regOpen
                }
                guard let lastPre = preIntervals.last else { return nil }
                return min(lastPre.end.minuteOfDay, regOpen)
            }
            return (defaultPreMarketOpenMinute < regOpen) ? min(defaultPreMarketCloseMinute, regOpen) : nil
        }
        return regOpen
    }

    /// Regular-session opening minute in Eastern time (`570` = `9:30 AM` ET on trading days; `nil` on closed days).
    public func regularOpenMinute(on date: TradeDate) -> Int? {
        guard isTradingDay(date) else { return nil }
        if let parsedOpen = parsedOverrides[date]?.regularOpenMinute {
            return parsedOpen
        }
        return defaultRegularOpenMinute
    }

    /// Regular-session closing minute in Eastern time (`960` = `4:00 PM` ET, `780` = `1:00 PM` ET on half days, or `975` = `4:15 PM` ET when parsed for ETF options).
    public func regularCloseMinute(on date: TradeDate) -> Int? {
        guard isTradingDay(date) else { return nil }
        if let parsedClose = parsedOverrides[date]?.regularCloseMinute {
            return parsedClose
        }
        return isHalfDay(date) ? 780 : defaultRegularCloseMinute
    }

    /// When the last regular session before `moment` closed: `780` after a half day.
    public func lastRegularCloseMinute(before moment: EasternWallTime) -> Int {
        let today = moment.calendarDate
        if let close = regularCloseMinute(on: today), close <= moment.minuteOfDay { return close }
        return regularCloseMinute(on: previousTradingDay(before: today)) ?? defaultRegularCloseMinute
    }

    /// After-hours / extended closing minute in Eastern time (`1200` = `8:00 PM` ET on normal stock days, `1020` = `5:00 PM` ET on stock half days, `975` = `4:15 PM` ET / `795` = `1:15 PM` ET on extended-hours options).
    public func afterHoursCloseMinute(on date: TradeDate) -> Int? {
        guard isTradingDay(date) else { return nil }
        if profile == .regularHoursOnly {
            return regularCloseMinute(on: date)
        }
        if let parsedExtClose = parsedOverrides[date]?.extendedCloseMinute {
            return parsedExtClose
        }
        guard let regClose = regularCloseMinute(on: date) else { return nil }
        if profile == .extendedOptions {
            return isHalfDay(date)
                ? min(defaultExtendedCloseMinute, regClose + 15)
                : max(regClose, defaultExtendedCloseMinute)
        }
        return min(TradeDate.rollMinuteET, regClose + afterHoursDurationMinutes)
    }

    /// Open trading seconds in a normal (non-half-day) trade date under this schedule.
    public func normalDayTradingSeconds(extendedHours: Bool) -> Int {
        guard extendedHours, profile != .regularHoursOnly else {
            return max(60, (defaultRegularCloseMinute - defaultRegularOpenMinute) * 60)
        }
        switch profile {
        case .usEquities:
            return 82_800
        case .extendedOptions:
            let pre = max(0, min(defaultPreMarketCloseMinute, defaultRegularOpenMinute) - defaultPreMarketOpenMinute)
            let main = max(0, max(defaultRegularCloseMinute, defaultExtendedCloseMinute) - defaultRegularOpenMinute)
            return max(60, (pre + main) * 60)
        case .regularHoursOnly:
            return max(60, (defaultRegularCloseMinute - defaultRegularOpenMinute) * 60)
        }
    }

    /// Nearest trading day strictly before `date`.
    public func previousTradingDay(before date: TradeDate) -> TradeDate {
        var cursor = date.addingCalendarDays(-1)
        for _ in 0..<30 {
            if isTradingDay(cursor) {
                return cursor
            }
            cursor = cursor.addingCalendarDays(-1)
        }
        return cursor
    }

    /// Nearest trading day strictly after `date`.
    public func nextTradingDay(after date: TradeDate) -> TradeDate {
        var cursor = date.addingCalendarDays(1)
        for _ in 0..<30 {
            if isTradingDay(cursor) {
                return cursor
            }
            cursor = cursor.addingCalendarDays(1)
        }
        return cursor
    }

    // MARK: - Trade-Date Roll & Session Classification

    /// Computes the `TradeDate` owning `now` (`8:00 PM` ET rolls to the next trading day; non-trading days map to the upcoming trading day).
    public func tradeDate(at now: Date) -> TradeDate {
        tradeDate(wallTime: EasternWallTime(date: now))
    }

    /// Computes the `TradeDate` owning `wallTime` (`HOURS-SPEC.md` §1 & §4).
    public func tradeDate(wallTime: EasternWallTime) -> TradeDate {
        let d = wallTime.calendarDate
        let m = wallTime.minuteOfDay
        if m < TradeDate.rollMinuteET && isTradingDay(d) {
            return d
        }
        return nextTradingDay(after: d)
    }

    /// The unique `Date` for an Eastern clock minute (`0..<1440`) **inside `tradeDate`**, derived directly from
    /// this schedule's trade-date turn (`A162`).
    ///
    /// - Returns `nil` when `tradeDate` is not a trading day.
    /// - Times before the trade-date roll lie on `tradeDate` itself.
    /// - Evening times at or after the roll (e.g. 8:00 PM–11:59 PM ET) lie on the calendar day before `tradeDate`
    ///   (Sunday evening for Monday, holiday evening for the day after a holiday; Friday evening has no trading day).
    public func momentInsideTradeDate(_ tradeDate: TradeDate, minuteET: Int) -> Date? {
        guard isTradingDay(tradeDate), (0..<1_440).contains(minuteET) else { return nil }
        let onDay = EasternWallTime(calendarDate: tradeDate, minuteOfDay: minuteET)
        if self.tradeDate(wallTime: onDay) == tradeDate {
            return tradeDate.easternDate(minuteOfDay: minuteET)
        }
        let prevDay = tradeDate.addingCalendarDays(-1)
        let onPrev = EasternWallTime(calendarDate: prevDay, minuteOfDay: minuteET)
        guard self.tradeDate(wallTime: onPrev) == tradeDate else { return nil }
        return prevDay.easternDate(minuteOfDay: minuteET)
    }

    /// Classifies the active `SessionKind` at `now` in Eastern time.
    public func session(at now: Date) -> SessionKind {
        session(wallTime: EasternWallTime(date: now))
    }

    /// Classifies the active `SessionKind` at `wallTime` (`HOURS-SPEC.md` §1 & §4).
    public func session(wallTime: EasternWallTime) -> SessionKind {
        let d = wallTime.calendarDate
        let m = wallTime.minuteOfDay

        if profile == .regularHoursOnly {
            guard isTradingDay(d),
                  let open = regularOpenMinute(on: d),
                  let close = regularCloseMinute(on: d) else {
                return .closed
            }
            return (m >= open && m < close) ? .regular : .closed
        }

        if profile == .extendedOptions {
            let owningDate = tradeDate(wallTime: wallTime)
            if d < owningDate {
                if let parsed = parsedOverrides[owningDate], !parsed.isClosed,
                   parsed.tradingIntervals.contains(where: { $0.contains(wallTime) }) {
                    return .overnight
                }
                return .closed
            }
            guard isTradingDay(d) else {
                return .closed
            }
            let regOpen = regularOpenMinute(on: d) ?? defaultRegularOpenMinute
            let regClose = regularCloseMinute(on: d) ?? defaultRegularCloseMinute
            let extClose = afterHoursCloseMinute(on: d) ?? defaultExtendedCloseMinute
            if let parsed = parsedOverrides[d], !parsed.isClosed, !parsed.tradingIntervals.isEmpty {
                guard parsed.tradingIntervals.contains(where: { $0.contains(wallTime) }) else {
                    return .closed
                }
            } else {
                let inPre: Bool
                if let preOpen = preMarketOpenMinute(on: d),
                   let preClose = preMarketCloseMinute(on: d),
                   preClose > preOpen {
                    inPre = (m >= preOpen && m < preClose)
                } else {
                    inPre = false
                }
                let inMain = (m >= regOpen && m < extClose)
                guard inPre || inMain else {
                    return .closed
                }
            }
            if m < regOpen {
                return m < 240 ? .overnight : .pre
            }
            if m < regClose {
                return .regular
            }
            if m < extClose {
                return .after
            }
            return .closed
        }

        let owningDate = tradeDate(wallTime: wallTime)
        if d < owningDate, let opening = opening(of: owningDate), opening.interval.contains(wallTime) {
            return opening.kind
        }
        if let parsed = parsedOverrides[owningDate], !parsed.isClosed, !parsed.tradingIntervals.isEmpty,
           !parsed.tradingIntervals.contains(where: { $0.contains(wallTime) }) {
            return .closed
        }

        if m >= TradeDate.rollMinuteET {
            return m >= Self.overnightStartMinute && isTradingDay(d.addingCalendarDays(1)) ? .overnight : .closed
        }

        guard isTradingDay(d) else {
            return .closed
        }
        if m < 240 {
            return .overnight
        }
        let regOpen = regularOpenMinute(on: d) ?? 570
        if m < regOpen {
            return .pre
        }
        let regClose = regularCloseMinute(on: d) ?? 960
        if m < regClose {
            return .regular
        }
        let afterClose = afterHoursCloseMinute(on: d) ?? min(TradeDate.rollMinuteET, regClose + afterHoursDurationMinutes)
        if m < afterClose {
            return .after
        }
        return .closed
    }

    /// Ordered session segments of `tradeDate` from `8:00 PM` ET of the evening before, of a Monday from the start of its weekend, to `8:00 PM` ET on `tradeDate`.
    ///
    /// Returns an empty array if `tradeDate` is not a trading day. On a half day, includes the trailing `5:00 PM – 8:00 PM` `.closed` segment so the trade date spans to `8:00 PM` ET.
    public func segments(for tradeDate: TradeDate) -> [SessionSegment] {
        guard isTradingDay(tradeDate) else { return [] }

        if profile == .regularHoursOnly {
            guard let open = regularOpenMinute(on: tradeDate),
                  let close = regularCloseMinute(on: tradeDate),
                  close > open else {
                return []
            }
            return [
                SessionSegment(
                    kind: .regular,
                    tradeDate: tradeDate,
                    start: EasternWallTime(calendarDate: tradeDate, minuteOfDay: open),
                    end: EasternWallTime(calendarDate: tradeDate, minuteOfDay: close)
                )
            ]
        }

        if profile == .extendedOptions {
            let regOpen = regularOpenMinute(on: tradeDate) ?? defaultRegularOpenMinute
            let regClose = regularCloseMinute(on: tradeDate) ?? defaultRegularCloseMinute
            let extClose = afterHoursCloseMinute(on: tradeDate) ?? defaultExtendedCloseMinute
            var optSegments: [SessionSegment] = []

            if let parsed = parsedOverrides[tradeDate], !parsed.isClosed {
                for interval in parsed.tradingIntervals where interval.start.calendarDate < tradeDate {
                    let eveningEnd = min(interval.end, EasternWallTime(calendarDate: tradeDate, minuteOfDay: min(240, regOpen)))
                    if eveningEnd > interval.start {
                        optSegments.append(SessionSegment(kind: .overnight, tradeDate: tradeDate, start: interval.start, end: eveningEnd))
                    }
                    let preLimit = EasternWallTime(calendarDate: tradeDate, minuteOfDay: regOpen)
                    if interval.end > eveningEnd && eveningEnd < preLimit {
                        optSegments.append(SessionSegment(kind: .pre, tradeDate: tradeDate, start: eveningEnd, end: min(interval.end, preLimit)))
                    }
                }
            }

            if let preOpen = preMarketOpenMinute(on: tradeDate),
               let preClose = preMarketCloseMinute(on: tradeDate),
               preClose > preOpen,
               preOpen < regOpen {
                let clampedClose = min(preClose, regOpen)
                let preEnd = EasternWallTime(calendarDate: tradeDate, minuteOfDay: clampedClose)
                if preOpen < 240 {
                    let nightEndMin = min(clampedClose, 240)
                    let nightStart = EasternWallTime(calendarDate: tradeDate, minuteOfDay: preOpen)
                    let nightEnd = EasternWallTime(calendarDate: tradeDate, minuteOfDay: nightEndMin)
                    optSegments.append(SessionSegment(kind: .overnight, tradeDate: tradeDate, start: nightStart, end: nightEnd))
                    if clampedClose > 240 {
                        optSegments.append(SessionSegment(kind: .pre, tradeDate: tradeDate, start: nightEnd, end: preEnd))
                    }
                } else {
                    let preStart = EasternWallTime(calendarDate: tradeDate, minuteOfDay: preOpen)
                    optSegments.append(SessionSegment(kind: .pre, tradeDate: tradeDate, start: preStart, end: preEnd))
                }
                if clampedClose < regOpen {
                    let regStart = EasternWallTime(calendarDate: tradeDate, minuteOfDay: regOpen)
                    optSegments.append(SessionSegment(kind: .closed, tradeDate: tradeDate, start: preEnd, end: regStart))
                }
            }

            if regClose > regOpen {
                optSegments.append(
                    SessionSegment(
                        kind: .regular,
                        tradeDate: tradeDate,
                        start: EasternWallTime(calendarDate: tradeDate, minuteOfDay: regOpen),
                        end: EasternWallTime(calendarDate: tradeDate, minuteOfDay: regClose)
                    )
                )
            }

            if extClose > regClose {
                optSegments.append(
                    SessionSegment(
                        kind: .after,
                        tradeDate: tradeDate,
                        start: EasternWallTime(calendarDate: tradeDate, minuteOfDay: regClose),
                        end: EasternWallTime(calendarDate: tradeDate, minuteOfDay: extClose)
                    )
                )
            }

            return optSegments
        }

        let prevDay = tradeDate.addingCalendarDays(-1)
        let regOpen = regularOpenMinute(on: tradeDate) ?? 570
        let regClose = regularCloseMinute(on: tradeDate) ?? 960
        let afterClose = afterHoursCloseMinute(on: tradeDate) ?? min(TradeDate.rollMinuteET, regClose + afterHoursDurationMinutes)
        let parsed = parsedOverrides[tradeDate]

        func isWindowActive(start: EasternWallTime, end: EasternWallTime) -> Bool {
            if let parsed, !parsed.tradingIntervals.isEmpty {
                return parsed.tradingIntervals.contains { $0.start < end && $0.end > start }
            }
            return true
        }

        var rawSegments: [SessionSegment] = []
        func appendWindow(preferredKind: SessionKind, start: EasternWallTime, end: EasternWallTime) {
            guard end > start else { return }
            let kind: SessionKind = isWindowActive(start: start, end: end) ? preferredKind : .closed
            rawSegments.append(SessionSegment(kind: kind, tradeDate: tradeDate, start: start, end: end))
        }

        let overnightStart = EasternWallTime(calendarDate: prevDay, minuteOfDay: Self.overnightStartMinute)
        if let opening = opening(of: tradeDate) {
            rawSegments.append(
                SessionSegment(kind: opening.kind, tradeDate: tradeDate, start: opening.interval.start, end: opening.interval.end)
            )
        } else {
            let evening = EasternWallTime(calendarDate: prevDay, minuteOfDay: TradeDate.rollMinuteET)
            rawSegments.append(SessionSegment(kind: .closed, tradeDate: tradeDate, start: evening, end: overnightStart))
        }

        let preStart = EasternWallTime(calendarDate: tradeDate, minuteOfDay: 240)
        let regStart = EasternWallTime(calendarDate: tradeDate, minuteOfDay: regOpen)
        let regEnd = EasternWallTime(calendarDate: tradeDate, minuteOfDay: regClose)
        let afterEnd = EasternWallTime(calendarDate: tradeDate, minuteOfDay: afterClose)
        let dayRollEnd = EasternWallTime(calendarDate: tradeDate, minuteOfDay: TradeDate.rollMinuteET)

        appendWindow(preferredKind: .overnight, start: overnightStart, end: preStart)
        appendWindow(preferredKind: .pre, start: preStart, end: regStart)
        appendWindow(preferredKind: .regular, start: regStart, end: regEnd)
        appendWindow(preferredKind: .after, start: regEnd, end: afterEnd)
        if afterEnd < dayRollEnd {
            rawSegments.append(SessionSegment(kind: .closed, tradeDate: tradeDate, start: afterEnd, end: dayRollEnd))
        }

        var result: [SessionSegment] = []
        for seg in rawSegments {
            if seg.kind == .closed, let last = result.last, last.kind == .closed {
                result[result.count - 1] = SessionSegment(
                    kind: .closed,
                    tradeDate: tradeDate,
                    start: last.start,
                    end: seg.end
                )
            } else {
                result.append(seg)
            }
        }
        return result
    }

    /// Toolbar session indicator and next-boundary countdown summary at `now` (`HOURS-SPEC.md` §3).
    public func sessionInfo(at now: Date) -> SessionInfo {
        let wall = EasternWallTime(date: now)
        let current = session(wallTime: wall)
        let owningTradeDate = tradeDate(wallTime: wall)
        let transition = seekTransition(from: wall) { candidate in
            session(wallTime: candidate) != current
        }
        let next = session(wallTime: transition)
        let timeStr = transition.timeLabel
        let crossesDayWhileClosed = (current == .closed || current == .weekend) && transition.calendarDate != wall.calendarDate

        let toolbarText: String
        switch current {
        case .regular:
            toolbarText = "Regular, closes \(timeStr)"
        case .after:
            toolbarText = "After-hours, until \(timeStr)"
        case .weekend:
            let day = transition.calendarDate == wall.calendarDate ? "" : "\(transition.calendarDate.weekday.fullName) "
            toolbarText = "Weekend, until \(day)\(timeStr)"
        case .early:
            toolbarText = "Early, until \(timeStr)"
        case .overnight:
            toolbarText = "Overnight, pre-market at \(timeStr)"
        case .pre:
            toolbarText = (next == .regular)
                ? "Pre-market, opens \(timeStr)"
                : "Pre-market, until \(timeStr)"
        case .closed:
            let dayPrefix = crossesDayWhileClosed ? "\(transition.calendarDate.weekday.fullName) " : ""
            toolbarText = "Closed, \(next.label) opens \(dayPrefix)\(timeStr)"
        }

        let closesAtLabel = (crossesDayWhileClosed ? "\(transition.calendarDate.weekday.shortName) " : "") + timeStr
        return SessionInfo(
            kind: current,
            label: current.label,
            tradeDate: owningTradeDate,
            closesAt: transition,
            closesAtLabel: closesAtLabel,
            closesAtMinute: transition.minuteOfDay,
            nextKind: next,
            nextLabel: next.label,
            toolbarText: toolbarText
        )
    }

    // MARK: - Coverage Bar (`HOURS-SPEC.md` §2)

    /// Builds the proportional coverage bar of `tradeDate` for `choice` at instant `now`. A weekend is as wide as seven hours; the bar of a
    /// Friday goes on with the weekend that follows, which an order reaches only when `tif` lets it stay.
    public func coverage(
        for choice: TradingHoursChoice,
        tif: TimeInForce = .day,
        tradeDate: TradeDate,
        now: Date
    ) -> CoverageBar {
        let own = segments(for: tradeDate)
        let next = own.isEmpty ? nil : weekend(after: tradeDate).map {
            SessionSegment(kind: .weekend, tradeDate: nextTradingDay(after: tradeDate), start: $0.start, end: $0.end)
        }
        let segs = own + (next.map { [$0] } ?? [])
        guard let first = segs.first, let last = segs.last else {
            return CoverageBar(
                choice: choice,
                tradeDate: tradeDate,
                label: tradeDate.label,
                segments: [],
                ticks: [],
                totalHours: 0,
                nowPosition: nil
            )
        }

        let widths = segs.map { $0.kind == .weekend ? CoverageBar.weekendWidthMinutes : Double($0.durationMinutes) }
        let span = widths.reduce(0, +)
        guard span > 0 else {
            return CoverageBar(
                choice: choice,
                tradeDate: tradeDate,
                label: tradeDate.label,
                segments: [],
                ticks: [],
                totalHours: 0,
                nowPosition: nil
            )
        }

        let isStaying = tif == .gtc || tif == .gtd
        var nowFraction: Double?
        var barSegments: [CoverageSegment] = []
        var position = 0.0
        for (seg, width) in zip(segs, widths) {
            let start = seg.start.toDate()
            let end = seg.end.toDate()
            let duration = end.timeIntervalSince(start)
            let elapsed = now.timeIntervalSince(start)
            if elapsed >= 0, elapsed < duration {
                nowFraction = (position + width * elapsed / duration) / span
            }
            let isNext = seg.tradeDate != tradeDate
            barSegments.append(
                CoverageSegment(
                    kind: seg.kind,
                    label: seg.label,
                    from: position / span,
                    to: (position + width) / span,
                    startMinute: seg.start.minuteOfDay,
                    endMinute: seg.end.minuteOfDay,
                    startLabel: seg.startLabel,
                    endLabel: seg.endLabel,
                    startInstant: start,
                    endInstant: end,
                    hoursLong: seg.hoursLong,
                    isCovered: choice.covers(seg.kind) && (!isNext || isStaying)
                )
            )
            position += width
        }

        // A weekend names its day where the bar begins or ends with it: `Fri 8 PM`, `Sun 9 PM`.
        var ticks: [CoverageTick] = barSegments.enumerated().map { index, seg in
            CoverageTick(
                position: seg.from, minuteOfDay: seg.startMinute,
                weekday: index == 0 && first.kind == .weekend ? first.start.calendarDate.weekday : nil,
                instant: seg.startInstant
            )
        }
        ticks.append(
            CoverageTick(
                position: 1.0,
                minuteOfDay: last.end.minuteOfDay,
                weekday: next.map(\.end.calendarDate.weekday),
                instant: last.end.toDate()
            )
        )

        return CoverageBar(
            choice: choice,
            tradeDate: tradeDate,
            label: tradeDate.label,
            segments: barSegments,
            ticks: ticks,
            totalHours: own.reduce(0) { $0 + $1.hoursLong },
            nowPosition: nowFraction
        )
    }

    /// Convenience overload building the coverage bar for the current trade date at `now`.
    public func coverage(
        for choice: TradingHoursChoice,
        tif: TimeInForce = .day,
        now: Date
    ) -> CoverageBar {
        coverage(for: choice, tif: tif, tradeDate: tradeDate(at: now), now: now)
    }

    /// When the hour that is not the overnight session opens on the evening of `day` for the day after it; `nil` where it opened before.
    func eveningStartMinute(onCalendarDay day: TradeDate) -> Int? {
        guard let opening = opening(of: day.addingCalendarDays(1)), opening.interval.start.calendarDate == day else { return nil }
        return opening.interval.start.minuteOfDay
    }

    /// From when to when an order with `choice` works on every normal day; `nil` where it has no pause worth naming, or two spans.
    public func dailySpan(of choice: TradingHoursChoice) -> (start: Int, end: Int)? {
        switch (choice, profile) {
        case (.always, _), (.earlyVenueOnly, _):
            return nil
        case (.regular, _), (.extended, .regularHoursOnly):
            return (defaultRegularOpenMinute, defaultRegularCloseMinute)
        case (.extended, .extendedOptions):
            return (min(defaultPreMarketOpenMinute, defaultRegularOpenMinute), defaultExtendedCloseMinute)
        case (.extended, .usEquities):
            return (Self.overnightStartMinute, min(TradeDate.rollMinuteET, defaultRegularCloseMinute + afterHoursDurationMinutes))
        }
    }

    // MARK: - Choice Time Range, Hint & Status Sentence (`HOURS-SPEC.md` §2)

    /// Contract-derived time span shown beside `choice.label` on an extended-session option (`HOURS-SPEC.md` §2:
    /// `"Regular hours 9:30 AM – 4:00 PM ET"`, `"Extended hours 7:30 AM – 4:15 PM ET"`). Returns `nil` when not offered.
    public func choiceTimeRange(
        for choice: TradingHoursChoice,
        on tradeDate: TradeDate? = nil
    ) -> String? {
        switch profile {
        case .usEquities:
            return nil
        case .regularHoursOnly:
            guard choice == .regular else { return nil }
            let activeDate = tradeDate.flatMap { isTradingDay($0) ? $0 : nil }
            let regOpen = activeDate.flatMap { regularOpenMinute(on: $0) } ?? defaultRegularOpenMinute
            let regClose = activeDate.flatMap { regularCloseMinute(on: $0) } ?? defaultRegularCloseMinute
            return "\(KeelFormat.timeOfDay(minute: regOpen)) \u{2013} \(KeelFormat.timeOfDay(minute: regClose)) ET"
        case .extendedOptions:
            guard choice == .regular || choice == .extended else { return nil }
            let activeDate = tradeDate.flatMap { isTradingDay($0) ? $0 : nil }
            let regOpen = activeDate.flatMap { regularOpenMinute(on: $0) } ?? defaultRegularOpenMinute
            let regClose = activeDate.flatMap { regularCloseMinute(on: $0) } ?? defaultRegularCloseMinute
            if choice == .regular {
                return "\(KeelFormat.timeOfDay(minute: regOpen)) \u{2013} \(KeelFormat.timeOfDay(minute: regClose)) ET"
            }
            let startMinute: Int
            if let td = activeDate,
               let pOpen = preMarketOpenMinute(on: td),
               let pClose = preMarketCloseMinute(on: td),
               pClose > pOpen {
                startMinute = pOpen
            } else if defaultPreMarketOpenMinute < defaultRegularOpenMinute
                && defaultPreMarketCloseMinute > defaultPreMarketOpenMinute {
                startMinute = defaultPreMarketOpenMinute
            } else {
                startMinute = regOpen
            }
            let extClose = activeDate.flatMap { afterHoursCloseMinute(on: $0) } ?? defaultExtendedCloseMinute
            return "\(KeelFormat.timeOfDay(minute: startMinute)) \u{2013} \(KeelFormat.timeOfDay(minute: extClose)) ET"
        }
    }

    /// Choice label including contract-derived times beside its name for an extended-session option (`HOURS-SPEC.md` §2:
    /// `"Regular hours 9:30 AM – 4:00 PM ET"`, `"Extended hours 7:30 AM – 4:15 PM ET"`).
    public func choiceLabel(
        for choice: TradingHoursChoice,
        on tradeDate: TradeDate? = nil
    ) -> String {
        guard profile == .extendedOptions,
              let span = choiceTimeRange(for: choice, on: tradeDate) else {
            return choice.label
        }
        return "\(choice.label) \(span)"
    }

    /// Schedule-aware hint line for `choice` (`HOURS-SPEC.md` §2, naming the `9:25 to 9:30 AM` pause on extended-hours options).
    public func hint(
        for choice: TradingHoursChoice,
        on tradeDate: TradeDate? = nil
    ) -> String {
        switch profile {
        case .usEquities:
            guard let day = tradeDate, isTradingDay(day) else { return choice.hint }
            let close = KeelFormat.timeOfDay(minute: choice.closingMinute(on: day, schedule: self))
            if choice == .regular {
                let open = KeelFormat.timeOfDay(minute: regularOpenMinute(on: day) ?? defaultRegularOpenMinute)
                return "Regular hours only, \(open) to \(close) ET."
            }
            return choice == .extended && isHalfDay(day)
                ? "Outside regular hours too, until \(close) ET: the market closes early." : choice.hint

        case .regularHoursOnly:
            guard choice == .regular else {
                return HoursSentences.optionsRegularOnly
            }
            let regOpen = tradeDate.flatMap { regularOpenMinute(on: $0) } ?? defaultRegularOpenMinute
            let regClose = tradeDate.flatMap { regularCloseMinute(on: $0) } ?? defaultRegularCloseMinute
            return "Regular hours only, \(KeelFormat.timeOfDay(minute: regOpen)) to \(KeelFormat.timeOfDay(minute: regClose)) ET."

        case .extendedOptions:
            if choice.reachesEarlyVenue {
                return HoursSentences.optionsNotAroundTheClock
            }
            let activeDate = tradeDate.flatMap { isTradingDay($0) ? $0 : nil }
            let regOpen = activeDate.flatMap { regularOpenMinute(on: $0) } ?? defaultRegularOpenMinute
            let regClose = activeDate.flatMap { regularCloseMinute(on: $0) } ?? defaultRegularCloseMinute
            if choice == .regular {
                return "Regular hours only, \(KeelFormat.timeOfDay(minute: regOpen)) to \(KeelFormat.timeOfDay(minute: regClose)) ET."
            }
            let preWindow: (open: Int, close: Int)?
            if let td = activeDate {
                if let pOpen = preMarketOpenMinute(on: td),
                   let pClose = preMarketCloseMinute(on: td),
                   pClose > pOpen {
                    preWindow = (pOpen, pClose)
                } else {
                    preWindow = nil
                }
            } else if defaultPreMarketOpenMinute < defaultRegularOpenMinute
                && defaultPreMarketCloseMinute > defaultPreMarketOpenMinute {
                preWindow = (defaultPreMarketOpenMinute, defaultPreMarketCloseMinute)
            } else {
                preWindow = nil
            }
            let extClose = activeDate.flatMap { afterHoursCloseMinute(on: $0) } ?? defaultExtendedCloseMinute
            if let pre = preWindow {
                let preRange = Self.formatMinuteRange(start: pre.open, end: pre.close)
                if pre.close < regOpen {
                    let pauseRange = Self.formatMinuteRange(start: pre.close, end: regOpen)
                    return "Also before the open, \(preRange) (paused from \(pauseRange)), and until \(KeelFormat.timeOfDay(minute: extClose)) ET."
                }
                return "Also before the open, \(preRange), and until \(KeelFormat.timeOfDay(minute: extClose)) ET."
            }
            return "Also after the close, until \(KeelFormat.timeOfDay(minute: extClose)) ET."
        }
    }

    /// Computes the plain-English status sentence shown underneath the Trading hours control for `(choice, tif, now)`.
    public func statusSentence(
        choice: TradingHoursChoice,
        tif: TimeInForce = .day,
        now: Date
    ) -> String {
        if profile == .regularHoursOnly && choice != .regular {
            return HoursSentences.optionsRegularOnly
        }
        if choice.reachesEarlyVenue {
            if profile == .extendedOptions { return HoursSentences.optionsNotAroundTheClock }
            if tif != .day && tif != .gtc { return HoursSentences.alwaysDayAndGTCOnly }
            if !hasEarlySession { return HoursSentences.notTradedAroundTheClock }
        }

        let nowWall = EasternWallTime(date: now)
        let d = nowWall.calendarDate
        let currentSession = session(wallTime: nowWall)
        let isCoveredNow = choice.covers(currentSession)
        let currentTradeDate = tradeDate(wallTime: nowWall)

        let nextStart = seekTransition(from: nowWall) { candidate in
            choice.covers(session(wallTime: candidate))
        }
        let currentWindowEnd: EasternWallTime
        if profile == .extendedOptions && choice == .extended && isCoveredNow {
            currentWindowEnd = EasternWallTime(
                calendarDate: currentTradeDate,
                minuteOfDay: choice.closingMinute(on: currentTradeDate, schedule: self)
            )
        } else {
            currentWindowEnd = seekTransition(from: nowWall) { candidate in
                !choice.covers(session(wallTime: candidate)) || tradeDate(wallTime: candidate) != currentTradeDate
            }
        }

        let startsSentencePrefix = "Starts \(relativeTimePhrase(fromDay: d, to: nextStart, atPrefix: "at "))"
        let endPhraseNoAt = relativeTimePhrase(fromDay: d, to: currentWindowEnd, atPrefix: "")
        // A day that ends before the usual time says why.
        let early = isHalfDay(currentTradeDate) ? ": the market closes early" : ""

        if choice.reachesEarlyVenue {
            let words = choice == .always ? "day and night, weekends too" : "in the Early hour and at weekends"
            if tif == .gtc {
                return "\(isCoveredNow ? "Working now," : "\(startsSentencePrefix), then") \(words), until it fills or you cancel it."
            }
            guard isCoveredNow else { return "\(startsSentencePrefix)." }
            let end = relativeTimePhrase(fromDay: d, to: currentWindowEnd, atPrefix: "at ")
            if currentSession == .weekend { return "Working now, through the weekend. Ends \(end)." }
            let goesOn = choice == .always && weekend(after: currentTradeDate) != nil ? " GTC goes on through the weekend." : ""
            return "Working now. Ends \(end)\(early).\(goesOn)"
        }

        if tif.isRegularHoursOnly {
            if choice == .extended && tif != .ioc {
                return HoursSentences.rthOnlyTifs
            }
            if tif == .opg {
                let nextOpen = seekTransition(from: nowWall) { candidate in
                    isTradingDay(candidate.calendarDate)
                        && candidate.minuteOfDay == (regularOpenMinute(on: candidate.calendarDate) ?? 570)
                }
                return "Waits for the opening auction \(relativeTimePhrase(fromDay: d, to: nextOpen, atPrefix: "at "))."
            }
            if isCoveredNow {
                return tif == .ioc
                    ? "Works now: fills what it can at once and cancels the rest."
                    : "Works now: fills in full at once or is cancelled."
            }
            return "Outside its hours now: IB would cancel it at once."
        }

        if tif == .day {
            if isCoveredNow {
                if profile == .extendedOptions {
                    return "Works now until \(endPhraseNoAt)."
                }
                return "Working now. Ends \(relativeTimePhrase(fromDay: d, to: currentWindowEnd, atPrefix: "at "))\(early)."
            }
            return "\(startsSentencePrefix)."
        }

        // GTC or GTD
        let regOpenText = KeelFormat.timeOfDay(minute: defaultRegularOpenMinute)
        let regCloseText = KeelFormat.timeOfDay(minute: defaultRegularCloseMinute)
        let dailyWindowWords: String
        if choice == .regular {
            dailyWindowWords = "from \(regOpenText) to \(regCloseText) ET"
        } else if profile == .extendedOptions {
            if defaultPreMarketOpenMinute < defaultRegularOpenMinute
                && defaultPreMarketCloseMinute > defaultPreMarketOpenMinute {
                let preSpan = Self.formatMinuteRange(
                    start: defaultPreMarketOpenMinute,
                    end: defaultPreMarketCloseMinute
                )
                let mainSpan = Self.formatMinuteRange(
                    start: defaultRegularOpenMinute,
                    end: defaultExtendedCloseMinute
                )
                dailyWindowWords = "from \(preSpan) and \(mainSpan) ET"
            } else {
                let mainSpan = Self.formatMinuteRange(
                    start: defaultRegularOpenMinute,
                    end: defaultExtendedCloseMinute
                )
                dailyWindowWords = "from \(mainSpan) ET"
            }
        } else {
            dailyWindowWords = "from 9:00 PM the evening before to 8:00 PM ET"
        }
        let gtdSuffix = (tif == .gtd) ? " until its date" : ""
        let recurringSpan = "every trading day \(dailyWindowWords)\(gtdSuffix)."

        if isCoveredNow {
            return "Working now, and \(recurringSpan)"
        }
        return "\(startsSentencePrefix), then \(recurringSpan)"
    }

    /// Finds the next Eastern wall-clock instant after `now` at which `choice` is open according to this schedule (`PLAN.md` T23 §4–5).
    public func nextOpen(
        for choice: TradingHoursChoice = .regular,
        from now: Date
    ) -> EasternWallTime {
        let nowWall = EasternWallTime(date: now)
        if profile == .regularHoursOnly || choice == .regular {
            return seekTransition(from: nowWall) { candidate in
                session(wallTime: candidate) == .regular
            }
        }
        return seekTransition(from: nowWall) { candidate in
            choice.covers(session(wallTime: candidate))
        }
    }

    /// Formats the next open time relative to `now` (e.g. `"9:30 AM ET"`, `"9:30 AM ET tomorrow"`, or `"Monday 9:30 AM ET"`).
    public func nextOpenPhrase(
        for choice: TradingHoursChoice = .regular,
        from now: Date
    ) -> String {
        let nowWall = EasternWallTime(date: now)
        let target = nextOpen(for: choice, from: now)
        return relativeTimePhrase(fromDay: nowWall.calendarDate, to: target, atPrefix: "")
    }

    // MARK: - Internal Boundary Search & NYSE Calendar Rules

    func relativeTimePhrase(
        fromDay anchorDay: TradeDate,
        to target: EasternWallTime,
        atPrefix: String
    ) -> String {
        let formattedTime = target.timeLabel
        if target.calendarDate == anchorDay {
            return "\(atPrefix)\(formattedTime) ET"
        }
        if target.calendarDate == anchorDay.addingCalendarDays(1) && isTradingDay(target.calendarDate) {
            return "\(atPrefix)\(formattedTime) ET tomorrow"
        }
        return "\(target.calendarDate.weekday.fullName) \(formattedTime) ET"
    }

    private static func formatMinuteRange(start: Int, end: Int) -> String {
        let startLabel = KeelFormat.timeOfDay(minute: start)
        let endLabel = KeelFormat.timeOfDay(minute: end)
        let startMeridiem = (start < 720) ? " AM" : " PM"
        let endMeridiem = (end < 720) ? " AM" : " PM"
        if startMeridiem == endMeridiem && startLabel.hasSuffix(startMeridiem) {
            return "\(startLabel.dropLast(startMeridiem.count)) to \(endLabel)"
        }
        return "\(startLabel) to \(endLabel)"
    }

    private func candidateBoundaries(on day: TradeDate) -> [Int] {
        var set: Set<Int> = [0, 240, 450, 565, 570, 780, 795, 960, 975, 1_020, TradeDate.rollMinuteET, Self.overnightStartMinute]
        if let preOpen = preMarketOpenMinute(on: day) {
            set.insert(preOpen)
        }
        if let preClose = preMarketCloseMinute(on: day) {
            set.insert(preClose)
        }
        if let open = regularOpenMinute(on: day) {
            set.insert(open)
        }
        if let close = regularCloseMinute(on: day) {
            set.insert(close)
        }
        if let afterClose = afterHoursCloseMinute(on: day) {
            set.insert(afterClose)
        }
        if let start = eveningStartMinute(onCalendarDay: day) { set.insert(start) }
        for summaryDate in [day, day.addingCalendarDays(1)] {
            if let parsed = parsedOverrides[summaryDate] {
                for interval in parsed.tradingIntervals {
                    if interval.start.calendarDate == day {
                        set.insert(interval.start.minuteOfDay)
                    }
                    if interval.end.calendarDate == day {
                        set.insert(interval.end.minuteOfDay)
                    }
                }
            }
        }
        return set.sorted()
    }

    private func seekTransition(
        from start: EasternWallTime,
        where predicate: (EasternWallTime) -> Bool
    ) -> EasternWallTime {
        var day = start.calendarDate
        var minThreshold = start.minuteOfDay
        for _ in 0..<21 {
            for boundary in candidateBoundaries(on: day) where boundary > minThreshold {
                let candidate = EasternWallTime(calendarDate: day, minuteOfDay: boundary)
                if predicate(candidate) {
                    return candidate
                }
            }
            day = day.addingCalendarDays(1)
            minThreshold = -1
        }
        return EasternWallTime(calendarDate: day, minuteOfDay: 0)
    }

    // MARK: - Algorithmic US NYSE Holiday & Half-Day Rules

    internal static func standardNYSEHolidayName(on date: TradeDate) -> String? {
        guard date.weekday.isWeekday else { return nil }
        let y = date.year
        let m = date.month
        let d = date.day

        // 1. New Year's Day (Jan 1; observed Mon Jan 2 when Jan 1 is Sunday; NYSE does not close Fri Dec 31 when Jan 1 is Saturday)
        if m == 1 && d == 1 {
            return "New Year\u{2019}s Day"
        }
        if m == 1 && d == 2 && date.weekday == .monday {
            return "New Year\u{2019}s Day"
        }

        // 2. Martin Luther King Jr. Day (3rd Monday of January, observed by NYSE since 1998)
        if y >= 1998 && m == 1 && date.weekday == .monday && (15...21).contains(d) {
            return "Martin Luther King Jr. Day"
        }

        // 3. Presidents' Day / Washington's Birthday (3rd Monday of February)
        if m == 2 && date.weekday == .monday && (15...21).contains(d) {
            return "Presidents\u{2019} Day"
        }

        // 4. Good Friday (2 calendar days before Easter Sunday)
        let goodFriday = easterSunday(year: y).addingCalendarDays(-2)
        if date == goodFriday {
            return "Good Friday"
        }

        // 5. Memorial Day (last Monday of May)
        if m == 5 && date.weekday == .monday && d >= 25 {
            return "Memorial Day"
        }

        // 6. Juneteenth National Independence Day (June 19, observed by NYSE since 2022; Fri Jun 18 if Sat, Mon Jun 20 if Sun)
        if y >= 2022 && m == 6 {
            if (d == 19) || (d == 18 && date.weekday == .friday) || (d == 20 && date.weekday == .monday) {
                return "Juneteenth"
            }
        }

        // 7. Independence Day (July 4; Fri Jul 3 if Sat, Mon Jul 5 if Sun)
        if m == 7 {
            if (d == 4) || (d == 3 && date.weekday == .friday) || (d == 5 && date.weekday == .monday) {
                return "Independence Day"
            }
        }

        // 8. Labor Day (1st Monday of September)
        if m == 9 && date.weekday == .monday && (1...7).contains(d) {
            return "Labor Day"
        }

        // 9. Thanksgiving Day (4th Thursday of November)
        if m == 11 && date.weekday == .thursday && (22...28).contains(d) {
            return "Thanksgiving"
        }

        // 10. Christmas Day (Dec 25; Fri Dec 24 if Sat, Mon Dec 26 if Sun)
        if m == 12 {
            if (d == 25) || (d == 24 && date.weekday == .friday) || (d == 26 && date.weekday == .monday) {
                return "Christmas"
            }
        }

        return nil
    }

    internal static func isStandardNYSEHalfDay(_ date: TradeDate) -> Bool {
        guard date.weekday.isWeekday, standardNYSEHolidayName(on: date) == nil else {
            return false
        }
        let m = date.month
        let d = date.day

        // 1. Day after Thanksgiving (Black Friday: Friday after the 4th Thursday of November)
        if m == 11 && date.weekday == .friday {
            let yesterday = date.addingCalendarDays(-1)
            if (22...28).contains(yesterday.day) {
                return true
            }
        }

        // 2. Christmas Eve (Dec 24 when a trading weekday, i.e., Mon–Thu; when Dec 24 is Friday, Dec 25 is Saturday so Dec 24 is the Christmas holiday itself)
        if m == 12 && d == 24 {
            return true
        }

        // 3. July 3 before an Independence Day in the week. When July 3 is the observed holiday itself, July 2 is a full day.
        if m == 7 && d == 3 {
            return true
        }

        return false
    }

    /// Anonymous Gregorian algorithm (Meeus/Jones/Butcher) computing Easter Sunday for `year`.
    internal static func easterSunday(year: Int) -> TradeDate {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1
        return TradeDate(year: year, month: month, day: day)
    }
}

extension Contract {
    /// Convenience accessor returning this contract's `SessionSchedule` (parsing `tradingHours` and `liquidHours` when present).
    public func sessionSchedule(timeZoneId: String? = nil, hasEarlySession: Bool? = nil) -> SessionSchedule {
        SessionSchedule.schedule(for: self, timeZoneId: timeZoneId, hasEarlySession: hasEarlySession)
    }
}
