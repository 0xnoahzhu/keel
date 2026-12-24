import Foundation
import KeelDomain
import KeelRehearsalKit
import Testing
@testable import KeelMock

/// A104: options of the mock live by their own hours, and a combination needs money for what it can lose (`REH-V29`, `REH-V31`).
@Suite("A104: options of the mock")
struct OptionsOfTheMockTests {
    private static func moment(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: hour * 60 + minute)
    }

    @Test("On a half day an option is priced until 1:00 PM")
    func halfDay() {
        let day = WireScenarioBuilder.rehearsalDay(at: Self.moment(24, 12, 56), clientId: 41)
        #expect(abs(day.years(until: "20261224", from: Self.moment(24, 12, 56)) * 365 * 86_400 - 240) < 1)
        #expect(day.years(until: "20261224", from: Self.moment(24, 13, 1)) == 0)
        #expect(abs(day.years(until: "20261223", from: Self.moment(23, 15, 56)) * 365 * 86_400 - 240) < 1)
    }

    @Test("At the weekend the quote of an option stands still while its stock goes on")
    func weekend() async throws {
        let start = Self.moment(26, 14, 0)
        let clock = TestClock(now: start)
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: start, clientId: 41), clock: clock)
        await gateway.startLiving()
        let held = await gateway.market
        let option = try #require(held.positions.compactMap { held.instrument($0.conId, at: start) }.first { $0.kind == .option && $0.symbol == "NVDA" }
            ?? held.positions.compactMap { held.instrument($0.conId, at: start) }.first { $0.kind == .option })
        let stock = try #require(option.option?.underlying)
        clock.advance(by: .milliseconds(100))
        await gateway.live()
        let before = await gateway.market
        for _ in 0..<3_000 {
            clock.advance(by: .milliseconds(100))
            await gateway.live()
        }
        let after = await gateway.market
        #expect(before.instruments[stock]?.quote.last != after.instruments[stock]?.quote.last, "\(option.symbol) trades around the clock")
        #expect(before.instrument(option.id, at: start)?.quote == after.instrument(option.id, at: clock.now)?.quote)
        // It begins again with its own hours.
        let monday = after.standing(try #require(option.option), hours: option.hours, at: Self.moment(28, 10, 0))
        #expect(monday.spot == after.instruments[stock]?.quote.last)
    }
}
