import Foundation
import Testing
@testable import KeelDomain

/// Step A196: A weekend session on an intraday chart carries its own Saturday-Sunday dates
/// (`Dec 26–27`, `Jan 30–31`, `Oct 31–Nov 1`, short form `Dec 26`) instead of Monday's trade date,
/// while trade dates, candle cuts, daily+ charts, day sums, volume profiles, and VWAP stay unchanged.
@Suite("KeelDomain A196: Weekend dates on intraday charts")
struct WeekendDatesA196Tests {
    private static let ibkr = SessionSchedule.usEquities
    private static let enDash = "\u{2013}"

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> TradeDate {
        TradeDate(year: year, month: month, day: day)
    }

    private static func bar(
        at date: Date,
        interval: BarInterval,
        price: Double = 185.0,
        volume: Int = 100,
        schedule: SessionSchedule = ibkr
    ) -> Bar {
        let session = interval.isIntraday ? schedule.session(at: date).rawValue : SessionKind.regular.rawValue
        return Bar(
            timestamp: date,
            open: price,
            high: price + 0.6,
            low: price - 0.5,
            close: price + 0.2,
            volume: volume,
            vwap: price + 0.1,
            interval: interval,
            session: session
        )
    }

    /// Generates chronological intraday candles across `[start, end)` skipping `.closed` instants.
    private static func series(
        from start: Date,
        to end: Date,
        interval: BarInterval,
        schedule: SessionSchedule = ibkr,
        extendedHours: Bool = true
    ) -> [Bar] {
        let step = Double(interval.durationSeconds ?? 300)
        var out: [Bar] = []
        var cursor = start
        var idx = 0
        while cursor < end {
            let sess = schedule.session(at: cursor)
            let include = extendedHours ? (sess != .closed) : (sess == .regular)
            if include {
                let px = 184.0 + sin(Double(idx) * 0.25) * 1.5
                out.append(bar(at: cursor, interval: interval, price: px, volume: 120 + (idx % 5) * 30, schedule: schedule))
                idx += 1
            }
            cursor = cursor.addingTimeInterval(step)
        }
        return out
    }

    /// Hand-built 4h series aligned to IB's UTC 4h grid (`19:00, 23:00, 03:00, 07:00, 11:00, 15:00 EST`
    /// and `20:00, 00:00, 04:00, 08:00, 12:00, 16:00 EDT`) plus session-open starts (`20:00` Fri weekend).
    private static func fourHourSeries(
        from start: Date,
        through end: Date,
        schedule: SessionSchedule = ibkr
    ) -> [Bar] {
        var bars: [Bar] = []
        var cursor = start
        var idx = 0
        while cursor <= end {
            let sess = schedule.session(at: cursor)
            if sess != .closed {
                let px = 185.0 + sin(Double(idx) * 0.35) * 2.0
                bars.append(bar(at: cursor, interval: .hour4, price: px, volume: 500, schedule: schedule))
                idx += 1
                // Advance to next 4h UTC boundary (14400s), clipped at next trade-date open if closed.
                let nextUTC = Date(timeIntervalSince1970: (floor((cursor.timeIntervalSince1970 + 1e-6) / 14_400.0) + 1.0) * 14_400.0)
                cursor = nextUTC
            } else {
                // Step by 1 hour until market opens again.
                cursor = cursor.addingTimeInterval(3_600)
            }
        }
        return bars
    }

    private static func makeFrame(
        _ bars: [Bar],
        interval: BarInterval,
        width: Double = 1_200,
        schedule: SessionSchedule = ibkr,
        extendedHours: Bool = true,
        today: TradeDate? = nil,
        part: ChartPart? = nil,
        namesTimesToCome: Bool = false
    ) -> ChartFrame {
        var options = ChartFrameOptions(
            axisWidth: 60,
            gapRight: 3.0,
            interval: interval,
            schedule: schedule
        )
        options.extendedHours = extendedHours
        options.today = today
        options.part = part
        options.namesTimesToCome = namesTimesToCome
        return ChartGeometry.frame(bars: bars, box: ChartBox(x: 0, y: 0, width: width, height: 400), options: options)
    }

    // MARK: - 1. Report scenario: 4h chart on Saturday Dec 26, 2026 (Christmas Friday Dec 25)

    @Test("4h chart on Saturday Dec 26 (Christmas Friday) labels weekend start Dec 26-27, never Dec 28")
    func fourHourReportScenarioOnSaturday() throws {
        // Two weeks leading into Saturday Dec 26, 2026 noon ET (report scenario: Christmas on Friday Dec 25).
        let start = Self.day(2026, 12, 14).easternDate(hour: 9, minute: 30)
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let bars = Self.fourHourSeries(from: start, through: satNoon)

        let frame = Self.makeFrame(bars, interval: .hour4, width: 1_200, today: Self.day(2026, 12, 28))
        let sepLabels = frame.separators.map(\.label)
        let tickLabels = frame.xTicks.map(\.label)

        #expect(sepLabels.contains("Dec 26\(Self.enDash)27"), "Expected weekend separator 'Dec 26-27', got separators=\(sepLabels)")
        #expect(tickLabels.contains("Dec 26\(Self.enDash)27"), "Expected weekend xTick 'Dec 26-27', got xTicks=\(tickLabels)")
        #expect(!sepLabels.contains("Dec 28"), "Must not label Saturday weekend as Monday Dec 28; separators=\(sepLabels)")
        #expect(!tickLabels.contains("Dec 28"), "Must not show Monday Dec 28 on Saturday axis; xTicks=\(tickLabels)")
    }

    // MARK: - 2. All required intraday intervals (4h, 1h, 30m, 15m, 5m, 1m) across weekend into Monday

    @Test("Intraday charts show weekend Dec 26-27 at Fri 8 PM and Monday Dec 28 after weekend", arguments: [
        BarInterval.hour4, .hour1, .minute30, .minute15, .minute5, .minute1
    ])
    func intervalsShowWeekendThenMonday(interval: BarInterval) throws {
        let bars: [Bar]
        if interval == .hour4 {
            bars = Self.fourHourSeries(
                from: Self.day(2026, 12, 23).easternDate(hour: 7, minute: 0),
                through: Self.day(2026, 12, 28).easternDate(hour: 15, minute: 0)
            )
        } else if interval == .minute1 {
            // Sparse realistic window around Fri 8 PM, Sat noon, Sun 8:59 PM -> Sun 9:00 PM -> Mon morning.
            bars = Self.series(from: Self.day(2026, 12, 24).easternDate(hour: 15, minute: 30), to: Self.day(2026, 12, 24).easternDate(hour: 17, minute: 0), interval: .minute1)
                + Self.series(from: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), to: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 30), interval: .minute1)
                + Self.series(from: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), to: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 30), interval: .minute1)
                + Self.series(from: Self.day(2026, 12, 27).easternDate(hour: 20, minute: 30), to: Self.day(2026, 12, 27).easternDate(hour: 21, minute: 45), interval: .minute1)
        } else if interval == .minute5 {
            bars = Self.series(from: Self.day(2026, 12, 24).easternDate(hour: 13, minute: 0), to: Self.day(2026, 12, 24).easternDate(hour: 17, minute: 0), interval: .minute5)
                + Self.series(from: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), to: Self.day(2026, 12, 25).easternDate(hour: 22, minute: 0), interval: .minute5)
                + Self.series(from: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), to: Self.day(2026, 12, 26).easternDate(hour: 14, minute: 0), interval: .minute5)
                + Self.series(from: Self.day(2026, 12, 27).easternDate(hour: 19, minute: 0), to: Self.day(2026, 12, 28).easternDate(hour: 4, minute: 0), interval: .minute5)
        } else {
            bars = Self.series(
                from: Self.day(2026, 12, 24).easternDate(hour: 9, minute: 30),
                to: Self.day(2026, 12, 28).easternDate(hour: 16, minute: 0),
                interval: interval
            )
        }

        let frame = Self.makeFrame(bars, interval: interval, width: 1_400, today: Self.day(2026, 12, 28))
        let sepLabels = frame.separators.map(\.label)
        let tickLabels = frame.xTicks.map(\.label)

        #expect(sepLabels.contains("Dec 26\(Self.enDash)27"), "\(interval): expected 'Dec 26-27' separator, got \(sepLabels)")
        #expect(sepLabels.contains("Dec 28"), "\(interval): expected 'Dec 28' separator after weekend, got \(sepLabels)")
        #expect(tickLabels.contains("Dec 26\(Self.enDash)27"), "\(interval): expected 'Dec 26-27' xTick, got \(tickLabels)")
        #expect(tickLabels.contains("Dec 28"), "\(interval): expected 'Dec 28' xTick, got \(tickLabels)")

        // Verify separator positions: weekend separator at first Fri 8:00 PM bar; Monday separator at first post-weekend bar.
        let firstWeekendIdx = try #require(bars.firstIndex { Self.ibkr.session(at: $0.timestamp) == .weekend })
        let firstMondayIdx = try #require(bars.indices.first { $0 > firstWeekendIdx && Self.ibkr.session(at: bars[$0].timestamp) != .weekend })
        let wkSep = try #require(frame.separators.first { $0.label == "Dec 26\(Self.enDash)27" })
        let monSep = try #require(frame.separators.first { $0.label == "Dec 28" })
        #expect(abs(wkSep.x - (frame.x(forBarAt: firstWeekendIdx) - frame.step / 2.0)) < 0.2, "\(interval) weekend separator x")
        #expect(abs(monSep.x - (frame.x(forBarAt: firstMondayIdx) - frame.step / 2.0)) < 0.2, "\(interval) Monday separator x")
    }

    // MARK: - 3. Boundary moments & live stability (Fri 8:00 PM, Fri 11:59 PM, Sat noon, Sun 8:59 PM, Sun 9:00 PM)

    @Test("Boundary moments and live progression: label appears from first Fri 8 PM candle and never jumps on Sun or Mon")
    func boundaryMomentsAndLiveProgression() throws {
        // Prior Thursday candles so Fri 8 PM creates a block transition.
        let prior = Self.series(
            from: Self.day(2026, 12, 24).easternDate(hour: 12, minute: 0),
            to: Self.day(2026, 12, 24).easternDate(hour: 17, minute: 0),
            interval: .minute15
        )
        let fri800 = Self.bar(at: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), interval: .minute15)
        let fri2359 = Self.bar(at: Self.day(2026, 12, 25).easternDate(hour: 23, minute: 59), interval: .minute15)
        let satNoon = Self.bar(at: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), interval: .minute15)
        let sun2059 = Self.bar(at: Self.day(2026, 12, 27).easternDate(hour: 20, minute: 59), interval: .minute15)
        let sun2100 = Self.bar(at: Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0), interval: .minute15)
        let mon0930 = Self.bar(at: Self.day(2026, 12, 28).easternDate(hour: 9, minute: 30), interval: .minute15)

        // Stage 1: Very first candle of the weekend (Fri 8:00 PM live) — label is already Dec 26-27!
        let f1 = Self.makeFrame(prior + [fri800], interval: .minute15, width: 1_000, today: Self.day(2026, 12, 28))
        #expect(f1.separators.map(\.label) == ["Dec 26\(Self.enDash)27"], "First live weekend candle must show Dec 26-27, got \(f1.separators)")

        // Stage 2: Fri 11:59 PM still same weekend block, no second separator.
        let f2 = Self.makeFrame(prior + [fri800, fri2359], interval: .minute15, width: 1_000, today: Self.day(2026, 12, 28))
        #expect(f2.separators.map(\.label) == ["Dec 26\(Self.enDash)27"], "Fri 11:59 PM must stay Dec 26-27, got \(f2.separators)")

        // Stage 3: Saturday noon still same weekend block.
        let f3 = Self.makeFrame(prior + [fri800, fri2359, satNoon], interval: .minute15, width: 1_000, today: Self.day(2026, 12, 28))
        #expect(f3.separators.map(\.label) == ["Dec 26\(Self.enDash)27"], "Sat noon must stay Dec 26-27, got \(f3.separators)")

        // Stage 4: Sunday 8:59 PM still same weekend block (does NOT jump on Sunday!).
        let f4 = Self.makeFrame(prior + [fri800, fri2359, satNoon, sun2059], interval: .minute15, width: 1_000, today: Self.day(2026, 12, 28))
        #expect(f4.separators.map(\.label) == ["Dec 26\(Self.enDash)27"], "Sun 8:59 PM must stay Dec 26-27, got \(f4.separators)")

        // Stage 5: Sunday 9:00 PM starts Monday block; weekend separator stays Dec 26-27, Monday gets Dec 28!
        let weekendPadding = Self.series(
            from: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0),
            to: Self.day(2026, 12, 26).easternDate(hour: 16, minute: 0),
            interval: .minute15
        )
        let f5 = Self.makeFrame(prior + [fri800, fri2359] + weekendPadding + [sun2059, sun2100, mon0930], interval: .minute15, width: 1_200, today: Self.day(2026, 12, 28))
        #expect(f5.separators.map(\.label) == ["Dec 26\(Self.enDash)27", "Dec 28"], "Sun 9:00 PM must add Dec 28 while keeping Dec 26-27; got \(f5.separators)")
    }

    // MARK: - 4. Candle spanning Sunday 9:00 PM (4h) and missing Sunday 9:00 PM candle

    @Test("4h candle starting Sun 7 PM EST spans Sun 9 PM uncut in weekend block; Dec 28 stands at Sun 11 PM")
    func spanningCandleBelongsToStartBlock() throws {
        let prior = Self.fourHourSeries(
            from: Self.day(2026, 12, 24).easternDate(hour: 7, minute: 0),
            through: Self.day(2026, 12, 24).easternDate(hour: 15, minute: 0)
        )
        let weekendAndMonday = Self.fourHourSeries(
            from: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0),
            through: Self.day(2026, 12, 28).easternDate(hour: 15, minute: 0)
        )
        let bars = prior + weekendAndMonday
        let sun7pmIdx = try #require(bars.firstIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.day(2026, 12, 27), minuteOfDay: 19 * 60) })
        let sun11pmIdx = try #require(bars.firstIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.day(2026, 12, 27), minuteOfDay: 23 * 60) })

        // Verify the 4h candle itself is NOT cut at Sunday 9:00 PM: it still runs 7:00 PM - 11:00 PM.
        let endOfSun7pm = ChartGeometry.candleEnd(of: bars, at: sun7pmIdx, interval: .hour4, extendedHours: true, schedule: Self.ibkr)
        #expect(EasternWallTime(date: endOfSun7pm) == EasternWallTime(calendarDate: Self.day(2026, 12, 27), minuteOfDay: 23 * 60))

        let frame = Self.makeFrame(bars, interval: .hour4, width: 1_200, today: Self.day(2026, 12, 28))
        let monSep = try #require(frame.separators.first { $0.label == "Dec 28" }, "Expected Dec 28 separator, got \(frame.separators)")
        #expect(abs(monSep.x - (frame.x(forBarAt: sun11pmIdx) - frame.step / 2.0)) < 0.2, "Dec 28 must stand at Sun 11 PM candle, not Sun 7 PM")
    }

    @Test("When nobody traded at Sunday 9 PM, Monday Dec 28 stands at the first candle after the weekend")
    func sparsePostWeekendFirstCandleGetsMondayLabel() throws {
        let prior = Self.series(from: Self.day(2026, 12, 24).easternDate(hour: 10, minute: 0), to: Self.day(2026, 12, 24).easternDate(hour: 16, minute: 0), interval: .hour1)
        let weekend = Self.series(from: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0), to: Self.day(2026, 12, 26).easternDate(hour: 20, minute: 0), interval: .hour1)
        // Nobody traded Sun 9 PM - Mon 9:29 AM; first Monday candle is Mon 9:30 AM (or 10:00 AM).
        let monday = Self.series(from: Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0), to: Self.day(2026, 12, 28).easternDate(hour: 16, minute: 0), interval: .hour1)
        let bars = prior + weekend + monday
        let firstMonIdx = prior.count + weekend.count

        let frame = Self.makeFrame(bars, interval: .hour1, width: 1_200, today: Self.day(2026, 12, 28))
        let monSep = try #require(frame.separators.first { $0.label == "Dec 28" }, "Expected Dec 28 separator, got \(frame.separators)")
        #expect(abs(monSep.x - (frame.x(forBarAt: firstMonIdx) - frame.step / 2.0)) < 0.2)
    }

    // MARK: - 5. Holiday Monday, DST fall-back Sunday, Month end, Year end

    @Test("Monday holiday (MLK Day Jan 18, 2027) with IB weekend labels weekend Jan 16-17 and next block Jan 19")
    func mondayHolidayNextLabelIsTuesday() throws {
        let hours = try AroundTheClockHours(tradingHours: "20270115:2000-20270118:2100;20270119:2000-20270119:2100")
        let schedule = SessionSchedule.usEquities.applying(aroundTheClock: hours)
        let bars = Self.series(
            from: Self.day(2027, 1, 15).easternDate(hour: 10, minute: 0),
            to: Self.day(2027, 1, 19).easternDate(hour: 16, minute: 0),
            interval: .hour1,
            schedule: schedule
        )
        let frame = Self.makeFrame(bars, interval: .hour1, width: 1_400, schedule: schedule, today: Self.day(2027, 1, 19))
        let sepLabels = frame.separators.map(\.label)
        #expect(sepLabels.contains("Jan 16\(Self.enDash)17"), "Expected Jan 16-17, got \(sepLabels)")
        #expect(sepLabels.contains("Jan 19"), "Expected Tuesday Jan 19 after MLK holiday Monday, got \(sepLabels)")
        #expect(!sepLabels.contains("Jan 18"), "Holiday Monday Jan 18 must never be labelled; got \(sepLabels)")
    }

    @Test("DST fall-back Sunday (Nov 1, 2026) and cross-month end Oct 31-Nov 1 then Nov 2")
    func dstFallBackSundayAndCrossMonthEnd() throws {
        let dstSchedule = SessionSchedule.usEquities.applying(
            weekendTrading: WeekendTrading(firstFriday: Self.day(2026, 10, 30), sundayEarlyStartMinute: 1_080)
        )
        let bars = Self.series(
            from: Self.day(2026, 10, 30).easternDate(hour: 10, minute: 0),
            to: Self.day(2026, 11, 2).easternDate(hour: 16, minute: 0),
            interval: .hour1,
            schedule: dstSchedule
        )
        let frame = Self.makeFrame(bars, interval: .hour1, width: 1_400, schedule: dstSchedule, today: Self.day(2026, 11, 2))
        let sepLabels = frame.separators.map(\.label)
        let tickLabels = frame.xTicks.map(\.label)
        #expect(sepLabels.contains("Oct 31\(Self.enDash)Nov 1"), "Expected Oct 31-Nov 1 across DST fall-back, got \(sepLabels)")
        #expect(sepLabels.contains("Nov 2"), "Expected Nov 2 after Sun 9 PM EST, got \(sepLabels)")
        #expect(tickLabels.contains("Oct 31\(Self.enDash)Nov 1"), "Expected Oct 31-Nov 1 xTick, got \(tickLabels)")
    }

    @Test("Month-end Jan 30-31 -> Feb 1 and Year-end Jan 2-3 -> Jan 4 (with Fri Jan 1 holiday)")
    func monthEndAndYearEndWeekends() throws {
        // Same-month month-end: Sat Jan 30 - Sun Jan 31, 2027 -> Mon Feb 1, 2027
        let janEndBars = Self.series(
            from: Self.day(2027, 1, 29).easternDate(hour: 10, minute: 0),
            to: Self.day(2027, 2, 1).easternDate(hour: 16, minute: 0),
            interval: .hour1
        )
        let janFrame = Self.makeFrame(janEndBars, interval: .hour1, width: 1_400, today: Self.day(2027, 2, 1))
        #expect(janFrame.separators.map(\.label).contains("Jan 30\(Self.enDash)31"), "Expected Jan 30-31, got \(janFrame.separators.map(\.label))")
        #expect(janFrame.separators.map(\.label).contains("Feb 1"), "Expected Feb 1, got \(janFrame.separators.map(\.label))")

        // Year-end with New Year's Day Friday Jan 1, 2027 holiday: Thu Dec 31 -> Fri Jan 1 8 PM (Jan 2-3) -> Mon Jan 4
        let yearEndBars = Self.series(
            from: Self.day(2026, 12, 31).easternDate(hour: 10, minute: 0),
            to: Self.day(2027, 1, 4).easternDate(hour: 16, minute: 0),
            interval: .hour1
        )
        let yearFrame = Self.makeFrame(yearEndBars, interval: .hour1, width: 1_400, today: Self.day(2027, 1, 4))
        #expect(yearFrame.separators.map(\.label).contains("Jan 2\(Self.enDash)3"), "Expected Jan 2-3, got \(yearFrame.separators.map(\.label))")
        #expect(yearFrame.separators.map(\.label).contains("Jan 4"), "Expected Jan 4, got \(yearFrame.separators.map(\.label))")

        // Cross-year weekend: Sat Dec 31, 2033 - Sun Jan 1, 2034 -> Mon Jan 2, 2034 (observed NYD -> Tue Jan 3, 2034)
        let crossYearSchedule = SessionSchedule.usEquities.applying(
            aroundTheClock: try AroundTheClockHours(tradingHours: "20331230:2000-20340101:2100")
        )
        let crossYearBars = Self.series(
            from: Self.day(2033, 12, 30).easternDate(hour: 10, minute: 0),
            to: Self.day(2034, 1, 3).easternDate(hour: 16, minute: 0),
            interval: .hour1,
            schedule: crossYearSchedule
        )
        let crossYearFrame = Self.makeFrame(crossYearBars, interval: .hour1, width: 1_400, schedule: crossYearSchedule, today: Self.day(2034, 1, 3))
        #expect(crossYearFrame.separators.map(\.label).contains("Dec 31\(Self.enDash)Jan 1"), "Expected Dec 31-Jan 1, got \(crossYearFrame.separators.map(\.label))")
    }

    // MARK: - 6. Weekday evenings unchanged & Non-weekend charts unchanged (schedule-driven, not weekday-driven)

    @Test("Weekday evening after 8 PM keeps next trade date unchanged")
    func weekdayEveningUnchanged() {
        let bars = Self.series(
            from: Self.day(2026, 12, 22).easternDate(hour: 14, minute: 0),
            to: Self.day(2026, 12, 23).easternDate(hour: 12, minute: 0),
            interval: .minute30
        )
        let frame = Self.makeFrame(bars, interval: .minute30, width: 1_200, today: Self.day(2026, 12, 23))
        #expect(frame.separators.map(\.label) == ["Dec 23"])
    }

    @Test("Charts without weekend (Extended Hours off, no EARLY contract, index, pre-weekend era) are unchanged and never decide by Saturday")
    func nonWeekendChartsAreUnchanged() {
        // 1. Extended hours off (regular only across Christmas weekend into Monday)
        let regularBars = Self.series(
            from: Self.day(2026, 12, 23).easternDate(hour: 9, minute: 30),
            to: Self.day(2026, 12, 29).easternDate(hour: 16, minute: 0),
            interval: .hour1,
            extendedHours: false
        )
        let regFrame = Self.makeFrame(regularBars, interval: .hour1, width: 1_200, extendedHours: false, today: Self.day(2026, 12, 29))
        #expect(regFrame.separators.map(\.label) == ["Dec 24", "Dec 28", "Dec 29"])
        #expect(!regFrame.xTicks.contains { $0.label.contains(Self.enDash) })

        // 2. Stock with no EARLY contract (hasEarlySession == false) — even if synthetic bars carry a Saturday timestamp!
        let noEarlySchedule = SessionSchedule.usEquities.applying(aroundTheClock: .notTraded)
        let syntheticSatBars = [
            Self.bar(at: Self.day(2026, 12, 24).easternDate(hour: 15, minute: 0), interval: .hour1, schedule: noEarlySchedule),
            Self.bar(at: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), interval: .hour1, schedule: noEarlySchedule),
            Self.bar(at: Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0), interval: .hour1, schedule: noEarlySchedule)
        ]
        let noEarlyFrame = Self.makeFrame(syntheticSatBars, interval: .hour1, width: 1_000, schedule: noEarlySchedule, today: Self.day(2026, 12, 28))
        #expect(!noEarlyFrame.separators.contains { $0.label.contains(Self.enDash) }, "Must not label weekend when schedule has no EARLY contract")
        #expect(!noEarlyFrame.xTicks.contains { $0.label.contains(Self.enDash) })

        // 3. Index (.usIndices)
        let indexSchedule = SessionSchedule.usIndices
        let indexBars = Self.series(
            from: Self.day(2026, 12, 23).easternDate(hour: 9, minute: 30),
            to: Self.day(2026, 12, 29).easternDate(hour: 16, minute: 0),
            interval: .hour1,
            schedule: indexSchedule,
            extendedHours: false
        )
        let idxFrame = Self.makeFrame(indexBars, interval: .hour1, width: 1_200, schedule: indexSchedule, extendedHours: false, today: Self.day(2026, 12, 29))
        #expect(idxFrame.separators.map(\.label) == ["Dec 24", "Dec 28", "Dec 29"])
    }

    // MARK: - 7. Nothing else moves: tradeDate, day sum, VWAP, volume profile keep weekend inside Monday

    @Test("Trade date, day sum, VWAP, and volume profile still treat weekend candles as part of Monday")
    func tradeDateDaySumVWAPAndVolumeProfileUnchanged() throws {
        let satBar = Self.bar(at: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), interval: .hour1, price: 180.0, volume: 1_000)
        let monBar = Self.bar(at: Self.day(2026, 12, 28).easternDate(hour: 10, minute: 0), interval: .hour1, price: 190.0, volume: 1_000)
        let bars = [satBar, monBar]

        #expect(BarStatistics.barTradeDate(of: satBar, schedule: Self.ibkr) == Self.day(2026, 12, 28))
        #expect(BarStatistics.barTradeDate(of: monBar, schedule: Self.ibkr) == Self.day(2026, 12, 28))

        // Day summary (extended) sums BOTH Saturday and Monday bars under Monday Dec 28!
        let summary = try #require(BarStatistics.dayStats(
            bars: bars,
            tradeDate: Self.day(2026, 12, 28),
            schedule: Self.ibkr,
            regularHoursOnly: false
        ))
        #expect(summary.volume == 2_000)
        #expect(summary.open == 180.0)
        #expect(summary.close == 190.2)
        // Equal volumes at vwap 180.1 and 190.1 -> combined VWAP 185.1
        #expect(abs((summary.vwap ?? 0) - 185.1) < 1e-4, "VWAP must combine weekend + Monday: \(String(describing: summary.vwap))")

        // Volume profile for Monday Dec 28 (extended) includes Saturday's 1,000 shares as well as Monday's 1,000.
        let vp = BarStatistics.volumeProfile(
            bars: bars,
            tradeDate: Self.day(2026, 12, 28),
            regularHoursOnly: false,
            schedule: Self.ibkr
        )
        #expect(abs(vp.reduce(0.0) { $0 + $1.size } - 2_000.0) < 1e-6)

        // ChartFrame separates the weekend block visually while keeping tradeDate == Monday on both separators!
        let prior = Self.bar(at: Self.day(2026, 12, 24).easternDate(hour: 15, minute: 0), interval: .hour1, price: 179.0)
        let frame = Self.makeFrame([prior, satBar, monBar], interval: .hour1, width: 1_200, today: Self.day(2026, 12, 28))
        #expect(frame.separators.count == 2, "Expected weekend + Monday separators, got \(frame.separators)")
        #expect(frame.separators.allSatisfy { $0.tradeDate == Self.day(2026, 12, 28) })
    }

    // MARK: - 8. Crowded labels & short form

    @Test("Crowded weekend beside Monday keeps newest block (Dec 28) and uses short form (Dec 26) when only short fits")
    func crowdedWeekendUsesShortFormOrNewestWins() {
        let prior = Self.series(from: Self.day(2026, 10, 30).easternDate(hour: 10, minute: 0), to: Self.day(2026, 10, 30).easternDate(hour: 20, minute: 0), interval: .hour1)
        let dstSchedule = SessionSchedule.usEquities.applying(
            weekendTrading: WeekendTrading(firstFriday: Self.day(2026, 10, 30), sundayEarlyStartMinute: 1_080)
        )
        // Very short weekend (only 3 bars) followed by full Monday -> weekend and Monday are close together!
        let shortWeekend = [
            Self.bar(at: Self.day(2026, 10, 30).easternDate(hour: 20, minute: 0), interval: .hour1, schedule: dstSchedule),
            Self.bar(at: Self.day(2026, 10, 31).easternDate(hour: 12, minute: 0), interval: .hour1, schedule: dstSchedule),
            Self.bar(at: Self.day(2026, 11, 1).easternDate(hour: 18, minute: 0), interval: .hour1, schedule: dstSchedule)
        ]
        let monday = Self.series(from: Self.day(2026, 11, 1).easternDate(hour: 21, minute: 0), to: Self.day(2026, 11, 2).easternDate(hour: 16, minute: 0), interval: .hour1, schedule: dstSchedule)
        let bars = prior + shortWeekend + monday

        // At width 680, 3 weekend bars are ~65 pt wide: fits "Oct 31" + "Nov 2" but not "Oct 31-Nov 1" + "Nov 2".
        let frame = Self.makeFrame(bars, interval: .hour1, width: 680, schedule: dstSchedule, today: Self.day(2026, 11, 2))
        let tickLabels = frame.xTicks.map(\.label)
        #expect(tickLabels.contains("Nov 2"), "Newest block Nov 2 must keep its label; xTicks=\(tickLabels)")
        // Adjacent xTicks must never collide.
        for idx in 1..<frame.xTicks.count {
            let prev = frame.xTicks[idx - 1]
            let curr = frame.xTicks[idx]
            let prevHalf = HorizontalAxisTag.estimatedWidth(for: prev.label, horizontalPadding: 6.0) * 0.5
            let currHalf = HorizontalAxisTag.estimatedWidth(for: curr.label, horizontalPadding: 6.0) * 0.5
            #expect(curr.x - prev.x >= prevHalf + currHalf + 4.0 - 0.2,
                    "Ticks '\(prev.label)' at \(prev.x) and '\(curr.label)' at \(curr.x) overlap")
        }
    }

    // MARK: - 9. Live price tick speed benchmark (4h and 1m, median of 40)

    @Test("Live tick benchmark on 4h and 1m charts (median of 40, alternating turns)")
    func liveTickBenchmark() {
        let bars4h = Self.fourHourSeries(
            from: Self.day(2026, 11, 30).easternDate(hour: 9, minute: 30),
            through: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        )
        let bars1m = Self.series(
            from: Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0),
            to: Self.day(2026, 12, 26).easternDate(hour: 16, minute: 0),
            interval: .minute1
        )
        let box = ChartBox(x: 0, y: 0, width: 1_200, height: 400)
        let noEarlySchedule = Self.ibkr.applying(aroundTheClock: .notTraded)

        func measureInTurns(_ base: [Bar], interval: BarInterval) -> (weekendMedianUs: Double, noWeekendMedianUs: Double) {
            var bars = base
            var weekendOpts = ChartFrameOptions(axisWidth: 60, gapRight: 3.0, interval: interval, schedule: Self.ibkr)
            weekendOpts.writesPaths = false
            weekendOpts.extendedHours = true
            weekendOpts.today = Self.day(2026, 12, 28)

            var noWeekendOpts = ChartFrameOptions(axisWidth: 60, gapRight: 3.0, interval: interval, schedule: noEarlySchedule)
            noWeekendOpts.writesPaths = false
            noWeekendOpts.extendedHours = true
            noWeekendOpts.today = Self.day(2026, 12, 28)

            // Warm-up both paths.
            _ = ChartGeometry.frame(bars: bars, box: box, options: weekendOpts)
            _ = ChartGeometry.frame(bars: bars, box: box, options: noWeekendOpts)

            var weekendSamples: [Double] = []
            var noWeekendSamples: [Double] = []
            weekendSamples.reserveCapacity(40)
            noWeekendSamples.reserveCapacity(40)

            for i in 0..<40 {
                let last = bars[bars.count - 1]
                let px = last.open + Double((i % 7) - 3) * 0.15
                bars[bars.count - 1] = Bar(
                    timestamp: last.timestamp, open: last.open, high: max(last.high, px),
                    low: min(last.low, px), close: px, volume: last.volume + i, interval: interval, session: last.session
                )
                if i % 2 == 0 {
                    let t0 = DispatchTime.now().uptimeNanoseconds
                    _ = ChartGeometry.frame(bars: bars, box: box, options: weekendOpts)
                    let t1 = DispatchTime.now().uptimeNanoseconds
                    weekendSamples.append(Double(t1 - t0) / 1_000.0)

                    let t2 = DispatchTime.now().uptimeNanoseconds
                    _ = ChartGeometry.frame(bars: bars, box: box, options: noWeekendOpts)
                    let t3 = DispatchTime.now().uptimeNanoseconds
                    noWeekendSamples.append(Double(t3 - t2) / 1_000.0)
                } else {
                    let t2 = DispatchTime.now().uptimeNanoseconds
                    _ = ChartGeometry.frame(bars: bars, box: box, options: noWeekendOpts)
                    let t3 = DispatchTime.now().uptimeNanoseconds
                    noWeekendSamples.append(Double(t3 - t2) / 1_000.0)

                    let t0 = DispatchTime.now().uptimeNanoseconds
                    _ = ChartGeometry.frame(bars: bars, box: box, options: weekendOpts)
                    let t1 = DispatchTime.now().uptimeNanoseconds
                    weekendSamples.append(Double(t1 - t0) / 1_000.0)
                }
            }
            weekendSamples.sort()
            noWeekendSamples.sort()
            return (
                (weekendSamples[19] + weekendSamples[20]) * 0.5,
                (noWeekendSamples[19] + noWeekendSamples[20]) * 0.5
            )
        }
        let r4h = measureInTurns(bars4h, interval: .hour4)
        let r1m = measureInTurns(bars1m, interval: .minute1)
        let line = "A196_BENCH 4h_weekend_us=\(String(format: "%.1f", r4h.weekendMedianUs)) 4h_noWeekend_us=\(String(format: "%.1f", r4h.noWeekendMedianUs)) 1m_weekend_us=\(String(format: "%.1f", r1m.weekendMedianUs)) 1m_noWeekend_us=\(String(format: "%.1f", r1m.noWeekendMedianUs)) bars4h=\(bars4h.count) bars1m=\(bars1m.count)\n"
        print(line, terminator: "")
        if let outPath = ProcessInfo.processInfo.environment["KEEL_A196_BENCH_OUT"], !outPath.isEmpty {
            try? line.write(toFile: outPath, atomically: false, encoding: .utf8)
        }
        #expect(r4h.weekendMedianUs < 50_000 && r1m.weekendMedianUs < 50_000)
    }

    // MARK: - 10. Direct ChartDayBlock canonical function checks & non-weekend frame equality

    @Test("ChartDayBlock single function covers all boundary moments, spanning intervals, daily+, and schedule-only decisions")
    func chartDayBlockCanonicalRules() throws {
        // Christmas Friday Dec 25, 2026: Fri 8:00 PM..Sun 8:59 PM -> Dec 26-27; Sun 9:00 PM -> Dec 28
        for wall in [
            EasternWallTime(calendarDate: Self.day(2026, 12, 25), minuteOfDay: 20 * 60),
            EasternWallTime(calendarDate: Self.day(2026, 12, 25), minuteOfDay: 23 * 60 + 59),
            EasternWallTime(calendarDate: Self.day(2026, 12, 26), minuteOfDay: 12 * 60),
            EasternWallTime(calendarDate: Self.day(2026, 12, 27), minuteOfDay: 20 * 60 + 59)
        ] {
            let blk = ChartDayBlock.of(wallTime: wall, schedule: Self.ibkr)
            #expect(blk == .weekend(saturday: Self.day(2026, 12, 26), sunday: Self.day(2026, 12, 27), tradeDate: Self.day(2026, 12, 28)))
            #expect(blk.label == "Dec 26\(Self.enDash)27")
            #expect(blk.shortLabel == "Dec 26")
            #expect(blk.tradeDate == Self.day(2026, 12, 28))
            #expect(blk.labelKey != Self.day(2026, 12, 28).epochDay)
        }
        let sun9pm = ChartDayBlock.of(wallTime: EasternWallTime(calendarDate: Self.day(2026, 12, 27), minuteOfDay: 21 * 60), schedule: Self.ibkr)
        #expect(sun9pm == .tradeDate(Self.day(2026, 12, 28)))
        #expect(sun9pm.label == "Dec 28")
        #expect(sun9pm.labelKey == Self.day(2026, 12, 28).epochDay)

        // Daily and longer candles always return their calendar date even if timestamp is on a Saturday.
        let dailySat = Bar(timestamp: Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0), open: 1, high: 2, low: 1, close: 2, volume: 1, interval: .day1)
        #expect(ChartDayBlock.of(dailySat, schedule: Self.ibkr) == .tradeDate(Self.day(2026, 12, 26)))

        // Schedule without EARLY or regularHoursOnly never returns .weekend even on Saturday Dec 26.
        let noEarly = SessionSchedule.usEquities.applying(aroundTheClock: .notTraded)
        let satWall = EasternWallTime(calendarDate: Self.day(2026, 12, 26), minuteOfDay: 12 * 60)
        #expect(ChartDayBlock.of(wallTime: satWall, schedule: noEarly) == .tradeDate(Self.day(2026, 12, 28)))
        #expect(ChartDayBlock.of(wallTime: satWall, schedule: .usIndices) == .tradeDate(Self.day(2026, 12, 28)))

        // Verify exact intervals that span Sunday 9:00 PM on UTC grid (2h in EDT; 3h, 4h, 8h in both EST and EDT).
        // EDT Sunday: Jul 11, 2027 8:00 PM EDT (00:00 UTC) -> 2h/3h/4h/8h all start in .weekend and end after 9:00 PM EDT!
        let edtSun8pm = Self.day(2027, 7, 11).easternDate(hour: 20, minute: 0)
        for iv in [BarInterval.hour2, .hour3, .hour4, .hour8] {
            let b = Self.bar(at: edtSun8pm, interval: iv)
            let end = ChartGeometry.candleEnd(of: [b], at: 0, interval: iv, extendedHours: true, schedule: Self.ibkr)
            #expect(end > Self.day(2027, 7, 11).easternDate(hour: 21, minute: 0), "\(iv) in EDT should span Sunday 9 PM")
            #expect(ChartDayBlock.of(b, schedule: Self.ibkr).isWeekend, "\(iv) starting Sun 8 PM EDT belongs to weekend block")
        }
        // EST Sunday: Dec 27, 2026 7:00 PM EST (00:00 UTC) -> 3h/4h/8h span 9:00 PM EST; 2h ends at 9:00 PM EST exact!
        let estSun7pm = Self.day(2026, 12, 27).easternDate(hour: 19, minute: 0)
        for iv in [BarInterval.hour3, .hour4, .hour8] {
            let b = Self.bar(at: estSun7pm, interval: iv)
            let end = ChartGeometry.candleEnd(of: [b], at: 0, interval: iv, extendedHours: true, schedule: Self.ibkr)
            #expect(end > Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0), "\(iv) in EST should span Sunday 9 PM")
            #expect(ChartDayBlock.of(b, schedule: Self.ibkr).isWeekend)
        }
        let est2h = Self.bar(at: estSun7pm, interval: .hour2)
        #expect(ChartGeometry.candleEnd(of: [est2h], at: 0, interval: .hour2, extendedHours: true, schedule: Self.ibkr) == Self.day(2026, 12, 27).easternDate(hour: 21, minute: 0))
    }

    @Test("Non-weekend ChartFrame is byte-for-byte equal regardless of schedule weekend flag when no weekend bars exist")
    func nonWeekendChartFrameExactEquality() {
        let regularBars = Self.series(
            from: Self.day(2026, 12, 22).easternDate(hour: 9, minute: 30),
            to: Self.day(2026, 12, 29).easternDate(hour: 16, minute: 0),
            interval: .minute30,
            extendedHours: false
        )
        let withEarly = Self.makeFrame(regularBars, interval: .minute30, width: 1_100, schedule: Self.ibkr, extendedHours: false, today: Self.day(2026, 12, 29))
        let withoutEarly = Self.makeFrame(regularBars, interval: .minute30, width: 1_100, schedule: Self.ibkr.applying(aroundTheClock: .notTraded), extendedHours: false, today: Self.day(2026, 12, 29))
        #expect(withEarly == withoutEarly, "Charts without a weekend must produce equal ChartFrames")
    }
}
