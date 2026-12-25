import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` `A119`: what a chart says about time: spans, labels under the left edge, the lines of the days and the times to come.
@Suite("Times of candles")
struct TimesOfCandlesTests {
    static let schedule = SessionSchedule.usEquities

    /// Hand-written candle starts of the trade dates from `first` on (never built with `candleEnd`, `A156`).
    static func bars(_ interval: BarInterval, from first: TradeDate, dates: Int, isExtended: Bool = true) -> [Bar] {
        var (bars, date) = ([Bar](), first)
        func append(_ day: TradeDate, _ minute: Int, _ session: SessionKind) {
            let price = 100 + Double(bars.count % 9)
            bars.append(Bar(
                timestamp: day.easternDate(minuteOfDay: minute), open: price, high: price + 1, low: price - 1,
                close: price + 0.5, volume: 10, interval: interval, session: session.rawValue
            ))
        }
        for _ in 0..<dates {
            let prev = date.addingCalendarDays(-1)
            let isHalf = schedule.isHalfDay(date)
            let regClose = isHalf ? 13 * 60 : 16 * 60
            let extClose = isHalf ? 17 * 60 : 20 * 60
            switch interval {
            case .minute5, .minute15:
                let step = interval == .minute5 ? 5 : 15
                if isExtended {
                    for m in stride(from: 21 * 60, to: 24 * 60, by: step) { append(prev, m, .overnight) }
                    for m in stride(from: 0, to: 4 * 60, by: step) { append(date, m, .overnight) }
                    for m in stride(from: 4 * 60, to: 570, by: step) { append(date, m, .pre) }
                    for m in stride(from: 570, to: regClose, by: step) { append(date, m, .regular) }
                    for m in stride(from: regClose, to: extClose, by: step) { append(date, m, .after) }
                } else {
                    for m in stride(from: 570, to: regClose, by: step) { append(date, m, .regular) }
                }
            case .hour1:
                if isExtended {
                    for h in [21, 22, 23] { append(prev, h * 60, .overnight) }
                    for h in 0..<(extClose / 60) {
                        let m = h * 60
                        let session: SessionKind = m < 240 ? .overnight : (m < 570 ? .pre : (m < regClose ? .regular : .after))
                        append(date, m, session)
                    }
                } else {
                    append(date, 570, .regular)
                    for h in 10..<(regClose / 60) { append(date, h * 60, .regular) }
                }
            case .hour4:
                let isEDT = TradeDate.easternTimeZone.secondsFromGMT(for: date.easternDate(hour: 12, minute: 0)) == -14_400
                if isExtended {
                    let prevHours = isEDT ? [21] : [21, 23]
                    for h in prevHours { append(prev, h * 60, .overnight) }
                    let dayHours = isEDT ? [0, 4, 8, 12, 16] : [3, 7, 11, 15, 19]
                    for h in dayHours where h * 60 < extClose {
                        let m = h * 60
                        let session: SessionKind = m < 240 ? .overnight : (m < 570 ? .pre : (m < regClose ? .regular : .after))
                        append(date, m, session)
                    }
                } else {
                    let starts = isEDT ? [570, 12 * 60] : [570, 11 * 60, 15 * 60]
                    for m in starts where m < regClose { append(date, m, .regular) }
                }
            default:
                append(date, 570, .regular)
            }
            date = schedule.nextTradingDay(after: date)
        }
        return bars
    }

    private func wall(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> EasternWallTime {
        EasternWallTime(calendarDate: TradeDate(year: 2026, month: month, day: day), minuteOfDay: hour * 60 + minute)
    }

    private func frame(_ bars: [Bar], _ interval: BarInterval, _ part: ChartPart, width: Double = 900, today: TradeDate? = nil) -> ChartFrame {
        var options = ChartFrameOptions(gapRight: 3, interval: interval)
        options.part = part
        options.namesTimesToCome = true
        options.today = today
        return ChartGeometry.frame(bars: bars, box: ChartBox(width: width, height: 400), options: options)
    }

    @Test("A candle is named by its whole span, cut short only where nothing trades (close, half day, or regular hours)")
    func spans() {
        func span(_ wall: EasternWallTime, _ interval: BarInterval, extended: Bool = true) -> String {
            ChartGeometry.spanLabel(wall, interval: interval, extendedHours: extended)
        }
        #expect(span(wall(4, 15, 45), .minute15) == "3:45\u{2013}4:00 PM")
        #expect(span(wall(4, 9, 30), .minute5) == "9:30\u{2013}9:35 AM")
        #expect(span(wall(4, 9), .hour1) == "9:00\u{2013}10:00 AM")
        #expect(span(wall(4, 10), .hour1) == "10:00\u{2013}11:00 AM")
        #expect(span(wall(4, 11), .hour1) == "11:00 AM\u{2013}12:00 PM")
        #expect(span(wall(4, 15), .hour1) == "3:00\u{2013}4:00 PM")
        #expect(span(wall(4, 9, 30), .hour1, extended: false) == "9:30\u{2013}10:00 AM")
        #expect(span(wall(4, 13, 30), .hour4, extended: false) == "1:30\u{2013}4:00 PM")
        #expect(span(wall(3, 19), .hour4) == "7:00\u{2013}8:00 PM")
        #expect(span(wall(3, 23), .hour1) == "11:00 PM\u{2013}12:00 AM")
        // Thanksgiving Friday and Christmas Eve close at 1 PM regular / 5 PM extended.
        #expect(span(wall(27, 12, 0, month: 11), .hour1, extended: false) == "12:00\u{2013}1:00 PM")
        #expect(span(wall(27, 16, 0, month: 11), .hour1, extended: true) == "4:00\u{2013}5:00 PM")
        #expect(span(wall(24, 12, 30), .minute30, extended: false) == "12:30\u{2013}1:00 PM")
        #expect(span(wall(4, 15, 59), .minute1) == "3:59 PM")
    }

    @Test("A label stands under the left edge of the candle that begins at its time", arguments: [BarInterval.minute5, .minute15, .hour1])
    func labelsUnderTheLeftEdge(interval: BarInterval) throws {
        let bars = Self.bars(interval, from: TradeDate(year: 2026, month: 11, day: 30), dates: 12)
        let frame = frame(bars, interval, ChartPart(left: Double(bars.count) - 150.3, count: 120))
        #expect(!frame.xTicks.isEmpty)
        for tick in frame.xTicks {
            #expect(abs(tick.x - (frame.x(forBarAt: tick.barIndex) - frame.step / 2)) <= 0.05 + 1e-9)
        }
        // Days and longer keep theirs under the middle.
        let days = (0..<200).map { index in
            Bar(timestamp: TradeDate(year: 2026, month: 1, day: 5).addingCalendarDays(index).easternDate(minuteOfDay: 0), open: 1, high: 2, low: 1, close: 2, volume: 1, interval: .day1)
        }
        let daily = self.frame(days, .day1, ChartPart(left: 40.5, count: 100))
        #expect(daily.separators.isEmpty)
        #expect(daily.xTicks.allSatisfy { abs($0.x - daily.x(forBarAt: $0.barIndex)) <= 0.05 + 1e-9 })
    }

    @Test("A day has a line where it is 90 points wide, else the first of a week, else the first of a month", arguments: [
        (BarInterval.minute5, 500.0, "day"), (.minute15, 200, "day"), (.hour1, 100, "day"), (.hour1, 300, "week"), (.hour4, 140, "week"), (.hour4, 700, "month")
    ])
    func dayLines(interval: BarInterval, count: Double, level: String) throws {
        let bars = Self.bars(interval, from: TradeDate(year: 2026, month: 3, day: 2), dates: interval == .hour4 ? 190 : 40)
        let frame = frame(bars, interval, ChartPart(left: Double(bars.count) - count - 0.4, count: count))
        #expect(!frame.separators.isEmpty)
        var dates = [TradeDate]()
        for line in frame.separators {
            let index = try #require(bars.indices.first { Self.schedule.tradeDate(at: bars[$0].timestamp) == line.tradeDate })
            #expect(abs(line.x - (frame.x(forBarAt: index) - frame.step / 2)) <= 0.05 + 1e-9, "on the left edge of the first candle")
            dates.append(line.tradeDate)
        }
        for (before, next) in zip(dates, dates.dropFirst()) {
            switch level {
            case "day": #expect(next == Self.schedule.nextTradingDay(after: before))
            case "week": #expect(ChartGeometry.mondayEpochDay(of: next) == ChartGeometry.mondayEpochDay(of: before) + 7)
            default: #expect(next.month == before.month % 12 + 1)
            }
        }
        // The name of the day stands at the line on the axis.
        for line in frame.separators where line.x > 60 && line.x < 840 {
            #expect(frame.xTicks.contains { $0.x == line.x && $0.isMajor && $0.label == line.label }, "\(line)")
        }
    }

    @Test("Labels stay on their candles while the chart moves", arguments: [BarInterval.minute5, .hour1, .day1])
    func labelsStandStill(interval: BarInterval) {
        let bars = interval == .day1
            ? (0..<900).map { Bar(timestamp: TradeDate(year: 2024, month: 1, day: 1).addingCalendarDays($0).easternDate(minuteOfDay: 0), open: 1, high: 2, low: 1, close: 2, volume: 1, interval: .day1) }
            : Self.bars(interval, from: TradeDate(year: 2026, month: 8, day: 3), dates: 60)
        func named(_ left: Double) -> [Int: String] {
            let frame = frame(bars, interval, ChartPart(left: left, count: 163.7))
            // The first one can name the day it is of.
            return Dictionary(uniqueKeysWithValues: frame.xTicks.filter { $0.x > 200 && $0.x < 800 }.map { ($0.barIndex, $0.label) })
        }
        var before = named(300)
        for step in 1...80 {
            let now = named(300 + Double(step) * 0.31)
            for (index, label) in now where before[index] != nil { #expect(before[index] == label) }
            #expect(Set(now.keys).symmetricDifference(before.keys).count <= 2)
            before = now
        }
    }

    @Test("Behind the newest candle the axis goes on: over the night in all hours, and to the next open without them")
    func timesToCome() throws {
        let friday = TradeDate(year: 2026, month: 12, day: 4)
        let all = Self.bars(.hour1, from: friday, dates: 1), regular = Self.bars(.hour1, from: friday, dates: 1, isExtended: false)
        func start(_ bars: [Bar], _ behind: Int) -> EasternWallTime? { ChartGeometry.candleStart(bars: bars, at: bars.count - 1 + behind, interval: .hour1) }
        #expect(start(regular, 1) == wall(7, 9, 30) && start(regular, 2) == wall(7, 10, 0))
        #expect(start(regular, 0) == wall(4, 15, 0))
        #expect(Self.schedule.tradeDate(wallTime: try #require(start(all, 1))) == TradeDate(year: 2026, month: 12, day: 7))
        let frame = frame(regular, .hour1, ChartPart(left: 5, count: 30))
        #expect(frame.xTicks.contains { $0.barIndex >= regular.count && $0.label == "Dec 7" })
        let cross = ChartGeometry.crosshair(in: frame, px: frame.x(forBarAt: regular.count + 2) + 1, py: 100)
        #expect(cross.barIndex == regular.count - 1 && cross.slot == regular.count + 2 && cross.isInsidePlot)
    }

    @Test("trade-3 and trade-13: each first label of another year carries it, and candles of an earlier day say so")
    func yearsAndDays() throws {
        let weeks = (0..<260).map { Bar(timestamp: TradeDate(year: 2022, month: 1, day: 3).addingCalendarDays($0 * 7).easternDate(minuteOfDay: 0), open: 1, high: 2, low: 1, close: 2, volume: 1, interval: .week1) }
        let ticks = frame(weeks, .week1, ChartPart(left: 0, count: 263)).xTicks
        for (before, next) in zip(ticks, ticks.dropFirst()) {
            let years = [before, next].map { EasternWallTime(date: weeks[min($0.barIndex, weeks.count - 1)].timestamp).calendarDate.year }
            if years[0] != years[1], next.barIndex < weeks.count { #expect(next.label.hasSuffix(String(years[1])), "\(next.label)") }
        }
        let bars = Self.bars(.minute5, from: TradeDate(year: 2026, month: 12, day: 21), dates: 1, isExtended: false)
        let today = TradeDate(year: 2026, month: 12, day: 22)
        #expect(frame(bars, .minute5, ChartPart(left: 0, count: 81), today: today).xTicks.first?.label == "Dec 21")
        #expect(frame(bars, .minute5, ChartPart(left: 0, count: 81)).xTicks.first?.label.contains("Dec") == false)
    }
}
