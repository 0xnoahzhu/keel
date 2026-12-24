import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` `A119`: what a chart says about time: spans, labels under the left edge, the lines of the days and the times to come.
@Suite("Times of candles")
struct TimesOfCandlesTests {
    static let schedule = SessionSchedule.usEquities

    /// The candles of the trade dates from `first` on, as IBKR cuts them; the regular session alone without `isExtended`.
    static func bars(_ interval: BarInterval, from first: TradeDate, dates: Int, isExtended: Bool = true) -> [Bar] {
        let seconds = interval.durationSeconds ?? 60
        var (bars, date) = ([Bar](), first)
        for _ in 0..<dates {
            for segment in schedule.segments(for: date) where [.overnight, .pre, .regular, .afterHours].contains(segment.kind) && (isExtended || segment.kind == .regular) {
                var start = segment.start
                while start < segment.end {
                    let price = 100 + Double(bars.count % 9)
                    bars.append(Bar(
                        timestamp: start.calendarDate.easternDate(minuteOfDay: start.minuteOfDay), open: price, high: price + 1, low: price - 1,
                        close: price + 0.5, volume: 10, interval: interval, session: segment.kind.rawValue
                    ))
                    start = ChartGeometry.candleEnd(of: start, barSeconds: seconds, schedule: schedule)
                }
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

    @Test("A candle is named by its whole span, cut short where a session, a day or a half day ends")
    func spans() {
        func span(_ wall: EasternWallTime, _ interval: BarInterval) -> String { ChartGeometry.spanLabel(wall, interval: interval) }
        #expect(span(wall(4, 15, 45), .minute15) == "3:45\u{2013}4:00 PM")
        #expect(span(wall(4, 9, 30), .minute5) == "9:30\u{2013}9:35 AM")
        #expect(span(wall(4, 11, 30), .hour1) == "11:30 AM\u{2013}12:30 PM")
        #expect(span(wall(4, 15, 30), .hour1) == "3:30\u{2013}4:00 PM")
        #expect(span(wall(4, 13, 30), .hour4) == "1:30\u{2013}4:00 PM")
        #expect(span(wall(4, 9), .hour1) == "9:00\u{2013}9:30 AM")
        #expect(span(wall(3, 19), .hour4) == "7:00\u{2013}8:00 PM")
        #expect(span(wall(3, 23), .hour1) == "11:00 PM\u{2013}12:00 AM")
        // Thanksgiving Friday and Christmas Eve close at 1 PM.
        #expect(span(wall(27, 12, 30, month: 11), .hour1) == "12:30\u{2013}1:00 PM")
        #expect(span(wall(24, 12, 45), .minute30) == "12:45\u{2013}1:00 PM")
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
        #expect(start(regular, 1) == wall(7, 9, 30) && start(regular, 2) == wall(7, 10, 30))
        #expect(start(regular, 0) == wall(4, 15, 30))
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
