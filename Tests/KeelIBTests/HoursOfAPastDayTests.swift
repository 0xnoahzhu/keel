import Foundation
import Testing
@testable import KeelDomain
@testable import KeelIB
import KeelMock
import KeelWire

/// The hours of a day that is over, as they come from the mock gateway (`PLAN.md` `A101`).
@Suite("A101: the hours of a day that is over", .timeLimit(.minutes(1)))
struct HoursOfAPastDayTests {
    private static let apple = try! Contract.stock("AAPL")
    private static func day(_ day: Int, _ month: Int = 12) -> TradeDate { TradeDate(year: 2026, month: month, day: day) }

    private static func rig(at moment: Date) async throws -> BrokerRig {
        try await BrokerRig.connected(WireScenarioBuilder.rehearsalDay(at: moment, clientId: 0))
    }

    /// The sessions of an ordinary day at a minute in each of them.
    private static func expectWholeDay(_ day: TradeDate, in schedule: SessionSchedule) {
        let evening = day.addingCalendarDays(-1)
        #expect(schedule.session(at: evening.easternDate(minuteOfDay: 1_270)) == .overnight, "\(day.label) 9:10 PM")
        #expect(schedule.session(at: day.easternDate(minuteOfDay: 120)) == .overnight, "\(day.label) 2 AM")
        #expect(schedule.session(at: day.easternDate(minuteOfDay: 480)) == .pre, "\(day.label) 8 AM")
        #expect(schedule.session(at: day.easternDate(minuteOfDay: 600)) == .regular, "\(day.label) 10 AM")
        #expect(schedule.session(at: day.easternDate(minuteOfDay: 1_185)) == .after, "\(day.label) 7:45 PM")
        #expect(schedule.segments(for: day).map(\.kind).suffix(4) == [.overnight, .pre, .regular, .after])
    }

    @Test("The past days of a contract have a night, a morning and an evening, not the regular session alone")
    func pastDays() async throws {
        let rig = try await Self.rig(at: Self.day(22).easternDate(minuteOfDay: 630))
        let schedule = await rig.broker.schedule(for: Self.apple)
        for day in [21, 18, 17, 16] { Self.expectWholeDay(Self.day(day), in: schedule) }
        // The half day keeps its own end, and a holiday has no session.
        let half = Self.day(27, 11)
        #expect(schedule.session(at: half.easternDate(minuteOfDay: 800)) == .after)
        #expect(schedule.session(at: half.easternDate(minuteOfDay: 1_030)) == .closed)
        #expect(schedule.session(at: Self.day(26, 11).easternDate(minuteOfDay: 600)) == .closed)
        await rig.end()
    }

    @Test("After 8 PM the day that has just ended keeps its hours")
    func afterEight() async throws {
        let rig = try await Self.rig(at: Self.day(22).easternDate(minuteOfDay: 1_201))
        let schedule = await rig.broker.schedule(for: Self.apple)
        #expect(schedule.tradeDate(at: rig.clock.now) == Self.day(23))
        Self.expectWholeDay(Self.day(22), in: schedule)
        await rig.end()
    }

    @Test("On Saturday Thursday's half day has its morning and its short evening")
    func saturday() async throws {
        let rig = try await Self.rig(at: Self.day(26).easternDate(minuteOfDay: 720))
        let schedule = await rig.broker.schedule(for: Self.apple)
        let eve = Self.day(24)
        #expect(schedule.isHalfDay(eve))
        #expect(schedule.session(at: eve.easternDate(minuteOfDay: 300)) == .pre)
        #expect(schedule.session(at: eve.easternDate(minuteOfDay: 790)) == .after)
        #expect(schedule.session(at: eve.easternDate(minuteOfDay: 1_025)) == .closed)
        await rig.end()
    }

    @Test("The hours for a chart come from the answer for all hours: before Dec 7 there was no night")
    func answerForAllHours() async throws {
        let rig = try await Self.rig(at: Self.day(22).easternDate(minuteOfDay: 630))
        let days = try await rig.broker.tradingSchedule(for: Self.apple, lastDays: 35)
        let old = try #require(days.first { $0.tradeDate == Self.day(4) })
        #expect(old.tradingIntervals.map(\.start.minuteOfDay) == [240] && old.liquidIntervals.map(\.start.minuteOfDay) == [570])
        let known = await rig.broker.schedule(for: Self.apple)
        let whole = known.applyingHistoricalSchedule(days: days, coveredRange: Self.day(1)...Self.day(21))
        #expect(whole.session(at: Self.day(4).easternDate(minuteOfDay: 120)) == .closed)
        #expect(whole.session(at: Self.day(4).easternDate(minuteOfDay: 480)) == .pre)
        #expect(whole.regularCloseMinute(on: Self.day(4)) == 960)
        Self.expectWholeDay(Self.day(21), in: whole)
        await rig.end()
    }

    @Test("Options on past days have their own hours, not those of the stock")
    func options() async throws {
        let rig = try await Self.rig(at: Self.day(22).easternDate(minuteOfDay: 630))
        let fund = try await rig.broker.resolved(try Contract.option(underlying: "SPY", expiry: "20270115", strike: 610, right: .call))
        let schedule = await rig.broker.schedule(for: fund)
        let monday = Self.day(21)
        #expect(schedule.session(at: monday.easternDate(minuteOfDay: 480)) == .pre)
        #expect(schedule.session(at: monday.easternDate(minuteOfDay: 567)) == .closed, "the pause before the open")
        #expect(schedule.session(at: monday.easternDate(minuteOfDay: 970)) == .regular, "until 4:15 PM")
        await rig.end()
    }

    @Test("The candles of past days have their session, also in the night, the morning and the evening")
    func candles() async throws {
        let rig = try await Self.rig(at: Self.day(22).easternDate(minuteOfDay: 630))
        let bars = try await rig.broker.barAnswer(
            contract: Self.apple, interval: .minute15, query: BarQuery(durationTradingDays: 4), extendedHours: true, keepUpToDate: false
        ).bars
        let sessions = Set(bars.compactMap(\.session))
        #expect(sessions.contains("overnight") && sessions.contains("pre") && sessions.contains("regular") && sessions.contains("after"))
        #expect(!sessions.contains("closed"))
        await rig.end()
    }
}
