import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

private func day(_ month: Int, _ day: Int, _ year: Int = 2026) -> TradeDate { TradeDate(year: year, month: month, day: day) }
private func at(_ date: TradeDate, _ hour: Int, _ minute: Int = 0) -> Date { date.easternDate(hour: hour, minute: minute) }

/// `A75`: days and time to an expiry (NUM-5, NUM-6, NUM-X3), the time that is typed (NUM-4), the countdown (NUM-13, NUM-X2).
struct MomentsAndExpiriesTests {
    // MARK: Expiries

    @Test("Days to an expiry come from the calendar in New York, not from the trade date")
    func daysLeft() {
        func left(_ expiry: TradeDate, _ now: Date) -> Int { OptionExpiryTime.daysLeft(until: expiry, at: now) }
        #expect(left(day(12, 28), at(day(12, 24), 21)) == 4)
        #expect(left(day(12, 28), at(day(12, 26), 12)) == 2)
        #expect(left(day(12, 28), at(day(12, 28), 10)) == 0)
        #expect(left(day(12, 28), at(day(12, 28), 17)) == 0)
        #expect(left(day(1, 8, 2027), at(day(12, 25), 21)) == 14)
        #expect(left(day(12, 28), at(day(12, 25), 12)) == 3)
        #expect(OptionExpiryTime.days(until: day(12, 24), at: at(day(12, 28), 10)) == -4)
    }

    @Test("The time to an expiry runs to its own close: over a weekend, an evening, a half day and both changes of the clock")
    func timeLeft() {
        func hours(_ expiry: TradeDate, _ now: Date) -> Double { OptionExpiryTime.secondsLeft(until: expiry, at: now) / 3_600 }
        #expect(hours(day(12, 14), at(day(12, 11), 21)) == 67)
        #expect(hours(day(12, 11), at(day(12, 10), 21)) == 19)
        #expect(hours(day(12, 24), at(day(12, 24), 12)) == 1)
        #expect(hours(day(12, 28), at(day(12, 28), 15)) == 1)
        #expect(hours(day(12, 28), at(day(12, 28), 16, 1)) == 0)
        // Nov 1, 2026 has 25 hours, Mar 14, 2027 has 23.
        #expect(hours(day(11, 2), at(day(10, 30), 16)) == 73)
        #expect(hours(day(3, 15, 2027), at(day(3, 12, 2027), 16)) == 71)
    }

    @Test("The expected move takes the time that is really left")
    func expectedMove() {
        let monday = OptionExpirySummary.make(tradeDate: day(12, 14), now: at(day(12, 11), 21), spot: 340, impliedVolatility: 0.40)
        #expect(monday.dte == 3)
        #expect(abs(monday.expectedMove - 11.89) < 0.01)
        func today(_ hour: Int, _ minute: Int) -> Double {
            OptionExpirySummary.make(tradeDate: day(12, 11), now: at(day(12, 11), hour, minute), spot: 680, impliedVolatility: 0.16).expectedMove
        }
        #expect(abs(today(9, 35) - 2.94) < 0.011)
        #expect(abs(today(15, 30) - 0.82) < 0.011)
    }

    @Test("Positions count the days by the calendar and their fills by the trade date")
    func rows() throws {
        let call = try Contract.option(underlying: "NVDA", expiry: "20261228", strike: 185, right: .call)
        let position = try Position(contract: call, quantity: 1, averagePrice: 5)
        func days(_ now: Date) -> Int? {
            PortfolioCalculator.positionRows(
                positions: [position], quotesBySymbol: [:], referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: now), now: now
            ).first?.daysToExpiry
        }
        #expect(days(at(day(12, 24), 21)) == 4)
        #expect(days(at(day(12, 26), 12)) == 2)
        #expect(days(at(day(12, 28), 10)) == 0)
    }

    // MARK: The time that is typed

    @Test("An evening time typed by day is tonight, and one typed in the evening belongs to the day that has begun")
    func typedTimes() {
        let wednesday = day(12, 9)
        func typed(_ text: String, _ now: Date) -> Date? { TypedTime.moment(of: text, now: now) }
        #expect(typed("8:30 PM", at(wednesday, 14)) == at(wednesday, 20, 30))
        #expect(typed("9:30 PM", at(wednesday, 14)) == at(wednesday, 21, 30))
        #expect(typed("21:30", at(wednesday, 14)) == at(wednesday, 21, 30))
        #expect(typed("10:00 AM", at(wednesday, 21)) == at(day(12, 10), 10))
        #expect(typed("8:30 PM", at(wednesday, 21)) == at(wednesday, 20, 30))
        #expect(typed("9:30 PM", at(wednesday, 21)) == at(wednesday, 21, 30))
        #expect(typed("2:00 PM", at(wednesday, 15)) == at(wednesday, 14))
        #expect(typed("12:30 AM", at(wednesday, 14)) == at(day(12, 10), 0, 30))
        #expect(typed("12:30 AM", at(wednesday, 1)) == at(wednesday, 0, 30))
        #expect(typed("9:30 PM", at(day(12, 11), 14)) == at(day(12, 11), 21, 30))
        #expect(typed("9:30 PM", at(day(12, 12), 12)) == at(day(12, 12), 21, 30))
        #expect(typed("10:00 AM", at(day(12, 11), 21)) == at(day(12, 14), 10))
        #expect(typed("soon", at(wednesday, 14)) == nil)
        #expect(typed("13:00 PM", at(wednesday, 14)) == nil)
    }

    @Test("The review asks for a tick when the time is over, and when a Day order ends before it")
    func warnings() throws {
        let now = at(day(12, 9), 14)
        func warning(_ time: String, tif: TimeInForce, hours: TradingHoursChoice = .always) throws -> ReviewWarning? {
            var draft = OrderDraft(contract: try .stock("NVDA"), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184)
            draft.tif = tif
            draft.tradingHours = hours
            draft.goodAfterTime = time
            return OrderDescriber.warnings(draft, quoteAtReview: nil, position: nil, context: ReviewWarningContext(now: now)).first { $0.id == "W11" }
        }
        #expect(try warning("9:30 PM", tif: .gtc) == nil)
        #expect(try warning("3:00 PM", tif: .day) == nil)
        let ends = try #require(try warning("9:30 PM", tif: .day))
        #expect(ends.mustTick && ends.text.contains("choose GTC"))
        #expect(try warning("5:00 PM", tif: .day, hours: .regular)?.text.contains("choose GTC") == true)
        #expect(try warning("5:00 PM", tif: .day, hours: .extended) == nil)
        let over = try #require(try warning("1:00 PM", tif: .day))
        #expect(over.mustTick && over.text.contains("has passed today"))
    }

    // MARK: Countdown

    @Test("The daily candle counts down to the close of the trade date that runs")
    func dailyCountdown() {
        func left(_ now: Date) -> String { ChartGeometry.countdown(interval: .day1, at: now) }
        #expect(left(at(day(12, 28), 14)) == "2h 00m")
        #expect(left(at(day(12, 28), 17)).isEmpty)
        #expect(left(at(day(12, 9), 21)) == "19h 00m")
        #expect(left(at(day(12, 11), 21)) == "67h 00m")
        #expect(left(at(day(12, 25), 10)) == "78h 00m")
        #expect(left(at(day(12, 26), 12)) == "52h 00m")
        #expect(left(at(day(12, 24), 12, 30)) == "30m")
        #expect(left(at(day(10, 30), 21)) == "68h 00m")
    }

    @Test("A candle of minutes counts from the start of its session, and not at all while nothing trades")
    func intradayCountdown() {
        #expect(ChartGeometry.countdown(interval: .hour1, at: at(day(12, 19), 10, 5)) == "55:00")
        #expect(ChartGeometry.countdown(interval: .hour4, at: at(day(12, 19), 13)) == "3:00:00")
        // Before IBKR traded at weekends nothing ran on a Saturday.
        #expect(ChartGeometry.countdown(interval: .hour1, at: at(day(12, 12), 10, 5)).isEmpty)
        #expect(ChartGeometry.countdown(interval: .minute5, at: at(day(12, 25), 10)).isEmpty)
        #expect(ChartGeometry.countdown(interval: .hour1, at: at(day(12, 9), 15, 40)) == "20:00")
        #expect(ChartGeometry.countdown(interval: .minute5, at: at(day(12, 9), 9, 32)) == "3:00")
        #expect(ChartGeometry.countdown(interval: .minute5, at: at(day(12, 9), 17), schedule: .usIndices).isEmpty)
    }

    // MARK: Hours of another time zone

    @Test("Hours in Central time are kept in New York time, and are not turned twice")
    func centralHours() throws {
        let raw = "20261222:0830-20261222:1500;20261225:CLOSED"
        let turned = try #require(HoursParser.inNewYorkTime(raw, timeZoneId: "US/Central"))
        #expect(turned == "20261222:0930-20261222:1600;20261225:CLOSED")
        #expect(HoursParser.inNewYorkTime(raw, timeZoneId: "US/Eastern") == raw)
        #expect(HoursParser.inNewYorkTime(nil, timeZoneId: "US/Central") == nil)
        #expect(HoursParser.inNewYorkTime(raw, timeZoneId: "Nowhere/AtAll") == nil)
    }

    // MARK: Volumes

    @Test("A volume just under a unit is written in the next one")
    func volumes() {
        #expect(KeelFormat.volume(999_949) == "999.9K")
        #expect(KeelFormat.volume(999_950) == "1.00M")
        #expect(KeelFormat.volume(999_994_999) == "999.99M")
        #expect(KeelFormat.volume(999_995_000) == "1.00B")
        #expect(KeelFormat.volume(999.6) == "1.0K")
        #expect(KeelFormat.volume(999.4) == "999")
    }
}
