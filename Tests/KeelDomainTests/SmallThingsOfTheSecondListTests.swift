import Foundation
import Testing
@testable import KeelDomain

/// A84: the second list of small things.
@Suite("KeelDomain A84: small things left over, the second list")
struct SmallThingsOfTheSecondListTests {
    private func value(now: Date, expiry: String, days: Int, tellsMoment: Bool) throws -> Double {
        let leg = StrategyLeg.option(right: .call, strike: 100, quantity: 1, expiryId: expiry)
        return StrategyCalculator.evaluate(
            legs: [leg], spot: 100, iv: 0.4, dte: Double(days), currentMinuteET: EasternWallTime(date: now).minuteOfDay,
            now: tellsMoment ? now : nil
        ).net
    }

    @Test("An exercise is open until the first regular session after its trade date begins, not until 8:00 PM", arguments: [
        // Monday in the morning, in the session, after it; after 8:00 PM it belongs to Tuesday. On Friday the weekend lies between.
        (7, 480, 8), (7, 600, 8), (7, 990, 8), (7, 1_210, 9), (11, 990, 14)
    ])
    func whenAnExerciseIsOver(day: Int, minute: Int, over: Int) throws {
        func moment(_ day: Int, _ minute: Int) -> Date { TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: minute) }
        let contract = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 180, right: .call)
        let sent = SentExercise(
            request: OptionExerciseRequest(accountId: "DU0000000", contract: contract, quantity: 2), sentAt: moment(day, minute), held: 5
        )
        #expect(sent.isOpen(at: moment(over, 569), heldNow: 5) && !sent.isOver(at: moment(over, 569)))
        #expect(!sent.isOpen(at: moment(over, 570), heldNow: 5) && sent.isOver(at: moment(over, 570)))
        // One contract was sold: the exercise stands. Two are gone: IBKR has worked on it. Before the positions are known nobody can say.
        let now = moment(day, minute + 60)
        #expect([4, 3, 0].map { sent.isOpen(at: now, heldNow: $0) } == [true, false, false] && sent.isOpen(at: now, heldNow: nil))
    }

    @Test("Over a change of the clock an option has an hour less or more to live, as the clocks of New York go", arguments: [
        // The clocks go forward on 2027-03-14 and back on 2026-11-01.
        (TradeDate(year: 2027, month: 3, day: 12), "20270315", 3, -60), (TradeDate(year: 2026, month: 10, day: 30), "20261102", 3, 60),
        (TradeDate(year: 2026, month: 12, day: 4), "20261207", 3, 0)
    ])
    func changeOfTheClock(day: TradeDate, expiry: String, days: Int, minutes: Int) throws {
        let now = day.easternDate(minuteOfDay: 600), end = try #require(TradeDate(yyyymmdd: expiry)).easternDate(minuteOfDay: 960)
        let years = end.timeIntervalSince(now) / (365 * 86_400)
        #expect(abs(years * 365 * 1_440 - Double(days * 1_440 + 360 + minutes)) < 0.01)
        let price = BlackScholes.evaluate(spot: 100, strike: 100, timeToExpiryYears: years, volatility: 0.4, right: .call).price
        #expect(abs(try value(now: now, expiry: expiry, days: days, tellsMoment: true) - price * 100) < 0.01)
        #expect((try value(now: now, expiry: expiry, days: days, tellsMoment: false) == value(now: now, expiry: expiry, days: days, tellsMoment: true)) == (minutes == 0))
    }
}
