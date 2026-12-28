import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// A211: which charts have a price of now. What Keel knows of the subscription decides; the hours only say whether a candle can move.
@Suite("A211: the price of now of a chart")
@MainActor
struct PriceOfNowA211Tests {
    private static let friday = TradeDate(year: 2026, month: 12, day: 4)
    private static let noon = friday.easternDate(hour: 12, minute: 0)

    /// Five-minute candles until `end`, and what they close at.
    private static func bars(until end: Date, close: Double) -> [Bar] {
        (0..<20).map { index in
            Bar(
                timestamp: end.addingTimeInterval(Double(index - 19) * 300), open: close, high: close + 1, low: close - 1, close: close,
                volume: 10, interval: .minute5
            )
        }
    }

    private func withHub(
        _ symbol: String, extendedHours: Bool = true, at moment: Date = noon, connects: Bool = true,
        _ body: (MarketHub, OtherMarketBroker, TestClock, Contract, MarketBarSeriesKey) async throws -> Void
    ) async throws {
        let clock = TestClock(now: moment)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-price-of-now")
        defer { try? FileManager.default.removeItem(at: folder) }
        let broker = OtherMarketBroker(clock: clock)
        let isIndex = ["SPX", "NDX", "RUT", "VIX"].contains(symbol)
        let contract = isIndex ? try Contract.index(symbol) : OtherMarketBroker.contract(for: symbol)
        await broker.setHistory(Self.bars(until: Self.noon.addingTimeInterval(-300), close: 50), for: symbol, interval: .minute5)
        if connects { try await broker.connect() }
        let hub = MarketHub(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: extendedHours, isLive: true)
        hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        await hub.settled()
        try await body(hub, broker, clock, contract, key)
        await hub.stop()
    }

    @Test("SPX, NDX, RUT and VIX without a quote have the close of their running candles, in every hour of a week", arguments: ["SPX", "NDX", "RUT", "VIX"], [true, false])
    func indexes(_ symbol: String, _ extendedHours: Bool) async throws {
        try await withHub(symbol, extendedHours: extendedHours) { hub, _, clock, contract, key in
            #expect(hub.bars(key).value?.last?.close == 50)
            // To the open of Monday no candle can come: the value stays the one of now.
            var moment = Self.noon
            let open = TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 9, minute: 31)
            while moment <= open {
                clock.setNow(moment)
                #expect(hub.runningPrice(of: contract, shown: key) == 50, "\(symbol) at \(moment)")
                moment.addTimeInterval(1_260)
            }
            // The session runs and no candle of it has come: these are not running.
            clock.setNow(TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 11, minute: 0))
            #expect(hub.runningPrice(of: contract, shown: key) == nil)
        }
    }

    @Test("The candles of a stock run while its session does, and not at the weekend")
    func stock() async throws {
        try await withHub("ZZTA") { hub, _, clock, contract, key in
            #expect(hub.runningPrice(of: contract, shown: key) == 50)
            // The candles of another series of the same contract count for a chart whose own do not run.
            let other = MarketBarSeriesKey(contract: contract, interval: .hour1, extendedHours: false, isLive: false)
            #expect(hub.runningPrice(of: contract, shown: other) == 50)
            for moment in [Self.friday.addingCalendarDays(1).easternDate(hour: 11, minute: 0), Self.friday.addingCalendarDays(3).easternDate(hour: 10, minute: 0)] {
                clock.setNow(moment)
                #expect(hub.runningPrice(of: contract, shown: key) == nil, "\(moment)")
            }
        }
        try await withHub("ZZTA", extendedHours: false) { hub, _, clock, contract, key in
            #expect(hub.runningPrice(of: contract, shown: key) == 50)
            clock.setNow(Self.friday.easternDate(hour: 17, minute: 0))
            #expect(hub.runningPrice(of: contract, shown: key) == nil, "candles of regular hours stand still after the close")
        }
    }

    @Test("Without the subscription there is no running price, whatever the hour: not asked, history away, connection lost")
    func subscription() async throws {
        for symbol in ["ZZTA", "SPX"] {
            try await withHub(symbol) { hub, broker, clock, contract, key in
                hub.liveBarLines[key]?.isAsked = false
                #expect(hub.runningPrice(of: contract, shown: key) == nil, "\(symbol): the question never reached IBKR")
                hub.liveBarLines[key]?.isAsked = true
                #expect(hub.runningPrice(of: contract, shown: key) == 50)

                clock.setNow(clock.now.addingTimeInterval(5))
                hub.historyFarmChanged([BrokerDataFarmStatus(name: "ushmds", connectivity: .broken)])
                #expect(hub.runningPrice(of: contract, shown: key) == nil, "\(symbol): the history is away")
                hub.historyFarmChanged([BrokerDataFarmStatus(name: "ushmds", connectivity: .connected)])
                await hub.settled()
                #expect(hub.runningPrice(of: contract, shown: key) == 50, "\(symbol): it is back")

                hub.handle(.connectionChanged(.reconnecting(lostAt: clock.now, attempt: 1)))
                #expect(hub.runningPrice(of: contract, shown: key) == nil, "\(symbol): no connection")
                #expect(!hub.awaitsFirstPrice(of: contract, shown: key, shownSince: clock.now), "\(symbol)")
                _ = broker
            }
        }
    }

    @Test("The first price is awaited for ten seconds; a line that named one before is not awaited again")
    func firstPrice() async throws {
        try await withHub("ZZTA") { hub, _, clock, contract, _ in
            hub.setNeeds([.quote(contract)], for: .tradeDetail)
            hub.handle(.quoteUpdated(contractId: contract.id, quote: Quote(symbol: "ZZTA", bid: 49, ask: 51)))
            let opened = clock.now
            #expect(hub.awaitsFirstPrice(of: contract, shown: nil, shownSince: nil))
            clock.setNow(opened.addingTimeInterval(9))
            #expect(hub.awaitsFirstPrice(of: contract, shown: nil, shownSince: nil) && !hub.firstPriceWaitsEnded())
            clock.setNow(opened.addingTimeInterval(10))
            #expect(!hub.awaitsFirstPrice(of: contract, shown: nil, shownSince: nil))
            #expect(hub.firstPriceWaitsEnded(), "the charts are drawn once more")
            #expect(!hub.firstPriceWaitsEnded(), "and only once")
        }
        try await withHub("ZZTA") { hub, _, _, contract, _ in
            hub.setNeeds([.quote(contract)], for: .tradeDetail)
            hub.handle(.quoteUpdated(contractId: contract.id, quote: Quote(symbol: "ZZTA", last: 50)))
            hub.handle(.quoteUpdated(contractId: contract.id, quote: Quote(symbol: "ZZTA", last: nil)))
            #expect(!hub.awaitsFirstPrice(of: contract, shown: nil, shownSince: nil))
        }
    }

    @Test("A last price that is none is missing in the quote of a chart, with its change")
    func usable() {
        for last in [nil, 0, -1, Double.nan, .infinity] {
            let quote = Quote(symbol: "ZZTA", last: last, bid: 49, previousClose: 48).withoutUnusablePrice
            #expect(quote.last == nil && quote.usableLast == nil && quote.change == nil && quote.bid == 49 && quote.previousClose == 48)
        }
        let live = Quote(symbol: "ZZTA", last: 50, previousClose: 48)
        #expect(live.withoutUnusablePrice == live && live.usableLast == 50)
    }

    /// The alerts make their newest candle themselves, out of prices above zero only: what a chart draws changes nothing there.
    @Test("A last price of zero or below sounds no alert on an indicator and none on a price; a real fall does", arguments: [0, -1, 40.0])
    func alerts(_ price: Double) throws {
        let start = Self.friday.easternDate(hour: 10, minute: 0)
        let bars = (0..<25).map { index in
            let close = 50 + (index.isMultiple(of: 2) ? 0.2 : -0.2)
            return Bar(
                timestamp: start.addingTimeInterval(Double(index - 24) * 300), open: close, high: close + 0.1, low: close - 0.1, close: close,
                volume: 10, interval: .minute5
            )
        }
        let subject = try AlertSubject.stock("ZZTA")
        let band = try AlertRule(
            id: "band", subject: subject,
            condition: AlertCondition(kind: .bollinger, parameters: [.direction: .choice("down"), .interval: .choice("5m")], indicatorTiming: .live)
        )
        let level = try AlertRule(id: "level", subject: subject, condition: .priceBelow(45), lastEvaluatedValue: 50)
        let result = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [band, level]),
            snapshot: AlertMarketSnapshot(
                timestamp: start.addingTimeInterval(60), quotesBySymbol: ["ZZTA": Quote(symbol: "ZZTA", last: price, feedKind: .live)],
                barsBySeries: [AlertBarSeriesKey(symbol: "ZZTA", interval: .minute5): bars]
            )
        )
        #expect(Set(result.deliveries.compactMap(\.alertId)) == (price > 0 ? ["band", "level"] : []))
    }

    // MARK: - What It Costs

    @Test("With a quote the rule costs next to nothing (measured into the folder KEEL_A211_SPEED)")
    func cost() async throws {
        guard let notes = ProcessInfo.processInfo.environment["KEEL_A211_SPEED"] else { return }
        try await OtherMarketChartsAndReplayTests.withStore { market in
            let contract = OtherMarketBroker.contract(for: "ZZTA")
            let quote = Quote(symbol: "ZZTA", last: 50, previousClose: 48, lastTradeTimestamp: market.store.clock.now)
            var found = 0
            let time = ContinuousClock().measure {
                for _ in 0..<20_000 {
                    let price = market.store.priceOfNow(of: contract, quote: quote.withoutUnusablePrice)
                    if price.value == 50, market.store.asOfOldPrice(quote) == nil { found += 1 }
                }
            }
            #expect(found == 20_000)
            try "\(time / 20_000) for each chart and tick\n".write(toFile: "\(notes)/a211-cost.txt", atomically: true, encoding: .utf8)
        }
    }
}
