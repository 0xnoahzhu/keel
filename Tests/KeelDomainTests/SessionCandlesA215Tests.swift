import Foundation
import Testing
@testable import KeelDomain

/// A215: a candle of an hour or longer counts from the beginning of its session and ends with it (`design/docs/HOURS-SPEC.md` §3).
/// Every time below is written by hand, from the table of the specification.
@Suite("A215: candles of hours begin anew with each session")
struct SessionCandlesA215Tests {
    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        let interval: BarInterval
        /// `"8 PM"` of the evening before is `-4`; `9.5` is 9:30 AM. The last one is the end of the last candle.
        let starts: [Double]
        var day = TradeDate(year: 2026, month: 12, day: 8)
        var schedule = SessionSchedule.usEquities
        var extended = true
        var testDescription: String { "\(interval.rawValue), \(name)" }
    }

    /// Half hours of a trade date, as IB sends them: only where something is traded.
    static func halfHours(from first: Double, to last: Double, day: TradeDate, schedule: SessionSchedule, extended: Bool = true) -> [Bar] {
        let start = day.easternDate(minuteOfDay: 0).addingTimeInterval(first * 3_600)
        let count = Int((last - first) * 2)
        return (0..<count).compactMap { index in
            let moment = start.addingTimeInterval(Double(index) * 1_800)
            let kind = schedule.session(at: moment)
            guard kind != .closed, extended || kind == .regular else { return nil }
            let price = 100 + Double((index * 37) % 23)
            return Bar(
                timestamp: moment, open: price, high: price + Double(index % 5), low: price - Double(index % 4), close: price + 0.5,
                volume: 100 + index, vwap: price + 0.25, tradeCount: 10 + index, interval: .minute30, session: kind.rawValue
            )
        }
    }

    private static let half = TradeDate(year: 2026, month: 12, day: 24)
    private static let options = SessionSchedule(profile: .extendedOptions, hasEarlySession: false)

    static let cases: [Case] = [
        Case(name: "normal day", interval: .hour1, starts: [
            -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 9.5, 10.5, 11.5, 12.5, 13.5, 14.5, 15.5, 16, 17, 18, 19, 20,
        ]),
        Case(name: "normal day", interval: .hour2, starts: [-4, -2, 0, 2, 4, 6, 8, 9.5, 11.5, 13.5, 15.5, 16, 18, 20]),
        Case(name: "normal day", interval: .hour3, starts: [-4, -1, 2, 4, 7, 9.5, 12.5, 15.5, 16, 19, 20]),
        Case(name: "normal day", interval: .hour4, starts: [-4, 0, 4, 8, 9.5, 13.5, 16, 20]),
        Case(name: "normal day", interval: .hour8, starts: [-4, 4, 9.5, 16, 20]),
        Case(name: "half day", interval: .hour1, starts: [
            -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 9.5, 10.5, 11.5, 12.5, 13, 14, 15, 16, 17,
        ], day: half),
        Case(name: "half day", interval: .hour2, starts: [-4, -2, 0, 2, 4, 6, 8, 9.5, 11.5, 13, 15, 17], day: half),
        Case(name: "half day", interval: .hour3, starts: [-4, -1, 2, 4, 7, 9.5, 12.5, 13, 16, 17], day: half),
        Case(name: "half day", interval: .hour4, starts: [-4, 0, 4, 8, 9.5, 13, 17], day: half),
        Case(name: "half day", interval: .hour8, starts: [-4, 4, 9.5, 13, 17], day: half),
        Case(name: "regular hours", interval: .hour1, starts: [9.5, 10.5, 11.5, 12.5, 13.5, 14.5, 15.5, 16], extended: false),
        Case(name: "regular hours", interval: .hour2, starts: [9.5, 11.5, 13.5, 15.5, 16], extended: false),
        Case(name: "regular hours", interval: .hour3, starts: [9.5, 12.5, 15.5, 16], extended: false),
        Case(name: "regular hours", interval: .hour4, starts: [9.5, 13.5, 16], extended: false),
        Case(name: "regular hours", interval: .hour8, starts: [9.5, 16], extended: false),
        Case(name: "regular hours of a half day", interval: .hour4, starts: [9.5, 13], day: half, extended: false),
        Case(name: "index", interval: .hour4, starts: [9.5, 13.5, 16], schedule: .usIndices, extended: false),
    ]

    @Test("Every cell of the table", arguments: cases)
    func table(item: Case) {
        let parts = Self.halfHours(from: -4, to: 20, day: item.day, schedule: item.schedule, extended: item.extended)
        let folded = BarFolding.fold(parts, into: item.interval, schedule: item.schedule)
        let midnight = item.day.easternDate(minuteOfDay: 0)
        #expect(folded.map { $0.timestamp.timeIntervalSince(midnight) / 3_600 } == Array(item.starts.dropLast()), "\(item.testDescription)")
        // Each ends where the next one begins, the last one with its session: also the one that still runs.
        let ends = folded.indices.map {
            ChartGeometry.candleEnd(
                of: Array(folded[...$0]), at: $0, interval: item.interval, extendedHours: item.extended, schedule: item.schedule
            ).timeIntervalSince(midnight) / 3_600
        }
        #expect(ends == Array(item.starts.dropFirst()), "\(item.testDescription)")
        for bar in folded {
            #expect(item.schedule.session(at: bar.timestamp).rawValue == bar.session)
        }
        // No candle, once it has begun, takes in a half hour of another session; Early and Overnight are one night.
        for bar in folded.indices {
            let sessions = parts.filter { $0.timestamp >= folded[bar].timestamp && (bar + 1 == folded.count || $0.timestamp < folded[bar + 1].timestamp) }
                .map { $0.session == "early" ? "overnight" : $0.session }
            #expect(Set(sessions).count == 1)
        }
    }

    @Test("Options and indexes with a session of their own from 4:00 or 4:15 PM and an early one")
    func ownHours() {
        let day = TradeDate(year: 2026, month: 12, day: 8), midnight = day.easternDate(minuteOfDay: 0)
        func starts(_ interval: BarInterval) -> [Double] {
            let parts = Self.halfHours(from: 7.5, to: 16.5, day: day, schedule: Self.options)
            return BarFolding.fold(parts, into: interval, schedule: Self.options).map { $0.timestamp.timeIntervalSince(midnight) / 3_600 }
        }
        #expect(starts(.hour1) == [7.5, 8.5, 9.5, 10.5, 11.5, 12.5, 13.5, 14.5, 15.5, 16])
        #expect(starts(.hour4) == [7.5, 9.5, 13.5, 16])
        var candles = SessionCandles(.hour1, schedule: Self.options)
        // From 8:30 to 9:25 AM, and the last quarter of an hour to 4:15 PM.
        let morning = candles?.slot(at: day.easternDate(minuteOfDay: 8 * 60 + 40)), evening = candles?.slot(at: day.easternDate(minuteOfDay: 16 * 60 + 5))
        #expect(morning?.end == day.easternDate(minuteOfDay: 9 * 60 + 25))
        #expect(evening?.end == day.easternDate(minuteOfDay: 16 * 60 + 15))
    }

    @Test("Friday to Monday: the weekend counts from Friday 8 PM, the night behind it from 9 PM on Sunday")
    func weekend() {
        let monday = TradeDate(year: 2026, month: 12, day: 21), midnight = monday.easternDate(minuteOfDay: 0)
        let parts = Self.halfHours(from: -52, to: 20, day: monday, schedule: .usEquities)
        func starts(_ interval: BarInterval) -> [Double] {
            BarFolding.fold(parts, into: interval).map { $0.timestamp.timeIntervalSince(midnight) / 3_600 }
        }
        // 49 hours: twelve candles of four hours and one of an hour.
        #expect(starts(.hour4) == [-52, -48, -44, -40, -36, -32, -28, -24, -20, -16, -12, -8, -4, -3, 0, 4, 8, 9.5, 13.5, 16])
        #expect(starts(.hour8) == [-52, -44, -36, -28, -20, -12, -4, -3, 4, 9.5, 16])
        #expect(starts(.hour1).count == 49 + 7 + 6 + 7 + 4)
    }

    private static func slot(_ candles: inout SessionCandles, _ moment: Date) throws -> SessionCandles.Slot {
        let slot = candles.slot(at: moment)
        return try #require(slot)
    }

    @Test("The clock in New York decides when the clocks change")
    func clocks() throws {
        // Sunday, November 7, 2027: 1:00 to 2:00 AM comes twice. It lies in the weekend.
        let sunday = TradeDate(year: 2027, month: 11, day: 7)
        var hours = try #require(SessionCandles(.hour1, schedule: .usEquities))
        let first = sunday.easternDate(minuteOfDay: 60), second = first.addingTimeInterval(3_600)
        #expect(EasternWallTime(date: second).minuteOfDay == 60)
        let firstSlot = try Self.slot(&hours, first.addingTimeInterval(600)), secondSlot = try Self.slot(&hours, second.addingTimeInterval(600))
        #expect(firstSlot == SessionCandles.Slot(start: first, end: second))
        #expect(secondSlot == SessionCandles.Slot(start: second, end: second.addingTimeInterval(3_600)))
        var four = try #require(SessionCandles(.hour4, schedule: .usEquities))
        let long = try Self.slot(&four, second)
        #expect(EasternWallTime(date: long.start).minuteOfDay == 0 && EasternWallTime(date: long.end).minuteOfDay == 240)
        #expect(long.end.timeIntervalSince(long.start) == 5 * 3_600)

        // Sunday, March 14, 2027: 2:00 to 3:00 AM is missing.
        let spring = TradeDate(year: 2027, month: 3, day: 14)
        let short = try Self.slot(&four, spring.easternDate(minuteOfDay: 200))
        #expect(EasternWallTime(date: short.start).minuteOfDay == 0 && EasternWallTime(date: short.end).minuteOfDay == 240)
        #expect(short.end.timeIntervalSince(short.start) == 3 * 3_600)
        // The Monday behind both is a day like any other.
        for day in [sunday.addingCalendarDays(1), spring.addingCalendarDays(1)] {
            for (at, from, to) in [(4.0, 4.0, 8.0), (9, 8, 9.5), (9.5, 9.5, 13.5), (15.9, 13.5, 16), (19, 16, 20)] {
                let slot = try Self.slot(&four, day.easternDate(minuteOfDay: Int(at * 60)))
                #expect(EasternWallTime(date: slot.start).minuteOfDay == Int(from * 60) && EasternWallTime(date: slot.end).minuteOfDay == Int(to * 60))
            }
        }
    }

    @Test("What a candle says is what its half hours say", arguments: [BarInterval.hour1, .hour2, .hour3, .hour4, .hour8])
    func sums(interval: BarInterval) {
        var parts = Self.halfHours(from: -4, to: 20, day: TradeDate(year: 2026, month: 12, day: 8), schedule: .usEquities)
        // Nothing was traded from 10:00 to 10:30 AM and from 4:00 to 4:30 PM.
        parts.removeAll { [600, 960].contains(EasternWallTime(date: $0.timestamp).minuteOfDay) }
        let folded = BarFolding.fold(parts, into: interval)
        #expect(folded.reduce(0) { $0 + $1.volume } == parts.reduce(0) { $0 + $1.volume })
        #expect(folded.compactMap(\.tradeCount).reduce(0, +) == parts.compactMap(\.tradeCount).reduce(0, +))
        for (index, bar) in folded.enumerated() {
            let own = parts.filter { $0.timestamp >= bar.timestamp && (index + 1 == folded.count || $0.timestamp < folded[index + 1].timestamp) }
            #expect(bar.open == own.first?.open && bar.close == own.last?.close)
            #expect(bar.high == own.map(\.high).max() && bar.low == own.map(\.low).min())
            #expect(bar.interval == interval)
            let worth = own.reduce(0) { $0 + ($1.vwap ?? 0) * Double($1.volume) }
            #expect(abs((bar.vwap ?? 0) - worth / Double(bar.volume)) < 1e-9)
        }
        // A candle whose first half hour is missing still bears the time its session began.
        #expect(folded.contains { EasternWallTime(date: $0.timestamp).minuteOfDay == 960 })
    }

    @Test("No shading covers the regular session, and night, pre-market and after-hours end where a candle ends", arguments: [BarInterval.hour1, .hour2, .hour3, .hour4, .hour8])
    func shading(interval: BarInterval) {
        let parts = Self.halfHours(from: -4, to: 20, day: TradeDate(year: 2026, month: 12, day: 8), schedule: .usEquities)
        let bars = BarFolding.fold(parts, into: interval)
        var options = ChartFrameOptions(gapRight: 3, interval: interval, schedule: .usEquities)
        options.extendedHours = true
        let frame = ChartGeometry.frame(bars: bars, box: ChartBox(width: 1_200, height: 400), options: options)
        let regular = bars.indices.filter { bars[$0].session == "regular" }
        let from = frame.x(forBarAt: regular[0]) - frame.step / 2, to = frame.x(forBarAt: regular[regular.count - 1]) + frame.step / 2
        #expect(!frame.bands.isEmpty)
        for band in frame.bands {
            #expect(band.x + band.width <= from + 0.11 || band.x >= to - 0.11, "\(band.session) \(band.x) \(band.width), regular \(from) to \(to)")
        }
        #expect(frame.bands.contains { $0.session == .pre && abs($0.x + $0.width - from) < 0.11 })
        #expect(frame.bands.contains { $0.session == .after && abs($0.x - to) < 0.11 })
    }

    @Test("The running candle ends with its session, and what comes behind it begins there")
    func running() throws {
        let day = TradeDate(year: 2026, month: 12, day: 8)
        let all = Self.halfHours(from: -4, to: 20, day: day, schedule: .usEquities)
        for (now, end) in [(8.5, 9.5), (9.25, 9.5), (13.4, 13.5), (13.6, 16), (15.9, 16), (19.5, 20)] {
            let moment = day.easternDate(minuteOfDay: Int(now * 60))
            let bars = BarFolding.fold(all.filter { $0.timestamp <= moment }, into: .hour4)
            #expect(ChartGeometry.endOfCandle(bars, interval: .hour4, extendedHours: true, at: moment, schedule: .usEquities)
                == day.easternDate(minuteOfDay: Int(end * 60)), "at \(now)")
        }
        let morning = BarFolding.fold(all.filter { $0.timestamp < day.easternDate(minuteOfDay: 570) }, into: .hour4)
        let days = CandleDays.of(morning, interval: .hour4, extendedHours: true, schedule: .usEquities)
        #expect((0..<4).compactMap { days.futureCandle(at: $0).map { EasternWallTime(date: $0.start).minuteOfDay } } == [570, 810, 960, 1_200])
        #expect(ChartGeometry.spanLabel(of: morning, at: morning.count, interval: .hour4, extendedHours: true) == "9:30 AM\u{2013}1:30 PM")
        #expect(ChartGeometry.spanLabel(of: morning, at: morning.count - 1, interval: .hour4, extendedHours: true) == "8:00\u{2013}9:30 AM")
    }

    @Test("Lengths that a session does not cut stay as they were")
    func others() {
        for interval in BarInterval.allCases where ![.hour1, .hour2, .hour3, .hour4, .hour8].contains(interval) {
            #expect(SessionCandles(interval, schedule: .usEquities) == nil)
        }
        #expect(SessionCandles.perDay(.hour4, extendedHours: true, schedule: .usEquities).map { [$0.candles, $0.halfHours] } == [7, 48])
        #expect(SessionCandles.perDay(.hour1, extendedHours: false, schedule: .usEquities).map { [$0.candles, $0.halfHours] } == [7, 13])
    }

    // MARK: - Alerts

    /// Five-minute bars of `days`, quiet but for `jump`: from then on the price stands ten higher.
    private static func fiveMinutes(_ days: [TradeDate], jump: Date? = nil) -> [Bar] {
        let schedule = SessionSchedule.usEquities
        return days.flatMap { day -> [Bar] in
            let start = day.easternDate(minuteOfDay: 0).addingTimeInterval(-3 * 3_600)
            return (0..<(23 * 12)).compactMap { index -> Bar? in
                let moment = start.addingTimeInterval(Double(index) * 300)
                let kind = schedule.session(at: moment)
                guard kind != .closed else { return nil }
                let hour = Int(moment.timeIntervalSince(start) / 3_600)
                let price = 100 + (hour.isMultiple(of: 2) ? 0.3 : -0.3) + (jump.map { moment >= $0 } == true ? 10 : 0)
                return Bar(timestamp: moment, open: price, high: price + 0.1, low: price - 0.1, close: price, volume: 100, interval: .minute5, session: kind.rawValue)
            }
        }
    }

    @Test("An alert on candles of an hour is judged when the candle of the chart ends: at 1:30 PM, at 4:00 PM and at 9:30 AM", arguments: [
        (12.75, 13.5), (15.75, 16.0), (9.25, 9.5),
    ])
    func alerts(jump: Double, end: Double) throws {
        let day = TradeDate(year: 2026, month: 12, day: 9), eve = TradeDate(year: 2026, month: 12, day: 8)
        let all = Self.fiveMinutes([eve, day], jump: day.easternDate(minuteOfDay: Int(jump * 60)))
        let rule = try AlertRule(
            id: "hour", subject: .stock("NVDA", minTick: 0.01),
            condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")], indicatorTiming: .onBarClose),
            hours: .allSessions
        )
        var state = AlertEngineState(rules: [rule])
        var sounded: [Double] = []
        // A look every five minutes, with the bars that were over by then.
        for minute in stride(from: 9 * 60, through: 17 * 60, by: 5) {
            let now = day.easternDate(minuteOfDay: minute)
            let result = AlertEvaluator.evaluate(state: state, snapshot: AlertMarketSnapshot(
                timestamp: now, barsBySeries: [AlertBarSeriesKey(symbol: "NVDA", interval: .minute5): all.filter { $0.timestamp < now }]
            ))
            state = result.state
            if !result.deliveries.isEmpty { sounded.append(Double(minute) / 60) }
        }
        #expect(sounded == [end])
    }

    @Test("New Alert, the running alerts and the chart have the same hours")
    func sameHoursEverywhere() {
        let half = TradeDate(year: 2026, month: 12, day: 24)
        let days = [TradeDate(year: 2026, month: 12, day: 23), half]
        let five = Self.fiveMinutes(days), chart = BarFolding.fold(five, into: .hour1)
        let shown = AlertPreviewDataset(symbol: "NVDA", hours: .allSessions, fiveMinuteBars: five, currentTradeDate: half, schedule: .usEquities).oneHourBars.map(\.bar)
        #expect(!shown.isEmpty)
        #expect(shown.map(\.timestamp) == chart.suffix(shown.count).map(\.timestamp))
        #expect(shown.map(\.close) == chart.suffix(shown.count).map(\.close) && shown.map(\.high) == chart.suffix(shown.count).map(\.high))
    }

    @Test("A stretch without a connection leaves an alert open as soon as two candles ended in it", arguments: [
        (15.25, 15.75, false), (15.25, 16.1, true), (10.75, 11.25, false), (8.9, 9.6, true),
    ])
    func missed(from: Double, to: Double, isOpen: Bool) throws {
        let day = TradeDate(year: 2026, month: 12, day: 9)
        let rule = try AlertRule(
            id: "hour", subject: .stock("NVDA", minTick: 0.01),
            condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")], indicatorTiming: .onBarClose),
            hours: .allSessions
        )
        let start = day.easternDate(minuteOfDay: Int(from * 60)), end = day.easternDate(minuteOfDay: Int(to * 60))
        #expect(MissedAlertScanner.leavesOpen(rule, from: start, to: end) == isOpen)
    }

    @Test("A replayed moment inside a candle of four hours: it has what was traded by then, and ends with its session")
    func replayed() throws {
        let day = TradeDate(year: 2026, month: 12, day: 9), schedule = SessionSchedule.usEquities
        func bar(_ minute: Int, _ interval: BarInterval) -> Bar {
            let price = 100 + Double(minute) / 100, start = day.easternDate(minuteOfDay: minute)
            return Bar(timestamp: start, open: price, high: price, low: price, close: price, volume: 10, interval: interval, session: schedule.session(at: start).rawValue)
        }
        let halves = stride(from: 240, to: 1_200, by: 30).map { bar($0, .minute30) }, minutes = (240..<1_200).map { bar($0, .minute1) }
        for (moment, start, close) in [(671, 570, 670), (810, 570, 780), (811, 810, 810), (960, 810, 930), (569, 480, 568)] {
            let shown = BarFolding.fold(
                ReplayBars.cut(halves, at: day.easternDate(minuteOfDay: moment), minutes: minutes, regularHoursOnly: false, schedule: schedule), into: .hour4
            )
            let last = try #require(shown.last)
            #expect(last.timestamp == day.easternDate(minuteOfDay: start), "\(moment)")
            #expect(last.close == 100 + Double(close) / 100, "\(moment)")
        }
    }
}
