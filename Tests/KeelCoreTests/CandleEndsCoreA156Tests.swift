import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain

/// `PLAN.md` A156: `SeriesStore.candle`, `LastCandle`, and `PeekStageBuilder.barIndex` across 9:30 and midnight.
@Suite("A156: live price, LastCandle, and Peek barIndex")
@MainActor
struct CandleEndsCoreA156Tests {
    private static func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: hour * 60 + minute).addingTimeInterval(Double(second))
    }

    private static func bar(_ timestamp: Date, _ interval: BarInterval, close: Double = 190.0, session: SessionKind = .pre) -> Bar {
        Bar(timestamp: timestamp, open: 189.0, high: 191.0, low: 188.5, close: close, volume: 1_000, interval: interval, session: session.rawValue)
    }

    @Test("Extended 1h: a trade at 10:15 stays inside the candle of 9:30, and one at 9:45 begins it")
    func extendedOneHourTradesAroundTheBell() throws {
        let contract = try Contract.stock("NVDA")
        let key = MarketBarSeriesKey(contract: contract, interval: .hour1, extendedHours: true, isLive: false)
        func bars(after first: Bar, trade: Date) throws -> [Bar] {
            let store = SeriesStore()
            store.setNeededKeys([key])
            store.storeInitialBars([first], for: key, asOf: first.timestamp.addingTimeInterval(1_200))
            let quote = Quote(symbol: "NVDA", last: 195.25, lastTradeTimestamp: trade)
            let changed = store.applyQuoteToNonLiveSeries(contractId: contract.id, quote: quote, asOf: trade)
            #expect(changed)
            return try #require(store.reading(for: key).value)
        }

        let bar930 = Self.bar(Self.at(4, 9, 30), .hour1, session: .regular)
        let inside = try bars(after: bar930, trade: Self.at(4, 10, 15))
        #expect(inside.map(\.timestamp) == [bar930.timestamp] && inside.map(\.close) == [195.25])
        let held = LastCandle(last: bar930, interval: .hour1, extendedHours: true, trade: Self.at(4, 10, 15), now: Self.at(4, 10, 15), schedule: .usEquities)
        #expect(held.holdsPrice && !held.isBehind)

        let bar9 = Self.bar(Self.at(4, 9, 0), .hour1)
        let next = try bars(after: bar9, trade: Self.at(4, 9, 45))
        #expect(next.map(\.timestamp) == [bar9.timestamp, bar930.timestamp] && next.map(\.close) == [190.0, 195.25])
        let past = LastCandle(last: bar9, interval: .hour1, extendedHours: true, trade: Self.at(4, 9, 45), now: Self.at(4, 9, 45), schedule: .usEquities)
        #expect(!past.holdsPrice)
    }

    @Test("Regular 1h: the 9:30 candle holds the price of 10:15 and ends at 10:30 (10:32 is behind)")
    func regularOneHourEndsAt1030() {
        let bar930 = Self.bar(Self.at(4, 9, 30), .hour1, session: .regular)
        func state(_ moment: Date) -> LastCandle {
            LastCandle(last: bar930, interval: .hour1, extendedHours: false, trade: moment, now: moment, schedule: .usEquities)
        }
        #expect(state(Self.at(4, 10, 15)).holdsPrice && !state(Self.at(4, 10, 15)).isBehind)
        #expect(!state(Self.at(4, 10, 32)).holdsPrice)
        #expect(state(Self.at(4, 10, 32)).isBehind)
    }

    @Test("PeekStageBuilder.barIndex finds 9:45 in the 1h candle of 9:30, and 0:30 in the 4h candle of midnight")
    func peekBarIndex() {
        let hours = [(8, 0), (9, 0), (9, 30)].map { Self.bar(Self.at(4, $0.0, $0.1), .hour1) }
        #expect(PeekStageBuilder.barIndex(in: hours, at: PeekStageMoment(timestamp: Self.at(4, 9, 45)), isDaily: false) == 2)
        #expect(PeekStageBuilder.barIndex(in: hours, at: PeekStageMoment(timestamp: Self.at(4, 9, 15)), isDaily: false) == 1)
        let fours = [Self.bar(Self.at(3, 21, 0), .hour4, session: .overnight), Self.bar(Self.at(4, 0, 0), .hour4, session: .overnight)]
        #expect(PeekStageBuilder.barIndex(in: fours, at: PeekStageMoment(timestamp: Self.at(4, 0, 30)), isDaily: false) == 1)
        #expect(PeekStageBuilder.barIndex(in: fours, at: PeekStageMoment(timestamp: Self.at(3, 23, 30)), isDaily: false) == 0)
    }

    @Test("A drawing begun at 9:45 on 5m stands on the 1h candle of 9:30")
    func chartDrawingAt945() {
        let hours = [(8, 0), (9, 0), (9, 30), (10, 30)].map { Self.bar(Self.at(4, $0.0, $0.1), .hour1) }
        let drawing = ChartToolDragState(
            symbol: "NVDA",
            tool: .measure(.ruler),
            start: ChartToolAnchor(moment: Self.at(4, 9, 45), price: 189.5),
            end: ChartToolAnchor(moment: Self.at(4, 10, 40), price: 192.0)
        )
        let placed = drawing.place(in: hours, of: "NVDA", extendedHours: true, schedule: .usEquities)
        #expect(placed?.startBar == 2)
        #expect(placed?.endBar == 3)
    }

    @Test("LastCandle: 4h candles of the night end at midnight, those of the day at 1:30 PM")
    func lastCandleOfFourHours() {
        func state(_ start: Date, extended: Bool, _ moment: Date) -> LastCandle {
            let last = Self.bar(start, .hour4)
            return LastCandle(last: last, interval: .hour4, extendedHours: extended, trade: moment, now: moment, schedule: .usEquities, bars: [last])
        }
        #expect(state(Self.at(3, 21, 0), extended: true, Self.at(3, 23, 50)).holdsPrice)
        #expect(!state(Self.at(3, 21, 0), extended: true, Self.at(4, 0, 30)).holdsPrice)
        #expect(state(Self.at(4, 0, 0), extended: true, Self.at(4, 0, 30)).holdsPrice)
        for extended in [true, false] {
            #expect(state(Self.at(4, 9, 30), extended: extended, Self.at(4, 13, 20)).holdsPrice)
            #expect(state(Self.at(4, 9, 30), extended: extended, Self.at(4, 13, 32)).isBehind)
        }
    }
}
