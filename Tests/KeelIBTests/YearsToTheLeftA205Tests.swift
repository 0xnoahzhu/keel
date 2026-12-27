import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// A205: a chart of years that was moved to the left asked for 415 years at once, was refused, and said that there are no older candles.
@Suite("A205: older candles of quarters and years", .timeLimit(.minutes(2)))
struct YearsToTheLeftA205Tests {
    @Test("A screen of years to the left asks for twenty at a time, and goes on")
    @MainActor
    func twentyAtATime() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vix = try Contract.index("VIX", conId: 13_455_763, name: "CBOE Volatility Index", exchange: "CBOE")
        let key = MarketBarSeriesKey(contract: vix, interval: .month1, isLive: true)
        hub.setNeeds([.bars(key, count: 252)], for: .tradeChart)
        try await rig.until("the months are there") { hub.bars(key).isReady }
        let before = try #require(hub.bars(key).value)
        // Four hundred years, as a wide window asks for them. The gateway has candles from January 1999 on; the second answer has none.
        for _ in 0..<2 {
            hub.loadOlder(key, count: 4_800)
            try await rig.until("the answer came") { !hub.mayHaveOlderBars(key) || (hub.bars(key).value?.count ?? 0) > before.count }
            await hub.settled()
            let now = try #require(hub.bars(key).value)
            #expect(now.count > before.count && Array(now.suffix(before.count)) == before)
            // One candle a month, also where the two answers meet.
            let months = now.map { TradeDate(easternCalendarDateOf: $0.timestamp) }.map { $0.year * 12 + $0.month }
            #expect(zip(months, months.dropFirst()).allSatisfy { $1 == $0 + 1 }, "\(zip(months, months.dropFirst()).filter { $1 != $0 + 1 })")
            #expect(months.first == 1_999 * 12 + 1)
        }
        #expect(hub.hasOldestBar(key))
        #expect(hub.olderBarRefusal(for: key) == nil)
        let asked = await rig.gateway.requests(named: "HistoricalDataRequest").map { $0.text("duration") }
        #expect(!asked.isEmpty && asked.allSatisfy { !$0.hasSuffix(" Y") || (Int($0.dropLast(2)) ?? 99) <= 21 }, "\(asked)")
        await hub.stop()
        await rig.end()
    }

    @Test("Where two answers meet stands one candle of a week or month", arguments: [BarInterval.week1, .month1, .day1])
    func seam(interval: BarInterval) {
        func bar(_ month: Int, _ day: Int) -> Bar {
            Bar(
                timestamp: TradeDate(year: 2026, month: month, day: day).easternDate(minuteOfDay: 0), open: 1, high: 1, low: 1, close: 1,
                volume: 1, interval: interval
            )
        }
        // Friday, November 20 is the edge; the 13th is of the week before, the 19th of the same one.
        let answer = [bar(10, 30), bar(11, 13), bar(11, 19), bar(11, 20)]
        let older = KeptCandles.before(bar(11, 20), in: answer, interval: interval)
        #expect(older == Array(answer.prefix(interval == .month1 ? 1 : interval == .week1 ? 2 : 3)))
    }

    @Test("Not even a small chart of centuries asks for more than sixty years", arguments: [BarInterval.week1, .month1])
    func mostYears(interval: BarInterval) {
        let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 11, minute: 0)
        func duration(_ count: Int) -> String {
            IBBroker.plan(.latest(count: count), interval: interval, extendedHours: false, schedule: .usEquities, now: now).duration
        }
        #expect(duration(9_000) == "60 Y")
        #expect(duration(interval == .month1 ? 240 : 1_040) == "20 Y")
        #expect(duration(12) == (interval == .month1 ? "12 M" : "12 W"))
    }
}
