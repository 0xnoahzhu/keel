import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` A156: hand-written candle starts from Gateway facts and UTC-grid clue, never built with `candleEnd`.
@Suite("A156: candle ends, spans, axis, indexAtTime, countdown")
struct CandleEndsA156Tests {
    private static let equities = SessionSchedule.usEquities
    private static let indices = SessionSchedule.usIndices
    private static let extendedOption = SessionSchedule(
        profile: .extendedOptions,
        hasEarlySession: false,
        defaultPreMarketOpenMinute: 450,
        defaultPreMarketCloseMinute: 565,
        defaultRegularOpenMinute: 570,
        defaultRegularCloseMinute: 960,
        defaultExtendedCloseMinute: 975
    )

    private static func wall(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> EasternWallTime {
        EasternWallTime(calendarDate: TradeDate(year: year, month: month, day: day), minuteOfDay: hour * 60 + minute)
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        wall(year, month, day, hour, minute).toDate()
    }

    private static func bar(_ timestamp: Date, _ interval: BarInterval, session: SessionKind? = nil, schedule: SessionSchedule = equities) -> Bar {
        let kind = session ?? schedule.session(at: timestamp)
        return Bar(
            timestamp: timestamp,
            open: 100,
            high: 102,
            low: 99,
            close: 101,
            volume: 1_000,
            interval: interval,
            session: kind.rawValue
        )
    }

    /// Hand-written 1-hour starts of one full trade day with extended hours (SMART 9:00 PM prev .. 7:00 PM day).
    private static func hand1hExtended(tradeDate day: TradeDate, halfDay: Bool = false) -> [Bar] {
        let prev = day.addingCalendarDays(-1)
        let evening = [21, 22, 23].map { prev.easternDate(hour: $0, minute: 0) }
        let lastHour = halfDay ? 16 : 19
        let daytime = (0...lastHour).map { day.easternDate(hour: $0, minute: 0) }
        return (evening + daytime).map { bar($0, .hour1) }
    }

    /// Hand-written 1-hour starts of one trade day with regular hours only (9:30, 10:00, ..., 15:00; 12:00 on half day).
    private static func hand1hRegular(tradeDate day: TradeDate, halfDay: Bool = false) -> [Bar] {
        let lastHour = halfDay ? 12 : 15
        let starts = [day.easternDate(hour: 9, minute: 30)] + (10...lastHour).map { day.easternDate(hour: $0, minute: 0) }
        return starts.map { bar($0, .hour1, session: .regular) }
    }

    /// Hand-written 4-hour starts on the winter (EST, UTC-5) UTC grid.
    private static func hand4hWinterRegular(tradeDate day: TradeDate, halfDay: Bool = false) -> [Bar] {
        let times: [(Int, Int)] = halfDay ? [(9, 30), (11, 0)] : [(9, 30), (11, 0), (15, 0)]
        return times.map { bar(day.easternDate(hour: $0.0, minute: $0.1), .hour4, session: .regular) }
    }

    /// Hand-written 4-hour starts on the summer (EDT, UTC-4) UTC grid.
    private static func hand4hSummerRegular(tradeDate day: TradeDate) -> [Bar] {
        [(9, 30), (12, 0)].map { bar(day.easternDate(hour: $0.0, minute: $0.1), .hour4, session: .regular) }
    }

    /// Hand-written starts for an extended trade day from explicit `(prevDayHours, sameDayHours)` lists.
    private static func handExtended(
        tradeDate day: TradeDate,
        interval: BarInterval,
        prevHours: [Int],
        dayHours: [Int],
        halfDay: Bool = false
    ) -> [Bar] {
        let prev = day.addingCalendarDays(-1)
        let extCloseHour = halfDay ? 17 : 20
        let starts = prevHours.map { prev.easternDate(hour: $0, minute: 0) }
            + dayHours.filter { $0 < extCloseHour }.map { day.easternDate(hour: $0, minute: 0) }
        return starts.map { bar($0, interval) }
    }

    /// Hand-written starts for a regular-hours trade day from explicit `(hour, minute)` pairs.
    private static func handRegular(
        tradeDate day: TradeDate,
        interval: BarInterval,
        times: [(Int, Int)],
        halfDay: Bool = false
    ) -> [Bar] {
        let closeMin = halfDay ? 13 * 60 : 16 * 60
        return times
            .filter { $0.0 * 60 + $0.1 < closeMin }
            .map { bar(day.easternDate(hour: $0.0, minute: $0.1), interval, session: .regular) }
    }

    // MARK: - 0. 5m, 15m, 30m unchanged across full days, half days, midnight, and weekends

    @Test("5m, 15m, and 30m remain unchanged across regular/extended, half days (Nov 27 & Dec 24), midnight, and Fri->Sun")
    func subHourIntervalsUnchanged() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let nov27 = TradeDate(year: 2026, month: 11, day: 27)
        let dec24 = TradeDate(year: 2026, month: 12, day: 24)

        for (iv, step, end930, endMidnight, endHalfReg, endHalfExt) in [
            (BarInterval.minute5, 5, "9:30\u{2013}9:35 AM", "11:55 PM\u{2013}12:00 AM", "12:55\u{2013}1:00 PM", "4:55\u{2013}5:00 PM"),
            (BarInterval.minute15, 15, "9:30\u{2013}9:45 AM", "11:45 PM\u{2013}12:00 AM", "12:45\u{2013}1:00 PM", "4:45\u{2013}5:00 PM"),
            (BarInterval.minute30, 30, "9:30\u{2013}10:00 AM", "11:30 PM\u{2013}12:00 AM", "12:30\u{2013}1:00 PM", "4:30\u{2013}5:00 PM"),
        ] {
            let b930 = Self.bar(fri.easternDate(hour: 9, minute: 30), iv, session: .regular)
            #expect(ChartGeometry.spanLabel(of: [b930], at: 0, interval: iv, extendedHours: false) == end930)
            #expect(ChartGeometry.spanLabel(of: [b930], at: 0, interval: iv, extendedHours: true) == end930)

            let bNight = Self.bar(thu.easternDate(minuteOfDay: 24 * 60 - step), iv, session: .overnight)
            #expect(ChartGeometry.spanLabel(of: [bNight], at: 0, interval: iv, extendedHours: true) == endMidnight)

            for half in [nov27, dec24] {
                let lastReg = Self.bar(half.easternDate(minuteOfDay: 13 * 60 - step), iv, session: .regular)
                #expect(ChartGeometry.spanLabel(of: [lastReg], at: 0, interval: iv, extendedHours: false) == endHalfReg)
                let lastExt = Self.bar(half.easternDate(minuteOfDay: 17 * 60 - step), iv, session: .after)
                #expect(ChartGeometry.spanLabel(of: [lastExt], at: 0, interval: iv, extendedHours: true) == endHalfExt)
            }

            // Friday evening -> Sunday 9:00 PM (extended) and Monday 9:30 AM (regular).
            let friEndExt = Self.bar(fri.easternDate(minuteOfDay: 20 * 60 - step), iv, session: .after)
            #expect(ChartGeometry.candleStart(bars: [friEndExt], at: 1, interval: iv, extendedHours: true) == Self.wall(2026, 12, 6, 21, 0))
            let friEndReg = Self.bar(fri.easternDate(minuteOfDay: 16 * 60 - step), iv, session: .regular)
            #expect(ChartGeometry.candleStart(bars: [friEndReg], at: 1, interval: iv, extendedHours: false) == Self.wall(2026, 12, 7, 9, 30))

            // Countdown inside running 9:30 candle at 9:32.
            let cd = ChartGeometry.countdown(of: [b930], interval: iv, extendedHours: false, at: fri.easternDate(hour: 9, minute: 32))
            #expect(cd == "\(step - 2):00")
        }
    }

    // MARK: - 1. 1-hour spans (extended & regular, full & half days, weekend, gaps)

    @Test("1h extended and regular half days (Nov 27 & Dec 24, 2026), Fri->Sun weekend, and gaps never stretch candles")
    func oneHourHalfDaysWeekendAndGaps() {
        for half in [TradeDate(year: 2026, month: 11, day: 27), TradeDate(year: 2026, month: 12, day: 24)] {
            let ext = Self.hand1hExtended(tradeDate: half, halfDay: true)
            let reg = Self.hand1hRegular(tradeDate: half, halfDay: true)
            #expect(ChartGeometry.spanLabel(of: ext, at: ext.count - 1, interval: .hour1, extendedHours: true) == "4:00\u{2013}5:00 PM")
            #expect(ChartGeometry.spanLabel(of: reg, at: reg.count - 1, interval: .hour1, extendedHours: false) == "12:00\u{2013}1:00 PM")
            #expect(ChartGeometry.indexAtTime(bars: ext, at: half.easternDate(hour: 17, minute: 15), extendedHours: true) == nil)
            #expect(ChartGeometry.indexAtTime(bars: reg, at: half.easternDate(hour: 13, minute: 15), extendedHours: false) == nil)
        }

        // Friday evening -> Sunday evening (Dec 4 -> Dec 6, 2026; and Dec 18 -> Dec 20, 2026).
        for (fri, sun) in [(TradeDate(year: 2026, month: 12, day: 4), TradeDate(year: 2026, month: 12, day: 6)),
                           (TradeDate(year: 2026, month: 12, day: 18), TradeDate(year: 2026, month: 12, day: 20))] {
            let ext = Self.hand1hExtended(tradeDate: fri)
            #expect(ChartGeometry.spanLabel(of: ext, at: ext.count - 1, interval: .hour1, extendedHours: true) == "7:00\u{2013}8:00 PM")
            #expect(ChartGeometry.candleStart(bars: ext, at: ext.count, interval: .hour1, extendedHours: true)
                == EasternWallTime(calendarDate: sun, minuteOfDay: 21 * 60))
        }

        // Quiet night / gap: missing 10 PM, 11 PM, 12 AM does not stretch 9:00 PM past 10:00 PM.
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let gapped = [
            Self.bar(thu.easternDate(hour: 21, minute: 0), .hour1, session: .overnight),
            Self.bar(fri.easternDate(hour: 1, minute: 0), .hour1, session: .overnight),
        ]
        #expect(ChartGeometry.spanLabel(of: gapped, at: 0, interval: .hour1, extendedHours: true) == "9:00\u{2013}10:00 PM")
        #expect(ChartGeometry.indexAtTime(bars: gapped, at: thu.easternDate(hour: 22, minute: 30), extendedHours: true) == nil)
        #expect(ChartGeometry.indexAtTime(bars: gapped, at: fri.easternDate(hour: 1, minute: 30), extendedHours: true) == 1)
    }

    // MARK: - 1b. 2h, 3h, 4h, 8h: Winter & Summer UTC grid, DST transitions, gaps, AND custom non-UTC starts

    @Test("2h, 3h, 4h, and 8h: winter & summer UTC-grid starts (extended 9:00 PM partial + regular 9:30 partial), half days, and gaps")
    func multiHourWinterAndSummerUTCGrid() {
        let winter = TradeDate(year: 2026, month: 12, day: 4) // EST (UTC-5)
        let summer = TradeDate(year: 2026, month: 7, day: 16) // EDT (UTC-4)
        let nov27 = TradeDate(year: 2026, month: 11, day: 27) // EST half day
        let dec24 = TradeDate(year: 2026, month: 12, day: 24) // EST half day

        // 2h: winter UTC-5 grid = 21,23,1,3,5,7,9,11,13,15,17,19 (ext) & 9:30-11,11-1,1-3,3-4 (reg)
        //     summer UTC-4 grid = 21-22,22,0,2,4,6,8,10,12,14,16,18 (ext) & 9:30-10,10-12,12-2,2-4 (reg)
        let ext2hWin = Self.handExtended(tradeDate: winter, interval: .hour2, prevHours: [21, 23], dayHours: [1, 3, 5, 7, 9, 11, 13, 15, 17, 19])
        #expect(ChartGeometry.spanLabel(of: ext2hWin, at: 0, interval: .hour2, extendedHours: true) == "9:00\u{2013}11:00 PM")
        #expect(ChartGeometry.spanLabel(of: ext2hWin, at: 1, interval: .hour2, extendedHours: true) == "11:00 PM\u{2013}1:00 AM")
        #expect(ChartGeometry.spanLabel(of: ext2hWin, at: ext2hWin.count - 1, interval: .hour2, extendedHours: true) == "7:00\u{2013}8:00 PM")
        let ext2hSum = Self.handExtended(tradeDate: summer, interval: .hour2, prevHours: [21, 22], dayHours: [0, 2, 4, 6, 8, 10, 12, 14, 16, 18])
        #expect(ChartGeometry.spanLabel(of: ext2hSum, at: 0, interval: .hour2, extendedHours: true) == "9:00\u{2013}10:00 PM")
        #expect(ChartGeometry.spanLabel(of: ext2hSum, at: 1, interval: .hour2, extendedHours: true) == "10:00 PM\u{2013}12:00 AM")
        let reg2hWin = Self.handRegular(tradeDate: winter, interval: .hour2, times: [(9, 30), (11, 0), (13, 0), (15, 0)])
        #expect(ChartGeometry.spanLabel(of: reg2hWin, at: 0, interval: .hour2, extendedHours: false) == "9:30\u{2013}11:00 AM")
        let reg2hSum = Self.handRegular(tradeDate: summer, interval: .hour2, times: [(9, 30), (10, 0), (12, 0), (14, 0)])
        #expect(ChartGeometry.spanLabel(of: reg2hSum, at: 0, interval: .hour2, extendedHours: false) == "9:30\u{2013}10:00 AM")

        // 3h: winter UTC-5 grid = 21-22,22,1,4,7,10,13,16,19 (ext) & 9:30-10,10-1,1-4 (reg)
        //     summer UTC-4 grid = 21-23,23,2,5,8,11,14,17 (ext) & 9:30-11,11-2,2-4 (reg)
        let ext3hWin = Self.handExtended(tradeDate: winter, interval: .hour3, prevHours: [21, 22], dayHours: [1, 4, 7, 10, 13, 16, 19])
        #expect(ChartGeometry.spanLabel(of: ext3hWin, at: 0, interval: .hour3, extendedHours: true) == "9:00\u{2013}10:00 PM")
        #expect(ChartGeometry.spanLabel(of: ext3hWin, at: 1, interval: .hour3, extendedHours: true) == "10:00 PM\u{2013}1:00 AM")
        let ext3hSum = Self.handExtended(tradeDate: summer, interval: .hour3, prevHours: [21, 23], dayHours: [2, 5, 8, 11, 14, 17])
        #expect(ChartGeometry.spanLabel(of: ext3hSum, at: 0, interval: .hour3, extendedHours: true) == "9:00\u{2013}11:00 PM")
        #expect(ChartGeometry.spanLabel(of: ext3hSum, at: 1, interval: .hour3, extendedHours: true) == "11:00 PM\u{2013}2:00 AM")
        let reg3hWin = Self.handRegular(tradeDate: winter, interval: .hour3, times: [(9, 30), (10, 0), (13, 0)])
        #expect(ChartGeometry.spanLabel(of: reg3hWin, at: 0, interval: .hour3, extendedHours: false) == "9:30\u{2013}10:00 AM")
        let reg3hSum = Self.handRegular(tradeDate: summer, interval: .hour3, times: [(9, 30), (11, 0), (14, 0)])
        #expect(ChartGeometry.spanLabel(of: reg3hSum, at: 0, interval: .hour3, extendedHours: false) == "9:30\u{2013}11:00 AM")

        // 4h: winter UTC-5 = 21-23,23,3,7,11,15,19 (ext) & 9:30-11,11-3,3-4 (reg)
        //     summer UTC-4 = 21-0,0,4,8,12,16 (ext) & 9:30-12,12-4 (reg)
        let ext4hWin = Self.handExtended(tradeDate: winter, interval: .hour4, prevHours: [21, 23], dayHours: [3, 7, 11, 15, 19])
        #expect(ChartGeometry.spanLabel(of: ext4hWin, at: 0, interval: .hour4, extendedHours: true) == "9:00\u{2013}11:00 PM")
        #expect(ChartGeometry.spanLabel(of: ext4hWin, at: 1, interval: .hour4, extendedHours: true) == "11:00 PM\u{2013}3:00 AM")
        #expect(ChartGeometry.spanLabel(of: ext4hWin, at: ext4hWin.count - 1, interval: .hour4, extendedHours: true) == "7:00\u{2013}8:00 PM")
        let ext4hSum = Self.handExtended(tradeDate: summer, interval: .hour4, prevHours: [21], dayHours: [0, 4, 8, 12, 16])
        #expect(ChartGeometry.spanLabel(of: ext4hSum, at: 0, interval: .hour4, extendedHours: true) == "9:00 PM\u{2013}12:00 AM")
        #expect(ChartGeometry.spanLabel(of: ext4hSum, at: 1, interval: .hour4, extendedHours: true) == "12:00\u{2013}4:00 AM")

        // 8h (UTC-grid fallback is a guess, not measured): winter 21-3,3,11,19 (ext) & 9:30-11,11-4 (reg); summer 21-4,4,12 (ext) & 9:30-12,12-4 (reg)
        let ext8hWin = Self.handExtended(tradeDate: winter, interval: .hour8, prevHours: [21], dayHours: [3, 11, 19])
        #expect(ChartGeometry.spanLabel(of: ext8hWin, at: 0, interval: .hour8, extendedHours: true) == "9:00 PM\u{2013}3:00 AM")
        #expect(ChartGeometry.spanLabel(of: ext8hWin, at: 1, interval: .hour8, extendedHours: true) == "3:00\u{2013}11:00 AM")
        #expect(ChartGeometry.spanLabel(of: ext8hWin, at: 3, interval: .hour8, extendedHours: true) == "7:00\u{2013}8:00 PM")
        let ext8hSum = Self.handExtended(tradeDate: summer, interval: .hour8, prevHours: [21], dayHours: [4, 12])
        #expect(ChartGeometry.spanLabel(of: ext8hSum, at: 0, interval: .hour8, extendedHours: true) == "9:00 PM\u{2013}4:00 AM")
        #expect(ChartGeometry.spanLabel(of: ext8hSum, at: 2, interval: .hour8, extendedHours: true) == "12:00\u{2013}8:00 PM")

        // Half days (Nov 27 & Dec 24) cut 4h extended at 5:00 PM and 4h regular at 1:00 PM.
        for half in [nov27, dec24] {
            let extHalf = Self.handExtended(tradeDate: half, interval: .hour4, prevHours: [21, 23], dayHours: [3, 7, 11, 15], halfDay: true)
            #expect(ChartGeometry.spanLabel(of: extHalf, at: extHalf.count - 1, interval: .hour4, extendedHours: true) == "3:00\u{2013}5:00 PM")
            let regHalf = Self.hand4hWinterRegular(tradeDate: half, halfDay: true)
            #expect(ChartGeometry.spanLabel(of: regHalf, at: regHalf.count - 1, interval: .hour4, extendedHours: false) == "11:00 AM\u{2013}1:00 PM")
        }

        // Gap in 4h extended (missing 3:00 AM): 23:00 still ends at 3:00 AM, not 7:00 AM.
        let gapped4h = [ext4hWin[0], ext4hWin[1], ext4hWin[3]] // 21:00, 23:00, 7:00
        #expect(ChartGeometry.spanLabel(of: gapped4h, at: 1, interval: .hour4, extendedHours: true) == "11:00 PM\u{2013}3:00 AM")
        #expect(ChartGeometry.indexAtTime(bars: gapped4h, at: winter.easternDate(hour: 5, minute: 0), extendedHours: true) == nil)
    }

    @Test("2h, 3h, 4h, and 8h: Keel follows a second (non-UTC-grid) set of hand-written starts in spans, indexAtTime, countdown, and startsToCome")
    func multiHourFollowsCustomNonUTCStarts() {
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let fri = TradeDate(year: 2026, month: 12, day: 4)

        // 1. Custom 2h regular (full 2h from 9:30 -> 9:30, 11:30, 13:30, 15:30; NOT UTC grid 9:30, 11:00, 13:00, 15:00)
        let custom2h = Self.handRegular(tradeDate: thu, interval: .hour2, times: [(9, 30), (11, 30), (13, 30), (15, 30)])
            + [Self.bar(fri.easternDate(hour: 9, minute: 30), .hour2, session: .regular)]
        #expect(ChartGeometry.spanLabel(of: custom2h, at: 0, interval: .hour2, extendedHours: false) == "9:30\u{2013}11:30 AM")
        #expect(ChartGeometry.spanLabel(of: custom2h, at: 4, interval: .hour2, extendedHours: false) == "9:30\u{2013}11:30 AM")
        #expect(ChartGeometry.candleStart(bars: custom2h, at: 5, interval: .hour2, extendedHours: false) == Self.wall(2026, 12, 4, 11, 30))
        #expect(ChartGeometry.indexAtTime(bars: custom2h, at: fri.easternDate(hour: 11, minute: 15), extendedHours: false) == 4)
        #expect(ChartGeometry.countdown(of: custom2h, interval: .hour2, extendedHours: false, at: fri.easternDate(hour: 11, minute: 15)) == "15:00")

        // 2. Custom 3h regular (full 3h from 9:30 -> 9:30, 12:30, 15:30; NOT UTC grid 9:30, 10:00, 13:00)
        let custom3h = Self.handRegular(tradeDate: thu, interval: .hour3, times: [(9, 30), (12, 30), (15, 30)])
            + [Self.bar(fri.easternDate(hour: 9, minute: 30), .hour3, session: .regular)]
        #expect(ChartGeometry.spanLabel(of: custom3h, at: 0, interval: .hour3, extendedHours: false) == "9:30 AM\u{2013}12:30 PM")
        #expect(ChartGeometry.spanLabel(of: custom3h, at: 3, interval: .hour3, extendedHours: false) == "9:30 AM\u{2013}12:30 PM")
        #expect(ChartGeometry.candleStart(bars: custom3h, at: 4, interval: .hour3, extendedHours: false) == Self.wall(2026, 12, 4, 12, 30))
        #expect(ChartGeometry.countdown(of: custom3h, interval: .hour3, extendedHours: false, at: fri.easternDate(hour: 11, minute: 0)) == "1:30:00")

        // 3. Custom 4h extended (full 4h from 9:00 PM -> 21:00, 01:00, 05:00, 09:00, 13:00, 17:00; NOT winter UTC 21, 23, 3, 7, 11, 15, 19)
        let custom4h = Self.handExtended(tradeDate: thu, interval: .hour4, prevHours: [21], dayHours: [1, 5, 9, 13, 17])
            + [Self.bar(thu.easternDate(hour: 21, minute: 0), .hour4, session: .overnight)]
        #expect(ChartGeometry.spanLabel(of: custom4h, at: 0, interval: .hour4, extendedHours: true) == "9:00 PM\u{2013}1:00 AM")
        #expect(ChartGeometry.spanLabel(of: custom4h, at: 6, interval: .hour4, extendedHours: true) == "9:00 PM\u{2013}1:00 AM")
        #expect(ChartGeometry.candleStart(bars: custom4h, at: 7, interval: .hour4, extendedHours: true) == Self.wall(2026, 12, 4, 1, 0))
        #expect(ChartGeometry.indexAtTime(bars: custom4h, at: fri.easternDate(hour: 0, minute: 30), extendedHours: true) == 6)

        // 4. Custom 8h extended (full 8h from 9:00 PM -> 21:00, 05:00, 13:00; NOT winter UTC 21, 3, 11, 19)
        let custom8h = Self.handExtended(tradeDate: thu, interval: .hour8, prevHours: [21], dayHours: [5, 13])
            + [Self.bar(thu.easternDate(hour: 21, minute: 0), .hour8, session: .overnight)]
        #expect(ChartGeometry.spanLabel(of: custom8h, at: 0, interval: .hour8, extendedHours: true) == "9:00 PM\u{2013}5:00 AM")
        #expect(ChartGeometry.spanLabel(of: custom8h, at: 3, interval: .hour8, extendedHours: true) == "9:00 PM\u{2013}5:00 AM")
        #expect(ChartGeometry.candleStart(bars: custom8h, at: 4, interval: .hour8, extendedHours: true) == Self.wall(2026, 12, 4, 5, 0))
        #expect(ChartGeometry.countdown(of: custom8h, interval: .hour8, extendedHours: true, at: fri.easternDate(hour: 3, minute: 30)) == "1:30:00")
    }

    @Test("DST transitions (Nov 1, 2026 and Mar 14, 2027) for 2h, 3h, 4h, and 8h: extended 9:00 PM and regular 9:30 AM switch cleanly to the new UTC offset")
    func dstMultiHourExtendedAndRegular() {
        let friOct30 = TradeDate(year: 2026, month: 10, day: 30) // EDT
        let sunNov1 = TradeDate(year: 2026, month: 11, day: 1)   // EST after 2 AM
        let monNov2 = TradeDate(year: 2026, month: 11, day: 2)   // EST
        let friMar12 = TradeDate(year: 2027, month: 3, day: 12)  // EST
        let sunMar14 = TradeDate(year: 2027, month: 3, day: 14)  // EDT after 2 AM
        let monMar15 = TradeDate(year: 2027, month: 3, day: 15)  // EDT

        // Extended 9:00 PM on Sunday night after each DST change (first trade day after clock change):
        for (iv, sumPrev, sumDay, winPrev, winDay, expectedNov2End, expectedMar15End) in [
            (BarInterval.hour2, [21, 22], [0, 2, 4, 6, 8, 10, 12, 14, 16, 18], [21, 23], [1, 3, 5, 7, 9, 11, 13, 15, 17, 19],
             "9:00\u{2013}11:00 PM", "9:00\u{2013}10:00 PM"),
            (BarInterval.hour3, [21, 23], [2, 5, 8, 11, 14, 17], [21, 22], [1, 4, 7, 10, 13, 16, 19],
             "9:00\u{2013}10:00 PM", "9:00\u{2013}11:00 PM"),
            (BarInterval.hour4, [21], [0, 4, 8, 12, 16], [21, 23], [3, 7, 11, 15, 19],
             "9:00\u{2013}11:00 PM", "9:00 PM\u{2013}12:00 AM"),
            (BarInterval.hour8, [21], [4, 12], [21], [3, 11, 19],
             "9:00 PM\u{2013}3:00 AM", "9:00 PM\u{2013}4:00 AM"),
        ] {
            let fallBack = Self.handExtended(tradeDate: friOct30, interval: iv, prevHours: sumPrev, dayHours: sumDay)
                + [Self.bar(sunNov1.easternDate(hour: 21, minute: 0), iv, session: .overnight)]
            #expect(ChartGeometry.spanLabel(of: fallBack, at: fallBack.count - 1, interval: iv, extendedHours: true) == expectedNov2End, "\(iv) Nov 2 ext")

            let springFwd = Self.handExtended(tradeDate: friMar12, interval: iv, prevHours: winPrev, dayHours: winDay)
                + [Self.bar(sunMar14.easternDate(hour: 21, minute: 0), iv, session: .overnight)]
            #expect(ChartGeometry.spanLabel(of: springFwd, at: springFwd.count - 1, interval: iv, extendedHours: true) == expectedMar15End, "\(iv) Mar 15 ext")
        }

        // Regular 9:30 AM on Monday after each DST change (also check startsToCome across DST from Friday!):
        let regFall = Self.hand4hSummerRegular(tradeDate: friOct30)
        #expect(ChartGeometry.candleStart(bars: regFall, at: regFall.count, interval: .hour4, extendedHours: false) == Self.wall(2026, 11, 2, 9, 30))
        #expect(ChartGeometry.candleStart(bars: regFall, at: regFall.count + 1, interval: .hour4, extendedHours: false) == Self.wall(2026, 11, 2, 11, 0))
        let regSpring = Self.hand4hWinterRegular(tradeDate: friMar12)
        #expect(ChartGeometry.candleStart(bars: regSpring, at: regSpring.count, interval: .hour4, extendedHours: false) == Self.wall(2027, 3, 15, 9, 30))
        #expect(ChartGeometry.candleStart(bars: regSpring, at: regSpring.count + 1, interval: .hour4, extendedHours: false) == Self.wall(2027, 3, 15, 12, 0))

        // Regular 2h and 3h on Mon Nov 2 (EST) & Mon Mar 15 (EDT):
        let reg2Fall = Self.handRegular(tradeDate: friOct30, interval: .hour2, times: [(9, 30), (10, 0), (12, 0), (14, 0)])
            + [Self.bar(monNov2.easternDate(hour: 9, minute: 30), .hour2, session: .regular)]
        #expect(ChartGeometry.spanLabel(of: reg2Fall, at: reg2Fall.count - 1, interval: .hour2, extendedHours: false) == "9:30\u{2013}11:00 AM")
        let reg2Spring = Self.handRegular(tradeDate: friMar12, interval: .hour2, times: [(9, 30), (11, 0), (13, 0), (15, 0)])
            + [Self.bar(monMar15.easternDate(hour: 9, minute: 30), .hour2, session: .regular)]
        #expect(ChartGeometry.spanLabel(of: reg2Spring, at: reg2Spring.count - 1, interval: .hour2, extendedHours: false) == "9:30\u{2013}10:00 AM")

        let reg3Fall = Self.handRegular(tradeDate: friOct30, interval: .hour3, times: [(9, 30), (11, 0), (14, 0)])
            + [Self.bar(monNov2.easternDate(hour: 9, minute: 30), .hour3, session: .regular)]
        #expect(ChartGeometry.spanLabel(of: reg3Fall, at: reg3Fall.count - 1, interval: .hour3, extendedHours: false) == "9:30\u{2013}10:00 AM")
        let reg3Spring = Self.handRegular(tradeDate: friMar12, interval: .hour3, times: [(9, 30), (10, 0), (13, 0)])
            + [Self.bar(monMar15.easternDate(hour: 9, minute: 30), .hour3, session: .regular)]
        #expect(ChartGeometry.spanLabel(of: reg3Spring, at: reg3Spring.count - 1, interval: .hour3, extendedHours: false) == "9:30\u{2013}11:00 AM")
    }

    // MARK: - 1c. 1-hour spans (extended & regular, full & half days)

    @Test("1h extended hours candles run on full hours over 9:30 and 16:00, uncut")
    func oneHourExtendedSpans() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars = Self.hand1hExtended(tradeDate: fri)
        let idx9 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 9 * 60 }!
        let idx10 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 10 * 60 }!
        let idx15 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 15 * 60 }!
        let idx16 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 16 * 60 }!
        let idx19 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 19 * 60 }!
        let idx23 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 23 * 60 }!

        #expect(ChartGeometry.readout(bars: bars, at: idx9).time == "9:00\u{2013}10:00 AM")
        #expect(ChartGeometry.readout(bars: bars, at: idx10).time == "10:00\u{2013}11:00 AM")
        #expect(ChartGeometry.readout(bars: bars, at: idx15).time == "3:00\u{2013}4:00 PM")
        #expect(ChartGeometry.readout(bars: bars, at: idx16).time == "4:00\u{2013}5:00 PM")
        #expect(ChartGeometry.readout(bars: bars, at: idx19).time == "7:00\u{2013}8:00 PM")
        #expect(ChartGeometry.readout(bars: bars, at: idx23).time == "11:00 PM\u{2013}12:00 AM")
    }

    @Test("1h regular hours candles begin 9:30-10:00 then full hours to 3:00-4:00 PM")
    func oneHourRegularSpans() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars = Self.hand1hRegular(tradeDate: fri)
        #expect(ChartGeometry.readout(bars: bars, at: 0).time == "9:30\u{2013}10:00 AM")
        #expect(ChartGeometry.readout(bars: bars, at: 1).time == "10:00\u{2013}11:00 AM")
        #expect(ChartGeometry.readout(bars: bars, at: 6).time == "3:00\u{2013}4:00 PM")
    }

    // MARK: - 2. Times to come & axis round hours

    @Test("1h times to come stay on full hours for extended, and 9:30 then 10:00 for regular")
    func oneHourTimesToCome() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let ext = Self.hand1hExtended(tradeDate: fri).filter { EasternWallTime(date: $0.timestamp).minuteOfDay <= 13 * 60 || EasternWallTime(date: $0.timestamp).calendarDate < fri }
        #expect(ChartGeometry.candleStart(bars: ext, at: ext.count, interval: .hour1) == Self.wall(2026, 12, 4, 14, 0))
        #expect(ChartGeometry.candleStart(bars: ext, at: ext.count + 1, interval: .hour1) == Self.wall(2026, 12, 4, 15, 0))

        let reg = Self.hand1hRegular(tradeDate: fri)
        #expect(ChartGeometry.candleStart(bars: reg, at: reg.count, interval: .hour1) == Self.wall(2026, 12, 7, 9, 30))
        #expect(ChartGeometry.candleStart(bars: reg, at: reg.count + 1, interval: .hour1) == Self.wall(2026, 12, 7, 10, 0))
        #expect(ChartGeometry.candleStart(bars: reg, at: reg.count + 2, interval: .hour1) == Self.wall(2026, 12, 7, 11, 0))
    }

    @Test("1h time axis ticks stand on full hours, not shifted by 9:30")
    func oneHourAxisRoundHours() {
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars = Self.hand1hExtended(tradeDate: thu) + Self.hand1hExtended(tradeDate: fri)
        var options = ChartFrameOptions(gapRight: 2, interval: .hour1)
        options.part = ChartPart(left: Double(bars.count - 20), count: 20)
        let frame = ChartGeometry.frame(bars: bars, box: ChartBox(width: 900, height: 400), options: options)
        let minorLabels = frame.xTicks.filter { !$0.isMajor }.map(\.label)
        #expect(!minorLabels.isEmpty)
        #expect(minorLabels.allSatisfy { !$0.contains(":30") }, "Expected round hours on axis, got \(minorLabels)")
    }

    // MARK: - 3. indexAtTime across 9:30 bell and midnight

    @Test("indexAtTime finds the 9:00 1h extended candle at 9:45 and the 23:00 4h candle at 0:30")
    func indexAtTimeOver930AndMidnight() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars1h = Self.hand1hExtended(tradeDate: fri)
        let idx9 = bars1h.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 9 * 60 }!
        #expect(ChartGeometry.indexAtTime(bars: bars1h, at: Self.date(2026, 12, 4, 9, 45)) == idx9)

        let bars4h = [
            Self.bar(Self.date(2026, 12, 3, 21, 0), .hour4),
            Self.bar(Self.date(2026, 12, 3, 23, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 3, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 7, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 11, 0), .hour4),
        ]
        #expect(ChartGeometry.indexAtTime(bars: bars4h, at: Self.date(2026, 12, 4, 0, 30)) == 1)
        #expect(ChartGeometry.indexAtTime(bars: bars4h, at: Self.date(2026, 12, 4, 9, 45)) == 3)
    }

    // MARK: - 4. Countdown & DST

    @Test("Countdown of 1h at 9:15 (extended, single day) and 9:30 (regular, single day) and older countdown at 1:52 PM")
    func countdownMatchesGatewayFacts() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let singleExt = [Self.bar(fri.easternDate(hour: 9, minute: 0), .hour1)]
        #expect(ChartGeometry.countdown(of: singleExt, interval: .hour1, extendedHours: true, at: fri.easternDate(hour: 9, minute: 15)) == "45:00")
        #expect(ChartGeometry.countdown(of: singleExt, interval: .hour1, extendedHours: true, at: fri.easternDate(hour: 9, minute: 45)) == "15:00")

        let singleReg = [Self.bar(fri.easternDate(hour: 9, minute: 30), .hour1, session: .regular)]
        #expect(ChartGeometry.countdown(of: singleReg, interval: .hour1, extendedHours: false, at: fri.easternDate(hour: 9, minute: 45)) == "15:00")

        // Older countdown(interval:at:schedule:) must not report 38:00 at 1:52 PM for 1h.
        #expect(ChartGeometry.countdown(interval: .hour1, at: fri.easternDate(hour: 13, minute: 52)) == "8:00")
        #expect(ChartGeometry.countdown(interval: .hour4, at: fri.easternDate(hour: 13, minute: 52)) == "1:08:00")
    }

    @Test("DST transition: 4h regular 9:30 candle after fall-back (Nov 2 2026) and spring-forward (Mar 15 2027) follows new UTC offset")
    func dstFourHourTransition() {
        let friOct30 = TradeDate(year: 2026, month: 10, day: 30)
        let monNov2 = TradeDate(year: 2026, month: 11, day: 2)
        let fallBackBars = Self.hand4hSummerRegular(tradeDate: friOct30) + [Self.bar(monNov2.easternDate(hour: 9, minute: 30), .hour4, session: .regular)]
        #expect(ChartGeometry.countdown(of: fallBackBars, interval: .hour4, extendedHours: false, at: monNov2.easternDate(hour: 9, minute: 45)) == "1:15:00")

        let friMar12 = TradeDate(year: 2027, month: 3, day: 12)
        let monMar15 = TradeDate(year: 2027, month: 3, day: 15)
        let springFwdBars = Self.hand4hWinterRegular(tradeDate: friMar12) + [Self.bar(monMar15.easternDate(hour: 9, minute: 30), .hour4, session: .regular)]
        #expect(ChartGeometry.countdown(of: springFwdBars, interval: .hour4, extendedHours: false, at: monMar15.easternDate(hour: 9, minute: 45)) == "2:15:00")
    }

    @Test("Quarter readout names the quarter (Q1 2026), not a month, and ReplayBars cuts last-day monthly bars")
    func quarterReadoutAndLastDayMonthlyReplay() {
        let q1 = Self.bar(TradeDate(year: 2026, month: 1, day: 30).easternDate(hour: 9, minute: 30), .quarter1, session: .regular)
        #expect(ChartGeometry.readout(bars: [q1], at: 0).time == "Q1 2026")

        let novLast = Self.bar(TradeDate(year: 2026, month: 11, day: 30).easternDate(hour: 9, minute: 30), .month1, session: .regular)
        let decLast = Self.bar(TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 9, minute: 30), .month1, session: .regular)
        let dec1 = Self.bar(TradeDate(year: 2026, month: 12, day: 1).easternDate(hour: 9, minute: 30), .day1, session: .regular)
        let dec10Min = Self.bar(TradeDate(year: 2026, month: 12, day: 10).easternDate(hour: 9, minute: 35), .minute1, session: .regular)
        let cut = ReplayBars.cut(
            [novLast, decLast],
            at: TradeDate(year: 2026, month: 12, day: 10).easternDate(hour: 10, minute: 0),
            minutes: [dec10Min],
            dailyBars: [dec1],
            regularHoursOnly: true,
            schedule: Self.equities
        )
        #expect(cut.count == 2, "Running month dated on its last trading day must not be dropped during replay")
    }

    @Test("Options and indexes respect their own trading schedules (9:25-9:30 closed gap and 4:15 close)")
    func optionAndIndexOwnHours() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let optBars = [
            Self.bar(fri.easternDate(hour: 7, minute: 30), .hour1, session: .pre, schedule: Self.extendedOption),
            Self.bar(fri.easternDate(hour: 8, minute: 0), .hour1, session: .pre, schedule: Self.extendedOption),
            Self.bar(fri.easternDate(hour: 9, minute: 0), .hour1, session: .pre, schedule: Self.extendedOption),
            Self.bar(fri.easternDate(hour: 9, minute: 30), .hour1, session: .regular, schedule: Self.extendedOption),
            Self.bar(fri.easternDate(hour: 15, minute: 0), .hour1, session: .regular, schedule: Self.extendedOption),
            Self.bar(fri.easternDate(hour: 16, minute: 0), .hour1, session: .after, schedule: Self.extendedOption),
        ]
        #expect(ChartGeometry.readout(bars: optBars, at: 0, schedule: Self.extendedOption).time == "7:30\u{2013}8:00 AM")
        #expect(ChartGeometry.readout(bars: optBars, at: 2, schedule: Self.extendedOption).time == "9:00\u{2013}9:25 AM")
        #expect(ChartGeometry.readout(bars: optBars, at: 3, schedule: Self.extendedOption).time == "9:30\u{2013}10:00 AM")
        #expect(ChartGeometry.readout(bars: optBars, at: 5, schedule: Self.extendedOption).time == "4:00\u{2013}4:15 PM")

        let idxBars = [
            Self.bar(fri.easternDate(hour: 9, minute: 30), .hour1, session: .regular, schedule: Self.indices),
            Self.bar(fri.easternDate(hour: 10, minute: 0), .hour1, session: .regular, schedule: Self.indices),
            Self.bar(fri.easternDate(hour: 15, minute: 0), .hour1, session: .regular, schedule: Self.indices),
        ]
        #expect(ChartGeometry.readout(bars: idxBars, at: 0, schedule: Self.indices).time == "9:30\u{2013}10:00 AM")
        #expect(ChartGeometry.readout(bars: idxBars, at: 2, schedule: Self.indices).time == "3:00\u{2013}4:00 PM")
    }

    // MARK: - 5. Speed benchmark: 4,000 1-hour candles moved once

    @Test("Measure one move of a chart with 4,000 candles of one hour")
    func speedOfMoving4000OneHourCandles() {
        var bars: [Bar] = []
        bars.reserveCapacity(4_100)
        var day = TradeDate(year: 2026, month: 3, day: 2)
        while bars.count < 4_000 {
            if Self.equities.isTradingDay(day) {
                bars.append(contentsOf: Self.hand1hExtended(tradeDate: day, halfDay: Self.equities.isHalfDay(day)))
            }
            day = day.addingCalendarDays(1)
        }
        let series = Array(bars.prefix(4_000))
        var options = ChartFrameOptions(gapRight: 3, interval: .hour1)
        options.writesPaths = false
        options.namesTimesToCome = true
        options.part = ChartPart(left: 3_700.0, count: 120)
        // Warm CandleDays cache once (at rest), then measure 50 pan moves.
        _ = ChartGeometry.frame(bars: series, box: ChartBox(width: 900, height: 400), options: options)
        let clock = ContinuousClock()
        let moves = 50
        let elapsed = clock.measure {
            for step in 1...moves {
                options.part = ChartPart(left: 3_700.0 - Double(step) * 0.5, count: 120)
                _ = ChartGeometry.frame(bars: series, box: ChartBox(width: 900, height: 400), options: options)
            }
        }
        let perMoveMs = Double(elapsed.components.seconds) * 1_000.0 / Double(moves)
            + Double(elapsed.components.attoseconds) / 1e15 / Double(moves)
        let line = String(format: "A156_BENCH_4000_1H_PER_MOVE_MS=%.3f", perMoveMs)
        print(line)
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine/a156", isDirectory: true)
        if (try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)) != nil {
            try? "\(line)\n".write(to: outDir.appendingPathComponent("bench.txt"), atomically: true, encoding: .utf8)
        }
        #expect(perMoveMs < 100.0)
    }
}
