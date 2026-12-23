import Foundation
import Testing
@testable import KeelDomain

/// The candles of a card are IBKR's finished days and nothing else (`PLAN.md` `A61`).
@Suite("Candles of the result cards")
struct CardCandlesTests {
    private static func bar(_ day: TradeDate, minute: Int = 0, _ open: Double, _ high: Double, _ low: Double, _ close: Double) -> Bar {
        Bar(timestamp: day.easternDate(minuteOfDay: minute == 0 ? 570 : minute), open: open, high: high, low: low, close: close, volume: 100, interval: .day1)
    }

    private static func days(_ count: Int, from first: TradeDate) -> [TradeDate] {
        var days = [first]
        while days.count < count { days.append(SessionSchedule.usEquities.nextTradingDay(after: days[days.count - 1])) }
        return days
    }

    @Test("Only the days of the trade")
    func onlyItsDays() throws {
        let days = Self.days(6, from: TradeDate(year: 2026, month: 9, day: 1))
        let bars = days.map { Self.bar($0, 100, 102, 99, 101) }
        let candles = try #require(CardCandles.candles(from: days[1], through: days[3], endingAt: 101, in: bars))
        #expect(candles.map { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) } == Array(days[1...3]))
        #expect(CardCandles.candles(from: days[5].addingCalendarDays(10), through: days[5].addingCalendarDays(20), endingAt: 101, in: bars) == nil)
    }

    @Test("The hours of an option make one candle for each day")
    func hours() throws {
        let days = Self.days(2, from: TradeDate(year: 2026, month: 9, day: 1))
        let bars = [
            Self.bar(days[0], minute: 600, 2, 3, 1.5, 2.5), Self.bar(days[0], minute: 660, 2.5, 4, 2.4, 3.5), Self.bar(days[1], minute: 600, 3.5, 3.6, 3, 3.2)
        ]
        let candles = try #require(CardCandles.candles(from: days[0], through: days[1], endingAt: 3.2, in: bars))
        #expect(candles.count == 2)
        #expect([candles[0].open, candles[0].high, candles[0].low, candles[0].close] == [2, 4, 1.5, 3.5])
    }

    @Test("A long time is drawn in 46 candles, with the first open, the last close, and every high and low in them")
    func longTime() throws {
        let days = Self.days(200, from: TradeDate(year: 2026, month: 1, day: 5))
        let bars = days.enumerated().map { Self.bar($0.element, 100 + Double($0.offset), 103 + Double($0.offset), 98, 101 + Double($0.offset)) }
        let candles = try #require(CardCandles.candles(from: days[0], through: days[199], endingAt: 300, in: bars))
        #expect(candles.count == CardCandles.most)
        #expect(candles.first?.open == 100 && candles.last?.close == 300)
        #expect(candles.map(\.high).max() == 302 && candles.map(\.low).min() == 98)
    }

    @Test("After a split the days stand at other prices than the trade: no candles instead of wrong ones")
    func split() {
        let days = Self.days(3, from: TradeDate(year: 2026, month: 9, day: 1))
        let bars = days.map { Self.bar($0, 10, 10.2, 9.9, 10.1) }
        #expect(CardCandles.candles(from: days[0], through: days[2], endingAt: 101, in: bars) == nil)
        #expect(CardCandles.candles(from: days[0], through: days[2], endingAt: 10, in: bars)?.count == 3)
    }

    @Test("30 styles in the order of the window, the quiet ones first; what a person chose is read back, and an unknown style is the first one")
    func styles() throws {
        #expect(CardStyle.all.count == 30 && Set(CardStyle.all).count == 30)
        #expect(CardStyle.all.filter(\.isQuiet).map(\.number) == Array(15...24) + [29, 30])
        #expect(CardStyle.all.prefix(12).allSatisfy(\.isQuiet) && !CardStyle.all.dropFirst(12).contains(where: \.isQuiet))
        #expect(!CardStyle.all.contains { $0.drawsCandles && $0.followsCandles })
        let choices = CardChoices(style: try #require(CardStyle.all.last), showsAmount: false, showsQuantity: true)
        #expect(try JSONDecoder().decode(CardChoices.self, from: JSONEncoder().encode(choices)) == choices)
        #expect(CardChoices().style == .chart)
    }
}
