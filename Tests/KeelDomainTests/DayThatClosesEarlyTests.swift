import Foundation
import Testing
@testable import KeelDomain

/// A day that closes early, the day after it, a Friday and a weekend, from the hours of the contract alone (`PLAN.md` `A125`, 5).
@Suite("KeelDomain A125: a day that closes early")
struct DayThatClosesEarlyTests {
    private static func date(_ month: Int, _ day: Int, year: Int = 2026) -> TradeDate { TradeDate(year: year, month: month, day: day) }
    private static let dec24 = date(12, 24), dec28 = date(12, 28), dec29 = date(12, 29)

    /// As IBKR wrote them on that Thursday: the holiday has no row of its own, and the last row of `liquidHours` is a whole day of 23 hours.
    private static func contract() throws -> SessionSchedule {
        SessionSchedule(customHalfDays: []).applying(parsedHours: try HoursParser.parse(
            tradingHours: "20261223:2100-20261224:1700;20261225:CLOSED;20261227:2100-20261228:2000;20261228:2100-20261229:2000",
            liquidHours: "20261224:0930-20261224:1300;20261225:CLOSED;20261228:0930-20261228:1600;20261228:2100-20261229:2000",
            timeZoneId: "US/Eastern"
        ))
    }

    @Test("The bar ends its regular hours at 1 PM and its after-hours at 5 PM; what is left is closed")
    func bar() throws {
        let schedule = try Self.contract()
        #expect(schedule.isHalfDay(Self.dec24))
        let bar = schedule.coverage(for: .extended, tradeDate: Self.dec24, now: Self.dec24.easternDate(hour: 12, minute: 42))
        let ofDay = bar.segments.filter { $0.kind != .weekend }
        #expect(ofDay.map(\.kind) == [.early, .overnight, .pre, .regular, .after, .closed])
        #expect(ofDay.suffix(3).map(\.startMinute) == [570, 780, 1_020] && ofDay.last?.endMinute == 1_200)
        #expect(ofDay.filter(\.isCovered).map(\.kind) == [.overnight, .pre, .regular, .after])
        #expect(bar.ticks.prefix(7).map(\.label) == ["8 PM", "9 PM", "4 AM", "9:30", "1 PM", "5 PM", "8 PM"])
    }

    @Test("The sentence says when it ends and why")
    func sentences() throws {
        let schedule = try Self.contract()
        let noon = Self.dec24.easternDate(hour: 12, minute: 42)
        #expect(schedule.statusSentence(choice: .regular, now: noon) == "Working now. Ends at 1:00 PM ET: the market closes early.")
        #expect(schedule.statusSentence(choice: .extended, now: noon) == "Working now. Ends at 5:00 PM ET: the market closes early.")
        #expect(HoursSentences.reviewHoursClause(choice: .regular, tradeDate: Self.dec24, schedule: schedule) == "regular hours (until 1:00 PM ET)")
        #expect(HoursSentences.reviewHoursClause(choice: .extended, tradeDate: Self.dec24, schedule: schedule) == "extended hours (until 5:00 PM ET)")
        #expect(schedule.hint(for: .regular, on: Self.dec24) == "Regular hours only, 9:30 AM to 1:00 PM ET.")
        #expect(schedule.hint(for: .extended, on: Self.dec24) == "Outside regular hours too, until 5:00 PM ET: the market closes early.")
    }

    @Test("The trading day after it is a usual one, and so is the last day of the list, whose row spans 23 hours")
    func dayAfter() throws {
        let schedule = try Self.contract()
        for day in [Self.dec28, Self.dec29] {
            #expect(!schedule.isHalfDay(day))
            #expect(schedule.regularOpenMinute(on: day) == 570 && schedule.regularCloseMinute(on: day) == 960, "\(day)")
            let noon = day.easternDate(hour: 12, minute: 0)
            #expect(schedule.statusSentence(choice: .regular, now: noon) == "Working now. Ends at 4:00 PM ET.")
            #expect(schedule.statusSentence(choice: .extended, now: noon) == "Working now. Ends at 8:00 PM ET.")
            #expect(schedule.hint(for: .regular, on: day) == TradingHoursChoice.regular.hint)
            #expect(schedule.hint(for: .extended, on: day) == TradingHoursChoice.extended.hint)
            let regular = schedule.coverage(for: .regular, tradeDate: day, now: noon).segments.first { $0.kind == .regular }
            #expect(regular?.startMinute == 570 && regular?.endMinute == 960)
        }
    }

    @Test("A day that Keel's own calendar would shorten is whole when the contract says so")
    func contractDecides() throws {
        let schedule = SessionSchedule.usEquities.applying(parsedHours: try HoursParser.parse(
            tradingHours: "20261223:2100-20261224:2000", liquidHours: "20261224:0930-20261224:1600", timeZoneId: "US/Eastern"
        ))
        let noon = Self.dec24.easternDate(hour: 12, minute: 42)
        #expect(schedule.statusSentence(choice: .regular, now: noon) == "Working now. Ends at 4:00 PM ET.")
    }
}
