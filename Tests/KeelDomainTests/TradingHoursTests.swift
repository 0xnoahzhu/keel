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

        let expectedHalfDays = ["20250703", "20251128", "20251224", "20260702", "20261127", "20261224"]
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
}
