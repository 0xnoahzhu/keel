import Foundation
import Testing
@testable import KeelDomain

@Suite("Candles of a replayed day (A17)")
struct ReplayBarsTests {
    private let day = TradeDate(year: 2027, month: 5, day: 17)
    private let schedule = SessionSchedule.usEquities

    private func bar(_ start: Date, _ interval: BarInterval, _ prices: (Double, Double, Double, Double), volume: Int = 100) -> Bar {
        Bar(
            timestamp: start, open: prices.0, high: prices.1, low: prices.2, close: prices.3, volume: volume, interval: interval,
            session: interval.isIntraday ? schedule.session(at: start).rawValue : nil
        )
    }

    /// Ten minutes from 9:30 AM, each one a dollar higher than the one before.
    private var minutes: [Bar] {
        (0..<10).map { index in
            let price = 50 + Double(index)
            return bar(day.easternDate(minuteOfDay: 570 + index), .minute1, (price, price + 0.5, price - 0.25, price + 0.25), volume: 10)
        }
    }

    @Test("What lies after the moment is gone, and the running candle has only what was over")
    func runningCandle() throws {
        let fives = [
            bar(day.easternDate(minuteOfDay: 570), .minute5, (50, 54.5, 49.75, 54.25), volume: 50),
            bar(day.easternDate(minuteOfDay: 575), .minute5, (55, 59.5, 54.75, 59.25), volume: 50)
        ]
        @Sendable func cut(_ minute: Int) -> [Bar] {
            ReplayBars.cut(
                fives, at: day.easternDate(minuteOfDay: minute), minutes: minutes, regularHoursOnly: false, schedule: schedule
            )
        }
        #expect(cut(570).isEmpty, "at 9:30 nothing has been traded yet")
        #expect(cut(575) == [fives[0]], "a candle that is over stays as IB gave it")
        #expect(cut(580) == fives)
        let running = try #require(cut(577).last)
        #expect(cut(577).count == 2)
        #expect(running.timestamp == fives[1].timestamp)
        #expect(running.open == 55 && running.close == 56.25)
        #expect(running.high == 56.5 && running.low == 54.75)
        #expect(running.volume == 20)
    }

    @Test("The candle of the day holds the regular minutes up to the moment, that of the week the days before as well")
    func dayAndWeek() throws {
        let wednesday = TradeDate(year: 2027, month: 5, day: 19)
        let monday = bar(day.easternDate(minuteOfDay: 0), .day1, (40, 44, 39, 43), volume: 1_000)
        let tuesday = bar(day.addingCalendarDays(1).easternDate(minuteOfDay: 0), .day1, (43, 48, 42, 47), volume: 2_000)
        let whole = bar(wednesday.easternDate(minuteOfDay: 0), .day1, (47, 90, 10, 80), volume: 9_000)
        let trades = [
            bar(wednesday.easternDate(minuteOfDay: 480), .minute1, (99, 99, 99, 99)),
            bar(wednesday.easternDate(minuteOfDay: 570), .minute1, (47, 49, 46, 48)),
            bar(wednesday.easternDate(minuteOfDay: 571), .minute1, (48, 51, 48, 50)),
            bar(wednesday.easternDate(minuteOfDay: 700), .minute1, (80, 90, 10, 80))
        ]
        let moment = wednesday.easternDate(minuteOfDay: 600)
        let days = ReplayBars.cut([monday, tuesday, whole], at: moment, minutes: trades, regularHoursOnly: false, schedule: schedule)
        #expect(days.count == 3)
        let today = try #require(days.last)
        #expect([today.open, today.high, today.low, today.close] == [47, 51, 46, 50])
        #expect(today.volume == 200)

        let week = bar(day.easternDate(minuteOfDay: 0), .week1, (40, 95, 5, 85), volume: 30_000)
        let weeks = ReplayBars.cut(
            [week], at: moment, minutes: trades, dailyBars: [monday, tuesday, whole], regularHoursOnly: false, schedule: schedule
        )
        let thisWeek = try #require(weeks.last)
        #expect([thisWeek.open, thisWeek.high, thisWeek.low, thisWeek.close] == [40, 51, 39, 50])
        #expect(thisWeek.volume == 3_200)
    }

    @Test("The price index answers like BarStatistics, and knows the last close that was over")
    func priceIndex() {
        let bars = minutes
        let index = BarPriceIndex(bars: bars.shuffled(), schedule: schedule)
        #expect(index.price(at: day.easternDate(minuteOfDay: 569)) == nil)
        for second in stride(from: 0, through: 700, by: 7) {
            let moment = day.easternDate(minuteOfDay: 570, second: second % 60).addingTimeInterval(Double(second / 60 * 60))
            #expect(index.price(at: moment) == BarStatistics.price(at: moment, in: bars, schedule: schedule), "\(second)")
        }
        #expect(index.lastClose(endedBy: day.easternDate(minuteOfDay: 570, second: 59)) == nil)
        #expect(index.lastClose(endedBy: day.easternDate(minuteOfDay: 571)) == 50.25)
        #expect(index.lastClose(endedBy: day.easternDate(minuteOfDay: 900)) == 59.25)
        #expect(BarPriceIndex(bars: []).isEmpty)
    }

    @Test("N37: the last hour of an option's Regular session ends with the session, on a half day too")
    func lastHourOfTheSession() throws {
        let option = try Contract.option(underlying: "TSLA", expiry: "20271218", strike: 340, right: .put)
        for (date, close) in [(day, 960), (TradeDate(year: 2027, month: 11, day: 26), 780)] {
            let bars = stride(from: 570, to: close, by: 60).enumerated().map { index, minute in
                let price = 10 + Double(index)
                return bar(date.easternDate(minuteOfDay: minute), .hour1, (price, price, price, price), volume: 1)
            }
            let atClose = date.easternDate(minuteOfDay: close)
            let index = BarPriceIndex(bars: bars, schedule: schedule, regularHoursOf: option)
            #expect(index.lastClose(endedBy: atClose) == bars.last?.close)
            #expect(index.lastClose(endedBy: atClose.addingTimeInterval(-60)) == bars.dropLast().last?.close)
            #expect(BarPriceIndex(bars: bars, schedule: schedule).lastClose(endedBy: atClose) == bars.dropLast().last?.close)
        }
    }
}
