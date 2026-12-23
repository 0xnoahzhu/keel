import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain

/// `PLAN.md` `G07`: both ends of a drawing are kept by time and price and found again in the candles that are shown.
@Suite("Chart drawings")
struct ChartDrawingTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 2)

    private func bars(_ interval: BarInterval, minutes: Int, from: Int, to: Int, on day: TradeDate = day) -> [Bar] {
        stride(from: from, to: to, by: minutes).map {
            Bar(timestamp: day.easternDate(minuteOfDay: $0), open: 10, high: 11, low: 9, close: 10, volume: 100, interval: interval)
        }
    }

    private func daily(_ days: [TradeDate], _ interval: BarInterval = .day1) -> [Bar] {
        days.map { Bar(timestamp: $0.easternDate(minuteOfDay: 0), open: 10, high: 11, low: 9, close: 10, volume: 100, interval: interval) }
    }

    private func ruler(_ bars: [Bar], _ first: Int, _ last: Int, now: Date = day.easternDate(minuteOfDay: 1_000)) throws -> ChartToolDragState {
        let start: ChartToolAnchor = try #require(ChartToolAnchor(bar: first, of: bars, price: 9.5, now: now))
        let end: ChartToolAnchor = try #require(ChartToolAnchor(bar: last, of: bars, price: 10.5, now: now))
        return ChartToolDragState(symbol: "NVDA", tool: .measure(.ruler), start: start, end: end)
    }

    @Test("Older and newer candles move the places, and other candles that contain the moments take the drawing")
    func sameMoments() throws {
        let five = bars(.minute5, minutes: 5, from: 570, to: 960)
        let drawn = try ruler(five, 7, 26)  // 10:05 and 11:40
        #expect(drawn.place(in: five, of: "NVDA") == ChartToolPlace(startBar: 7, startPrice: 9.5, endBar: 26, endPrice: 10.5))
        let longer = bars(.minute5, minutes: 5, from: 540, to: 965)
        #expect(drawn.place(in: longer, of: "NVDA")?.startBar == 13)
        #expect(drawn.place(in: longer, of: "NVDA")?.endBar == 32)
        let quarter = bars(.minute15, minutes: 15, from: 570, to: 960)
        #expect(drawn.place(in: quarter, of: "NVDA")?.startBar == 2)
        #expect(drawn.place(in: quarter, of: "NVDA")?.endBar == 8)
        let days = daily([Self.day.addingCalendarDays(-1), Self.day])
        #expect(drawn.place(in: days, of: "NVDA")?.startBar == 1)
        #expect(drawn.place(in: days, of: "NVDA")?.endBar == 1)
    }

    @Test("Without its candles, on another symbol, and before its end in a replay it is not shown")
    func notShown() throws {
        let early = bars(.minute5, minutes: 5, from: 480, to: 960)
        let drawn = try ruler(early, 0, 30)  // from 8:00, before the regular open
        #expect(drawn.place(in: bars(.minute5, minutes: 5, from: 570, to: 960), of: "NVDA") == nil)
        #expect(drawn.place(in: early, of: "AAPL") == nil)
        #expect(drawn.place(in: early, of: "NVDA", replayed: Self.day.easternDate(minuteOfDay: 629)) == nil)
        #expect(drawn.place(in: early, of: "NVDA", replayed: Self.day.easternDate(minuteOfDay: 630)) != nil)
        #expect(drawn.place(in: [], of: "NVDA") == nil)
        #expect(ChartToolAnchor(bar: 5, of: [], price: 1, now: .now) == nil)
    }

    @Test("Drawn on days or weeks, it stands on the regular open of the day in the shorter candles")
    func fromLongCandles() throws {
        // November 30, 2026 is a Monday.
        let days = (0..<3).map { TradeDate(year: 2026, month: 11, day: 30).addingCalendarDays($0) }
        let drawn = try ruler(daily(days), 1, 2)
        let hours = bars(.minute15, minutes: 15, from: 570, to: 960, on: days[1]) + bars(.minute15, minutes: 15, from: 570, to: 960, on: days[2])
        #expect(drawn.place(in: hours, of: "NVDA")?.startBar == 0)
        #expect(drawn.place(in: hours, of: "NVDA")?.endBar == 26)
        #expect(drawn.place(in: daily(days), of: "NVDA")?.endBar == 2)
        #expect(try ruler(daily([days[0].addingCalendarDays(-7), days[0]], .week1), 0, 1).place(in: daily(days), of: "NVDA") == nil)

        // The candle of a day that has not opened yet is found again too.
        let morning = days[2].easternDate(minuteOfDay: 420)
        let early = try ruler(daily(days), 0, 2, now: morning)
        #expect(early.end?.moment == morning)
        #expect(early.place(in: daily(days), of: "NVDA")?.endBar == 2)
    }

    @Test("A week whose day is a holiday keeps its drawing")
    func holidayWeek() throws {
        // Monday, September 7, 2026 is Labor Day.
        let weeks = daily([TradeDate(year: 2026, month: 8, day: 31), TradeDate(year: 2026, month: 9, day: 7)], .week1)
        #expect(try ruler(weeks, 0, 1).place(in: weeks, of: "NVDA")?.endBar == 1)
    }
}
