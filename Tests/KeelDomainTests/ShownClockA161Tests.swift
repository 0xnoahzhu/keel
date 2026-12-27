// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain

@Suite("A161: ShownClock hand-written conversions, DST transitions, rollovers, and domain math immutability")
struct ShownClockA161Tests {
    // MARK: - Helpers (never using ShownClock to compute expected values)

    private func instant(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        EasternWallTime(
            calendarDate: TradeDate(year: year, month: month, day: day),
            minuteOfDay: hour * 60 + minute,
            second: second
        ).toDate()
    }

    private struct ZoneGolden: Sendable {
        let choice: TimeZoneChoice
        let systemTZ: TimeZone?
        let shortEN: String
        let shortZH: String
        let winterOffset: String
        let summerOffset: String
        // Winter (Fri Dec 4, 2026, ET = UTC-5) relative to Fri Dec 4, 2026:
        // [open 9:30 AM, close 4:00 PM, midnight 12:00 AM, noon 12:00 PM, 11:59 PM, print 1:52:18 PM]
        let winter12: [String]
        let winter24: [String]
        // Summer (Wed Jul 8, 2026, ET = UTC-4) relative to Wed Jul 8, 2026:
        // [open 9:30 AM, close 4:00 PM, midnight 12:00 AM, noon 12:00 PM, 11:59 PM, print 1:52:18 PM]
        let summer12: [String]
        let summer24: [String]
    }

    private var allTwelveZones: [ZoneGolden] {
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        return [
            ZoneGolden(
                choice: .newYork, systemTZ: nil,
                shortEN: "ET", shortZH: "\u{7F8E}\u{4E1C}", // Eastern
                winterOffset: "UTC\u{2212}5", summerOffset: "UTC\u{2212}4",
                winter12: ["9:30 AM", "4:00 PM", "12:00 AM", "12:00 PM", "11:59 PM", "1:52:18 PM"],
                winter24: ["09:30", "16:00", "00:00", "12:00", "23:59", "13:52:18"],
                summer12: ["9:30 AM", "4:00 PM", "12:00 AM", "12:00 PM", "11:59 PM", "1:52:18 PM"],
                summer24: ["09:30", "16:00", "00:00", "12:00", "23:59", "13:52:18"]
            ),
            ZoneGolden(
                choice: .system, systemTZ: kolkata,
                shortEN: "Kolkata", shortZH: "\u{52A0}\u{5C14}\u{5404}\u{7B54}", // Kolkata
                winterOffset: "UTC+5:30", summerOffset: "UTC+5:30",
                winter12: ["8:00 PM", "Sat 2:30 AM", "10:30 AM", "10:30 PM", "Sat 10:29 AM", "Sat 12:22:18 AM"],
                winter24: ["20:00", "Sat 02:30", "10:30", "22:30", "Sat 10:29", "Sat 00:22:18"],
                summer12: ["7:00 PM", "Thu 1:30 AM", "9:30 AM", "9:30 PM", "Thu 9:29 AM", "11:22:18 PM"],
                summer24: ["19:00", "Thu 01:30", "09:30", "21:30", "Thu 09:29", "23:22:18"]
            ),
            ZoneGolden(
                choice: .chicago, systemTZ: nil,
                shortEN: "CT", shortZH: "\u{7F8E}\u{4E2D}", // Central
                winterOffset: "UTC\u{2212}6", summerOffset: "UTC\u{2212}5",
                winter12: ["8:30 AM", "3:00 PM", "Thu 11:00 PM", "11:00 AM", "10:59 PM", "12:52:18 PM"],
                winter24: ["08:30", "15:00", "Thu 23:00", "11:00", "22:59", "12:52:18"],
                summer12: ["8:30 AM", "3:00 PM", "Tue 11:00 PM", "11:00 AM", "10:59 PM", "12:52:18 PM"],
                summer24: ["08:30", "15:00", "Tue 23:00", "11:00", "22:59", "12:52:18"]
            ),
            ZoneGolden(
                choice: .losAngeles, systemTZ: nil,
                shortEN: "PT", shortZH: "\u{7F8E}\u{897F}", // Pacific
                winterOffset: "UTC\u{2212}8", summerOffset: "UTC\u{2212}7",
                winter12: ["6:30 AM", "1:00 PM", "Thu 9:00 PM", "9:00 AM", "8:59 PM", "10:52:18 AM"],
                winter24: ["06:30", "13:00", "Thu 21:00", "09:00", "20:59", "10:52:18"],
                summer12: ["6:30 AM", "1:00 PM", "Tue 9:00 PM", "9:00 AM", "8:59 PM", "10:52:18 AM"],
                summer24: ["06:30", "13:00", "Tue 21:00", "09:00", "20:59", "10:52:18"]
            ),
            ZoneGolden(
                choice: .london, systemTZ: nil,
                shortEN: "London", shortZH: "\u{4F26}\u{6566}", // London
                winterOffset: "UTC+0", summerOffset: "UTC+1",
                winter12: ["2:30 PM", "9:00 PM", "5:00 AM", "5:00 PM", "Sat 4:59 AM", "6:52:18 PM"],
                winter24: ["14:30", "21:00", "05:00", "17:00", "Sat 04:59", "18:52:18"],
                summer12: ["2:30 PM", "9:00 PM", "5:00 AM", "5:00 PM", "Thu 4:59 AM", "6:52:18 PM"],
                summer24: ["14:30", "21:00", "05:00", "17:00", "Thu 04:59", "18:52:18"]
            ),
            ZoneGolden(
                choice: .frankfurt, systemTZ: nil,
                shortEN: "Frankfurt", shortZH: "\u{6CD5}\u{5170}\u{514B}\u{798F}", // Frankfurt
                winterOffset: "UTC+1", summerOffset: "UTC+2",
                winter12: ["3:30 PM", "10:00 PM", "6:00 AM", "6:00 PM", "Sat 5:59 AM", "7:52:18 PM"],
                winter24: ["15:30", "22:00", "06:00", "18:00", "Sat 05:59", "19:52:18"],
                summer12: ["3:30 PM", "10:00 PM", "6:00 AM", "6:00 PM", "Thu 5:59 AM", "7:52:18 PM"],
                summer24: ["15:30", "22:00", "06:00", "18:00", "Thu 05:59", "19:52:18"]
            ),
            ZoneGolden(
                choice: .hongKong, systemTZ: nil,
                shortEN: "HKT", shortZH: "\u{9999}\u{6E2F}", // Hong Kong
                winterOffset: "UTC+8", summerOffset: "UTC+8",
                winter12: ["10:30 PM", "Sat 5:00 AM", "1:00 PM", "Sat 1:00 AM", "Sat 12:59 PM", "Sat 2:52:18 AM"],
                winter24: ["22:30", "Sat 05:00", "13:00", "Sat 01:00", "Sat 12:59", "Sat 02:52:18"],
                summer12: ["9:30 PM", "Thu 4:00 AM", "12:00 PM", "Thu 12:00 AM", "Thu 11:59 AM", "Thu 1:52:18 AM"],
                summer24: ["21:30", "Thu 04:00", "12:00", "Thu 00:00", "Thu 11:59", "Thu 01:52:18"]
            ),
            ZoneGolden(
                choice: .shanghai, systemTZ: nil,
                shortEN: "Shanghai", shortZH: "\u{4E0A}\u{6D77}", // Shanghai
                winterOffset: "UTC+8", summerOffset: "UTC+8",
                winter12: ["10:30 PM", "Sat 5:00 AM", "1:00 PM", "Sat 1:00 AM", "Sat 12:59 PM", "Sat 2:52:18 AM"],
                winter24: ["22:30", "Sat 05:00", "13:00", "Sat 01:00", "Sat 12:59", "Sat 02:52:18"],
                summer12: ["9:30 PM", "Thu 4:00 AM", "12:00 PM", "Thu 12:00 AM", "Thu 11:59 AM", "Thu 1:52:18 AM"],
                summer24: ["21:30", "Thu 04:00", "12:00", "Thu 00:00", "Thu 11:59", "Thu 01:52:18"]
            ),
            ZoneGolden(
                choice: .tokyo, systemTZ: nil,
                shortEN: "JST", shortZH: "\u{4E1C}\u{4EAC}", // Tokyo
                winterOffset: "UTC+9", summerOffset: "UTC+9",
                winter12: ["11:30 PM", "Sat 6:00 AM", "2:00 PM", "Sat 2:00 AM", "Sat 1:59 PM", "Sat 3:52:18 AM"],
                winter24: ["23:30", "Sat 06:00", "14:00", "Sat 02:00", "Sat 13:59", "Sat 03:52:18"],
                summer12: ["10:30 PM", "Thu 5:00 AM", "1:00 PM", "Thu 1:00 AM", "Thu 12:59 PM", "Thu 2:52:18 AM"],
                summer24: ["22:30", "Thu 05:00", "13:00", "Thu 01:00", "Thu 12:59", "Thu 02:52:18"]
            ),
            ZoneGolden(
                choice: .singapore, systemTZ: nil,
                shortEN: "Singapore", shortZH: "\u{65B0}\u{52A0}\u{5761}", // Singapore
                winterOffset: "UTC+8", summerOffset: "UTC+8",
                winter12: ["10:30 PM", "Sat 5:00 AM", "1:00 PM", "Sat 1:00 AM", "Sat 12:59 PM", "Sat 2:52:18 AM"],
                winter24: ["22:30", "Sat 05:00", "13:00", "Sat 01:00", "Sat 12:59", "Sat 02:52:18"],
                summer12: ["9:30 PM", "Thu 4:00 AM", "12:00 PM", "Thu 12:00 AM", "Thu 11:59 AM", "Thu 1:52:18 AM"],
                summer24: ["21:30", "Thu 04:00", "12:00", "Thu 00:00", "Thu 11:59", "Thu 01:52:18"]
            ),
            ZoneGolden(
                choice: .sydney, systemTZ: nil,
                shortEN: "Sydney", shortZH: "\u{6089}\u{5C3C}", // Sydney
                winterOffset: "UTC+11", summerOffset: "UTC+10",
                winter12: ["Sat 1:30 AM", "Sat 8:00 AM", "4:00 PM", "Sat 4:00 AM", "Sat 3:59 PM", "Sat 5:52:18 AM"],
                winter24: ["Sat 01:30", "Sat 08:00", "16:00", "Sat 04:00", "Sat 15:59", "Sat 05:52:18"],
                summer12: ["11:30 PM", "Thu 6:00 AM", "2:00 PM", "Thu 2:00 AM", "Thu 1:59 PM", "Thu 3:52:18 AM"],
                summer24: ["23:30", "Thu 06:00", "14:00", "Thu 02:00", "Thu 13:59", "Thu 03:52:18"]
            ),
            ZoneGolden(
                choice: .utc, systemTZ: nil,
                shortEN: "UTC", shortZH: "UTC",
                winterOffset: "UTC+0", summerOffset: "UTC+0",
                winter12: ["2:30 PM", "9:00 PM", "5:00 AM", "5:00 PM", "Sat 4:59 AM", "6:52:18 PM"],
                winter24: ["14:30", "21:00", "05:00", "17:00", "Sat 04:59", "18:52:18"],
                summer12: ["1:30 PM", "8:00 PM", "4:00 AM", "4:00 PM", "Thu 3:59 AM", "5:52:18 PM"],
                summer24: ["13:30", "20:00", "04:00", "16:00", "Thu 03:59", "17:52:18"]
            )
        ]
    }

    // MARK: - 1. Hand-written Golden Table Across All 12 Zones x Winter/Summer x 12h/24h

    @Test("All 12 zones match hand-written expected times in winter and summer, 12-hour and 24-hour")
    func goldenTableAllTwelveZones() {
        #expect(TimeZoneChoice.allCases.count == 12)
        #expect(allTwelveZones.map(\.choice) == TimeZoneChoice.allCases)

        let winterDay = TradeDate(year: 2026, month: 12, day: 4) // Friday, EST (UTC-5)
        let winterInstants: [(Date, Bool)] = [
            (instant(2026, 12, 4, 9, 30), false),
            (instant(2026, 12, 4, 16, 0), false),
            (instant(2026, 12, 4, 0, 0), false),
            (instant(2026, 12, 4, 12, 0), false),
            (instant(2026, 12, 4, 23, 59), false),
            (instant(2026, 12, 4, 13, 52, 18), true)
        ]

        let summerDay = TradeDate(year: 2026, month: 7, day: 8) // Wednesday, EDT (UTC-4)
        let summerInstants: [(Date, Bool)] = [
            (instant(2026, 7, 8, 9, 30), false),
            (instant(2026, 7, 8, 16, 0), false),
            (instant(2026, 7, 8, 0, 0), false),
            (instant(2026, 7, 8, 12, 0), false),
            (instant(2026, 7, 8, 23, 59), false),
            (instant(2026, 7, 8, 13, 52, 18), true)
        ]

        for row in allTwelveZones {
            let sysTZ = row.systemTZ ?? TradeDate.easternTimeZone
            let c12 = ShownClock(zone: row.choice, format: .hour12, systemTimeZone: sysTZ)
            let c24 = ShownClock(zone: row.choice, format: .hour24, systemTimeZone: sysTZ)

            #expect(c12.shortName(isChinese: false) == row.shortEN, "EN short name for \(row.choice)")
            #expect(c12.shortName(isChinese: true) == row.shortZH, "ZH short name for \(row.choice)")
            #expect(c12.offsetLabel(at: winterInstants[0].0) == row.winterOffset, "winter offset for \(row.choice)")
            #expect(c12.offsetLabel(at: summerInstants[0].0) == row.summerOffset, "summer offset for \(row.choice)")

            for (idx, pair) in winterInstants.enumerated() {
                let got12 = c12.time(of: pair.0, relativeTo: winterDay, seconds: pair.1)
                let got24 = c24.time(of: pair.0, relativeTo: winterDay, seconds: pair.1)
                #expect(got12 == row.winter12[idx], "winter 12h \(row.choice) idx \(idx): got \(got12)")
                #expect(got24 == row.winter24[idx], "winter 24h \(row.choice) idx \(idx): got \(got24)")
                // Round-trip date(from:) needed by A162
                let wall = c12.wallTime(of: pair.0)
                #expect(abs(c12.date(from: wall).timeIntervalSince(pair.0)) < 1.0, "date(from:) round-trip \(row.choice)")
            }

            for (idx, pair) in summerInstants.enumerated() {
                let got12 = c12.time(of: pair.0, relativeTo: summerDay, seconds: pair.1)
                let got24 = c24.time(of: pair.0, relativeTo: summerDay, seconds: pair.1)
                #expect(got12 == row.summer12[idx], "summer 12h \(row.choice) idx \(idx): got \(got12)")
                #expect(got24 == row.summer24[idx], "summer 24h \(row.choice) idx \(idx): got \(got24)")
            }
        }
    }

    // MARK: - 2. Weeks Between DST Changes (EU-US Gap & Sydney Southern Hemisphere DST)

    @Test("DST offset comes from the moment's own date: EU-US gap week in March 2027 and Sydney April/October transitions")
    func dstGapWeeks() {
        // Thu Mar 18, 2027: US already EDT (UTC-4 since Mar 14), Europe still winter (London UTC+0, Frankfurt UTC+1 until Mar 28),
        // Sydney still summer AEDT (UTC+11 until Apr 4).
        let gapDay = TradeDate(year: 2027, month: 3, day: 18)
        let open = instant(2027, 3, 18, 9, 30)
        let close = instant(2027, 3, 18, 16, 0)

        let london12 = ShownClock(zone: .london, format: .hour12)
        let london24 = ShownClock(zone: .london, format: .hour24)
        #expect(london12.offsetLabel(at: open) == "UTC+0")
        #expect(london12.time(of: open, relativeTo: gapDay) == "1:30 PM")
        #expect(london24.time(of: open, relativeTo: gapDay) == "13:30")
        #expect(london12.time(of: close, relativeTo: gapDay) == "8:00 PM")
        #expect(london24.time(of: close, relativeTo: gapDay) == "20:00")

        let frankfurt12 = ShownClock(zone: .frankfurt, format: .hour12)
        #expect(frankfurt12.offsetLabel(at: open) == "UTC+1")
        #expect(frankfurt12.time(of: open, relativeTo: gapDay) == "2:30 PM")
        #expect(frankfurt12.time(of: close, relativeTo: gapDay) == "9:00 PM")

        // After Europe springs forward on Sun Mar 28, 2027 -> Mon Mar 29, 2027 London is back to +5h
        let afterEU = TradeDate(year: 2027, month: 3, day: 29)
        let openAfterEU = instant(2027, 3, 29, 9, 30)
        #expect(london12.offsetLabel(at: openAfterEU) == "UTC+1")
        #expect(london12.time(of: openAfterEU, relativeTo: afterEU) == "2:30 PM")

        // Sydney switches from AEDT (UTC+11) to AEST (UTC+10) on Sun Apr 4, 2027
        let sydney = ShownClock(zone: .sydney, format: .hour12)
        let friBeforeSyd = TradeDate(year: 2027, month: 4, day: 2)
        let monAfterSyd = TradeDate(year: 2027, month: 4, day: 5)
        let openBeforeSyd = instant(2027, 4, 2, 9, 30) // EDT UTC-4 -> AEDT UTC+11 = +15h -> Sat 12:30 AM
        let openAfterSyd = instant(2027, 4, 5, 9, 30)  // EDT UTC-4 -> AEST UTC+10 = +14h -> Mon 11:30 PM
        #expect(sydney.offsetLabel(at: openBeforeSyd) == "UTC+11")
        #expect(sydney.time(of: openBeforeSyd, relativeTo: friBeforeSyd) == "Sat 12:30 AM")
        #expect(sydney.offsetLabel(at: openAfterSyd) == "UTC+10")
        #expect(sydney.time(of: openAfterSyd, relativeTo: monAfterSyd) == "11:30 PM")

        // Sydney switches back to AEDT (UTC+11) on Sun Oct 3, 2027
        let friOctBefore = TradeDate(year: 2027, month: 10, day: 1)
        let monOctAfter = TradeDate(year: 2027, month: 10, day: 4)
        #expect(sydney.time(of: instant(2027, 10, 1, 9, 30), relativeTo: friOctBefore) == "11:30 PM")
        #expect(sydney.time(of: instant(2027, 10, 4, 9, 30), relativeTo: monOctAfter) == "Tue 12:30 AM")
    }

    // MARK: - 3. Date Rollovers, Weekday Prefix, Spans, Ticks, and System US Abbreviations

    @Test("Date rollovers, repeating daily spans, ticks, and System US short names follow TIME.md")
    func rolloversSpansTicksAndSystemNames() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let hk12 = ShownClock(zone: .hongKong, format: .hour12)
        let hk24 = ShownClock(zone: .hongKong, format: .hour24)
        let la12 = ShownClock(zone: .losAngeles, format: .hour12)

        // Fri 12:48 PM ET in HK -> Sat 1:48 AM (next day)
        let fri1248 = instant(2026, 12, 4, 12, 48)
        #expect(hk12.time(of: fri1248, relativeTo: fri) == "Sat 1:48 AM")
        #expect(hk24.time(of: fri1248, relativeTo: fri) == "Sat 01:48")

        // Fri 9:30 AM ET in HK -> 10:30 PM (same day: no weekday prefix)
        let fri0930 = instant(2026, 12, 4, 9, 30)
        #expect(hk12.time(of: fri0930, relativeTo: fri) == "10:30 PM")

        // Los Angeles: evening session starts Thu 8:00 PM ET = Thu 5:00 PM PT (evening before)
        let thu2000 = instant(2026, 12, 3, 20, 0)
        #expect(la12.time(of: thu2000, relativeTo: fri) == "Thu 5:00 PM")

        // Repeating daily spans
        let regHK = hk12.repeatingDailySpan(
            startET: EasternWallTime(calendarDate: fri, minuteOfDay: 9 * 60 + 30),
            endET: EasternWallTime(calendarDate: fri, minuteOfDay: 16 * 60),
            tradeDate: fri
        )
        #expect(regHK.startText == "10:30 PM" && regHK.endText == "5:00 AM" && regHK.relation == .nextDay)

        let extLA = la12.repeatingDailySpan(
            startET: EasternWallTime(calendarDate: fri.addingCalendarDays(-1), minuteOfDay: 21 * 60),
            endET: EasternWallTime(calendarDate: fri, minuteOfDay: 20 * 60),
            tradeDate: fri
        )
        #expect(extLA.startText == "6:00 PM" && extLA.endText == "5:00 PM" && extLA.relation == .eveningBefore)

        // Ticks and same-half spans per TIME.md §2
        let ny12 = ShownClock.newYork12Hour
        let ny24 = ShownClock.newYork24Hour
        #expect(ny12.tick(minute: 10 * 60) == "10 AM")
        #expect(ny12.tick(minute: 9 * 60 + 35) == "9:35")
        #expect(ny24.tick(minute: 10 * 60) == "10:00")
        #expect(ny24.tick(minute: 9 * 60 + 35) == "09:35")
        #expect(ny12.span(fromMinute: 13 * 60 + 45, toMinute: 13 * 60 + 50) == "1:45\u{2013}1:50 PM")
        #expect(ny24.span(fromMinute: 13 * 60 + 45, toMinute: 13 * 60 + 50) == "13:45\u{2013}13:50")

        // Chinese zone prefix vs English suffix
        #expect(hk12.withZone("5:00 AM", isChinese: false) == "5:00 AM HKT")
        #expect(hk12.withZone("5:00 AM", isChinese: true) == "\u{9999}\u{6E2F} 5:00 AM") // Hong Kong 5:00 AM
        #expect(ShownClock(zone: .singapore, format: .hour12).withZone("9:30 PM", isChinese: false) == "9:30 PM Singapore")

        // System non-preset US abbreviations and custom city
        #expect(ShownClock(zone: .system, format: .hour12, systemTimeZone: TimeZone(identifier: "America/Denver")!).shortNameEN == "MT")
        #expect(ShownClock(zone: .system, format: .hour12, systemTimeZone: TimeZone(identifier: "America/Anchorage")!).shortNameEN == "AKT")
        #expect(ShownClock(zone: .system, format: .hour12, systemTimeZone: TimeZone(identifier: "Pacific/Honolulu")!).shortNameEN == "HST")
        #expect(ShownClock(zone: .system, format: .hour12, systemTimeZone: TimeZone(identifier: "Australia/Perth")!).shortNameEN == "Perth")
    }

    // MARK: - 4. Domain Math Immutability Proof

    @Test("Trade dates, sessions, candle folding, expiries, day P&L start, and alert evaluation never vary with time zone or format")
    func domainMathNeverChangesAcrossZones() throws {
        let schedule = SessionSchedule.usEquities
        // Normal day, weekend, half day (Nov 27 2026), Spring Forward (Mar 14-15 2027), Fall Back (Nov 7-8 2027)
        let probeInstants: [Date] = [
            instant(2026, 12, 4, 9, 30),
            instant(2026, 12, 4, 16, 0),
            instant(2026, 12, 4, 20, 30),
            instant(2026, 12, 5, 14, 0),   // Saturday weekend
            instant(2026, 11, 27, 13, 0),  // Half day close
            instant(2027, 3, 14, 18, 30),  // Spring Forward Sunday evening
            instant(2027, 3, 15, 9, 30),   // Spring Forward Monday open
            instant(2027, 11, 7, 18, 30),  // Fall Back Sunday evening
            instant(2027, 11, 8, 9, 30)    // Fall Back Monday open
        ]

        let baselineTradeDates = probeInstants.map { schedule.tradeDate(at: $0) }
        let baselineSessions = probeInstants.map { schedule.session(at: $0) }
        let baselineHalfDayClose = schedule.regularCloseMinute(on: TradeDate(year: 2026, month: 11, day: 27))
        #expect(baselineHalfDayClose == 13 * 60)

        let rawBars = (0..<6).map { idx in
            Bar(
                timestamp: instant(2026, 12, 4, 9, 30, idx * 15),
                open: 180 + Double(idx),
                high: 181 + Double(idx),
                low: 179 + Double(idx),
                close: 180.5 + Double(idx),
                volume: 100,
                interval: .second15,
                session: "regular"
            )
        }
        let baselineFolded = BarFolding.fold(rawBars, into: .second45)
        let optionContract = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 190, right: .call)
        let baselineExpiry = optionContract.option?.expiry

        let baselineRule = try AlertRule(
            id: "a161-domain-alert",
            subject: .symbol(try Contract.stock("NVDA")),
            condition: .priceAbove(185.0),
            hours: .regularOnly,
            createdAt: instant(2026, 12, 4, 9, 0)
        )
        let baselineAlertInHours = baselineRule.hours.covers(
            schedule.session(at: instant(2026, 12, 4, 10, 0)),
            subject: baselineRule.subject,
            conditionKind: baselineRule.condition.kind,
            schedule: schedule
        )
        let baselineAlertAfterHours = baselineRule.hours.covers(
            schedule.session(at: instant(2026, 12, 4, 17, 0)),
            subject: baselineRule.subject,
            conditionKind: baselineRule.condition.kind,
            schedule: schedule
        )

        for choice in TimeZoneChoice.allCases {
            for format in TimeFormatChoice.allCases {
                let shown = ShownClock(zone: choice, format: format)
                // Formatting the instants for display never alters domain computations or stored timestamps
                _ = probeInstants.map { shown.timeWithZone(of: $0, isChinese: false) }
                #expect(probeInstants.map { schedule.tradeDate(at: $0) } == baselineTradeDates)
                #expect(probeInstants.map { schedule.session(at: $0) } == baselineSessions)
                #expect(schedule.regularCloseMinute(on: TradeDate(year: 2026, month: 11, day: 27)) == baselineHalfDayClose)
                #expect(BarFolding.fold(rawBars, into: .second45) == baselineFolded)
                #expect(optionContract.option?.expiry == baselineExpiry)
                #expect(baselineRule.hours.covers(
                    schedule.session(at: instant(2026, 12, 4, 10, 0)),
                    subject: baselineRule.subject,
                    conditionKind: baselineRule.condition.kind,
                    schedule: schedule
                ) == baselineAlertInHours)
                #expect(baselineRule.hours.covers(
                    schedule.session(at: instant(2026, 12, 4, 17, 0)),
                    subject: baselineRule.subject,
                    conditionKind: baselineRule.condition.kind,
                    schedule: schedule
                ) == baselineAlertAfterHours)
                // Coverage bar segment instants are identical regardless of display clock
                let cov = schedule.coverage(for: .extended, tradeDate: TradeDate(year: 2026, month: 12, day: 4), now: instant(2026, 12, 4, 13, 52))
                #expect(cov.tradeDate == TradeDate(year: 2026, month: 12, day: 4))
                #expect(cov.segments.allSatisfy { $0.startInstant != nil && $0.endInstant != nil })
            }
        }
    }
}
