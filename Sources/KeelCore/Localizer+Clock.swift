import Foundation
import Synchronization
import KeelDomain

// MARK: - Single Display Clock Door on `Localizer` (`TIME.md`, step A161)

private struct StaticClockLabelsKey: Hashable, Sendable {
    let language: SupportedLanguage
    let clockId: UInt64
}

private struct StaticClockLabels: Sendable {
    let timeColumnHeaderInParens: String
    let timeColumnHeaderSpace: String
    let dateColumnHeader: String
    let timesInZoneNote: String
    let galleryFillTimesTip: String
    let tradingHoursColumnHelp: String
    let regularHoursColumnHelp: String
}

private let staticClockLabelsCache = Mutex<[StaticClockLabelsKey: StaticClockLabels]>([:])

extension Localizer {
    public var isChinese: Bool { language == .simplifiedChinese }

    /// Active zone short name in the current language (`"ET"`, `"HKT"`, `"Singapore"`, or Chinese short name).
    public var clockZoneName: String {
        clock.shortName(isChinese: isChinese)
    }

    /// Short weekday in the current language (`"Sat"` in English or the Chinese short weekday), fast table lookup with zero `DateFormatter` calls.
    public func shortWeekday(_ weekday: TradeDate.Weekday) -> String {
        guard isChinese else { return weekday.shortName }
        switch weekday {
        case .sunday: return "\u{5468}\u{65E5}"
        case .monday: return "\u{5468}\u{4E00}"
        case .tuesday: return "\u{5468}\u{4E8C}"
        case .wednesday: return "\u{5468}\u{4E09}"
        case .thursday: return "\u{5468}\u{56DB}"
        case .friday: return "\u{5468}\u{4E94}"
        case .saturday: return "\u{5468}\u{516D}"
        }
    }

    /// Full weekday in the current language (`"Saturday"` in English or the Chinese full weekday).
    public func longWeekday(_ weekday: TradeDate.Weekday) -> String {
        guard isChinese else { return weekday.fullName }
        switch weekday {
        case .sunday: return "\u{661F}\u{671F}\u{65E5}"
        case .monday: return "\u{661F}\u{671F}\u{4E00}"
        case .tuesday: return "\u{661F}\u{671F}\u{4E8C}"
        case .wednesday: return "\u{661F}\u{671F}\u{4E09}"
        case .thursday: return "\u{661F}\u{671F}\u{56DB}"
        case .friday: return "\u{661F}\u{671F}\u{4E94}"
        case .saturday: return "\u{661F}\u{671F}\u{516D}"
        }
    }

    /// Localized zone label for Settings' Time zone picker (`"New York · market time"`, `"System · New York"`, `"Hong Kong"`, ...).
    public func timeZoneOptionTitle(_ choice: TimeZoneChoice, systemTimeZone: TimeZone) -> String {
        switch choice {
        case .newYork: return string("settings.timeZone.newYork")
        case .system:
            let city = ShownClock(zone: .system, format: clock.format, systemTimeZone: systemTimeZone).city(isChinese: isChinese)
            return slotted("settings.timeZone.system", ["city": city])
        case .chicago: return string("settings.timeZone.chicago")
        case .losAngeles: return string("settings.timeZone.losAngeles")
        case .london: return string("settings.timeZone.london")
        case .frankfurt: return string("settings.timeZone.frankfurt")
        case .hongKong: return string("settings.timeZone.hongKong")
        case .shanghai: return string("settings.timeZone.shanghai")
        case .tokyo: return string("settings.timeZone.tokyo")
        case .singapore: return string("settings.timeZone.singapore")
        case .sydney: return string("settings.timeZone.sydney")
        case .utc: return string("settings.timeZone.utc")
        }
    }

    /// Localized label for Settings' Time format segmented control (`"12-hour"`, `"24-hour"`).
    public func timeFormatTitle(_ choice: TimeFormatChoice) -> String {
        string(choice == .hour12 ? "settings.timeFormat.12h" : "settings.timeFormat.24h")
    }

    // MARK: - Column Headers & Static Zone Labels

    /// Zone word suitable immediately before the Chinese time suffix (space-separated after ASCII names like `"UTC"`).
    private var chineseZonePrefix: String {
        let name = clock.shortNameZH
        return name.last?.isASCII == true ? "\(name) " : name
    }

    private var cachedStaticClockLabels: StaticClockLabels {
        let key = StaticClockLabelsKey(language: language, clockId: clock.identity)
        if let hit = staticClockLabelsCache.withLock({ $0[key] }) { return hit }
        let built: StaticClockLabels
        if clock.isNewYork {
            built = StaticClockLabels(
                timeColumnHeaderInParens: string("portfolio.col.timeET"),
                timeColumnHeaderSpace: string("tradeDetail.timeET"),
                dateColumnHeader: string("history.col.date"),
                timesInZoneNote: string("portfolio.timesInET"),
                galleryFillTimesTip: string("portfolio.gallery.tipTimes"),
                tradingHoursColumnHelp: string("portfolio.column.thr.help"),
                regularHoursColumnHelp: string("portfolio.column.rhr.help")
            )
        } else {
            let zoneArg = isChinese ? chineseZonePrefix : clock.shortNameEN
            built = StaticClockLabels(
                timeColumnHeaderInParens: format("time.col.timeInParens", zoneArg),
                timeColumnHeaderSpace: format("time.col.timeSpace", zoneArg),
                dateColumnHeader: format("time.col.dateInParens", clockZoneName),
                timesInZoneNote: format("time.inZone", zoneArg),
                galleryFillTimesTip: format("time.gallery.tipTimes", zoneArg),
                tradingHoursColumnHelp: format("time.column.thr.help", zoneArg),
                regularHoursColumnHelp: format("time.column.rhr.help", zoneArg)
            )
        }
        staticClockLabelsCache.withLock { cache in
            if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
            cache[key] = built
        }
        return built
    }

    /// Column header in parentheses, e.g. `"Time (ET)"` / `"Time (HKT)"` or the Chinese equivalent.
    public var timeColumnHeaderInParens: String { cachedStaticClockLabels.timeColumnHeaderInParens }

    /// Space-separated column header, e.g. `"Time ET"` / `"Time HKT"` or the Chinese equivalent.
    public var timeColumnHeaderSpace: String { cachedStaticClockLabels.timeColumnHeaderSpace }

    /// History date column header, e.g. `"Date (ET)"` / `"Date (HKT)"` or the Chinese equivalent.
    public var dateColumnHeader: String { cachedStaticClockLabels.dateColumnHeader }

    /// Compact inline zone phrase, e.g. `"times in ET"` / `"times in HKT"` or the Chinese equivalent.
    public var timesInZoneNote: String { cachedStaticClockLabels.timesInZoneNote }

    /// Gallery tooltip describing which time zone the fill timestamps use.
    public var galleryFillTimesTip: String { cachedStaticClockLabels.galleryFillTimesTip }

    /// `"Today's trading hours, New York time"` / `"Today's trading hours, HKT"`.
    public var tradingHoursColumnHelp: String { cachedStaticClockLabels.tradingHoursColumnHelp }

    /// `"Today's regular hours, New York time"` / `"Today's regular hours, HKT"`.
    public var regularHoursColumnHelp: String { cachedStaticClockLabels.regularHoursColumnHelp }

    // MARK: - Formatting Known Moments (`TIME.md` §§2, 4)

    /// Bare local clock time for `instant` (`"2:50 AM"`, `"13:50"`, `"2:52:10 AM"`).
    public func formattedTime(of instant: Date, seconds: Bool = false) -> String {
        clock.time(of: instant, seconds: seconds)
    }

    /// Bare local clock time for an Eastern calendar date and minute.
    public func formattedTime(easternCalendarDate: TradeDate, minuteET: Int, second: Int? = nil) -> String {
        let wall = clock.wallTime(easternCalendarDate: easternCalendarDate, minuteET: minuteET, second: second ?? 0)
        return clock.time(minute: wall.minuteOfDay, second: second != nil ? wall.second : nil)
    }

    /// Local time relative to `referenceDate` (market group date or market today). Prepends short weekday when local date differs (`"Sat 1:48 AM"`).
    public func formattedTime(of instant: Date, relativeTo referenceDate: TradeDate, seconds: Bool = false) -> String {
        clock.time(of: instant, relativeTo: referenceDate, seconds: seconds, isChinese: isChinese)
    }

    /// Eastern calendar date + minute relative to `referenceDate`, prepending short weekday when local date differs.
    public func formattedTime(
        easternCalendarDate: TradeDate,
        minuteET: Int,
        relativeTo referenceDate: TradeDate,
        second: Int? = nil
    ) -> String {
        clock.time(
            easternCalendarDate: easternCalendarDate,
            minuteET: minuteET,
            relativeTo: referenceDate,
            second: second,
            weekday: shortWeekday
        )
    }

    /// Local time with zone short name (`"5:00 AM HKT"`, `"16:00 ET"`, or zone-prefixed in Chinese).
    public func formattedTimeWithZone(of instant: Date, seconds: Bool = false) -> String {
        clock.timeWithZone(of: instant, seconds: seconds, isChinese: isChinese)
    }

    /// Eastern calendar date + minute with zone short name.
    public func formattedTimeWithZone(easternCalendarDate: TradeDate, minuteET: Int, second: Int? = nil) -> String {
        let wall = clock.wallTime(easternCalendarDate: easternCalendarDate, minuteET: minuteET, second: second ?? 0)
        return clock.withZone(clock.time(minute: wall.minuteOfDay, second: second != nil ? wall.second : nil), isChinese: isChinese)
    }

    /// Local time with zone short name, plus weekday prefix when `instant`'s local date differs from `referenceDate`.
    public func formattedTimeWithZone(
        of instant: Date,
        relativeTo referenceDate: TradeDate,
        seconds: Bool = false,
        useLongWeekday: Bool = false
    ) -> String {
        let wall = clock.wallTime(of: instant)
        let base = clock.time(minute: wall.minuteOfDay, second: seconds ? wall.second : nil)
        let zoned = clock.withZone(base, isChinese: isChinese)
        guard wall.date != referenceDate else { return zoned }
        let dayWord = useLongWeekday ? longWeekday(wall.date.weekday) : shortWeekday(wall.date.weekday)
        return "\(dayWord) \(zoned)"
    }

    /// Formats a future/live boundary `instant` relative to `now` (`"5:00 AM HKT"`, `"9:30 AM ET tomorrow"`, `"Monday 10:00 AM HKT"`).
    ///
    /// - In New York time, tomorrow keeps `"tomorrow"` so all existing NY sentences stay identical.
    /// - In non-New-York zones, `"tomorrow"` gives way to the local weekday (`TIME.md` §4).
    public func formattedBoundary(
        _ instant: Date,
        relativeToNow now: Date,
        includeZone: Bool = true,
        useLongWeekday: Bool = true,
        allowTomorrowInNewYork: Bool = true
    ) -> String {
        let nowWall = clock.wallTime(of: now)
        let targetWall = clock.wallTime(of: instant)
        let timeStr = clock.time(minute: targetWall.minuteOfDay)
        let zoned = includeZone ? clock.withZone(timeStr, isChinese: isChinese) : timeStr
        if targetWall.date == nowWall.date {
            return zoned
        }
        if allowTomorrowInNewYork && clock.isNewYork && targetWall.date == nowWall.date.addingCalendarDays(1) {
            if includeZone {
                return format("ticket.when.tomorrow", timeStr)
            }
            return isChinese ? "\(string("ticket.sentence.tomorrow"))\(timeStr)" : "\(timeStr) tomorrow"
        }
        let dayWord = useLongWeekday ? longWeekday(targetWall.date.weekday) : shortWeekday(targetWall.date.weekday)
        if isChinese && clock.isNewYork {
            let gap = zoned.first?.isASCII == true ? " " : ""
            return "\(dayWord)\(gap)\(zoned)"
        }
        return "\(dayWord) \(zoned)"
    }

    /// Formats both the date and time of `instant` in the chosen zone (`"Sat, Dec 5, 2:52 AM HKT"`, `TIME.md` §4).
    public func formattedDateAndTime(
        of instant: Date,
        includeWeekday: Bool = true,
        includeZone: Bool = true,
        relativeToYear referenceYear: Int? = nil,
        seconds: Bool = false
    ) -> String {
        let wall = clock.wallTime(of: instant)
        let dayNames = WorkspaceDayNames(language: language)
        let dayPart: String
        if let referenceYear, wall.date.year != referenceYear {
            dayPart = includeWeekday
                ? dayNames.translated(wall.date.fullLabel)
                : dayNames.translated("\(wall.date.shortLabel) \(wall.date.year)")
        } else {
            dayPart = includeWeekday ? dayNames.weekdayAndDate(wall.date) : dayNames.date(wall.date)
        }
        let timePart = includeZone
            ? clock.timeWithZone(of: instant, seconds: seconds, isChinese: isChinese)
            : clock.time(of: instant, seconds: seconds)
        return format("time.dayAndTime", dayPart, timePart)
    }

    /// Formats a repeating daily span (`startET` to `endET` on `tradeDate`) in natural words (`TIME.md` §4):
    /// - `"from 9:30 AM to 4:00 PM ET"`
    /// - `"from 9:00 PM the evening before to 8:00 PM ET"`
    /// - `"from 10:30 PM to 5:00 AM the next day HKT"`
    public func formattedRepeatingSpan(
        startET: EasternWallTime,
        endET: EasternWallTime,
        tradeDate: TradeDate,
        untilDate: Bool = false
    ) -> String {
        let span = clock.repeatingDailySpan(startET: startET, endET: endET, tradeDate: tradeDate)
        let zone = clockZoneName
        switch span.relation {
        case .sameDay:
            return format(untilDate ? "time.span.sameDayUntil" : "time.span.sameDay", span.startText, span.endText, zone)
        case .eveningBefore:
            return format(untilDate ? "time.span.eveningBeforeUntil" : "time.span.eveningBefore", span.startText, span.endText, zone)
        case .nextDay:
            return format(untilDate ? "time.span.nextDayUntil" : "time.span.nextDay", span.startText, span.endText, zone)
        }
    }

    /// Formats a compact `"start to end zone"` range (no leading `"from"`, used in tooltips, coverage bars, and facts).
    public func formattedTimeRange(
        from startInstant: Date,
        to endInstant: Date,
        includeWeekdaysIfDifferent: Bool = false
    ) -> String {
        let startWall = clock.wallTime(of: startInstant)
        let endWall = clock.wallTime(of: endInstant)
        var startStr = clock.time(minute: startWall.minuteOfDay)
        var endStr = clock.time(minute: endWall.minuteOfDay)
        if includeWeekdaysIfDifferent && endInstant.timeIntervalSince(startInstant) > 86_400 {
            startStr = "\(shortWeekday(startWall.date.weekday)) \(startStr)"
            endStr = "\(shortWeekday(endWall.date.weekday)) \(endStr)"
        }
        return format("time.range.toZone", startStr, endStr, clockZoneName)
    }

    /// Formats the New York reference line shown on Order Review when a non-New-York zone is selected (`TIME.md` §5):
    /// New York reference line (`"10:00 AM ET, Fri, Dec 4"` / `"10:00 ET, Fri, Dec 4"`, localized in Chinese).
    public func formattedNewYorkReference(for instant: Date) -> String {
        let nyClock = ShownClock(zone: .newYork, format: clock.format)
        let nyWall = EasternWallTime(date: instant)
        let timeStr = nyClock.time(minute: nyWall.minuteOfDay)
        let dayStr = WorkspaceDayNames(language: language).weekdayAndDate(nyWall.calendarDate)
        return format("review.newYorkTimeValue", timeStr, dayStr)
    }

    /// Formats a midnight-ET reset explanation phrase (`"midnight ET"` in NY 12h, else converted local clock e.g. `"1:00 PM HKT"` / `"00:00 ET"`).
    public func formattedMidnightET(on date: TradeDate) -> String {
        let instant = date.easternDate(hour: 0, minute: 0)
        return formattedTimeWithZone(of: instant)
    }

    /// Formats the repeating `"Once a Day"` alert hint (`8:00 PM ET the evening before`), converted to the active clock on `date`.
    public func formattedOnceADayRepeatHint(on date: TradeDate) -> String {
        if clock.isDefault {
            return string("alerts.repeat.day.hint")
        }
        let rollStart = EasternWallTime(calendarDate: date.addingCalendarDays(-1), minuteOfDay: TradeDate.rollMinuteET)
        let localRoll = clock.wallTime(of: rollStart)
        let zoned = clock.withZone(clock.time(minute: localRoll.minuteOfDay), isChinese: isChinese)
        if localRoll.date < date {
            return format("time.alerts.repeatDayHintEvening", zoned)
        }
        return format("time.alerts.repeatDayHintSameDay", zoned)
    }

    /// Formats `AlertHoursChoice` subtitle (`"4:00 AM–8:00 PM ET"` -> `"5:00 PM–9:00 AM HKT"`) on `date`.
    public func formattedAlertHoursSubtitle(_ hours: AlertHoursChoice, on date: TradeDate) -> String {
        if clock.isDefault {
            guard case .custom = hours else {
                return string("alerts.hours.\(hours.id).range")
            }
            return ""
        }
        switch hours {
        case .allSessions:
            return string("alerts.hours.all.range")
        case .preMarketToAfterHours:
            let start = date.easternDate(hour: 4, minute: 0)
            let end = date.easternDate(hour: 20, minute: 0)
            return clock.spanWithZone(from: start, to: end, isChinese: isChinese)
        case .regularOnly:
            let start = date.easternDate(hour: 9, minute: 30)
            let end = date.easternDate(hour: 16, minute: 0)
            let span = clock.spanWithZone(from: start, to: end, isChinese: isChinese)
            return format("time.alerts.hours.regRange", span)
        case .custom:
            return ""
        }
    }

    /// Formats `"Until 9:00 AM ET"` quiet-until choice on `date`.
    public func formattedQuietUntilNine(on date: TradeDate) -> String {
        if clock.isDefault { return string("alerts.quiet.nine") }
        return format("time.alerts.quiet.until", formattedTimeWithZone(easternCalendarDate: date, minuteET: 540))
    }

    /// Formats `AlertReminderTiming.at1530` (`"at 3:30 PM ET"`) on `date`.
    public func formattedReminderAt1530(on date: TradeDate) -> String {
        formattedReminderAtMinuteET(930, on: date)
    }

    /// Formats any `At a Time` reminder (`"at 9:45 AM ET"`, `"at 3:30 PM ET"`, `"at 9:00 PM ET"`) on `tradeDate`,
    /// resolving the exact instant inside `tradeDate` via `AlertReminderSpec.dueDate` (`A162`).
    public func formattedReminderAtMinuteET(
        _ minuteET: Int,
        on tradeDate: TradeDate,
        schedule: SessionSchedule = .usEquities
    ) -> String {
        if clock.isDefault && minuteET == 930 {
            return string("alerts.word.at1530")
        }
        let instant = AlertReminderSpec.atMinuteET(minuteET).dueDate(on: tradeDate, schedule: schedule)
            ?? tradeDate.easternDate(minuteOfDay: minuteET)
        return format("time.alerts.word.at", formattedTimeWithZone(of: instant))
    }

    /// Formats the widest possible 12-hour clock string for column sizing so 12h <-> 24h switching never shifts columns (`TIME.md` §6).
    public func widest12HourTimeSample(withSeconds: Bool, withWeekday: Bool) -> String {
        let base = withSeconds ? "12:59:59 PM" : "12:59 PM"
        guard withWeekday else { return base }
        return "\(shortWeekday(.wednesday)) \(base)"
    }
}
