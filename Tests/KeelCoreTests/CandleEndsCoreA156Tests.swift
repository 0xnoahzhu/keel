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

    @Test("Extended 1h: trade at 9:45 stays inside the 9:00 candle in SeriesStore and LastCandle")
    func extendedOneHourTradeAt945HoldsPrice() throws {
        let bar9 = Self.bar(Self.at(4, 9, 0), .hour1, close: 190.0, session: .pre)
        let trade945 = Self.at(4, 9, 45)

        // 1. SeriesStore.applyQuoteToNonLiveSeries must update the 9:00 bar, not append a 9:30 bar.
        let store = SeriesStore()
        let contract = try Contract.stock("NVDA")
        let key = MarketBarSeriesKey(contract: contract, interval: .hour1, extendedHours: true, isLive: false)
        store.setNeededKeys([key])
        store.storeInitialBars([bar9], for: key, asOf: Self.at(4, 9, 20))
        let quote = Quote(symbol: "NVDA", last: 195.25, lastTradeTimestamp: trade945)
        let changed = store.applyQuoteToNonLiveSeries(contractId: contract.id, quote: quote, asOf: trade945)
        #expect(changed)
        let bars = try #require(store.reading(for: key).value)
        #expect(bars.count == 1, "Must not create a bogus 9:30 bar beside 9:00; got \(bars.map { EasternWallTime(date: $0.timestamp).timeLabel })")
        #expect(bars[0].timestamp == bar9.timestamp)
        #expect(bars[0].close == 195.25)

        // 2. LastCandle must say the 9:00 candle holds the 9:45 price.
        let state = LastCandle(last: bar9, interval: .hour1, extendedHours: true, trade: trade945, now: trade945, schedule: .usEquities)
        #expect(state.holdsPrice)
        #expect(!state.isBehind)
    }

    @Test("Regular 1h: 9:30 candle holds 9:45 price and ends at 10:00 (10:02 is behind)")
    func regularOneHour930EndsAt1000() {
        let bar930 = Self.bar(Self.at(4, 9, 30), .hour1, close: 190.0, session: .regular)
        let inside = LastCandle(last: bar930, interval: .hour1, extendedHours: false, trade: Self.at(4, 9, 45), now: Self.at(4, 9, 45), schedule: .usEquities)
        #expect(inside.holdsPrice && !inside.isBehind)

        let afterClose = LastCandle(last: bar930, interval: .hour1, extendedHours: false, trade: Self.at(4, 10, 2), now: Self.at(4, 10, 2), schedule: .usEquities)
        #expect(!afterClose.holdsPrice)
        #expect(afterClose.isBehind, "9:30-10:00 candle ended 2 minutes before 10:02 (> 90s grace)")
    }

    @Test("PeekStageBuilder.barIndex finds 9:45 in 9:00 1h bar and 0:30 in trailing midnight-crossing 23:00 4h bar")
    func peekBarIndexFinds945AndMidnightTrailing() {
        let bars1h = [
            Self.bar(Self.at(4, 8, 0), .hour1, session: .pre),
            Self.bar(Self.at(4, 9, 0), .hour1, session: .pre),
            Self.bar(Self.at(4, 10, 0), .hour1, session: .regular),
        ]
        #expect(PeekStageBuilder.barIndex(in: bars1h, at: PeekStageMoment(timestamp: Self.at(4, 9, 45)), isDaily: false) == 1)

        // Trailing 4h candle starting at 23:00 on Dec 3, running across midnight to 3:00 AM on Dec 4.
        let bars4h = [
            Self.bar(Self.at(3, 21, 0), .hour4, session: .overnight),
            Self.bar(Self.at(3, 23, 0), .hour4, session: .overnight),
        ]
        #expect(PeekStageBuilder.barIndex(in: bars4h, at: PeekStageMoment(timestamp: Self.at(4, 0, 30)), isDaily: false) == 1)
    }

    @Test("Chart drawings anchored at 9:45 on 5m land on the 9:00 bar when switching to 1h extended")
    func chartDrawingAt945MapsTo900OneHourBar() {
        let bars1h = [
            Self.bar(Self.at(4, 8, 0), .hour1, session: .pre),
            Self.bar(Self.at(4, 9, 0), .hour1, session: .pre),
            Self.bar(Self.at(4, 10, 0), .hour1, session: .regular),
            Self.bar(Self.at(4, 11, 0), .hour1, session: .regular),
        ]
        let drawing = ChartToolDragState(
            symbol: "NVDA",
            tool: .measure(.ruler),
            start: ChartToolAnchor(moment: Self.at(4, 9, 45), price: 189.5),
            end: ChartToolAnchor(moment: Self.at(4, 10, 20), price: 192.0)
        )
        let placed = drawing.place(in: bars1h, of: "NVDA", extendedHours: true, schedule: .usEquities)
        #expect(placed?.startBar == 1)
        #expect(placed?.endBar == 2)
    }

    @Test("LastCandle follows custom 4h precedent series and winter/summer UTC grid without stretching")
    func lastCandleRespectsFourHourCustomPrecedentsAndMidnight() {
        // Midnight-crossing 23:00 -> 3:00 AM 4h winter candle holds 0:30 AM price.
        let b21 = Self.bar(Self.at(3, 21, 0), .hour4, session: .overnight)
        let b23 = Self.bar(Self.at(3, 23, 0), .hour4, session: .overnight)
        let midnightState = LastCandle(
            last: b23, interval: .hour4, extendedHours: true, trade: Self.at(4, 0, 30), now: Self.at(4, 0, 30),
            schedule: .usEquities, bars: [b21, b23]
        )
        #expect(midnightState.holdsPrice && !midnightState.isBehind)

        // Custom regular 4h series (9:30 -> 13:30) from day 1 carries precedent to day 2's running 9:30 bar.
        let thu930 = Self.bar(Self.at(3, 9, 30), .hour4, session: .regular)
        let thu1330 = Self.bar(Self.at(3, 13, 30), .hour4, session: .regular)
        let fri930 = Self.bar(Self.at(4, 9, 30), .hour4, session: .regular)
        let at1130 = LastCandle(
            last: fri930, interval: .hour4, extendedHours: false, trade: Self.at(4, 11, 30), now: Self.at(4, 11, 30),
            schedule: .usEquities, bars: [thu930, thu1330, fri930]
        )
        #expect(at1130.holdsPrice && !at1130.isBehind, "Custom 9:30-13:30 precedent means 11:30 is still inside Fri 9:30")
    }
}
