import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelCore

/// Candles of invented prices for whole trade dates, from 8:00 PM of the evening before to 8:00 PM.
enum MadeHistory {
    static let schedule = SessionSchedule.usEquities

    static func date(_ month: Int, _ day: Int, _ year: Int = 2026) -> TradeDate { TradeDate(year: year, month: month, day: day) }

    static func minutes(_ minutes: Int, of days: [TradeDate], until end: Date = .distantFuture, factor: Double = 1) -> [Bar] {
        let interval: BarInterval = minutes == 1 ? .minute1 : minutes == 5 ? .minute5 : minutes == 30 ? .minute30 : .hour1
        return days.flatMap { day in
            schedule.segments(for: day).filter { $0.kind != .closed }.flatMap { segment -> [Bar] in
                let (from, to) = (segment.start.toDate(), min(segment.end.toDate(), end))
                return stride(from: from.timeIntervalSince1970, to: to.timeIntervalSince1970, by: Double(minutes) * 60).map { time in
                    bar(Date(timeIntervalSince1970: time), interval, session: segment.kind.rawValue, factor: factor)
                }
            }
        }
    }

    static func daily(_ days: [TradeDate], factor: Double = 1) -> [Bar] {
        days.map { bar($0.easternDate(hour: 0, minute: 0, second: 0), .day1, session: nil, factor: factor) }
    }

    static func bar(_ time: Date, _ interval: BarInterval, session: String?, factor: Double) -> Bar {
        let wave = 100 + 10 * sin(time.timeIntervalSince1970 / 20_000) + 2 * cos(time.timeIntervalSince1970 / 900)
        func cents(_ price: Double) -> Double { (price * factor * 100).rounded() / 100 }
        return Bar(
            timestamp: time, open: cents(wave), high: cents(wave + 0.4), low: cents(wave - 0.3), close: cents(wave + 0.1),
            volume: Int(abs(wave) * 10), interval: interval, session: session
        )
    }

    static func tradingDays(from first: TradeDate, count: Int) -> [TradeDate] {
        var days = [first]
        while let last = days.last, days.count < count { days.append(schedule.nextTradingDay(after: last)) }
        return days
    }
}

@Suite("KeelCore A43 — which candles are finished, and what an answer says about them")
struct KeptCandlesTests {
    private let schedule = MadeHistory.schedule
    private func date(_ month: Int, _ day: Int, _ year: Int = 2026) -> TradeDate { MadeHistory.date(month, day, year) }

    @Test("A trade date is over with its last session, not at midnight and not at four")
    func finishedDay() {
        let day = date(12, 3)
        #expect(!KeptCandles.isFinished(day, interval: .minute5, at: day.easternDate(hour: 16, minute: 5, second: 0), schedule: schedule))
        #expect(!KeptCandles.isFinished(day, interval: .day1, at: day.easternDate(hour: 19, minute: 59, second: 0), schedule: schedule))
        #expect(KeptCandles.isFinished(day, interval: .day1, at: day.easternDate(hour: 20, minute: 0, second: 0), schedule: schedule))
    }

    @Test("A short day ends early, by the hours of the contract")
    func shortDay() throws {
        let day = date(11, 27)
        let end = try #require(schedule.segments(for: day).last { $0.kind != .closed }?.end.toDate())
        #expect(end < day.easternDate(hour: 20, minute: 0, second: 0))
        #expect(KeptCandles.isFinished(day, interval: .minute5, at: end, schedule: schedule))
        #expect(!KeptCandles.isFinished(day, interval: .minute5, at: end.addingTimeInterval(-1), schedule: schedule))
    }

    @Test("A week and a month are over with their last trade date", arguments: [30, 1, 2, 3])
    func weeksAndMonths(named: Int) {
        // The week of Monday, November 30, whichever of its days names the candle; the month of November.
        let name = named == 30 ? date(11, 30) : date(12, named)
        let thursday = date(12, 3).easternDate(hour: 21, minute: 0, second: 0)
        let friday = date(12, 4).easternDate(hour: 20, minute: 0, second: 0)
        #expect(!KeptCandles.isFinished(name, interval: .week1, at: thursday, schedule: schedule))
        #expect(KeptCandles.isFinished(name, interval: .week1, at: friday, schedule: schedule))
        #expect(!KeptCandles.isFinished(date(12, 1), interval: .month1, at: friday, schedule: schedule))
        #expect(KeptCandles.isFinished(date(11, 2), interval: .month1, at: thursday, schedule: schedule))
        #expect(!KeptCandles.isFinished(date(12, 31), interval: .month1, at: date(12, 31).easternDate(hour: 19, minute: 0, second: 0), schedule: schedule))
    }

    @Test("Of an answer, the first trade date may be cut and the last one runs: neither is kept, and the others know each other")
    func finishedDays() {
        let days = MadeHistory.tradingDays(from: date(11, 30), count: 5)
        let now = date(12, 4).easternDate(hour: 11, minute: 0, second: 0)
        let bars = MadeHistory.minutes(5, of: days, until: now)
        let kept = KeptCandles.finishedDays(of: bars, answeredAt: now, startsWhole: false, interval: .minute5, schedule: schedule)
        #expect(kept.map(\.tradeDate) == [date(12, 1), date(12, 2), date(12, 3)])
        #expect(kept.map(\.follows) == [date(11, 30), date(12, 1), date(12, 2)])
        #expect(kept.first?.bars.first?.timestamp == date(11, 30).easternDate(hour: 20, minute: 0, second: 0))
        let whole = KeptCandles.finishedDays(of: bars, answeredAt: now, startsWhole: true, interval: .minute5, schedule: schedule)
        #expect(whole.map(\.tradeDate).first == date(11, 30))
        #expect(whole.first?.follows == nil)
    }

    @Test("Monday's trade date begins on Sunday evening")
    func sundayEvening() throws {
        let monday = date(12, 7)
        let parts = KeptCandles.byTradeDate(MadeHistory.minutes(5, of: [date(12, 4), monday]), schedule: schedule)
        #expect(parts.map(\.day) == [date(12, 4), monday])
        let first = try #require(parts.last?.bars.first?.timestamp)
        #expect(TradeDate(easternCalendarDateOf: first) == date(12, 6))
    }

    @Test("The answer that belongs to kept candles")
    func sameCandles() {
        let days = MadeHistory.tradingDays(from: date(11, 30), count: 4)
        let bars = MadeHistory.minutes(5, of: days)
        let kept = KeptCandles.finishedDays(of: bars, answeredAt: .distantFuture, startsWhole: true, interval: .minute5, schedule: schedule)
        #expect(KeptCandles.compare(kept, with: MadeHistory.minutes(5, of: Array(days.suffix(1)))) == .fits(corrected: []))
        #expect(KeptCandles.compare(kept, with: MadeHistory.minutes(5, of: [date(12, 10)])) == .doesNotFit)
    }

    @Test("A cent or some shares more are corrections of one trade date")
    func corrections() {
        let days = MadeHistory.tradingDays(from: date(12, 2), count: 2)
        let bars = MadeHistory.minutes(5, of: days)
        let kept = KeptCandles.finishedDays(of: bars, answeredAt: .distantFuture, startsWhole: true, interval: .minute5, schedule: schedule)
        var answer = bars
        for index in [answer.count - 5, answer.count - 9] {
            let old = answer[index]
            answer[index] = Bar(
                timestamp: old.timestamp, open: old.open, high: old.high + (index % 2 == 0 ? 0.01 : 0), low: old.low, close: old.close,
                volume: old.volume + 3, interval: .minute5, session: old.session
            )
        }
        #expect(KeptCandles.compare(kept, with: answer) == .fits(corrected: [date(12, 3)]))
    }

    @Test("All prices by one factor are a split, also one against the shares", arguments: [0.1, 0.5, 1.0 / 3, 20, 1.5])
    func splits(factor: Double) throws {
        let days = MadeHistory.tradingDays(from: date(12, 2), count: 2)
        let kept = KeptCandles.finishedDays(
            of: MadeHistory.minutes(5, of: days), answeredAt: .distantFuture, startsWhole: true, interval: .minute5, schedule: schedule
        )
        guard case .split(let found) = KeptCandles.compare(kept, with: MadeHistory.minutes(5, of: days, factor: factor)) else {
            Issue.record("no split was seen")
            return
        }
        #expect(abs(found - factor) < 0.01 * factor)
    }

    @Test("A question reaches back to the newest kept trade date, over a weekend too")
    func reach() {
        let monday = date(12, 7).easternDate(hour: 10, minute: 0, second: 0)
        #expect(KeptCandles.reach(since: date(12, 4), interval: .minute5, now: monday, schedule: schedule) == 2)
        #expect(KeptCandles.reach(since: date(12, 3), interval: .day1, now: monday, schedule: schedule) == 3 + KeptCandles.overlap)
        // Sunday evening is Monday's trade date.
        let sunday = date(12, 6).easternDate(hour: 21, minute: 0, second: 0)
        #expect(KeptCandles.reach(since: date(12, 4), interval: .minute5, now: sunday, schedule: schedule) == 2)
    }
}
