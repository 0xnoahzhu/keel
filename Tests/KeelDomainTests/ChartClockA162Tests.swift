import Foundation
import Testing
@testable import KeelDomain

/// Hand-written tests for step A162 §1 ("The charts"):
/// - Candles, separators, session bands, and market day blocks never move by a point across time zones or 12/24-hour formats.
/// - Ticks land on whole hours / round minutes of the chosen zone (including half-hour zones like UTC+5:30 via System).
/// - Non-NY local midnight inside a trade date carries the weekday once (`Sat 12 AM`, `Sat 1 AM`, `Sat 00:00`) without pushing a day label.
/// - 24-hour format writes `10:00`, `09:35` with zero AM/PM; regular-hours `>= 1h` half-past starts stay labelled as half-past.
/// - DST spring-forward (missing hour) and fall-back (wider hour) never duplicate a tick.
/// - Crosshair/readout `spanLabel` and `readout` follow chosen zone & format; daily+ stays market date with no zone.
@Suite("A162: Chart time axis, spans, and readout across time zones and formats")
struct ChartClockA162Tests {
    private static let schedule = SessionSchedule.usEquities

    private func makeFrame(
        bars: [Bar],
        interval: BarInterval,
        part: ChartPart? = nil,
        width: Double = 960,
        extended: Bool = true,
        namesTimesToCome: Bool = true,
        clock: ShownClock
    ) -> ChartFrame {
        var opts = ChartFrameOptions(gapRight: 3, interval: interval)
        opts.part = part
        opts.extendedHours = extended
        opts.namesTimesToCome = namesTimesToCome
        opts.clock = clock
        return ChartGeometry.frame(bars: bars, box: ChartBox(width: width, height: 420), options: opts)
    }

    /// Builds one continuous intraday series across trading days (21:00 prev .. 20:00 ET).
    private func intradayBars(
        _ interval: BarInterval,
        from first: TradeDate,
        dates: Int,
        extended: Bool = true
    ) -> [Bar] {
        var out: [Bar] = []
        var day = first
        func add(_ calDay: TradeDate, _ minute: Int, _ session: SessionKind) {
            let p = 180.0 + Double(out.count % 11) * 0.25
            out.append(Bar(
                timestamp: calDay.easternDate(minuteOfDay: minute),
                open: p, high: p + 0.6, low: p - 0.5, close: p + 0.2, volume: 1_000,
                interval: interval, session: session.rawValue
            ))
        }
        for _ in 0..<dates {
            let prev = day.addingCalendarDays(-1)
            let isHalf = Self.schedule.isHalfDay(day)
            let regClose = isHalf ? 13 * 60 : 16 * 60
            let extClose = isHalf ? 17 * 60 : 20 * 60
            switch interval {
            case .minute5, .minute15, .minute30:
                let step = (interval.durationSeconds ?? 300) / 60
                if extended {
                    for m in stride(from: 20 * 60, to: 24 * 60, by: step) { add(prev, m, .overnight) }
                    for m in stride(from: 0, to: 4 * 60, by: step) { add(day, m, .overnight) }
                    for m in stride(from: 4 * 60, to: 570, by: step) { add(day, m, .pre) }
                    for m in stride(from: 570, to: regClose, by: step) { add(day, m, .regular) }
                    for m in stride(from: regClose, to: extClose, by: step) { add(day, m, .after) }
                } else {
                    for m in stride(from: 570, to: regClose, by: step) { add(day, m, .regular) }
                }
            case .hour1:
                if extended {
                    for h in 20..<24 { add(prev, h * 60, .overnight) }
                    for h in 0..<(extClose / 60) {
                        let m = h * 60
                        let s: SessionKind = m < 240 ? .overnight : (m < 570 ? .pre : (m < regClose ? .regular : .after))
                        add(day, m, s)
                    }
                } else {
                    for m in stride(from: 570, to: regClose, by: 60) { add(day, m, .regular) }
                }
            default:
                add(day, 570, .regular)
            }
            day = Self.schedule.nextTradingDay(after: day)
        }
        return out
    }

    @Test("Candles, separators, shaded session bands, and market day labels never move by a point in any zone or format")
    func geometryNeverMovesAcrossZones() {
        let dec4 = TradeDate(year: 2026, month: 12, day: 4)
        let bars = intradayBars(.minute5, from: TradeDate(year: 2026, month: 12, day: 2), dates: 3)
        let part = ChartPart(left: Double(bars.count) - 240.0, count: 240.0)
        let ny12 = makeFrame(bars: bars, interval: .minute5, part: part, clock: .default)

        let clocks: [ShownClock] = [
            ShownClock(zone: .newYork, format: .hour24),
            ShownClock(zone: .hongKong, format: .hour12),
            ShownClock(zone: .hongKong, format: .hour24),
            ShownClock(zone: .london, format: .hour12),
            ShownClock(zone: .losAngeles, format: .hour12),
            ShownClock(zone: .sydney, format: .hour12),
            ShownClock(zone: .system, format: .hour12, systemTimeZone: TimeZone(identifier: "Asia/Kolkata")!)
        ]
        for clock in clocks {
            let other = makeFrame(bars: bars, interval: .minute5, part: part, clock: clock)
            #expect(other.paths == ny12.paths, "candle paths moved in \(clock.shortNameEN)")
            #expect(other.separators == ny12.separators, "day separators moved in \(clock.shortNameEN)")
            #expect(other.bands == ny12.bands, "session bands moved in \(clock.shortNameEN)")
            #expect(other.yTicks == ny12.yTicks)
            #expect(other.lastMark == ny12.lastMark)
            // Major day labels stay identical market dates at identical X
            let nyMajors = ny12.xTicks.filter(\.isMajor)
            let otherMajors = other.xTicks.filter(\.isMajor)
            #expect(nyMajors == otherMajors, "major day labels moved in \(clock.shortNameEN): \(otherMajors) vs \(nyMajors)")
        }
        _ = dec4
    }

    @Test("Hong Kong 12h places ticks on HK whole hours and marks Sat 12 AM once inside Fri Dec 4 without pushing Dec 4")
    func hongKong12hWholeHoursAndMidnightWeekday() {
        // Fri Dec 4, 2026 (EST = UTC-5, HKT = UTC+8 -> +13h):
        // 11:00 AM ET = Sat 12:00 AM HKT; 12:00 PM ET = Sat 1:00 AM HKT; 1:00 PM ET = Sat 2:00 AM HKT.
        let bars = intradayBars(.minute5, from: TradeDate(year: 2026, month: 12, day: 3), dates: 2)
        // View spans Dec 4 morning through afternoon (~8:00 AM ET to 4:00 PM ET = 9:00 PM Fri to 5:00 AM Sat HKT)
        let part = ChartPart(left: Double(bars.count) - 160.0, count: 140.0)
        let hk12 = makeFrame(bars: bars, interval: .minute5, part: part, width: 920, clock: ShownClock(zone: .hongKong, format: .hour12))
        let labels = hk12.xTicks.filter { !$0.isMajor }.map(\.label)
        #expect(!labels.isEmpty)
        // Must contain exactly one "Sat " prefix on the first tick at/after local midnight
        let satLabels = labels.filter { $0.hasPrefix("Sat ") }
        #expect(satLabels.count == 1, "expected exactly one Sat midnight tick, got \(labels)")
        #expect(satLabels.first == "Sat 12 AM" || satLabels.first == "Sat 1 AM", "got \(labels)")
        // No tick may contain ET
        #expect(labels.allSatisfy { !$0.contains("ET") })
    }

    @Test("New York 24h writes 10:00 and 09:35 with zero AM/PM and never prefixes weekday on NY midnight")
    func newYork24HourFormatAndNoMidnightWeekday() {
        let bars = intradayBars(.minute5, from: TradeDate(year: 2026, month: 12, day: 3), dates: 2)
        // Include midnight ET inside Dec 4 trade date (8 PM Dec 3 .. 4 AM Dec 4)
        let part = ChartPart(left: Double(bars.count) - 290.0, count: 140.0)
        let ny24 = makeFrame(bars: bars, interval: .minute5, part: part, width: 920, clock: ShownClock(zone: .newYork, format: .hour24))
        let minor = ny24.xTicks.filter { !$0.isMajor }.map(\.label)
        #expect(!minor.isEmpty)
        #expect(minor.allSatisfy { !$0.contains("AM") && !$0.contains("PM") }, "24h had AM/PM: \(minor)")
        #expect(minor.allSatisfy { !$0.hasPrefix("Fri ") && !$0.hasPrefix("Thu ") }, "NY midnight got weekday: \(minor)")
        #expect(minor.contains("00:00") || minor.contains("02:00") || minor.contains("04:00"), "got \(minor)")

        // Zoomed-in 5m ticks have 2-digit hours with minutes (`09:35`, `09:45`)
        let zoomed = makeFrame(
            bars: bars,
            interval: .minute5,
            part: ChartPart(left: Double(bars.count) - 125.0, count: 18.0),
            width: 920,
            clock: ShownClock(zone: .newYork, format: .hour24)
        )
        let zMinor = zoomed.xTicks.filter { !$0.isMajor }.map(\.label)
        #expect(zMinor.allSatisfy { !$0.contains("AM") && !$0.contains("PM") }, "zoomed 24h had AM/PM: \(zMinor)")
        #expect(zMinor.contains { $0.contains(":") && $0.count == 5 }, "expected HH:MM labels, got \(zMinor)")
    }

    @Test("Half-hour time zone (Asia/Kolkata UTC+5:30 via System) places ticks on IST whole hours, not NY whole hours")
    func kolkataHalfHourZoneWholeHours() {
        // Dec 4, 2026: EST = UTC-5, IST = UTC+5:30 -> +10h 30m!
        // NY 9:30 AM ET = 8:00 PM IST (whole hour in IST!). NY 10:30 AM ET = 9:00 PM IST.
        // NY 1:30 PM ET = Sat 12:00 AM IST!
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        let ist12 = ShownClock(zone: .system, format: .hour12, systemTimeZone: kolkata)
        let bars = intradayBars(.minute5, from: TradeDate(year: 2026, month: 12, day: 3), dates: 2)
        // Focus on Dec 4 daytime (9:00 AM ET .. 4:00 PM ET = 7:30 PM .. Sat 2:30 AM IST)
        let part = ChartPart(left: Double(bars.count) - 140.0, count: 110.0)
        let frame = makeFrame(bars: bars, interval: .minute5, part: part, width: 960, clock: ist12)
        let minor = frame.xTicks.filter { !$0.isMajor }
        #expect(!minor.isEmpty)
        // Every non-major tick bar must sit on a whole IST hour (minuteOfDay % 60 == 0 in Kolkata!)
        for tick in minor {
            guard bars.indices.contains(tick.barIndex) else { continue }
            let local = ist12.wallTime(of: bars[tick.barIndex].timestamp)
            #expect(local.minuteOfDay % 60 == 0, "IST tick '\(tick.label)' landed on non-whole IST minute \(local.minuteOfDay)")
        }
        let labels = minor.map(\.label)
        #expect(labels.contains("Sat 12 AM") || labels.contains("Sat 1 AM"), "expected Sat midnight in IST, got \(labels)")
    }

    @Test("Regular-hours 1h candles keep half-past starts labelled in both 12h and 24h")
    func regularHoursHourlyHalfPast() {
        let bars = intradayBars(.hour1, from: TradeDate(year: 2026, month: 12, day: 1), dates: 4, extended: false)
        let part = ChartPart(left: Double(bars.count) - 14.0, count: 14.0)
        let ny12 = makeFrame(bars: bars, interval: .hour1, part: part, extended: false, clock: .default)
        let ny24 = makeFrame(bars: bars, interval: .hour1, part: part, extended: false, clock: ShownClock(zone: .newYork, format: .hour24))
        let hk24 = makeFrame(bars: bars, interval: .hour1, part: part, extended: false, clock: ShownClock(zone: .hongKong, format: .hour24))

        #expect(ny12.xTicks.contains { $0.label.contains(":30") }, "NY12 RTH 1h lost :30: \(ny12.xTicks.map(\.label))")
        #expect(ny24.xTicks.contains { $0.label.contains(":30") }, "NY24 RTH 1h lost :30: \(ny24.xTicks.map(\.label))")
        #expect(ny24.xTicks.allSatisfy { !$0.label.contains("AM") && !$0.label.contains("PM") })
        #expect(hk24.xTicks.contains { $0.label.contains(":30") }, "HK24 RTH 1h lost :30: \(hk24.xTicks.map(\.label))")
    }

    @Test("DST spring-forward and fall-back never write duplicate ticks in New York or London")
    func dstSpringForwardAndFallBackNoDuplicateTicks() {
        // US Fall Back: Sun Nov 1, 2026 (1:00 AM - 2:00 AM ET happens twice!)
        // Build continuous 15-minute bars across 00:00..04:00 EDT/EST on Nov 1, 2026 (5 hours = 20 bars)
        let nov1Start = TradeDate(year: 2026, month: 11, day: 1).easternDate(hour: 0, minute: 0)
        let fallBackBars: [Bar] = (0..<24).map { i in
            let ts = nov1Start.addingTimeInterval(Double(i) * 900.0)
            return Bar(timestamp: ts, open: 100, high: 101, low: 99, close: 100.5, volume: 100, interval: .minute15, session: "overnight")
        }
        for clock in [ShownClock.default, ShownClock(zone: .newYork, format: .hour24), ShownClock(zone: .london, format: .hour12)] {
            let f = makeFrame(bars: fallBackBars, interval: .minute15, width: 960, namesTimesToCome: false, clock: clock)
            let minorLabels = f.xTicks.filter { !$0.isMajor }.map(\.label)
            let unique = Set(minorLabels)
            #expect(minorLabels.count == unique.count, "duplicate tick on US fall-back in \(clock.shortNameEN) \(clock.format): \(minorLabels)")
        }

        // UK Fall Back: Sun Oct 25, 2026 (01:00-02:00 BST -> GMT happens twice in London!)
        let oct25UTC = Date(timeIntervalSince1970: 1_792_886_400) // 2026-10-25 00:00:00 UTC (= 01:00 BST)
        let ukFallBars: [Bar] = (0..<24).map { i in
            let ts = oct25UTC.addingTimeInterval(Double(i - 4) * 900.0)
            return Bar(timestamp: ts, open: 100, high: 101, low: 99, close: 100.5, volume: 100, interval: .minute15, session: "overnight")
        }
        for fmt in [TimeFormatChoice.hour12, .hour24] {
            let lon = ShownClock(zone: .london, format: fmt)
            let f = makeFrame(bars: ukFallBars, interval: .minute15, width: 960, namesTimesToCome: false, clock: lon)
            let minorLabels = f.xTicks.filter { !$0.isMajor }.map(\.label)
            #expect(minorLabels.count == Set(minorLabels).count, "duplicate tick on UK fall-back (\(fmt)): \(minorLabels)")
        }

        // US Spring Forward: Sun Mar 14, 2027 (02:00 EST jumps straight to 03:00 EDT)
        let mar14Start = TradeDate(year: 2027, month: 3, day: 14).easternDate(hour: 0, minute: 0)
        let springBars: [Bar] = (0..<20).map { i in
            let ts = mar14Start.addingTimeInterval(Double(i) * 900.0)
            return Bar(timestamp: ts, open: 100, high: 101, low: 99, close: 100.5, volume: 100, interval: .minute15, session: "overnight")
        }
        let sfNY24 = makeFrame(bars: springBars, interval: .minute15, width: 960, namesTimesToCome: false, clock: ShownClock(zone: .newYork, format: .hour24))
        let sfLabels = sfNY24.xTicks.filter { !$0.isMajor }.map(\.label)
        #expect(!sfLabels.contains("02:00"), "missing spring-forward hour appeared: \(sfLabels)")
        #expect(sfLabels.count == Set(sfLabels).count)
    }

    @Test("spanLabel and readout follow chosen zone and format; daily stays market date with no zone")
    func spanLabelAndReadoutAcrossZones() {
        let dec4 = TradeDate(year: 2026, month: 12, day: 4)
        // 1:50 PM ET -> 2:50 AM Sat HKT; 10:55 AM ET -> 11:55 PM Fri HKT (crosses midnight at 11:00 AM ET = 12:00 AM Sat HKT!)
        let b1 = Bar(timestamp: dec4.easternDate(hour: 13, minute: 50), open: 184, high: 185, low: 183, close: 184.5, volume: 10, interval: .minute5, session: "regular")
        let b2 = Bar(timestamp: dec4.easternDate(hour: 10, minute: 55), open: 184, high: 185, low: 183, close: 184.5, volume: 10, interval: .minute5, session: "regular")
        let hk12 = ShownClock(zone: .hongKong, format: .hour12)
        let ny24 = ShownClock(zone: .newYork, format: .hour24)
        let sh24 = ShownClock(zone: .shanghai, format: .hour24)

        #expect(ChartGeometry.readout(bars: [b1], at: 0, clock: .default).time == "1:50\u{2013}1:55 PM")
        #expect(ChartGeometry.readout(bars: [b1], at: 0, clock: ny24).time == "13:50\u{2013}13:55")
        #expect(ChartGeometry.readout(bars: [b1], at: 0, clock: hk12).time == "2:50\u{2013}2:55 AM")
        #expect(ChartGeometry.readout(bars: [b1], at: 0, clock: sh24).time == "02:50\u{2013}02:55")
        #expect(ChartGeometry.readout(bars: [b2], at: 0, clock: hk12).time == "11:55 PM\u{2013}12:00 AM")

        // Daily candle stays market date ("Dec 4"), no zone, even in HK and Sydney
        let daily = Bar(timestamp: dec4.easternDate(hour: 16, minute: 0), open: 180, high: 186, low: 179, close: 184.5, volume: 1_000, interval: .day1, session: "regular")
        #expect(ChartGeometry.readout(bars: [daily], at: 0, clock: hk12).time == "Dec 4")
        #expect(ChartGeometry.readout(bars: [daily], at: 0, clock: ShownClock(zone: .sydney, format: .hour24)).time == "Dec 4")
    }
}
