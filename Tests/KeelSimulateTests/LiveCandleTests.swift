import Foundation
import Testing
@testable import KeelDomain
@testable import KeelSimulate

/// After 1:52 PM the simulated market makes candles as a real one does (`docs/dev/reviews/WALK-2.md` N17, N25, N26).
@Suite("KeelSimulate A39: new candles")
struct LiveCandleTests {
    private static let start = TradeDate.canonicalMockToday.easternDate(hour: 13, minute: 52)

    private struct Market {
        let clock = TestClock(now: LiveCandleTests.start)
        let broker: SimulatedBroker

        init() async throws {
            broker = SimulatedBroker(clock: clock)
            try await broker.connect()
        }

        func runs(for duration: TimeInterval, every step: Double = 1.5) async {
            for _ in 0..<Int(duration / step) {
                clock.advance(by: .seconds(step))
                await broker.stepTick()
            }
        }

        func bars(_ contract: Contract, _ interval: BarInterval, extendedHours: Bool = true, isLive: Bool = false) async throws -> [Bar] {
            try await broker.bars(
                contract: contract, interval: interval, query: .latest(count: 40), extendedHours: extendedHours, keepUpToDate: isLive
            )
        }
    }

    private static func stock(_ symbol: String) throws -> Contract { try #require(CanonicalMarket.contract(for: symbol)) }

    @Test("N17: when a bar ends the next one begins, and the bars that were sent are those that a new question gets", arguments: [
        BarInterval.second5, .second30, .minute1, .minute5, .minute15, .minute30, .day1, .week1, .month1
    ])
    func newCandles(interval: BarInterval) async throws {
        let market = try await Market()
        let nvidia = try Self.stock("NVDA")
        let events = market.broker.events()
        var shown = try await market.bars(nvidia, interval, isLive: true)
        let before = try #require(shown.last)
        await market.runs(for: 540)  // To 2:01 PM, over the turn of the hour.
        await market.broker.disconnect()
        for await event in events {
            if case .connectionChanged(let state) = event, !state.isConnected { break }
            guard case .liveBarUpdated(nvidia, interval, true, let bar) = event else { continue }
            if let index = shown.firstIndex(where: { $0.timestamp == bar.timestamp }) {
                shown[index] = bar
            } else {
                #expect(bar.timestamp > shown.last?.timestamp ?? .distantPast)
                shown.append(bar)
            }
        }
        try await market.broker.connect()
        let asked = try await market.bars(nvidia, interval)
        let last = try #require(asked.last)
        #expect(shown.suffix(20).map(\.timestamp) == asked.suffix(20).map(\.timestamp))
        #expect(shown.suffix(20).dropLast().map(\.close) == asked.suffix(20).dropLast().map(\.close))
        #expect(shown.suffix(20).dropLast().map(\.volume) == asked.suffix(20).dropLast().map(\.volume))
        #expect(asked.allSatisfy { $0.low <= min($0.open, $0.close) && $0.high >= max($0.open, $0.close) && $0.volume > 0 })
        guard let length = [BarInterval.second5: 5.0, .second30: 30, .minute1: 60, .minute5: 300, .minute15: 900, .minute30: 1_800][interval] else {
            #expect(last.timestamp == before.timestamp, "A day, a week and a month go on.")
            #expect(last.volume > before.volume)
            return
        }
        let now = market.clock.now
        #expect(last.timestamp <= now && now.timeIntervalSince(last.timestamp) <= length + 1.5)
        let today = asked.suffix(4)
        let steps = zip(today, today.dropFirst()).map { $1.timestamp.timeIntervalSince($0.timestamp) }
        #expect(steps.allSatisfy { $0 == length }, "\(steps)")
    }

    @Test("N17: a new session begins a new candle, and none begins after the last trade of regular hours")
    func sessions() async throws {
        let market = try await Market()
        let nvidia = try Self.stock("NVDA")
        await market.runs(for: 2.25 * 3_600, every: 30)  // To 4:07 PM.
        let close = TradeDate.canonicalMockToday.easternDate(hour: 16, minute: 0)
        #expect(try await market.bars(nvidia, .minute30).last?.timestamp == close)
        #expect(try await market.bars(nvidia, .minute5, extendedHours: false).last?.timestamp == close.addingTimeInterval(-300))
        await market.runs(for: 4 * 3_600, every: 30)  // To 8:07 PM on Friday: the weekend has begun.
        let weekend = try #require(try await market.bars(nvidia, .minute5).last)
        #expect(weekend.timestamp == close.addingTimeInterval(4 * 3_600 + 300) && weekend.session == SessionKind.weekend.rawValue)
        #expect(weekend.tradeDayOffset == TradeDate(year: 2026, month: 12, day: 7).mockDayOffset)
        // The one stock that is not traded around the clock has its last candle at 7:55 PM.
        #expect(try await market.bars(try Self.stock("PLD"), .minute5).last?.timestamp == close.addingTimeInterval(4 * 3_600 - 300))
        market.clock.advance(by: .seconds(48 * 3_600))  // To 8:07 PM on Sunday: still the weekend.
        await market.runs(for: 600, every: 30)
        let evening = try #require(try await market.bars(nvidia, .minute5).last)
        #expect(evening.timestamp == close.addingTimeInterval(52 * 3_600 + 900))
        #expect(evening.tradeDayOffset == TradeDate(year: 2026, month: 12, day: 7).mockDayOffset)
    }

    @Test("N17: an option gets new candles too, and a replay of today's morning none of the afternoon")
    func optionsAndReplays() async throws {
        let market = try await Market()
        await market.runs(for: 600)
        let option = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        #expect(try await market.bars(option, .minute5, extendedHours: false).last?.timestamp == Self.start.addingTimeInterval(480))
        let morning = try await market.broker.bars(
            contract: Self.stock("NVDA"), interval: .minute5,
            query: .ending(at: Self.start.addingTimeInterval(-3_600), count: 10), extendedHours: true, keepUpToDate: false
        )
        #expect(try #require(morning.last).timestamp < Self.start.addingTimeInterval(-3_600))
    }

    @Test("N25, N26: an index has no volume, also not in the running candle", arguments: ["SPX", "VIX"])
    func indexHasNoVolume(symbol: String) async throws {
        let market = try await Market()
        let index = try Self.stock(symbol)
        await market.runs(for: 3)
        #expect(try await market.bars(index, .minute5, isLive: true).allSatisfy { $0.volume == 0 })
        await market.runs(for: 200)
        let bars = try await market.bars(index, .minute5, isLive: true)
        #expect(bars.allSatisfy { $0.volume == 0 })
        #expect(bars.last?.timestamp == Self.start.addingTimeInterval(180))
    }
}
