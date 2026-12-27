import Foundation
import KeelDomain

// MARK: - Display Clock Conversion for `TradingPhrases` (`TIME.md`, step A161)

extension TradingPhrases {
    /// Parses an English 12-hour or 24-hour clock string (`"9:30 AM"`, `"1:40:12 PM"`, `"4:00 PM"`, `"16:00"`) into `(minuteOfDay, second)`.
    public static func parseEasternClock(_ raw: String) -> (minute: Int, second: Int?)? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = trimmed.wholeMatch(of: #/(\d{1,2}):(\d{2})(?::(\d{2}))? ([AP]M)/#) {
            guard let h = Int(m.1), (1...12).contains(h),
                  let min = Int(m.2), (0...59).contains(min) else { return nil }
            let sec = m.3.flatMap { Int($0) }
            if let sec, !(0...59).contains(sec) { return nil }
            let isPM = (m.4 == "PM")
            let hour24 = (h == 12) ? (isPM ? 12 : 0) : (isPM ? h + 12 : h)
            return (hour24 * 60 + min, sec)
        }
        if let m = trimmed.wholeMatch(of: #/(\d{1,2}):(\d{2})(?::(\d{2}))?/#) {
            guard let h = Int(m.1), (0...23).contains(h),
                  let min = Int(m.2), (0...59).contains(min) else { return nil }
            let sec = m.3.flatMap { Int($0) }
            if let sec, !(0...59).contains(sec) { return nil }
            return (h * 60 + min, sec)
        }
        return nil
    }

    /// `Regular hours (until 4:00 PM ET)`. Chinese has a space there only before Latin letters and figures, not before a city or a day.
    private func until(_ moment: String, after words: String) -> String {
        let gap = localizer.isChinese && moment.first?.isASCII == true ? " " : ""
        return t("time.sentence.until", words, gap + moment)
    }

    /// Resolves a segment or tick fallback instant when `CoverageBar` was built without explicit `Date` stamps.
    func segmentInstant(_ tradeDate: TradeDate, minute: Int, label: String) -> Date {
        if let match = label.wholeMatch(of: #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat) .*/#),
           let target = nearestWeekday(shortName: String(match.1), around: tradeDate, preferPast: true) {
            return target.easternDate(minuteOfDay: minute)
        }
        return tradeDate.easternDate(minuteOfDay: minute)
    }

    private func nearestWeekday(shortName: String, around anchor: TradeDate, preferPast: Bool) -> TradeDate? {
        let offsets = preferPast ? [0, -1, -2, -3, 1, 2, 3] : [0, 1, 2, 3, 4, 5, 6]
        for delta in offsets {
            let candidate = anchor.addingCalendarDays(delta)
            if candidate.weekday.shortName == shortName { return candidate }
        }
        return nil
    }

    private func nearestFutureWeekday(fullOrShortName name: String, from anchor: TradeDate) -> TradeDate? {
        for delta in 0...7 {
            let candidate = anchor.addingCalendarDays(delta)
            if candidate.weekday.fullName == name || candidate.weekday.shortName == name {
                return candidate
            }
        }
        return nil
    }

    private func easternDate(for timeToken: String, on date: TradeDate) -> (instant: Date, hasSeconds: Bool)? {
        if let parsed = Self.parseEasternClock(timeToken) {
            let instant = EasternWallTime(
                calendarDate: date,
                minuteOfDay: parsed.minute,
                second: parsed.second ?? 0
            ).toDate()
            return (instant, parsed.second != nil)
        }
        if let match = timeToken.wholeMatch(of: #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat) (\d{1,2}:\d{2}(?::\d{2})? [AP]M)/#),
           let parsed = Self.parseEasternClock(String(match.2)) {
            let target = nearestWeekday(shortName: String(match.1), around: date, preferPast: true) ?? date
            let instant = EasternWallTime(
                calendarDate: target,
                minuteOfDay: parsed.minute,
                second: parsed.second ?? 0
            ).toDate()
            return (instant, parsed.second != nil)
        }
        return nil
    }

    private func eveningStartText(easternMinute: Int = TradeDate.rollMinuteET, tradeDate: TradeDate) -> String {
        let startET = EasternWallTime(calendarDate: tradeDate.addingCalendarDays(-1), minuteOfDay: easternMinute)
        let instant = startET.toDate()
        let local = localizer.clock.wallTime(of: instant)
        let zoned = localizer.formattedTimeWithZone(of: instant)
        if local.date < tradeDate {
            return t("time.eveningBefore", zoned)
        }
        return zoned
    }

    private func sundayStartText(easternMinute: Int, tradeDate: TradeDate) -> String {
        let sunday = nearestWeekday(shortName: "Sun", around: tradeDate, preferPast: true) ?? tradeDate.addingCalendarDays(-1)
        let instant = sunday.easternDate(minuteOfDay: easternMinute)
        let local = localizer.clock.wallTime(of: instant)
        let zoned = localizer.formattedTimeWithZone(of: instant)
        let dayWord = localizer.longWeekday(local.date.weekday)
        return localizer.isChinese ? "\(dayWord) \(zoned)" : "\(zoned) on \(dayWord)"
    }

    private func fridayWeekendStartText(tradeDate: TradeDate) -> String {
        let friday = nearestWeekday(shortName: "Fri", around: tradeDate, preferPast: true) ?? tradeDate.addingCalendarDays(-3)
        let instant = friday.easternDate(hour: 20, minute: 0)
        let local = localizer.clock.wallTime(of: instant)
        let zoned = localizer.formattedTimeWithZone(of: instant)
        let dayWord = localizer.longWeekday(local.date.weekday)
        return localizer.isChinese ? "\(dayWord) \(zoned)" : "\(zoned) on \(dayWord)"
    }

    // MARK: - Order Sentence Helpers

    func convertedAuctionClause(_ auction: OrderAuctionTiming, now: Date) -> String {
        let defaultMinute = auction.kind == .opening ? 570 : 960
        let minute = Self.parseEasternClock(auction.timeLabel)?.minute ?? defaultMinute
        let instant = auction.tradeDate.easternDate(minuteOfDay: minute)
        let local = localizer.clock.wallTime(of: instant)
        let nowLocal = localizer.clock.wallTime(of: now)
        let zoned = localizer.formattedTimeWithZone(of: instant)
        switch auction.kind {
        case .opening:
            return t("time.ticket.sentence.openingAuction", zoned, day(local.date))
        case .closing:
            if local.date == nowLocal.date {
                return t("time.ticket.sentence.closingAuctionToday", zoned)
            }
            return t("time.ticket.sentence.closingAuction", zoned, day(local.date))
        }
    }

    func convertedGoodAfter(_ raw: String) -> String {
        guard let instant = TypedTime.moment(of: raw, now: effectiveNow) else {
            return timeWithDay(raw)
        }
        let localNowDate = localizer.clock.wallTime(of: effectiveNow).date
        if TypedTime.dated(raw) != nil {
            return localizer.formattedDateAndTime(
                of: instant,
                includeWeekday: false,
                includeZone: true,
                relativeToYear: localNowDate.year
            )
        }
        return localizer.formattedTimeWithZone(of: instant, relativeTo: localNowDate)
    }

    func convertedHoursClause(
        _ choice: TradingHoursChoice,
        tif: TimeInForce,
        schedule: SessionSchedule,
        now: Date,
        waits: Bool
    ) -> String {
        let words = t("ticket.sentence.hours.\(choice.rawValue)")
        guard choice != .earlyVenueOnly else { return words }
        let day = waits ? schedule.workingDay(for: choice, from: now) : schedule.tradeDate(at: now)
        let clock = localizer.clock

        if tif == .gtc || tif == .gtd {
            guard let span = schedule.dailySpan(of: choice) else { return words }
            let startsEveningBefore = choice.covers(.overnight) && schedule.profile == .usEquities
            let startET = EasternWallTime(
                calendarDate: startsEveningBefore ? day.addingCalendarDays(-1) : day,
                minuteOfDay: span.start
            )
            let endET = EasternWallTime(calendarDate: day, minuteOfDay: span.end)
            let localSpan = clock.repeatingDailySpan(startET: startET, endET: endET, tradeDate: day)
            let key: String
            switch localSpan.relation {
            case .sameDay: key = "time.sentence.spanSameDay"
            case .eveningBefore: key = "time.sentence.spanEvening"
            case .nextDay: key = "time.sentence.spanNextDay"
            }
            return t(key, words, localSpan.startText, localSpan.endText, localizer.clockZoneName)
        }

        if (tif == .ioc || tif == .fok) && waits && day != schedule.tradeDate(at: now) {
            return words
        }

        let closeMinute = choice.closingMinute(on: day, schedule: schedule)
        let closeInstant = day.easternDate(minuteOfDay: closeMinute)
        let relative = RelativeDay(day, seenFrom: now)

        if !waits || relative == .today {
            let boundary = localizer.formattedBoundary(
                closeInstant,
                relativeToNow: now,
                includeZone: true,
                useLongWeekday: false,
                allowTomorrowInNewYork: true
            )
            return until(boundary, after: words)
        }

        if let openMinute = schedule.openingMinute(of: choice, on: day) {
            let openInstant = day.easternDate(minuteOfDay: openMinute)
            let openLocal = clock.wallTime(of: openInstant)
            let closeLocal = clock.wallTime(of: closeInstant)
            let dayWord: String
            if clock.isNewYork, case .tomorrow = relative {
                dayWord = t("ticket.sentence.tomorrow")
            } else {
                dayWord = localizer.longWeekday(openLocal.date.weekday)
            }
            let startText = clock.time(minute: openLocal.minuteOfDay)
            let endBase = clock.time(minute: closeLocal.minuteOfDay)
            let endText = openLocal.date == closeLocal.date
                ? endBase
                : "\(localizer.shortWeekday(closeLocal.date.weekday)) \(endBase)"
            return t("time.sentence.spanOn", words, dayWord, startText, endText, localizer.clockZoneName)
        }

        let boundary = localizer.formattedBoundary(
            closeInstant,
            relativeToNow: now,
            includeZone: true,
            useLongWeekday: true,
            allowTomorrowInNewYork: true
        )
        return until(boundary, after: words)
    }

    // MARK: - Exact String Conversion

    func convertedExact(key: String) -> String? {
        let clock = localizer.clock
        switch key {
        case "ticket.fact.hintExtended":
            let sunday = nearestWeekday(shortName: "Sun", around: today, preferPast: true) ?? today
            let friday = sunday.addingCalendarDays(5)
            let startInstant = sunday.easternDate(hour: 21, minute: 0)
            let endInstant = friday.easternDate(hour: 20, minute: 0)
            let pauseStart = today.easternDate(hour: 20, minute: 0)
            let pauseEnd = today.easternDate(hour: 21, minute: 0)
            let startWall = clock.wallTime(of: startInstant)
            let endWall = clock.wallTime(of: endInstant)
            let startText = "\(localizer.longWeekday(startWall.date.weekday)) \(clock.time(minute: startWall.minuteOfDay))"
            let endText = "\(localizer.longWeekday(endWall.date.weekday)) \(clock.time(minute: endWall.minuteOfDay))"
            let pauseStartWall = clock.wallTime(of: pauseStart)
            let pauseEndWall = clock.wallTime(of: pauseEnd)
            let pauseText = t("peek.time.span", clock.time(minute: pauseStartWall.minuteOfDay), clock.time(minute: pauseEndWall.minuteOfDay))
            return t("time.hint.extendedWeek", startText, endText, localizer.clockZoneName, pauseText)

        case "review.fact.closingCutoff":
            let nasdaq = localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 15 * 60 + 55)
            let nyse = localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 15 * 60 + 50)
            let ibkr = localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 15 * 60 + 45)
            return t("time.review.closingCutoff", nasdaq, nyse, ibkr)

        case "orders.fact.ended.early":
            return t("time.ended.early", localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 21 * 60))

        case "replay.halfDayCloses":
            return t("time.replay.halfDayCloses", localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 13 * 60))

        case "peek.range.1dTip":
            let start = today.addingCalendarDays(-1).easternDate(hour: 20, minute: 0)
            return t("time.peek.1dTip", localizer.formattedTimeWithZone(of: start))

        case "peek.fact.w.since8":
            let start = today.addingCalendarDays(-1).easternDate(hour: 20, minute: 0)
            return t("time.peek.since", localizer.formattedTimeWithZone(of: start))

        case "peek.fact.w.since8Usual":
            let start = today.addingCalendarDays(-1).easternDate(hour: 20, minute: 0)
            return t("time.peek.sinceUsual", localizer.formattedTimeWithZone(of: start))

        case "peek.fact.o.at8":
            return t("time.peek.at", localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 20 * 60))

        case "start.question.unknown":
            return t("time.start.question.unknown", localizer.formattedMidnightET(on: today))

        case "alertwin.now.close":
            return t("time.alertwin.close", localizer.formattedTimeWithZone(easternCalendarDate: today, minuteET: 13 * 60))

        default:
            return nil
        }
    }

    // MARK: - Template Conversion

    func convertedTemplate(key: String, captures: [Substring], depth: Int) -> String? {
        let shownClock = localizer.clock
        let args = captures.map(String.init)

        switch key {
        case "session.toolbar.regularCloses",
             "session.toolbar.afterUntil",
             "session.toolbar.earlyUntil",
             "session.toolbar.overnightUntilPre",
             "session.toolbar.preOpens",
             "session.toolbar.weekendUntil":
            guard let (instant, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.\(key)", localizer.formattedTimeWithZone(of: instant))

        case "ticket.hours.span":
            guard let (s, _) = easternDate(for: args[0], on: today),
                  let (e, _) = easternDate(for: args[1], on: today) else { return nil }
            return shownClock.spanWithZone(from: s, to: e, isChinese: localizer.isChinese)

        case "ticket.hours.segment", "ticket.hours.segmentLeftOut":
            guard let (s, _) = easternDate(for: args[1], on: today),
                  let (e, _) = easternDate(for: args[2], on: today) else { return nil }
            let mapped = key == "ticket.hours.segment" ? "time.ticket.hours.segment" : "time.ticket.hours.segmentLeftOut"
            return t(mapped, word(args[0], depth: depth + 1), localizer.formattedTimeRange(from: s, to: e, includeWeekdaysIfDifferent: true))

        case "tradeDetail.fact.hoursSpanET":
            guard let (s, _) = easternDate(for: args[0], on: today),
                  let (e, _) = easternDate(for: args[1], on: today) else { return nil }
            return localizer.formattedTimeRange(from: s, to: e, includeWeekdaysIfDifferent: true)

        case "tradeDetail.fact.auctionFrom":
            guard let (a, _) = easternDate(for: args[0], on: today),
                  let (b, _) = easternDate(for: args[1], on: today) else { return nil }
            return t("time.tradeDetail.auctionFrom", shownClock.time(of: a), localizer.formattedTimeWithZone(of: b))

        case "ticket.fact.hintRegular":
            guard let sMin = Self.parseEasternClock(args[0])?.minute,
                  let eMin = Self.parseEasternClock(args[1])?.minute else { return nil }
            let span = shownClock.repeatingDailySpan(
                startET: EasternWallTime(calendarDate: today, minuteOfDay: sMin),
                endET: EasternWallTime(calendarDate: today, minuteOfDay: eMin),
                tradeDate: today
            )
            let mapped = span.relation == .nextDay ? "time.hint.regularNextDay" : "time.hint.regularSameDay"
            return t(mapped, span.startText, span.endText, localizer.clockZoneName)

        case "ticket.fact.hintExtendedEarly":
            guard let (endInstant, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.hint.extendedEarly", localizer.formattedTimeWithZone(of: endInstant))

        case "ticket.fact.hintOptionBefore":
            guard let (a, _) = easternDate(for: args[0], on: today),
                  let (b, _) = easternDate(for: args[1], on: today),
                  let (c, _) = easternDate(for: args[2], on: today) else { return nil }
            return t("time.hint.optionBefore", shownClock.time(of: a), shownClock.time(of: b), localizer.formattedTimeWithZone(of: c))

        case "ticket.fact.hintOptionBeforePaused":
            guard let (a, _) = easternDate(for: args[0], on: today),
                  let (b, _) = easternDate(for: args[1], on: today),
                  let (c, _) = easternDate(for: args[2], on: today),
                  let (d, _) = easternDate(for: args[3], on: today),
                  let (e, _) = easternDate(for: args[4], on: today) else { return nil }
            return t(
                "time.hint.optionBeforePaused",
                shownClock.time(of: a), shownClock.time(of: b), shownClock.time(of: c), shownClock.time(of: d),
                localizer.formattedTimeWithZone(of: e)
            )

        case "ticket.fact.hintOptionAfter":
            guard let (a, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.hint.optionAfter", localizer.formattedTimeWithZone(of: a))

        case "ticket.fact.windowOvernight", "ticket.fact.windowOvernightUntil":
            guard let endMin = Self.parseEasternClock(args[0])?.minute else { return nil }
            return localizer.formattedRepeatingSpan(
                startET: EasternWallTime(calendarDate: today.addingCalendarDays(-1), minuteOfDay: 21 * 60),
                endET: EasternWallTime(calendarDate: today, minuteOfDay: endMin),
                tradeDate: today,
                untilDate: key.hasSuffix("Until")
            )

        case "ticket.fact.window", "ticket.fact.windowUntil":
            guard let sMin = Self.parseEasternClock(args[0])?.minute,
                  let eMin = Self.parseEasternClock(args[1])?.minute else { return nil }
            let startDate = sMin > eMin ? today.addingCalendarDays(-1) : today
            return localizer.formattedRepeatingSpan(
                startET: EasternWallTime(calendarDate: startDate, minuteOfDay: sMin),
                endET: EasternWallTime(calendarDate: today, minuteOfDay: eMin),
                tradeDate: today,
                untilDate: key.hasSuffix("Until")
            )

        case "ticket.fact.windowTwo", "ticket.fact.windowTwoUntil":
            guard let (a, _) = easternDate(for: args[0], on: today),
                  let (b, _) = easternDate(for: args[1], on: today),
                  let (c, _) = easternDate(for: args[2], on: today),
                  let (d, _) = easternDate(for: args[3], on: today) else { return nil }
            let mapped = key.hasSuffix("Until") ? "time.ticket.windowTwoUntil" : "time.ticket.windowTwo"
            return t(mapped, shownClock.time(of: a), shownClock.time(of: b), shownClock.time(of: c), shownClock.time(of: d), localizer.clockZoneName)

        case "ticket.fact.lineOpening", "ticket.fact.lineClosing",
             "review.fact.auctionOpening", "review.fact.auctionClosing":
            let targetDate = parsedDay(args[1]) ?? today
            guard let (instant, _) = easternDate(for: args[0], on: targetDate) else { return nil }
            let local = shownClock.wallTime(of: instant)
            let mapped: String
            switch key {
            case "ticket.fact.lineOpening": mapped = "time.ticket.lineOpening"
            case "ticket.fact.lineClosing": mapped = "time.ticket.lineClosing"
            case "review.fact.auctionOpening": mapped = "time.review.auctionOpening"
            default: mapped = "time.review.auctionClosing"
            }
            return t(mapped, localizer.formattedTimeWithZone(of: instant), day(local.date))

        case "ticket.fact.lineClosingToday", "review.fact.auctionClosingToday":
            guard let (instant, _) = easternDate(for: args[0], on: today) else { return nil }
            let local = shownClock.wallTime(of: instant)
            let nowLocal = shownClock.wallTime(of: effectiveNow)
            let zoned = localizer.formattedTimeWithZone(of: instant)
            if local.date == nowLocal.date {
                let mapped = key == "ticket.fact.lineClosingToday" ? "time.ticket.lineClosingToday" : "time.review.auctionClosingToday"
                return t(mapped, zoned)
            }
            let mapped = key == "ticket.fact.lineClosingToday" ? "time.ticket.lineClosing" : "time.review.auctionClosing"
            return t(mapped, zoned, day(local.date))

        case "ticket.fact.goodAfterOver":
            let converted = convertedGoodAfter(args[0])
            if !shownClock.isNewYork,
               let instant = TypedTime.moment(of: args[0], now: effectiveNow),
               shownClock.wallTime(of: instant).date != shownClock.wallTime(of: effectiveNow).date {
                return t("time.ticket.goodAfterOverOtherDay", converted)
            }
            return t("time.ticket.goodAfterOver", converted)

        case "ticket.fact.waitsUntil":
            let converted = shownClock.isNewYork ? (clock("\(args[0]) ET") ?? convertedGoodAfter(args[0])) : convertedGoodAfter(args[0])
            return t("time.ticket.waitsUntil", converted)

        case "ticket.fact.waitsUntilEveryDay":
            let converted = shownClock.isNewYork ? (clock("\(args[0]) ET") ?? convertedGoodAfter(args[0])) : convertedGoodAfter(args[0])
            let window = word(args[1], depth: depth + 1)
            return t("time.ticket.waitsUntilEveryDay", converted, window)

        case "ticket.fact.waitsStartAtET":
            let converted = shownClock.isNewYork ? (clock("\(args[0]) ET") ?? convertedGoodAfter(args[0])) : convertedGoodAfter(args[0])
            return t("time.ticket.waitsStartAt", converted)

        case "ticket.fact.dayEndsBefore":
            return t("time.ticket.dayEndsBefore", convertedGoodAfter(args[0]))

        case "ticket.fact.stopGap":
            guard let (instant, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.ticket.stopGap", localizer.formattedTimeWithZone(of: instant))

        case "options.fact.expired":
            guard let (instant, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.options.fact.expired", localizer.formattedTimeWithZone(of: instant))

        case "ticket.fact.clause.regularUntil", "ticket.fact.clause.extendedUntil":
            let label = t(key == "ticket.fact.clause.regularUntil" ? "ticket.sentence.hours.regular" : "ticket.sentence.hours.extended")
            let converted = clock("\(args[0]) ET") ?? args[0]
            return until(converted, after: label)

        case "ticket.fact.clause.extendedUntilTomorrow":
            let label = t("ticket.sentence.hours.extended")
            let converted = clock("\(args[0]) ET tomorrow") ?? args[0]
            return until(converted, after: label)

        case "ticket.fact.clause.regularSpan", "ticket.fact.clause.extendedSpan":
            guard let sMin = Self.parseEasternClock(args[0])?.minute,
                  let eMin = Self.parseEasternClock(args[1])?.minute else { return nil }
            let isExtended = key == "ticket.fact.clause.extendedSpan"
            let label = t(isExtended ? "ticket.sentence.hours.extended" : "ticket.sentence.hours.regular")
            let startDate = (isExtended && sMin > eMin) ? today.addingCalendarDays(-1) : today
            let span = shownClock.repeatingDailySpan(
                startET: EasternWallTime(calendarDate: startDate, minuteOfDay: sMin),
                endET: EasternWallTime(calendarDate: today, minuteOfDay: eMin),
                tradeDate: today
            )
            let mapped = switch span.relation {
            case .sameDay: "time.sentence.spanSameDay"
            case .eveningBefore: "time.sentence.spanEvening"
            case .nextDay: "time.sentence.spanNextDay"
            }
            return t(mapped, label, span.startText, span.endText, localizer.clockZoneName)

        case "ticket.fact.clause.regularTomorrow", "ticket.fact.clause.extendedTomorrow":
            guard let sMin = Self.parseEasternClock(args[0])?.minute,
                  let eMin = Self.parseEasternClock(args[1])?.minute else { return nil }
            let tomorrow = today.addingCalendarDays(1)
            let openInstant = tomorrow.easternDate(minuteOfDay: sMin)
            let closeInstant = tomorrow.easternDate(minuteOfDay: eMin)
            let openLocal = shownClock.wallTime(of: openInstant)
            let closeLocal = shownClock.wallTime(of: closeInstant)
            let label = t(key == "ticket.fact.clause.regularTomorrow" ? "ticket.sentence.hours.regular" : "ticket.sentence.hours.extended")
            let dayWord = shownClock.isNewYork ? t("ticket.sentence.tomorrow") : localizer.longWeekday(openLocal.date.weekday)
            let startText = shownClock.time(minute: openLocal.minuteOfDay)
            let endBase = shownClock.time(minute: closeLocal.minuteOfDay)
            let endText = openLocal.date == closeLocal.date ? endBase : "\(localizer.shortWeekday(closeLocal.date.weekday)) \(endBase)"
            return t("time.sentence.spanOn", label, dayWord, startText, endText, localizer.clockZoneName)

        case "ticket.fact.clause.eveningBefore":
            guard let min = Self.parseEasternClock(args[0])?.minute else { return nil }
            return eveningStartText(easternMinute: min, tradeDate: today)

        case "portfolio.fact.priorEvening":
            let tradeDate = parsedDay(args[1]) ?? today
            let fillDate = tradeDate.addingCalendarDays(-1)
            let fillTime = easternDate(for: args[0], on: fillDate).map { localizer.formattedTimeWithZone(of: $0.instant) }
                ?? (clock("\(args[0]) ET") ?? args[0])
            return t("time.prior.evening", fillTime, dayText(args[1]), eveningStartText(easternMinute: 20 * 60, tradeDate: tradeDate))

        case "portfolio.fact.priorSunday":
            let tradeDate = parsedDay(args[1]) ?? today
            let sunday = nearestWeekday(shortName: "Sun", around: tradeDate, preferPast: true) ?? tradeDate.addingCalendarDays(-1)
            let fillTime = easternDate(for: args[0], on: sunday).map { localizer.formattedTimeWithZone(of: $0.instant) }
                ?? (clock("\(args[0]) ET") ?? args[0])
            return t("time.prior.sunday", fillTime, dayText(args[1]), sundayStartText(easternMinute: 18 * 60, tradeDate: tradeDate))

        case "portfolio.fact.priorWeekend":
            let tradeDate = parsedDay(args[1]) ?? today
            let fillTime = clock("\(args[0]) ET") ?? args[0]
            return t("time.prior.weekend", fillTime, dayText(args[1]), fridayWeekendStartText(tradeDate: tradeDate))

        case "peek.fact.d.regularHighLow":
            guard let (s, _) = easternDate(for: args[0], on: today),
                  let (e, _) = easternDate(for: args[1], on: today) else { return nil }
            return t("time.peek.regularHighLow", localizer.formattedTimeRange(from: s, to: e))

        case "peek.fact.s.changeFrom":
            let start = today.addingCalendarDays(-1).easternDate(hour: 20, minute: 0)
            return t("time.peek.changeFrom", word(args[0], depth: depth + 1), args[1], localizer.formattedTimeWithZone(of: start))

        case "peek.fact.s.indexHours":
            guard let (s, _) = easternDate(for: "9:30 AM", on: today),
                  let (e, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.peek.indexHours", localizer.formattedTimeRange(from: s, to: e))

        case "peek.fact.o.hoursEnd":
            guard let (e, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.peek.hoursEnd", localizer.formattedTimeWithZone(of: e))

        case "peek.fact.o.sessionSpan":
            guard let (s, _) = easternDate(for: args[1], on: today),
                  let (e, _) = easternDate(for: args[2], on: today) else { return nil }
            return t("time.peek.sessionSpan", word(args[0], depth: depth + 1), localizer.formattedTimeRange(from: s, to: e))

        case "peek.fact.o.gtdUntil":
            let targetDate = parsedDay(args[0]) ?? today
            guard let (e, _) = easternDate(for: args[1], on: targetDate) else { return nil }
            let local = shownClock.wallTime(of: e)
            return t("time.peek.gtdUntil", shortDay(local.date), localizer.formattedTimeWithZone(of: e))

        case "peek.fact.o.waitsUntilShort":
            let converted = clock("\(args[0]) ET") ?? convertedGoodAfter(args[0])
            return t("time.peek.waitsUntilShort", converted)

        case "peek.fact.p.lastEnds":
            let targetDate = parsedDay(args[1]) ?? today
            guard let (e, _) = easternDate(for: args[0], on: targetDate) else { return nil }
            let local = shownClock.wallTime(of: e)
            return t("time.peek.lastEnds", localizer.formattedTimeWithZone(of: e), day(local.date))

        case "peek.fact.n.atEt":
            guard let (instant, _) = easternDate(for: args[0], on: today) else { return nil }
            return t("time.peek.atMoment", localizer.formattedTimeWithZone(of: instant), word(args[1], depth: depth + 1))

        case "peek.fact.s.lineStarts":
            guard let min = Self.parseEasternClock(args[0])?.minute else { return nil }
            return t("time.peek.lineStarts", eveningStartText(easternMinute: min, tradeDate: today))

        case "peek.fact.o.fromEvening":
            guard let min = Self.parseEasternClock(args[0])?.minute else { return nil }
            return t("time.peek.fromEvening", eveningStartText(easternMinute: min, tradeDate: today))

        case "peek.fact.o.highOnDate", "peek.fact.o.lowOnDate", "peek.fact.o.highestOnDate", "peek.fact.o.lowestOnDate":
            guard let min = Self.parseEasternClock(args[0])?.minute else { return nil }
            let mapped = "time.peek." + key.dropFirst("peek.fact.o.".count)
            return t(mapped, eveningStartText(easternMinute: min, tradeDate: today), word(args[1], depth: depth + 1), args[2])

        case "peek.fact.w.todayN", "peek.fact.w.todayLowerN":
            guard let (instant, hasSeconds) = easternDate(for: args[0], on: today) else { return nil }
            let local = shownClock.wallTime(of: instant)
            let nowLocal = shownClock.wallTime(of: effectiveNow)
            let timeText = shownClock.time(minute: local.minuteOfDay, second: hasSeconds ? local.second : nil)
            if shownClock.isNewYork || (local.date == today && local.date == nowLocal.date) {
                return t(key, timeText)
            }
            return "\(localizer.shortWeekday(local.date.weekday)) \(timeText)"

        case "portfolio.fact.lookAheadHelp":
            guard let (instant, hasSeconds) = easternDate(for: args[0], on: today) else { return nil }
            let local = shownClock.wallTime(of: instant)
            let nowLocal = shownClock.wallTime(of: effectiveNow)
            let timeText = localizer.formattedTime(of: instant, relativeTo: today, seconds: hasSeconds)
            if shownClock.isNewYork || (local.date == today && local.date == nowLocal.date) {
                return t("portfolio.fact.lookAheadHelp", timeText)
            }
            return t("time.portfolio.lookAheadHelp", timeText)

        default:
            return nil
        }
    }

    // MARK: - Bare Clock Words & Expressions

    func convertedClockWord(_ english: String) -> String? {
        let clock = localizer.clock

        // Bare clock time: "1:52 PM" or "1:52:18 PM"
        if let parsed = Self.parseEasternClock(english) {
            let instant = EasternWallTime(calendarDate: today, minuteOfDay: parsed.minute, second: parsed.second ?? 0).toDate()
            return localizer.formattedTime(of: instant, relativeTo: today, seconds: parsed.second != nil)
        }

        // Weekday + clock: "Thu 8:15 PM" or "Monday 9:30 AM"
        if let match = english.wholeMatch(of: #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat|[A-Z][a-z]+day) (\d{1,2}:\d{2}(?::\d{2})? [AP]M)/#),
           let parsed = Self.parseEasternClock(String(match.2)) {
            let rawDay = String(match.1)
            let isShort = rawDay.count == 3
            let targetDate = nearestWeekday(shortName: String(rawDay.prefix(3)), around: today, preferPast: true) ?? today
            let instant = EasternWallTime(calendarDate: targetDate, minuteOfDay: parsed.minute, second: parsed.second ?? 0).toDate()
            let local = clock.wallTime(of: instant)
            let dayWord = isShort ? localizer.shortWeekday(local.date.weekday) : localizer.longWeekday(local.date.weekday)
            return "\(dayWord) \(clock.time(minute: local.minuteOfDay, second: parsed.second != nil ? local.second : nil))"
        }

        // Month + day + clock (with or without comma): "Dec 18 9:31 AM", "Dec 3, 1:52 PM"
        if let match = english.wholeMatch(of: #/([A-Z][a-z]{2} \d{1,2}),? (\d{1,2}:\d{2}(?::\d{2})? [AP]M)/#),
           let targetDate = parsedDay(String(match.1)),
           let parsed = Self.parseEasternClock(String(match.2)) {
            let instant = EasternWallTime(calendarDate: targetDate, minuteOfDay: parsed.minute, second: parsed.second ?? 0).toDate()
            return localizer.formattedDateAndTime(of: instant, includeWeekday: false, includeZone: false, seconds: parsed.second != nil)
        }

        // Bare range: "9:30 AM to 4:00 PM"
        if let match = english.wholeMatch(of: #/(\d{1,2}:\d{2} [AP]M) to (\d{1,2}:\d{2} [AP]M)/#),
           let sMin = Self.parseEasternClock(String(match.1))?.minute,
           let eMin = Self.parseEasternClock(String(match.2))?.minute {
            let sDate = sMin > eMin ? today.addingCalendarDays(-1) : today
            let sInstant = sDate.easternDate(minuteOfDay: sMin)
            let eInstant = today.easternDate(minuteOfDay: eMin)
            return t("peek.time.span", clock.time(of: sInstant), clock.time(of: eInstant))
        }

        // Weekday range: "Fri 8:00 PM to Sun 9:00 PM"
        if let match = english.wholeMatch(of: #/([A-Z][a-z]{2}) (\d{1,2}:\d{2} [AP]M) to ([A-Z][a-z]{2}) (\d{1,2}:\d{2} [AP]M)/#),
           let sMin = Self.parseEasternClock(String(match.2))?.minute,
           let eMin = Self.parseEasternClock(String(match.4))?.minute {
            let sDate = nearestWeekday(shortName: String(match.1), around: today, preferPast: true) ?? today
            let eDate = nearestFutureWeekday(fullOrShortName: String(match.3), from: sDate) ?? sDate
            let sLocal = clock.wallTime(of: sDate.easternDate(minuteOfDay: sMin))
            let eLocal = clock.wallTime(of: eDate.easternDate(minuteOfDay: eMin))
            let left = "\(localizer.shortWeekday(sLocal.date.weekday)) \(clock.time(minute: sLocal.minuteOfDay))"
            let right = "\(localizer.shortWeekday(eLocal.date.weekday)) \(clock.time(minute: eLocal.minuteOfDay))"
            return t("peek.time.span", left, right)
        }

        // Parenthesized expression: "(Monday 9:30 AM ET)"
        if let match = english.wholeMatch(of: #/\((.+)\)/#),
           let converted = self.clock(String(match.1)) {
            return localizer.isChinese ? "\u{FF08}\(converted)\u{FF09}" : "(\(converted))"
        }

        // Short edge with weekday and hour only: "Fri 8 PM"
        if let match = english.wholeMatch(of: #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat) (\d{1,2}) ([AP]M)/#),
           let h = Int(match.2), (1...12).contains(h) {
            let isPM = (match.3 == "PM")
            let hour24 = (h == 12) ? (isPM ? 12 : 0) : (isPM ? h + 12 : h)
            let targetDate = nearestWeekday(shortName: String(match.1), around: today, preferPast: true) ?? today
            let instant = targetDate.easternDate(hour: hour24, minute: 0)
            let local = clock.wallTime(of: instant)
            return "\(localizer.shortWeekday(local.date.weekday)) \(clock.tick(minute: local.minuteOfDay))"
        }

        return nil
    }

    func convertedClockExpression(
        hasAt: Bool,
        dayPrefix: String?,
        timeToken: String,
        isTomorrow: Bool
    ) -> String? {
        let clock = localizer.clock

        // Span inside ET expression: "3:45–4:00 PM" or "11:45 AM–12:00 PM"
        if let dashIndex = timeToken.firstIndex(of: "\u{2013}") {
            let leftRaw = String(timeToken[..<dashIndex])
            let rightRaw = String(timeToken[timeToken.index(after: dashIndex)...])
            guard let rightParsed = Self.parseEasternClock(rightRaw) else { return nil }
            let rightMeridiem = rightRaw.hasSuffix("AM") ? " AM" : rightRaw.hasSuffix("PM") ? " PM" : ""
            let leftFull = (leftRaw.hasSuffix("AM") || leftRaw.hasSuffix("PM")) ? leftRaw : leftRaw + rightMeridiem
            guard let leftParsed = Self.parseEasternClock(leftFull) else { return nil }
            let baseDate = resolveDayPrefix(dayPrefix, isTomorrow: isTomorrow)
            let leftInstant = baseDate.easternDate(minuteOfDay: leftParsed.minute)
            let rightInstant = baseDate.easternDate(minuteOfDay: rightParsed.minute)
            let spanText = clock.spanWithZone(from: leftInstant, to: rightInstant, isChinese: localizer.isChinese)
            return hasAt ? t("ticket.when.at", spanText) : spanText
        }

        guard let parsed = Self.parseEasternClock(timeToken) else { return nil }
        let baseDate = resolveDayPrefix(dayPrefix, isTomorrow: isTomorrow)
        let instant = EasternWallTime(calendarDate: baseDate, minuteOfDay: parsed.minute, second: parsed.second ?? 0).toDate()
        let local = clock.wallTime(of: instant)
        let nowLocal = clock.wallTime(of: effectiveNow)
        let timeStr = clock.time(minute: local.minuteOfDay, second: parsed.second != nil ? local.second : nil)
        let zoned = clock.withZone(timeStr, isChinese: localizer.isChinese)

        if let dayPrefix {
            let trimmed = dayPrefix.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
            if parsedDay(trimmed) != nil {
                let moment = localizer.formattedDateAndTime(
                    of: instant,
                    includeWeekday: false,
                    includeZone: true,
                    seconds: parsed.second != nil
                )
                return hasAt ? t("ticket.when.at", moment) : moment
            }
            let isShort = trimmed.count == 3
            let dayWord = isShort ? localizer.shortWeekday(local.date.weekday) : localizer.longWeekday(local.date.weekday)
            let moment = (localizer.isChinese && clock.isNewYork)
                ? "\(dayWord)\(zoned.first?.isASCII == true ? " " : "")\(zoned)"
                : "\(dayWord) \(zoned)"
            return hasAt && localizer.isChinese ? t("ticket.when.at", moment) : moment
        }

        if isTomorrow {
            if clock.isNewYork {
                let moment = t("ticket.when.tomorrow", timeStr)
                return hasAt ? t("ticket.when.at", moment) : moment
            }
            let dayWord = localizer.longWeekday(local.date.weekday)
            let moment = "\(dayWord) \(zoned)"
            return hasAt && localizer.isChinese ? t("ticket.when.at", moment) : moment
        }

        if local.date != nowLocal.date, !clock.isNewYork {
            let dayWord = localizer.shortWeekday(local.date.weekday)
            let moment = "\(dayWord) \(zoned)"
            return hasAt ? t("ticket.when.at", moment) : moment
        }

        return hasAt ? t("ticket.when.at", zoned) : zoned
    }

    private func resolveDayPrefix(_ dayPrefix: String?, isTomorrow: Bool) -> TradeDate {
        if let dayPrefix {
            let cleaned = dayPrefix.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
            if let date = parsedDay(cleaned) { return date }
            if let future = nearestFutureWeekday(fullOrShortName: cleaned, from: today) { return future }
        }
        return isTomorrow ? today.addingCalendarDays(1) : today
    }
}
