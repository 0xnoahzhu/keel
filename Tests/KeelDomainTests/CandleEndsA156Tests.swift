import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` A156: hand-written candle starts, never built with `candleEnd`. The candles of an hour stand where
/// `A215` puts them; those of two hours and more are in `SessionCandlesA215Tests`.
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
        let morning = (0...9).map { day.easternDate(hour: $0, minute: 0) }
        let regular = (9...(halfDay ? 12 : 15)).map { day.easternDate(hour: $0, minute: 30) }
        let after = (halfDay ? 13...16 : 16...19).map { day.easternDate(hour: $0, minute: 0) }
        return (evening + morning + regular + after).map { bar($0, .hour1) }
    }

    /// Hand-written 1-hour starts of one trade day with regular hours only (9:30, 10:30, ..., 15:30; 12:30 on half day).
    private static func hand1hRegular(tradeDate day: TradeDate, halfDay: Bool = false) -> [Bar] {
        let starts = (9...(halfDay ? 12 : 15)).map { day.easternDate(hour: $0, minute: 30) }
        return starts.map { bar($0, .hour1, session: .regular) }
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
            #expect(ChartGeometry.spanLabel(of: reg, at: reg.count - 1, interval: .hour1, extendedHours: false) == "12:30\u{2013}1:00 PM")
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

    // MARK: - 1c. 1-hour spans (extended & regular, full & half days)

    @Test("1h extended hours candles begin anew at 9:30 and at 16:00")
    func oneHourExtendedSpans() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars = Self.hand1hExtended(tradeDate: fri)
        let idx9 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 9 * 60 }!
        let idx930 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 570 }!
        let idx1530 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 930 }!
        let idx16 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 16 * 60 }!
        let idx19 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 19 * 60 }!
        let idx23 = bars.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 23 * 60 }!

        #expect(ChartGeometry.readout(bars: bars, at: idx9).time == "9:00\u{2013}9:30 AM")
        #expect(ChartGeometry.readout(bars: bars, at: idx930).time == "9:30\u{2013}10:30 AM")
        #expect(ChartGeometry.readout(bars: bars, at: idx1530).time == "3:30\u{2013}4:00 PM")
        #expect(ChartGeometry.readout(bars: bars, at: idx16).time == "4:00\u{2013}5:00 PM")
        #expect(ChartGeometry.readout(bars: bars, at: idx19).time == "7:00\u{2013}8:00 PM")
        #expect(ChartGeometry.readout(bars: bars, at: idx23).time == "11:00 PM\u{2013}12:00 AM")
    }

    @Test("1h regular hours candles count from 9:30, the last one is 3:30-4:00 PM")
    func oneHourRegularSpans() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars = Self.hand1hRegular(tradeDate: fri)
        #expect(ChartGeometry.readout(bars: bars, at: 0).time == "9:30\u{2013}10:30 AM")
        #expect(ChartGeometry.readout(bars: bars, at: 1).time == "10:30\u{2013}11:30 AM")
        #expect(ChartGeometry.readout(bars: bars, at: 6).time == "3:30\u{2013}4:00 PM")
    }

    // MARK: - 2. Times to come & axis round hours

    @Test("1h times to come go on from 9:30 by the hour")
    func oneHourTimesToCome() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let ext = Self.hand1hExtended(tradeDate: fri).filter { EasternWallTime(date: $0.timestamp).minuteOfDay <= 13 * 60 || EasternWallTime(date: $0.timestamp).calendarDate < fri }
        #expect(ChartGeometry.candleStart(bars: ext, at: ext.count, interval: .hour1) == Self.wall(2026, 12, 4, 13, 30))
        #expect(ChartGeometry.candleStart(bars: ext, at: ext.count + 1, interval: .hour1) == Self.wall(2026, 12, 4, 14, 30))

        let reg = Self.hand1hRegular(tradeDate: fri)
        #expect(ChartGeometry.candleStart(bars: reg, at: reg.count, interval: .hour1) == Self.wall(2026, 12, 7, 9, 30))
        #expect(ChartGeometry.candleStart(bars: reg, at: reg.count + 1, interval: .hour1) == Self.wall(2026, 12, 7, 10, 30))
        #expect(ChartGeometry.candleStart(bars: reg, at: reg.count + 2, interval: .hour1) == Self.wall(2026, 12, 7, 11, 30))
    }

    @Test("1h time axis names the time at which a candle begins")
    func oneHourAxisRoundHours() {
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars = Self.hand1hExtended(tradeDate: thu) + Self.hand1hExtended(tradeDate: fri)
        var options = ChartFrameOptions(gapRight: 2, interval: .hour1)
        options.part = ChartPart(left: Double(bars.count - 20), count: 20)
        let frame = ChartGeometry.frame(bars: bars, box: ChartBox(width: 900, height: 400), options: options)
        let minor = frame.xTicks.filter { !$0.isMajor && bars.indices.contains($0.barIndex) }
        #expect(minor.count > 1)
        for tick in minor {
            let start = EasternWallTime(date: bars[tick.barIndex].timestamp).minuteOfDay
            #expect(tick.label.contains(":30") == (start % 60 == 30) && tick.label.hasPrefix("\((start / 60 + 11) % 12 + 1)"), "\(tick.label) at \(start)")
        }
    }

    // MARK: - 3. indexAtTime across 9:30 bell and midnight

    @Test("indexAtTime finds the candle that began at 9:30 at 9:45, and the one from midnight at 0:30")
    func indexAtTimeOver930AndMidnight() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let bars1h = Self.hand1hExtended(tradeDate: fri)
        let idx930 = bars1h.firstIndex { EasternWallTime(date: $0.timestamp).minuteOfDay == 570 }!
        #expect(ChartGeometry.indexAtTime(bars: bars1h, at: Self.date(2026, 12, 4, 9, 45)) == idx930)
        #expect(ChartGeometry.indexAtTime(bars: bars1h, at: Self.date(2026, 12, 4, 9, 15)) == idx930 - 1)

        let bars4h = [
            Self.bar(Self.date(2026, 12, 3, 21, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 0, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 4, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 8, 0), .hour4),
            Self.bar(Self.date(2026, 12, 4, 9, 30), .hour4),
        ]
        #expect(ChartGeometry.indexAtTime(bars: bars4h, at: Self.date(2026, 12, 4, 0, 30)) == 1)
        #expect(ChartGeometry.indexAtTime(bars: bars4h, at: Self.date(2026, 12, 4, 9, 15)) == 3)
        #expect(ChartGeometry.indexAtTime(bars: bars4h, at: Self.date(2026, 12, 4, 9, 45)) == 4)
    }

    // MARK: - 4. Countdown & DST

    @Test("Countdown of 1h at 9:15 (extended, single day) and 9:30 (regular, single day) and older countdown at 1:52 PM")
    func countdownMatchesGatewayFacts() {
        let fri = TradeDate(year: 2026, month: 12, day: 4)
        let singleExt = [Self.bar(fri.easternDate(hour: 9, minute: 0), .hour1)]
        #expect(ChartGeometry.countdown(of: singleExt, interval: .hour1, extendedHours: true, at: fri.easternDate(hour: 9, minute: 15)) == "15:00")
        #expect(ChartGeometry.countdown(of: singleExt, interval: .hour1, extendedHours: true, at: fri.easternDate(hour: 9, minute: 45)) == "45:00")

        let singleReg = [Self.bar(fri.easternDate(hour: 9, minute: 30), .hour1, session: .regular)]
        #expect(ChartGeometry.countdown(of: singleReg, interval: .hour1, extendedHours: false, at: fri.easternDate(hour: 9, minute: 45)) == "45:00")

        // Without candles: the one from 1:30 to 2:30 PM, and the one from 1:30 to the close.
        #expect(ChartGeometry.countdown(interval: .hour1, at: fri.easternDate(hour: 13, minute: 52)) == "38:00")
        #expect(ChartGeometry.countdown(interval: .hour4, at: fri.easternDate(hour: 13, minute: 52)) == "2:08:00")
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
        let optBars = [(7, 30), (8, 30), (9, 30), (15, 30), (16, 0)].map { hour, minute in
            let start = fri.easternDate(hour: hour, minute: minute)
            return Self.bar(start, .hour1, session: Self.extendedOption.session(at: start), schedule: Self.extendedOption)
        }
        #expect(optBars.indices.map { ChartGeometry.readout(bars: optBars, at: $0, schedule: Self.extendedOption).time } == [
            "7:30\u{2013}8:30 AM", "8:30\u{2013}9:25 AM", "9:30\u{2013}10:30 AM", "3:30\u{2013}4:00 PM", "4:00\u{2013}4:15 PM",
        ])

        let idxBars = [9, 10, 15].map { Self.bar(fri.easternDate(hour: $0, minute: 30), .hour1, session: .regular, schedule: Self.indices) }
        #expect(ChartGeometry.readout(bars: idxBars, at: 0, schedule: Self.indices).time == "9:30\u{2013}10:30 AM")
        #expect(ChartGeometry.readout(bars: idxBars, at: 2, schedule: Self.indices).time == "3:30\u{2013}4:00 PM")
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
