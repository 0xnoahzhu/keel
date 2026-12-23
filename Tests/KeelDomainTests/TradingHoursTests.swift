import Foundation
import Testing
@testable import KeelDomain

@Suite("KeelDomain T02 — Trading Hours and Trade-Date Calendar")
struct TradingHoursTests {

    // MARK: - 1. Trade-Date Roll & Eastern Time Transitions

    @Test("8:00 PM ET trade-date roll, Sunday 6:00 PM Monday open, holiday roll, and EDT/EST transitions hold")
    func tradeDateRollAndEasternTransitions() {
        let schedule = SessionSchedule.usEquities
        let thuDec3 = TradeDate(year: 2026, month: 12, day: 3)
        let friDec4 = TradeDate(year: 2026, month: 12, day: 4)
        let sunDec6 = TradeDate(year: 2026, month: 12, day: 6)
        let monDec7 = TradeDate(year: 2026, month: 12, day: 7)

        // Canonical instant from TestClock: Friday Dec 4, 2026 at 1:52:00 PM ET
        let canonicalWall = EasternWallTime(date: TestClock.canonicalNow)
        #expect(canonicalWall.calendarDate == friDec4)
        #expect(canonicalWall.minuteOfDay == 832)
        #expect(schedule.tradeDate(at: TestClock.canonicalNow) == friDec4)
        #expect(schedule.session(at: TestClock.canonicalNow) == .regular)

        // Thursday 7:59:59 PM ET still belongs to Thursday's trade date (After-hours)
        let thu759pm = thuDec3.easternDate(hour: 19, minute: 59, second: 59)
        #expect(schedule.tradeDate(at: thu759pm) == thuDec3)
        #expect(schedule.session(at: thu759pm) == .after)

        // Thursday 8:00:00 PM ET and Thursday 8:14 PM ET belong to Friday's trade date (Early)
        let thu800pm = thuDec3.easternDate(hour: 20, minute: 0)
        let thu814pm = thuDec3.easternDate(hour: 20, minute: 14)
        #expect(schedule.tradeDate(at: thu800pm) == friDec4)
        #expect(schedule.session(at: thu800pm) == .early)
        #expect(schedule.tradeDate(at: thu814pm) == friDec4)
        #expect(schedule.session(at: thu814pm) == .early)

        // Friday 8:00 PM ET closes for the weekend and rolls trade date to Monday Dec 7
        let fri800pm = friDec4.easternDate(hour: 20, minute: 0)
        #expect(schedule.session(at: fri800pm) == .closed)
        #expect(schedule.tradeDate(at: fri800pm) == monDec7)

        // Sunday 5:59 PM ET is Closed; Sunday 6:00 PM ET and 6:30 PM ET are Early for Monday Dec 7
        let sun559pm = sunDec6.easternDate(hour: 17, minute: 59)
        let sun600pm = sunDec6.easternDate(hour: 18, minute: 0)
        let sun630pm = sunDec6.easternDate(hour: 18, minute: 30)
        #expect(schedule.session(at: sun559pm) == .closed)
        #expect(schedule.tradeDate(at: sun559pm) == monDec7)
        #expect(schedule.session(at: sun600pm) == .early)
        #expect(schedule.tradeDate(at: sun600pm) == monDec7)
        #expect(schedule.session(at: sun630pm) == .early)
        #expect(schedule.tradeDate(at: sun630pm) == monDec7)

        // Holiday eve (Wednesday Nov 25, 2026 at 8:30 PM ET before Thanksgiving Thu Nov 26):
        // Closed on Wednesday night, trade date rolls directly to Friday Nov 27.
        let wedNov25 = TradeDate(year: 2026, month: 11, day: 25)
        let thuNov26 = TradeDate(year: 2026, month: 11, day: 26)
        let friNov27 = TradeDate(year: 2026, month: 11, day: 27)
        let wed830pm = wedNov25.easternDate(hour: 20, minute: 30)
        #expect(schedule.session(at: wed830pm) == .closed)
        #expect(schedule.tradeDate(at: wed830pm) == friNov27)

        // Thanksgiving evening (Thursday Nov 26, 2026 at 8:15 PM ET): opens Early for Friday Nov 27
        let thuHoliday815pm = thuNov26.easternDate(hour: 20, minute: 15)
        #expect(schedule.session(at: thuHoliday815pm) == .early)
        #expect(schedule.tradeDate(at: thuHoliday815pm) == friNov27)

        // Sunday evening before a Monday holiday (Sun Jan 17, 2027 6:30 PM ET before MLK Day Mon Jan 18, 2027):
        // Closed on Sunday night; Tuesday's trade date starts Monday night at 8:00 PM ET (not 6:00 PM).
        let sunJan17 = TradeDate(year: 2027, month: 1, day: 17)
        let monJan18 = TradeDate(year: 2027, month: 1, day: 18)
        let tueJan19 = TradeDate(year: 2027, month: 1, day: 19)
        #expect(!schedule.isTradingDay(monJan18))
        #expect(schedule.holidayName(on: monJan18) == "Martin Luther King Jr. Day")
        #expect(schedule.session(at: sunJan17.easternDate(hour: 18, minute: 30)) == .closed)
        #expect(schedule.tradeDate(at: sunJan17.easternDate(hour: 18, minute: 30)) == tueJan19)
        #expect(schedule.session(at: monJan18.easternDate(hour: 19, minute: 30)) == .closed)
        #expect(schedule.session(at: monJan18.easternDate(hour: 20, minute: 15)) == .early)

        // Summer EDT (UTC-4): Tuesday Jul 14, 2026 at 8:14 PM EDT == 2026-07-15 00:14:00 UTC
        let tueJul14 = TradeDate(year: 2026, month: 7, day: 14)
        let wedJul15 = TradeDate(year: 2026, month: 7, day: 15)
        let summer814pm = tueJul14.easternDate(hour: 20, minute: 14)
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = .gmt
        let utcParts = utcCal.dateComponents([.year, .month, .day, .hour, .minute], from: summer814pm)
        #expect(utcParts.day == 15)
        #expect(utcParts.hour == 0)
        #expect(utcParts.minute == 14)
        #expect(schedule.tradeDate(at: summer814pm) == wedJul15)
        #expect(schedule.session(at: summer814pm) == .early)
    }

    // MARK: - 2. Minute-by-Minute Two-Week Session Sweep & NYSE Holidays/Half-Days

    @Test("Every minute across 15 days (Thanksgiving, Black Friday half-day, weekends, no 3:50 AM break) matches HOURS-SPEC §4")
    func twoWeekMinuteByMinuteSweepAndNYSECalendar() {
        let schedule = SessionSchedule.usEquities

        for dayOffset in -13...1 {
            let day = TradeDate(mockDayOffset: dayOffset)
            let tomorrow = day.addingCalendarDays(1)
            let isDayTrading = day.weekday.isWeekday && dayOffset != -8
            let isTomorrowTrading = tomorrow.weekday.isWeekday && (dayOffset + 1) != -8
            let closeMin = (dayOffset == -7) ? 780 : 960
            let eveMin = (day.weekday == .sunday) ? 1_080 : 1_200

            for minute in 0..<1_440 {
                let wall = EasternWallTime(calendarDate: day, minuteOfDay: minute)
                let actual = schedule.session(wallTime: wall)

                let expected: SessionKind
                if minute >= eveMin {
                    if isTomorrowTrading {
                        expected = (minute < 1_260) ? .early : .overnight
                    } else {
                        expected = .closed
                    }
                } else if !isDayTrading {
                    expected = .closed
                } else if minute < 240 {
                    // No 3:50 AM break: 00:00 through 03:59 ET is continuously Overnight.
                    expected = .overnight
                } else if minute < 570 {
                    expected = .pre
                } else if minute < closeMin {
                    expected = .regular
                } else if minute < closeMin + 240 {
                    expected = .after
                } else {
                    expected = .closed
                }

                #expect(actual == expected, "Day \(day) minute \(minute): got \(actual), expected \(expected)")
            }
        }

        // Verify all 20 canonical NYSE holidays (2025–2027) and 6 half-days from DATA-KIT
        let expectedHolidays: [(String, String)] = [
            ("20250526", "Memorial Day"),
            ("20250619", "Juneteenth"),
            ("20250704", "Independence Day"),
            ("20250901", "Labor Day"),
            ("20251127", "Thanksgiving"),
            ("20251225", "Christmas"),
            ("20260101", "New Year\u{2019}s Day"),
            ("20260119", "Martin Luther King Jr. Day"),
            ("20260216", "Presidents\u{2019} Day"),
            ("20260403", "Good Friday"),
            ("20260525", "Memorial Day"),
            ("20260619", "Juneteenth"),
            ("20260703", "Independence Day"),
            ("20260907", "Labor Day"),
            ("20261126", "Thanksgiving"),
            ("20261225", "Christmas"),
            ("20270101", "New Year\u{2019}s Day"),
            ("20270118", "Martin Luther King Jr. Day"),
            ("20270215", "Presidents\u{2019} Day"),
            ("20270326", "Good Friday")
        ]
        for (ymd, name) in expectedHolidays {
            let date = TradeDate(yyyymmdd: ymd)
            #expect(date != nil)
            if let date {
                #expect(!schedule.isTradingDay(date))
                #expect(schedule.holidayName(on: date) == name)
                #expect(schedule.regularCloseMinute(on: date) == nil)
                #expect(schedule.segments(for: date).isEmpty)
            }
        }

        let expectedHalfDays = ["20250703", "20251128", "20251224", "20261127", "20261224"]
        for ymd in expectedHalfDays {
            let date = TradeDate(yyyymmdd: ymd)
            #expect(date != nil)
            if let date {
                #expect(schedule.isTradingDay(date))
                #expect(schedule.isHalfDay(date))
                #expect(schedule.regularCloseMinute(on: date) == 780)
                #expect(schedule.afterHoursCloseMinute(on: date) == 1_020)
            }
        }
    }

    @Test("July 2, 2026 is a full day: the holiday itself is observed on Friday, July 3")
    func dayBeforeTheObservedHolidayIsFull() {
        let schedule = SessionSchedule.usEquities
        let thursday = TradeDate(year: 2026, month: 7, day: 2)
        #expect(schedule.isTradingDay(thursday))
        #expect(!schedule.isHalfDay(thursday))
        #expect(schedule.regularCloseMinute(on: thursday) == 960)
        #expect(schedule.session(at: thursday.easternDate(hour: 14, minute: 0)) == .regular)
    }

    // MARK: - 3. IB tradingHours / liquidHours Parser & AAPL 2100-2000 Gap Detection

    @Test("HoursParser detects AAPL 20261207:2100-20261208:2000 Early gap, full-day liquidHours anomaly, half-days, holidays, ETF option 4:15 PM close, and US/Central conversion")
    func hoursParserAndAAPLGapDetection() throws {
        // 1. Single-day AAPL SMART string observed on 2026-12-08 (`20261207:2100-20261208:2000`)
        let singleAAPL = try HoursParser.parse(
            tradingHours: "20261207:2100-20261208:2000",
            liquidHours: "20261207:2100-20261208:2000",
            timeZoneId: "US/Eastern"
        )
        let tueDec8 = TradeDate(year: 2026, month: 12, day: 8)
        let monDec7 = TradeDate(year: 2026, month: 12, day: 7)
        #expect(singleAAPL.tradingIntervals.count == 1)
        #expect(singleAAPL.tradingIntervals[0].durationMinutes == 23 * 60)
        #expect(singleAAPL.earlySessionGaps.count == 1)
        #expect(singleAAPL.weekdayEarlyPauseGaps.count == 1)

        let singleGap = try #require(singleAAPL.weekdayEarlyPauseGaps.first)
        #expect(singleGap.start == EasternWallTime(calendarDate: monDec7, minuteOfDay: 1_200))
        #expect(singleGap.end == EasternWallTime(calendarDate: monDec7, minuteOfDay: 1_260))
        #expect(singleGap.durationMinutes == 60)
        #expect(singleGap.associatedTradeDate == tueDec8)

        let tueDaySummary = try #require(singleAAPL.daysByTradeDate[tueDec8])
        #expect(!tueDaySummary.isClosed)
        #expect(!tueDaySummary.isHalfDay)
        #expect(!tueDaySummary.includesEarlyInTradingHours)
        #expect(tueDaySummary.hasEarlyPauseGap)
        #expect(tueDaySummary.liquidHoursIsFullDaySpan)
        #expect(tueDaySummary.regularOpenMinute == 570)
        #expect(tueDaySummary.regularCloseMinute == 960)
        #expect(tueDaySummary.extendedCloseMinute == 1_200)

        // 2. Multi-day SMART string including Sunday night -> Monday -> Tuesday -> Wednesday
        let multiAAPL = try HoursParser.parse(
            tradingHours: "20261205:CLOSED;20261206:2100-20261207:2000;20261207:2100-20261208:2000;20261208:2100-20261209:2000",
            liquidHours: "20261205:CLOSED;20261206:2100-20261207:2000;20261207:2100-20261208:2000;20261208:2100-20261209:2000",
            timeZoneId: "US/Eastern"
        )
        #expect(multiAAPL.closedDates.contains(TradeDate(year: 2026, month: 12, day: 5)))
        // 3 Early gaps: Sun 18:00-21:00 (180m), Mon 20:00-21:00 (60m), Tue 20:00-21:00 (60m)
        #expect(multiAAPL.earlySessionGaps.count == 3)
        #expect(multiAAPL.earlySessionGaps[0].isSundayEarlyPause)
        #expect(multiAAPL.earlySessionGaps[0].durationMinutes == 180)
        #expect(multiAAPL.weekdayEarlyPauseGaps.count == 2)
        #expect(multiAAPL.weekdayEarlyPauseGaps[0].start == EasternWallTime(calendarDate: monDec7, minuteOfDay: 1_200))
        #expect(multiAAPL.weekdayEarlyPauseGaps[1].start == EasternWallTime(calendarDate: tueDec8, minuteOfDay: 1_200))

        // 3. Holiday + Half-day (Thanksgiving Thu Nov 26 CLOSED, Black Friday Nov 27 closing regular 1:00 PM / extended 5:00 PM)
        let thanksgivingSchedule = try HoursParser.parse(
            tradingHours: "20261126:CLOSED;20261126:2100-20261127:1700",
            liquidHours: "20261126:CLOSED;20261127:0930-20261127:1300",
            timeZoneId: "US/Eastern"
        )
        let thuNov26 = TradeDate(year: 2026, month: 11, day: 26)
        let friNov27 = TradeDate(year: 2026, month: 11, day: 27)
        let thuParsed = try #require(thanksgivingSchedule.daysByTradeDate[thuNov26])
        let friParsed = try #require(thanksgivingSchedule.daysByTradeDate[friNov27])
        #expect(thuParsed.isClosed)
        #expect(!friParsed.isClosed)
        #expect(friParsed.isHalfDay)
        #expect(friParsed.regularOpenMinute == 570)
        #expect(friParsed.regularCloseMinute == 780)
        #expect(friParsed.extendedCloseMinute == 1_020)
        #expect(!friParsed.liquidHoursIsFullDaySpan)

        // 4. ETF Option closing at 4:15 PM ET (HOURS-SPEC §1)
        let spyCall = try Contract.fromIB(
            conId: 910_001,
            symbol: "SPY",
            secType: "OPT",
            currency: "USD",
            exchange: "SMART",
            lastTradeDateOrContractMonth: "20261218",
            strike: 615,
            right: "C",
            multiplier: "100"
        )
        let spyOptionWith415 = try Contract(
            conId: spyCall.conId,
            symbol: spyCall.symbol,
            kind: .option,
            exchange: "SMART",
            option: spyCall.option,
            tradingHours: "20261204:0930-20261204:1615",
            liquidHours: "20261204:0930-20261204:1615"
        )
        let spyOptSchedule = spyOptionWith415.sessionSchedule(timeZoneId: "US/Eastern")
        let friDec4 = TradeDate.canonicalMockToday
        #expect(spyOptSchedule.regularCloseMinute(on: friDec4) == 975)
        #expect(spyOptSchedule.session(at: friDec4.easternDate(hour: 16, minute: 10)) == .regular)
        #expect(spyOptSchedule.session(at: friDec4.easternDate(hour: 16, minute: 15)) == .closed)
        #expect(
            spyOptSchedule.statusSentence(choice: .regular, tif: .day, now: TestClock.canonicalNow)
                == "Working now. Ends at 4:15 PM ET."
        )

        // 5. CBOE US/Central schedule (`0830-1500` CT -> `0930-1600` ET) and legacy pre-969 comma ranges
        let cboeParsed = try HoursParser.parse(
            tradingHours: "20261204:0830-20261204:1500",
            timeZoneId: "US/Central"
        )
        let cboeDay = try #require(cboeParsed.daysByTradeDate[friDec4])
        #expect(cboeDay.regularOpenMinute == 570)
        #expect(cboeDay.regularCloseMinute == 960)

        let legacyPre969 = try HoursParser.parse(
            tradingHours: "20261204:0400-0930,0930-1600,1600-2000",
            liquidHours: "20261204:0930-1600"
        )
        #expect(legacyPre969.tradingIntervals.count == 1)
        #expect(legacyPre969.tradingIntervals[0].durationMinutes == 16 * 60)

        // 6. Malformed inputs throw HoursParseError
        #expect(throws: HoursParseError.unknownTimeZone("Mars/Olympus_Mons")) {
            _ = try HoursParser.parse(tradingHours: "20261204:0930-20261204:1600", timeZoneId: "Mars/Olympus_Mons")
        }
        #expect(throws: HoursParseError.self) {
            _ = try HoursParser.parse(tradingHours: "20261204:1600-20261204:0930")
        }
        #expect(throws: HoursParseError.self) {
            _ = try HoursParser.parse(tradingHours: "20261399:CLOSED")
        }
    }

    // MARK: - 4. TradingHoursChoice Metadata & Proportional Coverage Bars

    @Test("TradingHoursChoice metadata and CoverageBar segments, ticks, and nowPosition hold across regular, Monday, half-day, and closed dates")
    func tradingHoursChoicesAndCoverageBars() throws {
        let choices = TradingHoursChoice.allCases
        #expect(choices == [.regular, .extended, .early, .earlyDay])
        #expect(choices.map(\.rawValue) == ["regular", "extended", "early", "earlyDay"])
        #expect(choices.map(\.label) == ["Regular hours", "Extended hours", "Early", "Early + Day"])
        #expect(choices.map(\.badgeMark) == ["", "EXT", "EARLY", "EARLY+DAY"])
        #expect(choices.map(\.canBeDefault) == [true, true, false, false])
        #expect(TradingHoursChoice.allowedDefaultChoices == [.regular, .extended])
        #expect(choices.map(\.ibExchange) == ["SMART", "SMART", "EARLY", "SMART"])
        #expect(choices.map(\.outsideRth) == [false, true, false, false])
        #expect(choices.map(\.includeEarly) == [false, false, false, true])
        #expect(choices.map(\.minimumServerVersion) == [nil, nil, 228, 228])
        #expect(
            TradingHoursChoice.earlyDay.previewCautionNote
                == "IB refused Early + Day when it was last tried (Dec 8). The preview will check again."
        )
        #expect(TradingHoursChoice.regular.previewCautionNote == nil)

        let schedule = SessionSchedule.usEquities
        let friDec4 = TradeDate.canonicalMockToday
        let now = TestClock.canonicalNow

        // Friday Dec 4, 2026 at 1:52 PM ET (Extended hours)
        let extBar = schedule.coverage(for: .extended, tradeDate: friDec4, now: now)
        #expect(extBar.totalHours == 24.0)
        #expect(extBar.label == "Fri, Dec 4")
        #expect(extBar.segments.map(\.kind) == [.early, .overnight, .pre, .regular, .after])
        #expect(extBar.segments.map(\.hoursLong) == [1.0, 7.0, 5.5, 6.5, 4.0])
        #expect(extBar.segments.map(\.isCovered) == [false, true, true, true, true])
        #expect(extBar.ticks.map(\.label) == ["8 PM", "9 PM", "4 AM", "9:30", "4 PM", "8 PM"])
        let nowPos = try #require(extBar.nowPosition)
        #expect(abs(nowPos - (1_072.0 / 1_440.0)) < 1e-9)
        #expect(abs(nowPos - 0.744444) < 1e-6)

        // Monday Dec 7, 2026: 26-hour bar starting Sunday 6:00 PM ET (Early = 3 hours), nowPosition is nil
        let monDec7 = TradeDate(year: 2026, month: 12, day: 7)
        let monBar = schedule.coverage(for: .regular, tradeDate: monDec7, now: now)
        #expect(monBar.totalHours == 26.0)
        #expect(monBar.segments.map(\.hoursLong) == [3.0, 7.0, 5.5, 6.5, 4.0])
        #expect(monBar.segments.map(\.isCovered) == [false, false, false, true, false])
        #expect(monBar.ticks.map(\.label) == ["6 PM", "9 PM", "4 AM", "9:30", "4 PM", "8 PM"])
        #expect(monBar.nowPosition == nil)

        // Half-day Friday Nov 27, 2026: Regular 3.5h (9:30-1:00), After-hours 4.0h (1:00-5:00), Closed 3.0h (5:00-8:00, never covered)
        let friNov27 = TradeDate(year: 2026, month: 11, day: 27)
        let halfBar = schedule.coverage(for: .earlyDay, tradeDate: friNov27, now: now)
        #expect(halfBar.totalHours == 24.0)
        #expect(halfBar.segments.map(\.kind) == [.early, .overnight, .pre, .regular, .after, .closed])
        #expect(halfBar.segments.map(\.hoursLong) == [1.0, 7.0, 5.5, 3.5, 4.0, 3.0])
        #expect(halfBar.segments.map(\.isCovered) == [true, true, true, true, true, false])
        #expect(halfBar.ticks.map(\.label) == ["8 PM", "9 PM", "4 AM", "9:30", "1 PM", "5 PM", "8 PM"])

        // Holiday Thursday Nov 26, 2026: empty coverage bar
        let thuNov26 = TradeDate(year: 2026, month: 11, day: 26)
        let holidayBar = schedule.coverage(for: .regular, tradeDate: thuNov26, now: now)
        #expect(holidayBar.isEmpty)
        #expect(holidayBar.totalHours == 0.0)
        #expect(holidayBar.ticks.isEmpty)
        #expect(holidayBar.nowPosition == nil)

        // Sweep 55 calendar days across all 4 choices: active trade dates tile [0, 1] seamlessly
        for offset in -30...25 {
            let day = TradeDate(mockDayOffset: offset)
            for choice in choices {
                let bar = schedule.coverage(for: choice, tradeDate: day, now: now)
                if !schedule.isTradingDay(day) {
                    #expect(bar.isEmpty && bar.totalHours == 0)
                    continue
                }
                #expect(bar.segments.first?.from == 0.0)
                #expect(bar.segments.last?.to == 1.0)
                let summedHours = bar.segments.reduce(0.0) { $0 + $1.hoursLong }
                #expect(abs(summedHours - bar.totalHours) < 1e-9)
                for idx in 1..<bar.segments.count {
                    #expect(abs(bar.segments[idx].from - bar.segments[idx - 1].to) < 1e-12)
                }
            }
        }
    }

    // MARK: - 5. Verbatim Status Sentences, Toolbar Text, Combination Table, and Codable Round-Trips

    @Test("Status sentences, toolbar strings, and bidirectional HOURS-SPEC §2 combination rules match verbatim")
    func verbatimSentencesAndCombinationRules() throws {
        let schedule = SessionSchedule.usEquities
        let fri152pm = TestClock.canonicalNow // Fri Dec 4, 2026 1:52 PM ET

        // 1. Five canonical HOURS-SPEC §2 sentences at Friday 1:52 PM ET
        #expect(
            schedule.statusSentence(choice: .regular, tif: .day, now: fri152pm)
                == "Working now. Ends at 4:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: fri152pm)
                == "Working now. Ends at 8:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .extended, tif: .gtc, now: fri152pm)
                == "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: fri152pm)
                == "No Early session tonight (Friday). The next one is Sunday 6:00 PM to 9:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .earlyDay, tif: .day, now: fri152pm)
                == "Today's Early session has passed. Works now until 8:00 PM ET."
        )

        // 2. Tuesday Dec 1, 2026 at 8:20 PM ET (Early), 11:30 PM ET (Overnight), 5:30 PM ET (After-hours)
        let tueDec1 = TradeDate(year: 2026, month: 12, day: 1)
        let tue820pm = tueDec1.easternDate(hour: 20, minute: 20)
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: tue820pm)
                == "Early session now, until 9:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .earlyDay, tif: .day, now: tue820pm)
                == "Early session now, then works until 8:00 PM ET tomorrow."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .day, now: tue820pm)
                == "Starts at 9:30 AM ET tomorrow."
        )
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: tue820pm)
                == "Starts at 9:00 PM ET."
        )

        let tue1130pm = tueDec1.easternDate(hour: 23, minute: 30)
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: tue1130pm)
                == "Working now. Ends at 8:00 PM ET tomorrow."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .day, now: tue1130pm)
                == "Starts at 9:30 AM ET tomorrow."
        )

        let tue530pm = tueDec1.easternDate(hour: 17, minute: 30)
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: tue530pm)
                == "Working now. Ends at 8:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .day, now: tue530pm)
                == "Starts at 9:30 AM ET tomorrow."
        )

        // 3. Wednesday Dec 2, 2026 at 7:10 AM ET (Pre-market)
        let wedDec2 = TradeDate(year: 2026, month: 12, day: 2)
        let wed710am = wedDec2.easternDate(hour: 7, minute: 10)
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: wed710am)
                == "Working now. Ends at 8:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .day, now: wed710am)
                == "Starts at 9:30 AM ET."
        )
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: wed710am)
                == "Next Early session tonight, 8:00 PM to 9:00 PM ET."
        )

        // 4. Saturday Dec 5 at 10:00 AM ET & Sunday Dec 6 at 2:00 PM and 6:30 PM ET
        let sat10am = TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 10, minute: 0)
        let sunDec6 = TradeDate(year: 2026, month: 12, day: 6)
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: sat10am)
                == "Starts Sunday 9:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: sunDec6.easternDate(hour: 14, minute: 0))
                == "Next Early session tonight, 6:00 PM to 9:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: sunDec6.easternDate(hour: 18, minute: 30))
                == "Early session now, until 9:00 PM ET."
        )

        // 5. Half-day Friday Nov 27 at 11:00 AM ET & Thanksgiving Eve Wednesday Nov 25 at 3:00 PM ET
        let halfDay11am = TradeDate(year: 2026, month: 11, day: 27).easternDate(hour: 11, minute: 0)
        #expect(
            schedule.statusSentence(choice: .regular, tif: .day, now: halfDay11am)
                == "Working now. Ends at 1:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .extended, tif: .day, now: halfDay11am)
                == "Working now. Ends at 5:00 PM ET."
        )
        let thanksgivingEve3pm = TradeDate(year: 2026, month: 11, day: 25).easternDate(hour: 15, minute: 0)
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: thanksgivingEve3pm)
                == "No Early session tonight (Wednesday). The next one is Thursday 8:00 PM to 9:00 PM ET."
        )

        // 6. Toolbar session status text (`HOURS-SPEC.md` §3)
        #expect(schedule.sessionInfo(at: tue820pm).toolbarText == "Early, until 9:00 PM")
        #expect(schedule.sessionInfo(at: tue1130pm).toolbarText == "Overnight, pre-market at 4:00 AM")
        #expect(schedule.sessionInfo(at: wed710am).toolbarText == "Pre-market, opens 9:30 AM")
        #expect(schedule.sessionInfo(at: fri152pm).toolbarText == "Regular, closes 4:00 PM")
        #expect(schedule.sessionInfo(at: tue530pm).toolbarText == "After-hours, until 8:00 PM")
        #expect(schedule.sessionInfo(at: sat10am).toolbarText == "Closed, Early opens Sunday 6:00 PM")
        #expect(schedule.sessionInfo(at: halfDay11am).toolbarText == "Regular, closes 1:00 PM")

        // 7. Sweep every half-hour of 15 days across all 4 choices and 6 TIFs: always well-formed English sentence
        for dayOffset in -13...1 {
            let day = TradeDate(mockDayOffset: dayOffset)
            for minute in stride(from: 0, to: 1_440, by: 30) {
                let instant = day.easternDate(minuteOfDay: minute)
                for choice in TradingHoursChoice.allCases {
                    for tif in TimeInForce.allCases {
                        let text = schedule.statusSentence(choice: choice, tif: tif, now: instant)
                        #expect(!text.isEmpty)
                        #expect(text.hasSuffix("."))
                        #expect(!text.contains("nil"))
                        #expect(!text.contains("NaN"))
                    }
                }
            }
        }

        // 8. HOURS-SPEC §2 combination checks and sv < 228 Early gate
        let optionCheck = HoursSentences.checkCombinations(HoursCombinationQuery(assetKind: .option, choice: .extended))
        #expect(!optionCheck.isValid)
        #expect(optionCheck.lockedReason == "Options trade in regular hours only.")
        #expect(optionCheck.inertHours[.extended] == "Options trade in regular hours only.")

        let oldGatewayCheck = HoursSentences.checkCombinations(
            HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .early, serverVersion: 221)
        )
        #expect(!oldGatewayCheck.isValid)
        #expect(
            oldGatewayCheck.inertHours[.early]
                == "The Early sessions need IB Gateway 10.53 or later. Update it, or choose Extended hours."
        )
        #expect(
            oldGatewayCheck.inertHours[.earlyDay]
                == "The Early sessions need IB Gateway 10.53 or later. Update it, or choose Extended hours."
        )

        let sv228Check = HoursSentences.checkCombinations(
            HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .earlyDay, serverVersion: 228)
        )
        #expect(sv228Check.isValid)

        let mktExtendedCheck = HoursSentences.checkCombinations(
            HoursCombinationQuery(orderType: "MKT", tif: .day, choice: .extended)
        )
        #expect(mktExtendedCheck.isValid)
        #expect(mktExtendedCheck.warnings == ["A market order fills in regular hours only. Use a limit to trade outside them."])
        #expect(mktExtendedCheck.inertHours[.early] == "The Early sessions take limit orders only.")

        let earlyMirrorCheck = HoursSentences.checkCombinations(
            HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .early)
        )
        #expect(
            HoursSentences.mirroredEarlyLimitOnly(choice: .early, orderTypePhrase: "a stop")
                == "Early takes limit orders only. Choose Regular or Extended hours for a stop."
        )
        #expect(
            earlyMirrorCheck.inertTifs[.ioc]
                == "Early takes DAY orders only. Choose Regular or Extended hours for an IOC order."
        )
        #expect(
            earlyMirrorCheck.inertBracket
                == "Early cannot attach a stop and target (the stop is a stop order). Choose Regular or Extended hours for a bracket."
        )

        // Extended quote badge with U+2212 minus sign
        #expect(
            HoursSentences.extendedSessionQuoteBadge(session: .after, price: 183.80, referenceClose: 184.35)
                == "After-hours 183.80 \u{2212}0.30%"
        )

        // 9. Codable round-trips
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let barData = try encoder.encode(schedule.coverage(for: .extended, now: fri152pm))
        let decodedBar = try decoder.decode(CoverageBar.self, from: barData)
        #expect(decodedBar == schedule.coverage(for: .extended, now: fri152pm))
    }

    // MARK: - 6. DST Transitions & NYSE Observed-Holiday Edge Cases

    @Test("US spring-forward and fall-back DST weekends and NYSE observed-holiday edge cases hold")
    func dstTransitionsAndObservedHolidayRules() throws {
        let schedule = SessionSchedule.usEquities

        // 1. Spring Forward: Sunday March 8, 2026 (clocks jump 1:59:59 AM EST -> 3:00:00 AM EDT)
        // 2026-03-08 06:59:59 UTC == 01:59:59 EST; 1 second later is 07:00:00 UTC == 03:00:00 EDT.
        let beforeSpring = Date(timeIntervalSince1970: 1_772_953_199) // 2026-03-08 06:59:59 UTC
        let afterSpring = Date(timeIntervalSince1970: 1_772_953_200)  // 2026-03-08 07:00:00 UTC
        let wallBeforeSpring = EasternWallTime(date: beforeSpring)
        let wallAfterSpring = EasternWallTime(date: afterSpring)
        #expect(wallBeforeSpring.calendarDate == TradeDate(year: 2026, month: 3, day: 8))
        #expect(wallBeforeSpring.hour == 1 && wallBeforeSpring.minute == 59 && wallBeforeSpring.second == 59)
        #expect(wallAfterSpring.calendarDate == TradeDate(year: 2026, month: 3, day: 8))
        #expect(wallAfterSpring.hour == 3 && wallAfterSpring.minute == 0 && wallAfterSpring.second == 0)

        // Sunday March 8, 2026 6:00 PM EDT == 2026-03-08 22:00:00 UTC (NOT 23:00 UTC!)
        let sunMar8 = TradeDate(year: 2026, month: 3, day: 8)
        let monMar9 = TradeDate(year: 2026, month: 3, day: 9)
        let sunMar8At6pmEDT = Date(timeIntervalSince1970: 1_773_007_200) // 2026-03-08 22:00:00 UTC
        let sunMar8At559pmEDT = Date(timeIntervalSince1970: 1_773_007_140) // 2026-03-08 21:59:00 UTC
        #expect(schedule.session(at: sunMar8At559pmEDT) == .closed)
        #expect(schedule.session(at: sunMar8At6pmEDT) == .early)
        #expect(schedule.tradeDate(at: sunMar8At6pmEDT) == monMar9)
        #expect(sunMar8.easternDate(hour: 18, minute: 0) == sunMar8At6pmEDT)

        // UTC schedule parsed across Spring-Forward Monday open (2026-03-09 01:00 UTC == Sun 21:00 EDT; 2026-03-10 00:00 UTC == Mon 20:00 EDT)
        let springParsed = try HoursParser.parse(
            tradingHours: "20260309:0100-20260310:0000",
            timeZoneId: "UTC"
        )
        let monMar9Summary = try #require(springParsed.daysByTradeDate[monMar9])
        #expect(monMar9Summary.hasEarlyPauseGap)
        #expect(springParsed.earlySessionGaps.first?.isSundayEarlyPause == true)
        #expect(monMar9Summary.extendedCloseMinute == 1_200)

        // 2. Fall Back: Sunday November 1, 2026 (clocks fall back 1:59:59 AM EDT -> 1:00:00 AM EST)
        // 2026-11-01 05:59:59 UTC == 01:59:59 EDT; 1 second later is 06:00:00 UTC == 01:00:00 EST.
        let beforeFall = Date(timeIntervalSince1970: 1_793_512_799) // 2026-11-01 05:59:59 UTC
        let afterFall = Date(timeIntervalSince1970: 1_793_512_800)  // 2026-11-01 06:00:00 UTC
        #expect(EasternWallTime(date: beforeFall).hour == 1 && EasternWallTime(date: beforeFall).minute == 59)
        #expect(EasternWallTime(date: afterFall).hour == 1 && EasternWallTime(date: afterFall).minute == 0)

        // Sunday November 1, 2026 6:00 PM EST == 2026-11-01 23:00:00 UTC
        let sunNov1 = TradeDate(year: 2026, month: 11, day: 1)
        let monNov2 = TradeDate(year: 2026, month: 11, day: 2)
        let sunNov1At6pmEST = Date(timeIntervalSince1970: 1_793_574_000) // 2026-11-01 23:00:00 UTC
        let sunNov1At5pmEST = Date(timeIntervalSince1970: 1_793_570_400) // 2026-11-01 22:00:00 UTC (5:00 PM EST!)
        #expect(schedule.session(at: sunNov1At5pmEST) == .closed)
        #expect(schedule.session(at: sunNov1At6pmEST) == .early)
        #expect(schedule.tradeDate(at: sunNov1At6pmEST) == monNov2)
        #expect(sunNov1.easternDate(hour: 18, minute: 0) == sunNov1At6pmEST)

        let fallParsed = try HoursParser.parse(
            tradingHours: "20261102:0200-20261103:0100",
            timeZoneId: "UTC"
        )
        let monNov2Summary = try #require(fallParsed.daysByTradeDate[monNov2])
        #expect(monNov2Summary.hasEarlyPauseGap)
        #expect(monNov2Summary.extendedCloseMinute == 1_200)

        // 3. Observed NYSE holiday rules:
        // - Jan 1 on Saturday (2028-01-01): Friday Dec 31, 2027 is a full NYSE trading day (NYSE Rule 7.2)
        #expect(schedule.isTradingDay(TradeDate(year: 2027, month: 12, day: 31)))
        #expect(!schedule.isHalfDay(TradeDate(year: 2027, month: 12, day: 31)))
        // - Jan 1 on Sunday (2023-01-01): Monday Jan 2, 2023 is observed New Year's Day
        #expect(!schedule.isTradingDay(TradeDate(year: 2023, month: 1, day: 2)))
        #expect(schedule.holidayName(on: TradeDate(year: 2023, month: 1, day: 2)) == "New Year\u{2019}s Day")
        // - Dec 25 on Saturday (2027-12-25): Friday Dec 24, 2027 is observed Christmas (closed, NOT a half day)
        #expect(!schedule.isTradingDay(TradeDate(year: 2027, month: 12, day: 24)))
        #expect(!schedule.isHalfDay(TradeDate(year: 2027, month: 12, day: 24)))
        // - Jul 4 on Sunday (2027-07-04): Monday Jul 5, 2027 is observed Independence Day; Friday Jul 2, 2027 is a full trading day
        #expect(!schedule.isTradingDay(TradeDate(year: 2027, month: 7, day: 5)))
        #expect(schedule.isTradingDay(TradeDate(year: 2027, month: 7, day: 2)))
        #expect(!schedule.isHalfDay(TradeDate(year: 2027, month: 7, day: 2)))
    }

    // MARK: - 7. Parser & Contract-Hours Edge Cases (24x5, Pre-969 Midnight Comma, Weekday 6-8 PM, 4:15 PM Option GTC)

    @Test("HoursParser and SessionSchedule handle continuous 24x5 spans, weekday 6-8 PM after-hours, non-RTH <=12h liquidHours, cross-midnight comma ranges, 4:15 PM option GTC, and restricted stock hours")
    func parserAndScheduleFidelityEdgeCases() throws {
        let monDec7 = TradeDate(year: 2026, month: 12, day: 7)
        let tueDec8 = TradeDate(year: 2026, month: 12, day: 8)
        let wedDec9 = TradeDate(year: 2026, month: 12, day: 9)
        let thuDec3 = TradeDate(year: 2026, month: 12, day: 3)
        let friDec4 = TradeDate(year: 2026, month: 12, day: 4)
        let satDec5 = TradeDate(year: 2026, month: 12, day: 5)

        // 1. Continuous 24x5 schedule with Early included (`1800-2000`, `2000-2000`, `2000-2000`):
        // Adjacent intervals touching at 20:00 ET must NOT drop earlier trade dates from daysByTradeDate.
        let full24x5 = try HoursParser.parse(
            tradingHours: "20261206:1800-20261207:2000;20261207:2000-20261208:2000;20261208:2000-20261209:2000",
            liquidHours: "20261207:0930-20261207:1600;20261208:0930-20261208:1600;20261209:0930-20261209:1600",
            timeZoneId: "US/Eastern"
        )
        #expect(full24x5.earlySessionGaps.isEmpty)
        for day in [monDec7, tueDec8, wedDec9] {
            let summary = try #require(full24x5.daysByTradeDate[day])
            #expect(!summary.isClosed)
            #expect(summary.includesEarlyInTradingHours)
            #expect(!summary.hasEarlyPauseGap)
            #expect(summary.regularOpenMinute == 570)
            #expect(summary.regularCloseMinute == 960)
            #expect(summary.extendedCloseMinute == 1_200)
        }

        // 2. Weekday 6:00 PM - 8:00 PM ET (18:00-20:00) is After-hours of THAT weekday (only Sunday rolls at 6:00 PM ET).
        let weekdayAfterHours = try HoursParser.parse(
            tradingHours: "20261203:0930-20261203:1730;20261203:1800-20261203:2000;20261204:0930-20261204:1730;20261204:1800-20261204:2000",
            timeZoneId: "US/Eastern"
        )
        #expect(weekdayAfterHours.daysByTradeDate[satDec5] == nil)
        #expect(weekdayAfterHours.daysByTradeDate[thuDec3]?.extendedCloseMinute == 1_200)
        #expect(weekdayAfterHours.daysByTradeDate[friDec4]?.extendedCloseMinute == 1_200)
        let thuHaltGap = try #require(weekdayAfterHours.gaps.first)
        #expect(thuHaltGap.associatedTradeDate == thuDec3)

        // 3. Non-RTH <= 12 h liquidHours anomalies (`04:00-16:00` = 12h and `09:30-20:00` = 10.5h) must NOT skew regularOpen/regularClose.
        let preAndRthLiquid = try HoursParser.parse(
            tradingHours: "20261203:2100-20261204:2000",
            liquidHours: "20261204:0400-20261204:1600",
            timeZoneId: "US/Eastern"
        )
        let friPreLiquid = try #require(preAndRthLiquid.daysByTradeDate[friDec4])
        #expect(friPreLiquid.liquidHoursIsFullDaySpan)
        #expect(friPreLiquid.regularOpenMinute == 570)
        #expect(friPreLiquid.regularCloseMinute == 960)

        let rthAndAfterLiquid = try HoursParser.parse(
            tradingHours: "20261203:2100-20261204:2000",
            liquidHours: "20261204:0930-20261204:2000",
            timeZoneId: "US/Eastern"
        )
        let friAfterLiquid = try #require(rthAndAfterLiquid.daysByTradeDate[friDec4])
        #expect(friAfterLiquid.liquidHoursIsFullDaySpan)
        #expect(friAfterLiquid.regularOpenMinute == 570)
        #expect(friAfterLiquid.regularCloseMinute == 960)

        // 4. Pre-969 cross-midnight comma-separated ranges (`2100-0400,0400-2000` and `2100-2400,0000-2000`, plus US/Central)
        let crossMidnightComma = try HoursParser.parse(
            tradingHours: "20261207:2100-0400,0400-2000",
            timeZoneId: "US/Eastern"
        )
        #expect(crossMidnightComma.tradingIntervals.count == 1)
        #expect(crossMidnightComma.tradingIntervals[0].durationMinutes == 23 * 60)
        #expect(crossMidnightComma.daysByTradeDate[tueDec8]?.extendedCloseMinute == 1_200)

        let midnight2400Comma = try HoursParser.parse(
            tradingHours: "20261207:2100-2400,0000-2000",
            timeZoneId: "US/Eastern"
        )
        #expect(midnight2400Comma.tradingIntervals.count == 1)
        #expect(midnight2400Comma.tradingIntervals[0].durationMinutes == 23 * 60)
        #expect(midnight2400Comma.daysByTradeDate[tueDec8]?.extendedCloseMinute == 1_200)

        let centralCrossComma = try HoursParser.parse(
            tradingHours: "20261207:2000-0300,0300-1900",
            timeZoneId: "US/Central"
        )
        #expect(centralCrossComma.tradingIntervals.count == 1)
        #expect(centralCrossComma.tradingIntervals[0].durationMinutes == 23 * 60)

        // 5. Weekend multi-day SMART schedule emits disjoint non-overlapping gaps (Thu 20:00..21:00 + Fri 20:00..Sun 18:00 + Sun 18:00..21:00)
        let acrossWeekend = try HoursParser.parse(
            tradingHours: "20261203:2100-20261204:2000;20261205:CLOSED;20261206:2100-20261207:2000",
            timeZoneId: "US/Eastern"
        )
        #expect(acrossWeekend.gaps.count == 3)
        if acrossWeekend.gaps.count == 3 {
            #expect(acrossWeekend.gaps[0].end <= acrossWeekend.gaps[1].start)
            #expect(acrossWeekend.gaps[1].end <= acrossWeekend.gaps[2].start)
            #expect(acrossWeekend.gaps[0].isWeekdayEarlyPause)
            #expect(acrossWeekend.gaps[0].durationMinutes == 60)
            #expect(!acrossWeekend.gaps[1].isEarlySessionGap)
            #expect(acrossWeekend.gaps[1].durationMinutes == 46 * 60)
            #expect(acrossWeekend.gaps[2].isSundayEarlyPause)
            #expect(acrossWeekend.gaps[2].durationMinutes == 3 * 60)
        }

        // 6. 4:15 PM ETF option preserves 4:15 PM close in GTC/GTD statusSentence, reviewHoursClause, and beyond 2-day ContractDetails horizon
        let spyCall = try Contract.fromIB(
            conId: 910_001,
            symbol: "SPY",
            secType: "OPT",
            currency: "USD",
            exchange: "SMART",
            lastTradeDateOrContractMonth: "20261218",
            strike: 615,
            right: "C",
            multiplier: "100"
        )
        let spyOptionWith415 = try Contract(
            conId: spyCall.conId,
            symbol: spyCall.symbol,
            kind: .option,
            exchange: "SMART",
            option: spyCall.option,
            tradingHours: "20261204:0930-20261204:1615",
            liquidHours: "20261204:0930-20261204:1615"
        )
        let spyOptSchedule = spyOptionWith415.sessionSchedule(timeZoneId: "US/Eastern")
        #expect(
            spyOptSchedule.statusSentence(choice: .regular, tif: .gtc, now: TestClock.canonicalNow)
                == "Working now, and every trading day from 9:30 AM to 4:15 PM ET."
        )
        #expect(
            spyOptSchedule.statusSentence(choice: .regular, tif: .gtd, now: TestClock.canonicalNow)
                == "Working now, and every trading day from 9:30 AM to 4:15 PM ET until its date."
        )
        #expect(spyOptSchedule.regularCloseMinute(on: monDec7) == 975)
        #expect(
            HoursSentences.reviewHoursClause(choice: .regular, tif: .gtc, tradeDate: monDec7, schedule: spyOptSchedule)
                == "regular hours (until 4:15 PM ET)"
        )

        // 7. Stock contract with RTH-only parsed tradingHours (`09:30-16:00`) is closed before 9:30 AM and produces no zero-width segment
        let rthOnlyStock = try Contract(
            conId: 990_100,
            symbol: "XYZ",
            kind: .stock,
            exchange: "SMART",
            tradingHours: "20261204:0930-20261204:1600",
            liquidHours: "20261204:0930-20261204:1600"
        )
        let xyzSchedule = rthOnlyStock.sessionSchedule(timeZoneId: "US/Eastern", hasEarlySession: false)
        #expect(xyzSchedule.session(at: thuDec3.easternDate(hour: 22, minute: 0)) == .closed)
        #expect(xyzSchedule.session(at: friDec4.easternDate(hour: 7, minute: 0)) == .closed)
        #expect(xyzSchedule.session(at: friDec4.easternDate(hour: 10, minute: 0)) == .regular)
        #expect(xyzSchedule.session(at: friDec4.easternDate(hour: 16, minute: 30)) == .closed)
        let xyzBar = xyzSchedule.coverage(for: .extended, tradeDate: friDec4, now: TestClock.canonicalNow)
        #expect(xyzBar.segments.allSatisfy { $0.hoursLong > 0 && $0.to > $0.from })
        #expect(xyzBar.segments.filter(\.isCovered).map(\.kind) == [.regular])
    }

    // MARK: - 8. Complete HOURS-SPEC §2 Combination Table & TIF Status Sentences

    @Test("Every HOURS-SPEC §2 combination rule, working-order TIF constraint, and IOC/FOK/OPG/GTD status sentence holds")
    func completeCombinationTableAndTifSentences() {
        let schedule = SessionSchedule.usEquities
        let fri152pm = TestClock.canonicalNow
        let wed710am = TradeDate(year: 2026, month: 12, day: 2).easternDate(hour: 7, minute: 10)
        let tue1130pm = TradeDate(year: 2026, month: 12, day: 1).easternDate(hour: 23, minute: 30)
        let sat10am = TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 10, minute: 0)
        let blackFriday = TradeDate(year: 2026, month: 11, day: 27)

        // 1. Verbatim status sentences for IOC, FOK, OPG, GTD, post-Early night, Saturday Early + Day, and no-Early symbol
        #expect(
            schedule.statusSentence(choice: .regular, tif: .ioc, now: fri152pm)
                == "Works now: fills what it can at once and cancels the rest."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .fok, now: fri152pm)
                == "Works now: fills in full at once or is cancelled."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .ioc, now: wed710am)
                == "Outside its hours now: IB would cancel it at once."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .opg, now: wed710am)
                == "Waits for the opening auction at 9:30 AM ET."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .opg, now: fri152pm)
                == "Waits for the opening auction Monday 9:30 AM ET."
        )
        #expect(
            schedule.statusSentence(choice: .regular, tif: .gtd, now: fri152pm)
                == "Working now, and every trading day from 9:30 AM to 4:00 PM ET until its date."
        )
        #expect(
            schedule.statusSentence(choice: .early, tif: .day, now: tue1130pm)
                == "Tonight's Early session has passed. The next one is Wednesday 8:00 PM to 9:00 PM ET."
        )
        #expect(
            schedule.statusSentence(choice: .earlyDay, tif: .day, now: sat10am)
                == "Starts Sunday 6:00 PM ET with the Early session."
        )
        let noEarlySchedule = SessionSchedule(profile: .usEquities, hasEarlySession: false)
        #expect(
            noEarlySchedule.statusSentence(choice: .early, tif: .day, now: wed710am)
                == "No Early session for this symbol."
        )

        // Half-day reviewHoursClause: DAY ends at 5:00 PM ET on Black Friday; GTC states the recurring 8:00 PM ET daily close
        #expect(
            HoursSentences.reviewHoursClause(choice: .extended, tif: .day, tradeDate: blackFriday)
                == "extended hours (until 5:00 PM ET)"
        )
        #expect(
            HoursSentences.reviewHoursClause(choice: .extended, tif: .gtc, tradeDate: blackFriday)
                == "extended hours (until 8:00 PM ET)"
        )

        // 2. All remaining rows of the HOURS-SPEC §2 combination table
        let nonDayCheck = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT", tif: .gtc, choice: .early))
        #expect(!nonDayCheck.isValid)
        #expect(nonDayCheck.inertHours[.early] == "The Early sessions take DAY orders only.")
        #expect(nonDayCheck.inertHours[.earlyDay] == "The Early sessions take DAY orders only.")

        let bracketCheck = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .earlyDay, hasBracket: true))
        #expect(!bracketCheck.isValid)
        #expect(bracketCheck.inertHours[.early] == "A stop and target cannot be attached in the Early sessions (the stop is a stop order).")
        #expect(bracketCheck.inertHours[.earlyDay] == "A stop and target cannot be attached in the Early sessions (the stop is a stop order).")

        let icebergCheck = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .early, hasIceberg: true))
        #expect(!icebergCheck.isValid)
        #expect(icebergCheck.inertHours[.early] == "The Early sessions do not take iceberg orders.")
        #expect(icebergCheck.inertHours[.earlyDay] == "The Early sessions do not take iceberg orders.")

        let condCheck = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .early, hasCondition: true))
        #expect(!condCheck.isValid)
        #expect(condCheck.inertHours[.early] == "The Early sessions do not take conditional orders.")

        let gatCheck = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT", tif: .day, choice: .early, hasGoodAfterTime: true))
        #expect(!gatCheck.isValid)
        #expect(gatCheck.inertHours[.early] == "The Early sessions do not take good-after-time orders.")

        for rthTif in [TimeInForce.ioc, .fok, .opg] {
            let extRthCheck = HoursSentences.checkCombinations(
                HoursCombinationQuery(assetKind: rthTif == .fok ? .option : .stock, orderType: "LMT", tif: rthTif, choice: .extended)
            )
            #expect(!extRthCheck.isValid)
            if rthTif != .fok {
                #expect(extRthCheck.inertHours[.extended] == "IOC, FOK and OPG orders work in regular trading hours only.")
            }
        }

        // TIF facts: FOK stock block, OPG option block, OPG non-MKT/LMT block, menu entry ID `LMT+OPG`, bracket + OPG/IOC
        let fokStock = HoursSentences.checkCombinations(HoursCombinationQuery(assetKind: .stock, orderType: "LMT", tif: .fok))
        #expect(!fokStock.isValid)
        #expect(fokStock.inertTifs[.fok] == "FOK is for options only.")

        let opgOption = HoursSentences.checkCombinations(HoursCombinationQuery(assetKind: .option, orderType: "LMT", tif: .opg))
        #expect(!opgOption.isValid)
        #expect(opgOption.inertTifs[.opg] == "OPG is not for options.")

        let opgStop = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "STP", tif: .opg))
        #expect(!opgStop.isValid)
        #expect(opgStop.inertTifs[.opg] == "OPG takes market or limit orders only.")

        let lmtOpgMenuId = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT+OPG", tif: .opg))
        #expect(lmtOpgMenuId.isValid)

        let bracketIoc = HoursSentences.checkCombinations(HoursCombinationQuery(orderType: "LMT", tif: .ioc, hasBracket: true))
        #expect(!bracketIoc.isValid)
        #expect(bracketIoc.inertTifs[.ioc] == "A stop and target cannot use IOC, FOK or OPG.")

        // Working-order hours lock and TIF change constraints (incl. working Extended + IOC rejection)
        let workingExtIoc = HoursSentences.checkCombinations(
            HoursCombinationQuery(orderType: "LMT", tif: .ioc, choice: .extended, isWorkingOrder: true)
        )
        #expect(!workingExtIoc.isValid)
        #expect(workingExtIoc.lockedReason == "IBKR keeps a working order in its trading hours: cancel it and place a new order to change them.")
        #expect(workingExtIoc.inertTifs[.ioc] == "IOC, FOK and OPG orders work in regular trading hours only.")
        #expect(workingExtIoc.problems.contains(HoursCombinationProblem(field: "tif", text: "IOC, FOK and OPG orders work in regular trading hours only.")))

        // Unknown raw trading-hours key problem
        let unknownKey = HoursSentences.checkCombinations(HoursCombinationQuery(rawTradingHoursKey: "ext"))
        #expect(!unknownKey.isValid)
        #expect(unknownKey.resolvedChoice == .regular)
        #expect(
            unknownKey.problems == [
                HoursCombinationProblem(
                    field: "hours",
                    text: "Unknown trading hours \u{201C}ext\u{201D}. Use regular, extended, early or earlyDay; this order would be Regular hours."
                )
            ]
        )
    }

    // MARK: - 9. T22 Paper-Gateway Golden Hour Strings & Contract-Driven Option Sessions

    @Test("T22 golden paper-Gateway strings (SMART stocks + full-day last liquidHours, EARLY weekend trap, AAPL/SPY/KO options, US/Central SPX) parse and classify every session moment")
    func paperGatewayGoldenHoursAndOptionSessions() throws {
        let tueDec22 = TradeDate(year: 2026, month: 12, day: 22)
        let wedDec23 = TradeDate(year: 2026, month: 12, day: 23)
        let thuDec24 = TradeDate(year: 2026, month: 12, day: 24)
        let friDec25 = TradeDate(year: 2026, month: 12, day: 25)
        let satDec26 = TradeDate(year: 2026, month: 12, day: 26)
        let sunDec27 = TradeDate(year: 2026, month: 12, day: 27)
        let monDec28 = TradeDate(year: 2026, month: 12, day: 28)

        // 1. Stocks on SMART (`AAPL`, `SPY`, `TSLA`, `BRK B`, zone `US/Eastern`) — word-for-word from GATEWAY-FACTS.md:
        let smartTrading = "20261221:2100-20261222:2000;20261222:2100-20261223:2000;20261223:2100-20261224:1700;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000"
        let smartLiquid = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000"
        let smartParsed = try HoursParser.parse(
            tradingHours: smartTrading,
            liquidHours: smartLiquid,
            timeZoneId: "US/Eastern"
        )
        #expect(smartParsed.closedDates == [friDec25, satDec26])

        for fullDay in [tueDec22, wedDec23] {
            let summary = try #require(smartParsed.daysByTradeDate[fullDay])
            #expect(!summary.isClosed && !summary.isHalfDay)
            #expect(summary.regularOpenMinute == 570 && summary.regularCloseMinute == 960)
            #expect(summary.extendedCloseMinute == 1_200)
            #expect(summary.hasEarlyPauseGap && !summary.liquidHoursIsFullDaySpan)
        }

        let dec24Stock = try #require(smartParsed.daysByTradeDate[thuDec24])
        #expect(!dec24Stock.isClosed && dec24Stock.isHalfDay)
        #expect(dec24Stock.regularOpenMinute == 570 && dec24Stock.regularCloseMinute == 780)
        #expect(dec24Stock.extendedCloseMinute == 1_020)

        let dec28Stock = try #require(smartParsed.daysByTradeDate[monDec28])
        #expect(!dec28Stock.isClosed && !dec28Stock.isHalfDay)
        #expect(dec28Stock.liquidHoursIsFullDaySpan)
        #expect(dec28Stock.regularOpenMinute == 570 && dec28Stock.regularCloseMinute == 960)
        #expect(dec28Stock.extendedCloseMinute == 1_200)

        let smartSchedule = SessionSchedule.usEquities.applying(parsedHours: smartParsed)
        #expect(smartSchedule.isHalfDay(thuDec24))
        #expect(!smartSchedule.isTradingDay(friDec25))
        #expect(smartSchedule.session(at: thuDec24.easternDate(hour: 13, minute: 30)) == .after)
        #expect(smartSchedule.session(at: thuDec24.easternDate(hour: 17, minute: 0)) == .closed)
        #expect(smartSchedule.session(at: thuDec24.easternDate(hour: 20, minute: 30)) == .closed) // No Early before Christmas
        #expect(smartSchedule.session(at: sunDec27.easternDate(hour: 18, minute: 0)) == .early)
        #expect(smartSchedule.session(at: sunDec27.easternDate(hour: 21, minute: 0)) == .overnight)

        // 2. Exchange `EARLY` / `OVERNIGHT` weekend trap (`20261225:2000-20261227:2100` -> Sunday 6:00 PM ET for Monday Dec 28):
        let earlyVenueString = "20261221:2000-20261221:2100;20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:CLOSED;20261226:CLOSED;20261225:2000-20261227:2100"
        let earlyParsed = try HoursParser.parse(tradingHours: earlyVenueString, timeZoneId: "US/Eastern")
        #expect(earlyParsed.closedDates == [friDec25, satDec26])
        #expect(earlyParsed.daysByTradeDate[friDec25]?.isClosed == true)
        #expect(earlyParsed.daysByTradeDate[satDec26]?.isClosed == true)
        #expect(earlyParsed.daysByTradeDate[sunDec27] == nil)

        let monEarly = try #require(earlyParsed.daysByTradeDate[monDec28])
        #expect(!monEarly.isClosed && !monEarly.isHalfDay)
        #expect(monEarly.includesEarlyInTradingHours)
        #expect(monEarly.tradingIntervals.count == 1)
        #expect(monEarly.tradingIntervals[0].start == EasternWallTime(calendarDate: sunDec27, minuteOfDay: 1_080))
        #expect(monEarly.tradingIntervals[0].end == EasternWallTime(calendarDate: sunDec27, minuteOfDay: 1_260))

        // Combined SMART + EARLY schedule stays closed Fri evening, all Saturday, and Sunday before 6:00 PM ET:
        let combinedSmartAndEarly = try HoursParser.parse(
            tradingHours: "\(smartTrading);\(earlyVenueString)",
            liquidHours: smartLiquid,
            timeZoneId: "US/Eastern"
        )
        let combinedSchedule = SessionSchedule.usEquities.applying(parsedHours: combinedSmartAndEarly)
        #expect(combinedSchedule.session(at: friDec25.easternDate(hour: 20, minute: 30)) == .closed)
        #expect(combinedSchedule.session(at: satDec26.easternDate(hour: 14, minute: 0)) == .closed)
        #expect(combinedSchedule.session(at: sunDec27.easternDate(hour: 17, minute: 59)) == .closed)
        #expect(combinedSchedule.session(at: sunDec27.easternDate(hour: 18, minute: 0)) == .early)
        #expect(combinedSchedule.tradeDate(at: sunDec27.easternDate(hour: 18, minute: 0)) == monDec28)

        // 3. SPX index on CBOE in `US/Central`:
        let spxCentralString = "20261222:0830-20261222:1500;20261223:0830-20261223:1500;20261224:0830-20261224:1200"
        let spxContract = try Contract(
            conId: 416_904,
            symbol: "SPX",
            kind: .index,
            exchange: "CBOE",
            tradingHours: spxCentralString
        )
        let spxSchedule = spxContract.sessionSchedule(timeZoneId: "US/Central")
        #expect(spxSchedule.profile == .regularHoursOnly)
        #expect(spxSchedule.regularOpenMinute(on: tueDec22) == 570)
        #expect(spxSchedule.regularCloseMinute(on: tueDec22) == 960)
        #expect(spxSchedule.isHalfDay(thuDec24))
        #expect(spxSchedule.regularCloseMinute(on: thuDec24) == 780)

        // 4. Both kinds of option strings (`AAPL`/`SPY` extended options vs `KO` regular-only option, plus `usOptions` fallback):
        let extOptionTrading = "20261222:0730-20261222:0925;20261222:0930-20261222:1615;20261223:0730-20261223:0925;20261223:0930-20261223:1615;20261224:0730-20261224:0925;20261224:0930-20261224:1315"
        let aaplOptionLiquid = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300"
        let spyOptionLiquid = "20261222:0930-20261222:1615;20261223:0930-20261223:1615;20261224:0930-20261224:1300"
        let koOptionHours = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300"

        let aaplOpt = try Contract.option(
            underlying: "AAPL",
            expiry: "20261231",
            strike: 225,
            right: .call,
            tradingHours: extOptionTrading,
            liquidHours: aaplOptionLiquid
        )
        let spyExtOpt = try Contract.option(
            underlying: "SPY",
            expiry: "20261231",
            strike: 615,
            right: .call,
            tradingHours: extOptionTrading,
            liquidHours: spyOptionLiquid
        )
        let koOpt = try Contract.option(
            underlying: "KO",
            expiry: "20261231",
            strike: 65,
            right: .call,
            tradingHours: koOptionHours,
            liquidHours: koOptionHours
        )
        let unknownOpt = try Contract.option(underlying: "KO", expiry: "20261231", strike: 65, right: .put)

        let aaplOptSchedule = aaplOpt.sessionSchedule(timeZoneId: "US/Eastern")
        let spyExtSchedule = spyExtOpt.sessionSchedule(timeZoneId: "US/Eastern")
        let koOptSchedule = koOpt.sessionSchedule(timeZoneId: "US/Eastern")
        let fallbackOptSchedule = unknownOpt.sessionSchedule()

        #expect(aaplOptSchedule.profile == .extendedOptions && aaplOptSchedule.hasExtendedSessions)
        #expect(spyExtSchedule.profile == .extendedOptions && spyExtSchedule.hasExtendedSessions)
        #expect(koOptSchedule.profile == .regularHoursOnly && !koOptSchedule.hasExtendedSessions)
        #expect(fallbackOptSchedule == .usOptions && !fallbackOptSchedule.hasExtendedSessions)

        // Exact required test moments on Tue Dec 22 2026: 7:29, 7:30, 9:25, 9:30 AM, 4:00, 4:14, 4:15 PM ET
        let requiredMoments: [(hour: Int, minute: Int, expectedAAPL: SessionKind, expectedKO: SessionKind)] = [
            (7, 29, .closed, .closed),
            (7, 30, .pre, .closed),
            (9, 25, .closed, .closed),
            (9, 30, .regular, .regular),
            (16, 0, .after, .closed),
            (16, 14, .after, .closed),
            (16, 15, .closed, .closed)
        ]
        for moment in requiredMoments {
            let instant = tueDec22.easternDate(hour: moment.hour, minute: moment.minute)
            #expect(
                aaplOptSchedule.session(at: instant) == moment.expectedAAPL,
                "AAPL option at \(moment.hour):\(String(format: "%02d", moment.minute)) expected \(moment.expectedAAPL)"
            )
            #expect(
                koOptSchedule.session(at: instant) == moment.expectedKO,
                "KO option at \(moment.hour):\(String(format: "%02d", moment.minute)) expected \(moment.expectedKO)"
            )
        }

        // Half-day Thu Dec 24 2026: regular closes 1:00 PM, extended option closes 1:15 PM ET
        #expect(aaplOptSchedule.isHalfDay(thuDec24))
        #expect(aaplOptSchedule.session(at: thuDec24.easternDate(hour: 12, minute: 59)) == .regular)
        #expect(aaplOptSchedule.session(at: thuDec24.easternDate(hour: 13, minute: 0)) == .after)
        #expect(aaplOptSchedule.session(at: thuDec24.easternDate(hour: 13, minute: 14)) == .after)
        #expect(aaplOptSchedule.session(at: thuDec24.easternDate(hour: 13, minute: 15)) == .closed)
        #expect(spyExtSchedule.session(at: tueDec22.easternDate(hour: 16, minute: 10)) == .regular)
        #expect(spyExtSchedule.session(at: thuDec24.easternDate(hour: 13, minute: 10)) == .after)
        #expect(koOptSchedule.session(at: thuDec24.easternDate(hour: 13, minute: 0)) == .closed)

        // Next open/close (`sessionInfo`), contract-derived choice times, pause-naming hint, and status/review sentences follow HOURS-SPEC §2:
        #expect(aaplOptSchedule.choiceTimeRange(for: .regular) == "9:30 AM \u{2013} 4:00 PM ET")
        #expect(aaplOptSchedule.choiceTimeRange(for: .extended) == "7:30 AM \u{2013} 4:15 PM ET")
        #expect(aaplOptSchedule.choiceLabel(for: .regular) == "Regular hours 9:30 AM \u{2013} 4:00 PM ET")
        #expect(aaplOptSchedule.choiceLabel(for: .extended) == "Extended hours 7:30 AM \u{2013} 4:15 PM ET")
        #expect(aaplOptSchedule.choiceTimeRange(for: .extended, on: thuDec24) == "7:30 AM \u{2013} 1:15 PM ET")
        #expect(spyExtSchedule.choiceTimeRange(for: .regular) == "9:30 AM \u{2013} 4:15 PM ET")
        #expect(aaplOptSchedule.hint(for: .extended) == "Also before the open, 7:30 to 9:25 AM (paused from 9:25 to 9:30 AM), and until 4:15 PM ET.")
        #expect(aaplOptSchedule.hint(for: .extended, on: thuDec24) == "Also before the open, 7:30 to 9:25 AM (paused from 9:25 to 9:30 AM), and until 1:15 PM ET.")
        #expect(aaplOptSchedule.sessionInfo(at: tueDec22.easternDate(hour: 7, minute: 29)).toolbarText == "Closed, Pre-market opens 7:30 AM")
        #expect(aaplOptSchedule.sessionInfo(at: tueDec22.easternDate(hour: 8, minute: 0)).toolbarText == "Pre-market, until 9:25 AM")
        #expect(aaplOptSchedule.sessionInfo(at: tueDec22.easternDate(hour: 9, minute: 25)).toolbarText == "Closed, Regular opens 9:30 AM")
        #expect(aaplOptSchedule.sessionInfo(at: tueDec22.easternDate(hour: 16, minute: 5)).toolbarText == "After-hours, until 4:15 PM")
        #expect(aaplOptSchedule.sessionInfo(at: tueDec22.easternDate(hour: 16, minute: 15)).toolbarText == "Closed, Pre-market opens Wednesday 7:30 AM")
        #expect(
            aaplOptSchedule.statusSentence(choice: .extended, tif: .day, now: tueDec22.easternDate(hour: 8, minute: 0))
                == "Works now until 4:15 PM ET."
        )
        #expect(
            aaplOptSchedule.statusSentence(choice: .regular, tif: .day, now: tueDec22.easternDate(hour: 10, minute: 0))
                == "Works now until 4:00 PM ET."
        )
        #expect(
            aaplOptSchedule.statusSentence(choice: .extended, tif: .day, now: tueDec22.easternDate(hour: 9, minute: 25))
                == "Starts at 9:30 AM ET."
        )
        #expect(
            aaplOptSchedule.statusSentence(choice: .extended, tif: .gtc, now: tueDec22.easternDate(hour: 10, minute: 0))
                == "Working now, and every trading day from 7:30 to 9:25 AM and 9:30 AM to 4:15 PM ET."
        )
        #expect(
            HoursSentences.reviewHoursClause(choice: .extended, tif: .day, tradeDate: thuDec24, schedule: aaplOptSchedule)
                == "extended hours (until 1:15 PM ET)"
        )
        #expect(
            HoursSentences.reviewHoursClause(choice: .extended, tif: .gtc, tradeDate: thuDec24, schedule: spyExtSchedule)
                == "extended hours (until 4:15 PM ET)"
        )

        // 5. Multi-day `EARLY` bridges across explicitly `:CLOSED` weekday holidays (MLK Day Monday & Thanksgiving Thursday)
        //    keep the holiday closed and retain only the next open day's 20:00–21:00 ET Early session:
        let mlkMon = TradeDate(year: 2027, month: 1, day: 18)
        let tueJan19 = TradeDate(year: 2027, month: 1, day: 19)
        let earlyAcrossMlk = try HoursParser.parse(
            tradingHours: "20270116:CLOSED;20270118:CLOSED;20270115:2000-20270118:2100",
            timeZoneId: "US/Eastern"
        )
        #expect(earlyAcrossMlk.closedDates.contains(mlkMon))
        #expect(earlyAcrossMlk.daysByTradeDate[mlkMon]?.isClosed == true)
        let tueAfterMlk = try #require(earlyAcrossMlk.daysByTradeDate[tueJan19])
        #expect(!tueAfterMlk.isClosed && tueAfterMlk.includesEarlyInTradingHours)
        #expect(tueAfterMlk.tradingIntervals == [
            try HoursInterval(
                start: EasternWallTime(calendarDate: mlkMon, minuteOfDay: 1_200),
                end: EasternWallTime(calendarDate: mlkMon, minuteOfDay: 1_260)
            )
        ])

        let thanksgivingThu = TradeDate(year: 2026, month: 11, day: 26)
        let blackFriday = TradeDate(year: 2026, month: 11, day: 27)
        let earlyAcrossThanksgiving = try HoursParser.parse(
            tradingHours: "20261126:CLOSED;20261125:2000-20261126:2100",
            timeZoneId: "US/Eastern"
        )
        #expect(earlyAcrossThanksgiving.closedDates == [thanksgivingThu])
        #expect(earlyAcrossThanksgiving.daysByTradeDate[thanksgivingThu]?.isClosed == true)
        #expect(earlyAcrossThanksgiving.daysByTradeDate[blackFriday]?.includesEarlyInTradingHours == true)

        // 6. Extended-option last-listed-day full-span `liquidHours` (`0730-0925;0930-1615`) flags `liquidHoursIsFullDaySpan`
        //    and preserves 4:00 PM regular close for AAPL vs 4:15 PM regular close for SPY:
        let extWithTrailingFullLiquid = "\(extOptionTrading);20261228:0730-20261228:0925;20261228:0930-20261228:1615"
        let aaplWithFullLastLiquid = try HoursParser.parse(
            tradingHours: extWithTrailingFullLiquid,
            liquidHours: "\(aaplOptionLiquid);20261228:0730-20261228:0925;20261228:0930-20261228:1615",
            timeZoneId: "US/Eastern"
        )
        let aaplDec28 = try #require(aaplWithFullLastLiquid.daysByTradeDate[monDec28])
        #expect(aaplDec28.liquidHoursIsFullDaySpan)
        #expect(aaplDec28.regularCloseMinute == 960)
        #expect(aaplDec28.extendedCloseMinute == 975)

        let spyWithFullLastLiquid = try HoursParser.parse(
            tradingHours: extWithTrailingFullLiquid,
            liquidHours: "\(spyOptionLiquid);20261228:0730-20261228:0925;20261228:0930-20261228:1615",
            timeZoneId: "US/Eastern"
        )
        let spyDec28 = try #require(spyWithFullLastLiquid.daysByTradeDate[monDec28])
        #expect(spyDec28.liquidHoursIsFullDaySpan)
        #expect(spyDec28.regularCloseMinute == 975)
        #expect(spyDec28.extendedCloseMinute == 975)
    }
}
