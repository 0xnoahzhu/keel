import Foundation

/// Decomposed market coordinate of an instant on a `TradingCalendar` (`PLAN.md` `T26`).
public struct TradingMoment: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let wallTime: EasternWallTime
    public let tradeDate: TradeDate
    public let session: SessionKind
    /// Minute offset relative to `00:00` ET on `tradeDate` (negative during the preceding evening's Early/Overnight sessions, e.g. `-240..<0` or `-360..<0` on Sunday evening).
    public let relativeMinuteET: Int

    public init(
        timestamp: Date,
        wallTime: EasternWallTime,
        tradeDate: TradeDate,
        session: SessionKind,
        relativeMinuteET: Int
    ) {
        self.timestamp = timestamp
        self.wallTime = wallTime
        self.tradeDate = tradeDate
        self.session = session
        self.relativeMinuteET = relativeMinuteET
    }

    public var calendarDate: TradeDate { wallTime.calendarDate }
    public var calendarMinuteET: Int { wallTime.minuteOfDay }
}

/// Active session descriptor within a `TradeDate`, naming exact `TradeDate` and Eastern wall-clock endpoints (`PLAN.md` `T26`).
public struct TradeDaySession: Sendable, Hashable, Codable, Identifiable {
    public let session: SessionKind
    public let label: String
    public let tradeDate: TradeDate
    public let start: EasternWallTime
    public let end: EasternWallTime
    public let timeRangeText: String
    public let durationHours: Double

    public init(
        session: SessionKind,
        label: String? = nil,
        tradeDate: TradeDate,
        start: EasternWallTime,
        end: EasternWallTime,
        timeRangeText: String? = nil,
        durationHours: Double? = nil
    ) {
        self.session = session
        self.label = label ?? session.label
        self.tradeDate = tradeDate
        self.start = start
        self.end = end
        self.timeRangeText = timeRangeText ?? "\(start.timeLabel) \u{2013} \(end.timeLabel)"
        self.durationHours = durationHours ?? (Double(max(0, end.linearMinute - start.linearMinute)) / 60.0)
    }

    public init(segment: SessionSegment) {
        self.init(
            session: segment.kind,
            label: segment.label,
            tradeDate: segment.tradeDate,
            start: segment.start,
            end: segment.end,
            timeRangeText: segment.timeRangeLabel,
            durationHours: segment.hoursLong
        )
    }

    public var id: String {
        "\(session.rawValue)-\(start.linearMinute)"
    }

    public var startDate: TradeDate { start.calendarDate }
    public var startMinuteET: Int { start.minuteOfDay }
    public var endDate: TradeDate { end.calendarDate }
    public var endMinuteET: Int { end.minuteOfDay }

    public var startRelativeMinuteET: Int {
        start.calendarDate.calendarDays(from: tradeDate) * 1_440 + start.minuteOfDay
    }

    public var endRelativeMinuteET: Int {
        end.calendarDate.calendarDays(from: tradeDate) * 1_440 + end.minuteOfDay
    }

    public var startTimestamp: Date { start.toDate() }
    public var endTimestamp: Date { end.toDate() }
}

/// Complete schedule summary for one `TradeDate` over a `SessionSchedule` (`PLAN.md` `T26`).
public struct TradeDayInfo: Sendable, Hashable, Codable, Identifiable {
    public let tradeDate: TradeDate
    public let label: String
    public let shortLabel: String
    public let fullLabel: String
    public let isTradingDay: Bool
    public let isHalfDay: Bool
    public let holidayName: String?
    public let openMinuteET: Int?
    public let closeMinuteET: Int?
    public let extendedCloseMinuteET: Int?
    public let startsAt: EasternWallTime?
    public let startsLabel: String?
    public let endsAt: EasternWallTime?
    public let sessions: [TradeDaySession]

    public init(
        tradeDate: TradeDate,
        label: String? = nil,
        shortLabel: String? = nil,
        fullLabel: String? = nil,
        isTradingDay: Bool,
        isHalfDay: Bool,
        holidayName: String? = nil,
        openMinuteET: Int? = nil,
        closeMinuteET: Int? = nil,
        extendedCloseMinuteET: Int? = nil,
        startsAt: EasternWallTime? = nil,
        startsLabel: String? = nil,
        endsAt: EasternWallTime? = nil,
        sessions: [TradeDaySession] = []
    ) {
        self.tradeDate = tradeDate
        self.label = label ?? tradeDate.label
        self.shortLabel = shortLabel ?? tradeDate.shortLabel
        self.fullLabel = fullLabel ?? tradeDate.fullLabel
        self.isTradingDay = isTradingDay
        self.isHalfDay = isHalfDay
        self.holidayName = holidayName
        self.openMinuteET = openMinuteET
        self.closeMinuteET = closeMinuteET
        self.extendedCloseMinuteET = extendedCloseMinuteET
        self.startsAt = startsAt
        self.startsLabel = startsLabel
        self.endsAt = endsAt
        self.sessions = sessions
    }

    public var id: TradeDate { tradeDate }
}

/// Single day cell in the Sunday-first monthly Day Replay calendar grid (`PLAN.md` `T26`).
public struct ReplayCalendarCell: Sendable, Hashable, Codable, Identifiable {
    public let dayOfMonth: Int
    public let tradeDate: TradeDate
    public let weekday: TradeDate.Weekday
    public let isTradingDay: Bool
    public let isHalfDay: Bool
    public let holidayName: String?
    public let dayPnL: Double?
    public let isInDisplayedMonth: Bool
    public let isToday: Bool
    public let isFuture: Bool

    public init(
        dayOfMonth: Int,
        tradeDate: TradeDate,
        weekday: TradeDate.Weekday? = nil,
        isTradingDay: Bool,
        isHalfDay: Bool,
        holidayName: String? = nil,
        dayPnL: Double? = nil,
        isInDisplayedMonth: Bool,
        isToday: Bool = false,
        isFuture: Bool = false
    ) {
        self.dayOfMonth = dayOfMonth
        self.tradeDate = tradeDate
        self.weekday = weekday ?? tradeDate.weekday
        self.isTradingDay = isTradingDay
        self.isHalfDay = isHalfDay
        self.holidayName = holidayName
        self.dayPnL = dayPnL
        self.isInDisplayedMonth = isInDisplayedMonth
        self.isToday = isToday
        self.isFuture = isFuture
    }

    public var id: TradeDate { tradeDate }
}

/// Pure trade-date and trading-session calendar parameterized strictly over a `SessionSchedule` and a `KeelClock` (`PLAN.md` `T26`).
///
/// Uses `TradeDate` everywhere with zero reference to any sample day or day-offset count.
public struct TradingCalendar: Sendable {
    public let schedule: SessionSchedule
    public let clock: any KeelClock

    public init(
        schedule: SessionSchedule = .usEquities,
        clock: any KeelClock
    ) {
        self.schedule = schedule
        self.clock = clock
    }

    public init(
        schedule: SessionSchedule = .usEquities,
        fixedNow: Date
    ) {
        self.schedule = schedule
        self.clock = TestClock(now: fixedNow)
    }

    /// Returns a copy of this calendar using `updatedSchedule` over the same `clock`.
    public func withSchedule(_ updatedSchedule: SessionSchedule) -> TradingCalendar {
        TradingCalendar(schedule: updatedSchedule, clock: clock)
    }

    // MARK: - Current Moment & Today's Trade Date

    public var now: Date {
        clock.now
    }

    public var wallTimeNow: EasternWallTime {
        EasternWallTime(date: clock.now)
    }

    public var currentMinuteET: Int {
        wallTimeNow.minuteOfDay
    }

    /// Today's active `TradeDate` according to `schedule` and `clock.now` (rolling at `8:00 PM` ET, or Sunday `6:00 PM` ET for a trading Monday).
    public var today: TradeDate {
        schedule.tradeDate(at: clock.now)
    }

    /// Active `SessionKind` at `clock.now`.
    public var currentSession: SessionKind {
        schedule.session(at: clock.now)
    }

    /// Live toolbar/status session summary at `clock.now`.
    public var currentSessionInfo: SessionInfo {
        schedule.sessionInfo(at: clock.now)
    }

    /// Full `TradingMoment` at `clock.now`.
    public var currentMoment: TradingMoment {
        moment(at: clock.now)
    }

    // MARK: - Moment Classification (`TradeDate` and `SessionKind`)

    /// Which `TradeDate` an arbitrary `instant` belongs to.
    public func tradeDate(at instant: Date) -> TradeDate {
        schedule.tradeDate(at: instant)
    }

    /// Which `TradeDate` an Eastern `wallTime` belongs to.
    public func tradeDate(wallTime: EasternWallTime) -> TradeDate {
        schedule.tradeDate(wallTime: wallTime)
    }

    /// Which `SessionKind` an arbitrary `instant` belongs to.
    public func session(at instant: Date) -> SessionKind {
        schedule.session(at: instant)
    }

    /// Which `SessionKind` an Eastern `wallTime` belongs to.
    public func session(wallTime: EasternWallTime) -> SessionKind {
        schedule.session(wallTime: wallTime)
    }

    /// Resolves `instant` into its `TradeDate`, `SessionKind`, `EasternWallTime`, and relative minute offset within `tradeDate`.
    public func moment(at instant: Date) -> TradingMoment {
        let wall = EasternWallTime(date: instant)
        let owningDate = schedule.tradeDate(wallTime: wall)
        let sess = schedule.session(wallTime: wall)
        let relMinute = wall.calendarDate.calendarDays(from: owningDate) * 1_440 + wall.minuteOfDay
        return TradingMoment(
            timestamp: instant,
            wallTime: wall,
            tradeDate: owningDate,
            session: sess,
            relativeMinuteET: relMinute
        )
    }

    /// Converts a `(tradeDate, relativeMinuteET)` pair (such as `-240` for `8:00 PM` the evening before) into an absolute `Date`.
    public func timestamp(for tradeDate: TradeDate, relativeMinuteET: Int, second: Int = 0) -> Date {
        tradeDate.easternDate(minuteOfDay: relativeMinuteET, second: second)
    }

    // MARK: - Trading Day Navigation, Half Days, and Holidays

    public func isTradingDay(_ date: TradeDate) -> Bool {
        schedule.isTradingDay(date)
    }

    public func isHalfDay(_ date: TradeDate) -> Bool {
        schedule.isHalfDay(date)
    }

    public func holidayName(on date: TradeDate) -> String? {
        schedule.holidayName(on: date)
    }

    /// Nearest trading day strictly before `date`.
    public func previousTradingDay(before date: TradeDate) -> TradeDate {
        var cursor = date.addingCalendarDays(-1)
        for _ in 0..<366 {
            if schedule.isTradingDay(cursor) {
                return cursor
            }
            cursor = cursor.addingCalendarDays(-1)
        }
        return schedule.previousTradingDay(before: date)
    }

    /// Nearest trading day strictly after `date`.
    public func nextTradingDay(after date: TradeDate) -> TradeDate {
        var cursor = date.addingCalendarDays(1)
        for _ in 0..<366 {
            if schedule.isTradingDay(cursor) {
                return cursor
            }
            cursor = cursor.addingCalendarDays(1)
        }
        return schedule.nextTradingDay(after: date)
    }

    /// Returns up to `count` active trading days ending on or before `endDate` (defaulting to `today`), oldest first.
    public func tradingDays(count: Int, endingAt endDate: TradeDate? = nil) -> [TradeDate] {
        guard count > 0 else { return [] }
        let anchor = endDate ?? today
        var cursor = schedule.isTradingDay(anchor) ? anchor : previousTradingDay(before: anchor)
        var reversed: [TradeDate] = []
        reversed.reserveCapacity(count)
        reversed.append(cursor)
        while reversed.count < count {
            let prev = previousTradingDay(before: cursor)
            if prev >= cursor {
                break
            }
            reversed.append(prev)
            cursor = prev
        }
        return reversed.reversed()
    }

    /// Counts the signed number of active trading days from `start` to `end` (`0` when `start == end`, positive when `end > start`).
    public func tradingDaysDistance(from start: TradeDate, to end: TradeDate) -> Int {
        if start == end { return 0 }
        if start < end {
            var count = 0
            var cursor = start.addingCalendarDays(1)
            while cursor <= end {
                if schedule.isTradingDay(cursor) {
                    count += 1
                }
                cursor = cursor.addingCalendarDays(1)
            }
            return count
        } else {
            return -tradingDaysDistance(from: end, to: start)
        }
    }

    public func regularOpenMinuteET(on date: TradeDate) -> Int? {
        schedule.regularOpenMinute(on: date)
    }

    public func closeMinuteET(on date: TradeDate) -> Int? {
        schedule.regularCloseMinute(on: date)
    }

    public func extendedCloseMinuteET(on date: TradeDate) -> Int? {
        schedule.afterHoursCloseMinute(on: date)
    }

    // MARK: - Sessions and Summary of a Trade Date

    /// Ordered segments of `tradeDate` on `schedule` (including any trailing `.closed` segment on a half day).
    public func segments(of tradeDate: TradeDate) -> [SessionSegment] {
        schedule.segments(for: tradeDate)
    }

    /// Ordered active trading sessions of `tradeDate` with their start/end times and durations (excluding `.closed` gaps).
    public func sessions(of tradeDate: TradeDate) -> [TradeDaySession] {
        schedule.segments(for: tradeDate)
            .filter { $0.kind != .closed }
            .map(TradeDaySession.init(segment:))
    }

    /// Builds the complete `TradeDayInfo` summary for `tradeDate` (defaulting to `today`).
    public func dayInfo(for tradeDate: TradeDate? = nil) -> TradeDayInfo {
        let td = tradeDate ?? today
        let trading = schedule.isTradingDay(td)
        let half = schedule.isHalfDay(td)
        let holiday = schedule.holidayName(on: td)
        let openMin = trading ? schedule.regularOpenMinute(on: td) : nil
        let closeMin = trading ? schedule.regularCloseMinute(on: td) : nil
        let extCloseMin = trading ? schedule.afterHoursCloseMinute(on: td) : nil
        let activeSessions = trading ? sessions(of: td) : []
        let firstStart = activeSessions.first?.start
        let lastEnd = activeSessions.last?.end
        let startsLabel = firstStart.map { "\($0.calendarDate.weekday.shortName) \($0.timeLabel)" }

        return TradeDayInfo(
            tradeDate: td,
            label: td.label,
            shortLabel: td.shortLabel,
            fullLabel: td.fullLabel,
            isTradingDay: trading,
            isHalfDay: half,
            holidayName: holiday,
            openMinuteET: openMin,
            closeMinuteET: closeMin,
            extendedCloseMinuteET: extCloseMin,
            startsAt: firstStart,
            startsLabel: startsLabel,
            endsAt: lastEnd,
            sessions: activeSessions
        )
    }

    // MARK: - Monthly Replay Calendar Grid

    /// Builds the Sunday-first monthly replay calendar weeks (`7` `ReplayCalendarCell`s per week) for `(year, month)` (`month` in `1...12`), attaching known `dayPnLByDate` values solely on non-future trading days.
    public func replayCalendar(
        year: Int,
        month: Int,
        dayPnLByDate: [TradeDate: Double] = [:]
    ) -> [[ReplayCalendarCell]] {
        let clampedMonth = min(12, max(1, month))
        let firstOfMonth = TradeDate(year: year, month: clampedMonth, day: 1)
        let nextMonthFirst = TradeDate(year: year, month: clampedMonth + 1, day: 1)
        let currentToday = today

        var weekStart = firstOfMonth.addingCalendarDays(-firstOfMonth.weekday.rawValue)
        var weeks: [[ReplayCalendarCell]] = []

        while weekStart < nextMonthFirst {
            var week: [ReplayCalendarCell] = []
            week.reserveCapacity(7)
            for dayIndex in 0..<7 {
                let date = weekStart.addingCalendarDays(dayIndex)
                let trading = schedule.isTradingDay(date)
                let half = schedule.isHalfDay(date)
                let holiday = schedule.holidayName(on: date)
                let isFuture = date > currentToday
                let isToday = date == currentToday
                let inMonth = date >= firstOfMonth && date < nextMonthFirst
                let pnl = (trading && !isFuture) ? dayPnLByDate[date] : nil

                week.append(
                    ReplayCalendarCell(
                        dayOfMonth: date.day,
                        tradeDate: date,
                        weekday: date.weekday,
                        isTradingDay: trading,
                        isHalfDay: half,
                        holidayName: holiday,
                        dayPnL: pnl,
                        isInDisplayedMonth: inMonth,
                        isToday: isToday,
                        isFuture: isFuture
                    )
                )
            }
            weeks.append(week)
            weekStart = weekStart.addingCalendarDays(7)
        }
        return weeks
    }
}
