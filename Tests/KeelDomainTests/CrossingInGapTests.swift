import Foundation
import Testing
@testable import KeelDomain

/// `A107`, point 1: the one place that decides who tells a crossing in a stretch that nobody watched.
@Suite("KeelDomain A107 — Who Tells a Crossing in a Gap")
struct CrossingInGapTests {
    /// Thursday, December 3, 2026.
    private static let day = TradeDate(year: 2026, month: 12, day: 3)
    private static func at(_ hour: Int, _ minute: Int, on day: TradeDate = day) -> Date { day.easternDate(hour: hour, minute: minute) }

    private func rule(_ kind: AlertKindId = .risesAbove, hours: AlertHoursChoice = .allSessions) throws -> AlertRule {
        try AlertRule(
            id: "a", subject: .symbol(.stock("ZZTA")), condition: AlertCondition(kind: kind, parameters: [.value: .number(3)]), repeatRule: .everyTime,
            hours: hours, createdAt: Self.at(9, 30)
        )
    }

    /// As it is after an outage from 11:00 to 11:10 in which it knew its side.
    private func afterOutage(_ rule: AlertRule) -> AlertRule {
        rule.copying(watch: AlertWatchState(knowsSide: true)).afterOutage(from: Self.at(11, 0), to: Self.at(11, 10))
    }

    private func who(_ rule: AlertRule, now: Date = at(11, 11)) -> CrossingInGap {
        rule.crossing(inGapEndedAt: Self.at(11, 10), at: now, schedule: .usEquities)
    }

    @Test("It knows its side, and its hours go on: the first price can sound")
    func firstPrice() throws { #expect(who(afterOutage(try rule())) == .canStillSound) }

    @Test("Asleep before or after the loss, or back with its account: it does not know its side, and an outage does not give it one")
    func withoutSide() throws {
        #expect(who(afterOutage(try rule()).forgettingSide()) == .hasToBeTold)
        let slept = try rule().copying(watch: AlertWatchState(knowsSide: true)).forgettingSide().afterOutage(from: Self.at(11, 0), to: Self.at(11, 10))
        #expect(slept.watch.outageStart == nil)
        #expect(who(slept) == .hasToBeTold)
    }

    @Test("Its hours are over at the first price: the entry has to say it")
    func outsideItsHours() throws {
        let rule = afterOutage(try rule(hours: .regularOnly))
        #expect(who(rule, now: Self.at(15, 59)) == .canStillSound)
        #expect(who(rule, now: Self.at(16, 1)) == .hasToBeTold)
    }

    @Test("Over 8:00 PM the level of a kind that counts from the close before is another one; a fixed level stays")
    func newTradeDate() throws {
        let evening = Self.at(20, 5)
        #expect(who(afterOutage(try rule(.upMoreThanPct)), now: Self.at(19, 55)) == .canStillSound)
        #expect(who(afterOutage(try rule(.upMoreThanPct)), now: evening) == .hasToBeTold)
        #expect(who(afterOutage(try rule()), now: evening) == .canStillSound)
    }

    @Test("It is quiet for today: no price sounds")
    func quietToday() throws { #expect(who(afterOutage(try rule()).copying(notAgainTodayTradeDate: Self.day)) == .hasToBeTold) }

    @Test("It has sounded since: that told it")
    func hasSounded() throws {
        let sound = AlertSoundRecord(timestamp: Self.at(11, 11), tradeDate: Self.day, minuteOfDayET: 671, value: 191, formattedValue: "191.00")
        #expect(who(afterOutage(try rule()).copying(sounds: [sound])) == .sounded)
    }
}
