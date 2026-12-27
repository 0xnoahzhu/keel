import Foundation

/// The hours that IBKR fills itself: the `tradingHours` of a stock on the exchange `EARLY` (`HOURS-SPEC.md` §1). A range inside one
/// evening is the Early hour, a range over a Saturday is the Weekend. A stock without a contract there has neither.
public struct AroundTheClockHours: Sendable, Hashable, Codable {
    /// Every range IBKR named, in the order of time.
    public let intervals: [HoursInterval]
    public let isTraded: Bool

    /// IBKR does not trade the stock around the clock: the question for its contract on `EARLY` ended with 200.
    public static let notTraded = AroundTheClockHours(intervals: [])

    /// IBKR trades the stock around the clock and named no hours: those of the calendar count.
    public static let unnamed = AroundTheClockHours(intervals: [], isTraded: true)

    public init(intervals: [HoursInterval]) {
        self.init(intervals: intervals, isTraded: !intervals.isEmpty)
    }

    private init(intervals: [HoursInterval], isTraded: Bool) {
        self.intervals = intervals.sorted { $0.start < $1.start }
        self.isTraded = isTraded
    }

    /// Reads the hours string of the contract on `EARLY`, such as `"20261223:2000-20261223:2100;20261225:2000-20261227:2100"`.
    public init(tradingHours: String?, timeZoneId: String? = nil) throws(HoursParseError) {
        self.init(intervals: try HoursParser.intervals(of: tradingHours, timeZoneId: timeZoneId))
    }

    /// Whether the list reaches `day`, so that an evening without a range on it is one without trading.
    func lists(_ day: TradeDate) -> Bool {
        guard let first = intervals.first, let last = intervals.last else { return false }
        return day >= first.start.calendarDate && day <= last.end.calendarDate
    }

    /// The Early hour of the evening of `day`.
    func early(onEveningOf day: TradeDate) -> HoursInterval? {
        intervals.first { !$0.isWeekend && $0.start.calendarDate == day }
    }
}

/// Since when IBKR trades at weekends, for the days that no hours of a contract name.
public struct WeekendTrading: Sendable, Hashable, Codable {
    /// The first Friday whose evening opened a weekend; `nil` where nobody trades at weekends.
    public let firstFriday: TradeDate?
    /// When the Early session of a Sunday began before there were weekends (minute of the day); `nil` where it had none.
    public let sundayEarlyStartMinute: Int?

    public init(firstFriday: TradeDate?, sundayEarlyStartMinute: Int?) {
        self.firstFriday = firstFriday
        self.sundayEarlyStartMinute = sundayEarlyStartMinute
    }

    /// The first weekend began on Friday 2026-12-18; until then the Early session of a Sunday began at 6:00 PM (`HOURS-SPEC.md` §1).
    public static let ibkr = WeekendTrading(firstFriday: TradeDate(year: 2026, month: 12, day: 18), sundayEarlyStartMinute: 18 * 60)
}

extension SessionSchedule {
    /// This schedule with what IBKR said about the stock on the exchange `EARLY`.
    public func applying(aroundTheClock hours: AroundTheClockHours) -> SessionSchedule {
        guard profile == .usEquities else { return self }
        return copy(hasEarlySession: hours.isTraded, aroundTheClock: hours)
    }

    /// This schedule for a market whose weekends began at another time.
    public func applying(weekendTrading: WeekendTrading) -> SessionSchedule {
        copy(weekendTrading: weekendTrading)
    }

    private func copy(
        hasEarlySession: Bool? = nil,
        aroundTheClock: AroundTheClockHours? = nil,
        weekendTrading: WeekendTrading? = nil
    ) -> SessionSchedule {
        SessionSchedule(
            profile: profile,
            hasEarlySession: hasEarlySession ?? self.hasEarlySession,
            defaultPreMarketOpenMinute: defaultPreMarketOpenMinute,
            defaultPreMarketCloseMinute: defaultPreMarketCloseMinute,
            defaultRegularOpenMinute: defaultRegularOpenMinute,
            defaultRegularCloseMinute: defaultRegularCloseMinute,
            defaultExtendedCloseMinute: defaultExtendedCloseMinute,
            afterHoursDurationMinutes: afterHoursDurationMinutes,
            customHolidays: customHolidays,
            customHalfDays: customHalfDays,
            parsedOverrides: parsedOverrides,
            aroundTheClock: aroundTheClock ?? self.aroundTheClock,
            weekendTrading: weekendTrading ?? ownWeekendTrading
        )
    }

    /// The weekend session that belongs to `tradeDate`: Friday 8:00 PM to Sunday 9:00 PM before a Monday, longer before a Monday
    /// without trading where IBKR says so. `nil` where the hours name none.
    public func weekend(before tradeDate: TradeDate) -> HoursInterval? {
        guard profile == .usEquities, hasEarlySession else { return nil }
        let friday = tradeDate.addingCalendarDays(-3)
        if let aroundTheClock {
            if let named = aroundTheClock.intervals.first(where: { $0.isWeekend && self.tradeDate(wallTime: $0.start) == tradeDate }) {
                return named
            }
            if aroundTheClock.lists(friday) { return nil }
        }
        if let named = parsedOverrides[tradeDate]?.tradingIntervals.first(where: \.isWeekend) { return named }
        guard tradeDate.weekday == .monday, isTradingDay(tradeDate),
              let first = weekendTrading.firstFriday, friday >= first else { return nil }
        return try? HoursInterval(
            start: EasternWallTime(calendarDate: friday, minuteOfDay: TradeDate.rollMinuteET),
            end: EasternWallTime(calendarDate: tradeDate.addingCalendarDays(-1), minuteOfDay: Self.overnightStartMinute)
        )
    }

    /// The weekend that begins where `tradeDate` ends: the bar of a Friday goes on with it.
    public func weekend(after tradeDate: TradeDate) -> HoursInterval? {
        guard let weekend = weekend(before: nextTradingDay(after: tradeDate)),
              weekend.start.calendarDate == tradeDate, weekend.start.minuteOfDay == TradeDate.rollMinuteET else { return nil }
        return weekend
    }

    /// What stands before the Overnight session of `tradeDate`: the weekend or the Early hour of the evening before.
    func opening(of tradeDate: TradeDate) -> (kind: SessionKind, interval: HoursInterval)? {
        guard profile == .usEquities, hasEarlySession, isTradingDay(tradeDate) else { return nil }
        if let weekend = weekend(before: tradeDate) { return (.weekend, weekend) }
        let evening = tradeDate.addingCalendarDays(-1)
        if let aroundTheClock, aroundTheClock.lists(evening) {
            return aroundTheClock.early(onEveningOf: evening).map { (.early, $0) }
        }
        if let parsed = parsedOverrides[tradeDate], !parsed.tradingIntervals.isEmpty,
           !parsed.includesEarlyInTradingHours, !parsed.hasEarlyPauseGap {
            return nil
        }
        let start: Int
        if evening.weekday == .sunday {
            guard let sundayStart = weekendTrading.sundayEarlyStartMinute,
                  weekendTrading.firstFriday.map({ evening < $0 }) ?? true else { return nil }
            start = sundayStart
        } else {
            start = TradeDate.rollMinuteET
        }
        let interval = try? HoursInterval(
            start: EasternWallTime(calendarDate: evening, minuteOfDay: start),
            end: EasternWallTime(calendarDate: evening, minuteOfDay: Self.overnightStartMinute)
        )
        return interval.map { (.early, $0) }
    }

    /// 9:00 PM: the exchanges open the trade date.
    static let overnightStartMinute = 1_260

    /// The day a moment is named by on result cards and on History (`A200`):
    /// the New York calendar day while a weekend session lasts (`ChartDayBlock.of`),
    /// and the trade date at every other time (weekday evenings after 8:00 PM and Sunday from 9:00 PM on included).
    public func namedDay(at moment: Date) -> TradeDate {
        namedDay(wallTime: EasternWallTime(date: moment))
    }

    /// The named day of an Eastern wall time (`A200`).
    public func namedDay(wallTime: EasternWallTime) -> TradeDate {
        let block = ChartDayBlock.of(wallTime: wallTime, schedule: self)
        return block.isWeekend ? wallTime.calendarDate : block.tradeDate
    }

    /// The written day of a trade on result cards (`A200`): the New York calendar day of its `time`
    /// if made during a weekend session, else its `tradeDate`.
    public func namedDay(of trade: RecordedTrade) -> TradeDate {
        let wall = EasternWallTime(date: trade.time)
        return ChartDayBlock.of(wallTime: wall, schedule: self).isWeekend ? wall.calendarDate : trade.tradeDate
    }
}
