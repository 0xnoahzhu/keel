import Foundation
import Testing
@testable import KeelDomain

/// `PLAN.md` A102, points 1 and 4: the time left in the candle that runs, and the year in the date of a candle.
@Suite("A102: the candle that runs and its date")
struct CandleCountdownTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 22)
    private static let before = TradeDate(year: 2026, month: 12, day: 21)

    private func bar(_ day: TradeDate, _ hour: Int, _ minute: Int) -> Bar {
        Bar(timestamp: day.easternDate(hour: hour, minute: minute), open: 10, high: 11, low: 9, close: 10, volume: 100)
    }

    private func left(_ bars: [Bar], _ interval: BarInterval, _ hour: Int, _ minute: Int, extended: Bool = false) -> String {
        ChartGeometry.countdown(
            of: bars, interval: interval, extendedHours: extended, at: Self.day.easternDate(hour: hour, minute: minute)
        )
    }

    @Test("REH-T5: from the start of the last candle, not from the opening bell")
    func fromTheLastCandle() {
        #expect(left([bar(Self.day, 10, 45)], .minute5, 10, 48) == "2:00")
        // IB's candles of an hour begin at 9:30, 10:00, 11:00.
        let hours = [bar(Self.before, 9, 30), bar(Self.before, 10, 0), bar(Self.before, 11, 0), bar(Self.day, 9, 30), bar(Self.day, 10, 0)]
        #expect(left(hours, .hour1, 10, 45) == "15:00")
        #expect(left(Array(hours.dropLast()), .hour1, 9, 45) == "15:00")
    }

    @Test("REH-T5: the end of the session cuts the last candle, and longer candles than a day have no countdown")
    func ends() {
        #expect(left([bar(Self.day, 15, 0)], .hour1, 15, 50) == "10:00")
        #expect(left([bar(Self.day, 13, 30)], .hour4, 15, 50) == "10:00")
        #expect(left([bar(Self.day, 0, 0)], .week1, 11, 0).isEmpty)
        #expect(left([bar(Self.day, 0, 0)], .month1, 11, 0).isEmpty)
        #expect(!left([bar(Self.day, 0, 0)], .day1, 11, 0).isEmpty)
    }

    @Test("REH-T5: without a candle of now there is nothing to count")
    func nothingToCount() {
        #expect(left([bar(Self.before, 15, 55)], .minute5, 10, 48).isEmpty)
        #expect(left([], .minute5, 10, 48).isEmpty)
        #expect(left([bar(Self.day, 15, 55)], .minute5, 17, 0).isEmpty, "regular hours only, after the bell")
    }

    @Test("REH-T2: a day of another year has its year, a month has no day")
    func yearOfACandle() {
        let day = TradeDate(year: 2022, month: 2, day: 24)
        #expect(CandleDateWords.text(for: day, interval: .day1, yearOfNow: 2026) == "Thu, Feb 24, 2022")
        #expect(CandleDateWords.text(for: day, interval: .day1, yearOfNow: 2022) == nil)
        #expect(CandleDateWords.text(for: day, interval: .month1, yearOfNow: 2026) == "Feb 2022")
        #expect(CandleDateWords.text(for: day, interval: .quarter1, yearOfNow: 2026) == "Q1 2022")
        #expect(CandleDateWords.text(for: day, interval: .day1, yearOfNow: 2026, localeIdentifier: "zh-Hans")?.contains("2022\u{5E74}") == true)
    }

    @Test("REH-T2: the axis of daily candles names the year where it changes and where the picture begins in the past")
    func yearOnTheAxis() {
        func ticks(_ from: TradeDate, _ count: Int, newest: TradeDate) -> [String] {
            var days: [Bar] = [], day = from
            while days.count < count {
                if !day.weekday.isWeekend { days.append(bar(day, 0, 0)) }
                day = day.addingCalendarDays(1)
            }
            let shown = days
            let all = shown + [bar(newest, 0, 0)]
            var options = ChartFrameOptions()
            options.interval = .day1
            (options.fromIndex, options.toIndex) = (0, shown.count - 1)
            return ChartGeometry.frame(bars: all, box: ChartBox(x: 0, y: 0, width: 900, height: 400), options: options).xTicks.map(\.label)
        }
        let past = ticks(TradeDate(year: 2022, month: 11, day: 1), 80, newest: Self.day)
        #expect(ticks(TradeDate(year: 2022, month: 2, day: 24), 40, newest: Self.day).first?.contains("2022") == true)
        #expect(past.contains { $0.contains("Jan 2023") }, "\(past)")
    }
}
