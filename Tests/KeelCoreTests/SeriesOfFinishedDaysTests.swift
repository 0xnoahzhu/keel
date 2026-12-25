import Foundation
import KeelDomain
import KeelTestSupport
import Testing
@testable import KeelCore

/// `A74`, `IN-12`: a finished candle keeps its prices. Series without a stream of their own follow the quote, and only where the
/// trade belongs to the candle.
@MainActor
@Suite("KeelCore A74 — Series of Finished Days")
struct SeriesOfFinishedDaysTests {
    private static let contract = OtherMarketBroker.contract(for: "ZZTA")
    private static let dec18 = TradeDate(year: 2026, month: 12, day: 18)
    private static let dec21 = TradeDate(year: 2026, month: 12, day: 21)
    private static let dec22 = TradeDate(year: 2026, month: 12, day: 22)
    private static let dec23 = TradeDate(year: 2026, month: 12, day: 23)

    private static func bar(_ moment: Date, _ interval: BarInterval, close: Double) -> Bar {
        Bar(
            timestamp: moment, open: close - 1, high: close + 1, low: close - 2, close: close, volume: 1_000, interval: interval,
            session: SessionKind.regular.rawValue, tradeDayOffset: 0
        )
    }

    @MainActor
    private struct Fixture {
        let store = SeriesStore()
        let key: MarketBarSeriesKey

        init(_ bars: [Bar], extendedHours: Bool = false) {
            key = MarketBarSeriesKey(contract: contract, interval: bars[0].interval, extendedHours: extendedHours)
            store.storeInitialBars(bars, for: key, asOf: bars[0].timestamp)
        }

        var bars: [Bar] { store.reading(for: key).value ?? [] }

        func trade(_ price: Double, at moment: Date?) {
            _ = store.applyQuoteToNonLiveSeries(
                contractId: contract.id, quote: Quote(symbol: "ZZTA", last: price, previousClose: 99, lastTradeTimestamp: moment),
                asOf: moment ?? dec23.easternDate(hour: 12, minute: 0)
            )
        }
    }

    @Test("A daily candle takes the trades of its own regular session only, and the next session begins one of its own")
    func dailyCandles() {
        let days = [Self.dec21, Self.dec22].map { Self.bar($0.easternDate(minuteOfDay: 570), .day1, close: 100) }
        let series = Fixture(days)
        series.trade(120, at: Self.dec22.easternDate(hour: 17, minute: 0))
        series.trade(121, at: Self.dec22.easternDate(hour: 21, minute: 0))
        series.trade(80, at: Self.dec23.easternDate(hour: 8, minute: 0))
        series.trade(130, at: nil)
        series.trade(131, at: Self.dec21.easternDate(hour: 12, minute: 0))
        #expect(series.bars == days, "no price of the evening, of the night or of the early morning belongs to December 22")

        series.trade(105, at: Self.dec23.easternDate(hour: 9, minute: 31))
        #expect(series.bars.dropLast().elementsEqual(days))
        #expect(series.bars.last?.timestamp == Self.dec23.easternDate(minuteOfDay: 570))
        #expect(series.bars.last?.open == 105 && series.bars.last?.high == 105 && series.bars.last?.low == 105)
        series.trade(107, at: Self.dec23.easternDate(hour: 9, minute: 32))
        #expect(series.bars.count == 3 && series.bars.last?.high == 107 && series.bars.last?.open == 105)
    }

    @Test("A weekly and a monthly candle go on through their own period and end with it")
    func longCandles() {
        let week = Fixture([Self.bar(Self.dec18.easternDate(minuteOfDay: 570), .week1, close: 100)])
        week.trade(103, at: Self.dec18.easternDate(hour: 15, minute: 0))
        #expect(week.bars.map(\.close) == [103])
        week.trade(104, at: Self.dec21.easternDate(hour: 10, minute: 0))
        week.trade(105, at: Self.dec22.easternDate(hour: 10, minute: 0))
        #expect(week.bars.map(\.close) == [103, 105])

        let month = Fixture([Self.bar(TradeDate(year: 2026, month: 12, day: 1).easternDate(minuteOfDay: 570), .month1, close: 100)])
        month.trade(103, at: TradeDate(year: 2026, month: 12, day: 31).easternDate(hour: 15, minute: 0))
        month.trade(104, at: TradeDate(year: 2027, month: 1, day: 4).easternDate(hour: 10, minute: 0))
        #expect(month.bars.map(\.close) == [103, 104])
    }

    @Test("An hour candle past its end begins the next one; extended hours run uncut over 9:30 and 16:00 and end at 20:00")
    func hourCandles() {
        let start = Self.dec22.easternDate(hour: 14, minute: 0)
        let hours = Fixture([Self.bar(start, .hour1, close: 100)])
        hours.trade(101, at: start.addingTimeInterval(3_599))
        hours.trade(102, at: start.addingTimeInterval(3_700))
        #expect(hours.bars.map(\.close) == [101, 102])
        #expect(hours.bars.last?.timestamp == start.addingTimeInterval(3_600))
        hours.trade(90, at: Self.dec22.easternDate(hour: 17, minute: 0))
        #expect(hours.bars.map(\.close) == [101, 102])
        hours.trade(103, at: Self.dec23.easternDate(hour: 9, minute: 31))
        #expect(hours.bars.map(\.close) == [101, 102, 103])
        #expect(hours.bars.last?.timestamp == Self.dec23.easternDate(hour: 9, minute: 30))

        // The last trade of the evening before says nothing about the first candle of the day.
        let early = Self.bar(Self.dec23.easternDate(hour: 4, minute: 0), .minute5, close: 100)
        let morning = Fixture([early], extendedHours: true)
        morning.trade(140, at: Self.dec22.easternDate(hour: 19, minute: 59))
        #expect(morning.bars == [early])

        // With extended hours 1h candles begin on full hours: 9:00 runs uncut over 9:30, and 15:00 ends at 16:00.
        let bell = Fixture([Self.bar(Self.dec22.easternDate(hour: 9, minute: 0), .hour1, close: 100)], extendedHours: true)
        bell.trade(115, at: Self.dec22.easternDate(hour: 9, minute: 45))
        #expect(bell.bars.map(\.close) == [115])
        #expect(bell.bars.last?.timestamp == Self.dec22.easternDate(hour: 9, minute: 0))

        let around = Fixture([Self.bar(Self.dec22.easternDate(hour: 15, minute: 0), .hour1, close: 100)], extendedHours: true)
        around.trade(110, at: Self.dec22.easternDate(hour: 16, minute: 5))
        #expect(around.bars.map(\.close) == [100, 110])
        #expect(around.bars.last?.timestamp == Self.dec22.easternDate(hour: 16, minute: 0))
    }
}
