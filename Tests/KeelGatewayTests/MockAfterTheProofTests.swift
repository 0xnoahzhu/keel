import Foundation
import KeelDomain
import KeelRehearsalKit
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelGateway
@testable import KeelIB
@testable import KeelMock

private func eastern(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: hour * 60 + minute)
}

/// A118, point 9: the mock tells one story: its quotes, its candles, its book and its margins.
@Suite("A118: the mock after the proof", .timeLimit(.minutes(2)))
struct MockAfterTheProofTests {
    /// The close of the last candle of a minute.
    private static func lastTrade(_ symbol: String, _ market: WireScenario, at moment: Date) throws -> WireBar {
        let request = WireMessage("HistoricalDataRequest", [
            "contract": WireMessage("Contract", ["symbol": symbol, "exchange": "SMART"]), "endDateTime": "", "barSizeSetting": "1 min",
            "duration": "1 D", "whatToShow": "TRADES", "useRTH": false
        ])
        let bars = try WireHistory(market: market, now: moment).bars(for: request, of: try #require(market.instrument(symbol))).get()
        return try #require(bars.last)
    }

    @Test("PRF-candles-9, PRF-loose-18: closed, the last price is the last trade of its own history", arguments: [
        eastern(22, 19, 52), eastern(25, 11, 0), eastern(25, 19, 58), eastern(23, 2, 20)
    ])
    func oneClose(_ moment: Date) throws {
        let day = WireScenarioBuilder.rehearsalDay(at: moment, clientId: 41)
        for symbol in ["SPX", "NDX", "NVDA", "SPY"] {
            let quote = try #require(day.instrument(symbol)).quote, bar = try Self.lastTrade(symbol, day, at: moment)
            #expect(abs(bar.close - quote.last) < 0.02, "\(symbol): \(quote.last) beside \(bar.close)")
            #expect(quote.lastAt <= moment && quote.lastAt.timeIntervalSince(bar.start) <= 60, "\(symbol): \(quote.lastAt) beside \(bar.start)")
            #expect(quote.low <= quote.last && quote.last <= quote.high)
        }
    }

    @Test("On a closed day no price comes and nothing is traded; when the weekend opens the first one joins on")
    func closedDay() async throws {
        let clock = TestClock(now: eastern(25, 19, 59))
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: clock.now, clientId: 41), clock: clock)
        await gateway.startLiving()
        func pass(_ seconds: Int) async {
            for _ in 0..<(seconds * 5) {
                clock.advance(by: .milliseconds(200))
                await gateway.live()
            }
        }
        let before = try #require(await gateway.market.instrument("NVDA"))
        await pass(55)
        let still = try #require(await gateway.market.instrument("NVDA"))
        #expect(still.quote == before.quote && still.prints.isEmpty)
        await pass(65)
        let open = try #require(await gateway.market.instrument("NVDA"))
        let first = try #require(open.prints.first)
        #expect(abs(first.price - before.quote.last) < before.quote.last * 0.01, "\(first.price) after \(before.quote.last)")
        await gateway.shutDown()
    }

    @Test("PRF-chinese-28: the best venues are those of the first rows of the book")
    func venues() async throws {
        let clock = TestClock(now: eastern(22, 10, 30))
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: clock.now, clientId: 41), clock: clock)
        await gateway.startLiving()
        for symbol in ["NVDA", "QQQ", "KO"] {
            for _ in 0..<20 {
                let stock = try #require(await gateway.market.instrument(symbol))
                let (bids, asks) = await gateway.bookRows(stock)
                #expect(bids.first?.venue == stock.quote.bidVenue && asks.first?.venue == stock.quote.askVenue, "\(symbol)")
                for _ in 0..<5 {
                    clock.advance(by: .milliseconds(200))
                    await gateway.live()
                }
            }
        }
        await gateway.shutDown()
    }

    @Test("PRF-candles-12: a rehearsal that may send lets the two invented accounts in, and no other beside them")
    func twoAccounts() async throws {
        for (accounts, isLetIn) in [([String](), true), (["DU0000001"], true), (["DU0000002"], false)] {
            var day = WireScenarioBuilder.rehearsalDay(at: eastern(22, 10, 20), clientId: 41)
            day.cashAccounts = accounts.map { ($0, 25_000) }
            let clock = TestClock(now: day.moment)
            let gateway = MockGateway(day, clock: clock)
            var configuration = IBClientConfiguration()
            configuration.clientId = 41
            configuration.isReadOnly = false
            configuration.onlyAccounts = Rehearsal.accounts
            let client = IBClient(transportFactory: gateway.transportFactory, configuration: configuration, clock: clock)
            if isLetIn {
                try await client.connect()
            } else {
                await #expect(throws: IBClientError.notPaper) { try await client.connect() }
            }
            await client.disconnect()
            await gateway.shutDown()
        }
    }
}
