import Foundation
import Testing
@testable import KeelDomain
@testable import KeelIB
@testable import KeelMock
@testable import KeelWire

/// `A128`: gateway/broker tests for `PRF-candles-13`, `PRF-chain-4` and `PRF-candles-2`.
@Suite("A128: IB delayed indexes, frozen positions, and monthly candles", .timeLimit(.minutes(2)))
struct ProofLeftOpenIBTests {
    /// Holds `reqMarketDataType` briefly on the wire so concurrent `askForDelayed` renewals race it if they do not wait.
    private final class SlowDelayedTypeTransport: IBTransport, @unchecked Sendable {
        private let inner: any IBTransport

        init(_ inner: any IBTransport) { self.inner = inner }

        var isConnected: Bool { get async { await inner.isConnected } }
        func connect() async throws { try await inner.connect() }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }

        func send(_ data: Data) async throws {
            if Self.isMarketDataTypeFrame(data) {
                try? await Task.sleep(for: .milliseconds(60))
            }
            try await inner.send(data)
        }

        private static func isMarketDataTypeFrame(_ data: Data) -> Bool {
            let bytes = [UInt8](data.prefix(8))
            guard bytes.count >= 7 else { return false }
            if bytes.count >= 8 {
                let raw = (Int32(bytes[4]) << 24) | (Int32(bytes[5]) << 16) | (Int32(bytes[6]) << 8) | Int32(bytes[7])
                if raw == 59 || raw == 259 { return true }
            }
            return bytes[4] == 0x35 && bytes[5] == 0x39 && bytes[6] == 0x00 // "59\0"
        }
    }

    @Test("PRF-candles-13: four delayed indexes subscribed together all receive their prices without racing reqMarketDataType")
    func fourDelayedIndexesAtOnce() async throws {
        let scenario = WireScenarioBuilder.recordedNight()
        let rig = await BrokerRig(scenario, wrap: { SlowDelayedTypeTransport($0) })
        try await rig.broker.connect()
        for sym in ["SPX", "NDX", "RUT", "VIX"] {
            await rig.gateway.setAccess(sym, .delayed)
        }
        let indexes = [
            try Contract.index("SPX", conId: 416_904, exchange: "CBOE"),
            try Contract.index("NDX", conId: 416_843, exchange: "NASDAQ"),
            try Contract.index("RUT", conId: 416_888, exchange: "RUSSELL"),
            try Contract.index("VIX", conId: 13_455_763, exchange: "CBOE")
        ]
        await rig.broker.subscribeQuotes(indexes)
        let deadline = Date().addingTimeInterval(6)
        var priced: [String: Quote] = [:]
        while priced.count < indexes.count && Date() < deadline {
            for event in await rig.log.since(0) {
                if case .quoteUpdated(_, let quote) = event,
                   quote.feedKind.isDelayed,
                   let value = quote.last ?? quote.previousClose, value > 0 {
                    priced[quote.symbol] = quote
                }
            }
            if priced.count < indexes.count { try? await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(Set(priced.keys) == Set(["SPX", "NDX", "RUT", "VIX"]), "Missing delayed indexes: \(Set(["SPX", "NDX", "RUT", "VIX"]).subtracting(priced.keys))")
        await rig.end()
    }

    @Test("PRF-candles-13: a closed index that sends only a delayed close after a priceless standstill still shows its close")
    func closedIndexDelayedCloseAfterStandstill() async throws {
        let rig = try await BrokerRig.connected(WireScenarioBuilder.recordedNight())
        let spx = try Contract.index("SPX", conId: 416_904, exchange: "CBOE")
        await rig.gateway.setAccess("SPX", .none)
        await rig.broker.subscribeQuotes([spx])
        try await rig.until("SPX line is registered") {
            await rig.gateway.requests(named: "MarketDataRequest").contains { $0.group("contract")?.integer("conId") == 416_904 }
        }
        let target = IBSubscriptionTarget(wireContract: IBContractMapper.wire(spx, exchange: "CBOE"), contractId: spx.id)
        // 1. A priceless delayed MarketDataType arrives, then the line stands still, then only delayedClose (tick 75) arrives.
        var emptyDelayed = IBLiveQuoteSnapshot()
        emptyDelayed.applyMarketDataType(.delayed)
        await rig.broker.quoteChanged(target, emptyDelayed)
        await rig.broker.quotesPaused()
        var closeOnly = emptyDelayed
        let closeTick = IBTickPriceEvent(reqId: 1, tickType: 75, rawPrice: 6_151.40, size: 0)
        closeOnly.applyTickPrice(closeTick)
        let firstClose: Quote = try await rig.after({
            await rig.broker.handleLine(.quote(target), .tickPrice(closeTick))
            await rig.broker.quoteChanged(target, closeOnly)
        }) { event in
            if case .quoteUpdated(let id, let quote) = event, id == spx.id, quote.previousClose != nil { quote } else { nil }
        }
        #expect(firstClose.previousClose == 6_151.40)
        #expect(firstClose.standstill == nil)

        // 2. After a priced standstill, a newer delayedClose (tick 75) also brings the index current again.
        await rig.broker.quotesPaused()
        var newerClose = emptyDelayed
        let newerTick = IBTickPriceEvent(reqId: 1, tickType: 75, rawPrice: 6_155.25, size: 0)
        newerClose.applyTickPrice(newerTick)
        let secondClose: Quote = try await rig.after({
            await rig.broker.handleLine(.quote(target), .tickPrice(newerTick))
            await rig.broker.quoteChanged(target, newerClose)
        }) { event in
            if case .quoteUpdated(let id, let quote) = event, id == spx.id, quote.previousClose == 6_155.25 { quote } else { nil }
        }
        #expect(secondClose.previousClose == 6_155.25)
        #expect(secondClose.standstill == nil)
        await rig.end()
    }

    @Test("PRF-chain-4: positions do not move from PnL or portfolio updates while paused by another session or a broken price farm")
    func positionsStandStillWhenFrozen() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        try await rig.until("AAPL line is open") {
            await rig.gateway.requests(named: "MarketDataRequest").contains { $0.group("contract")?.integer("conId") == 265_598 }
        }
        let initial = try #require(await rig.broker.positions().first { $0.contract.symbol == "AAPL" })
        let initialPrice = try #require(initial.marketPrice)
        let shares = NSDecimalNumber(decimal: initial.quantity).doubleValue

        // 1. Competing session (10197): neither portfolioValue nor pnlSingle may move the frozen position.
        await rig.gateway.compete(true)
        try await rig.until("broker knows of competing session") {
            await rig.broker.gatewayInfo().usEquitiesPermission == .competingSessionPaused
        }
        let beforeCompete = await rig.log.count
        await rig.gateway.trade("AAPL", price: initialPrice + 25)
        await rig.gateway.setAccount()
        await rig.broker.positionProfitChanged(
            conId: 265_598,
            IBPnLSingleEvent(reqId: 99, position: initial.quantity, dailyPnL: 9_999, unrealizedPnL: 9_999, realizedPnL: nil, value: (initialPrice + 25) * shares)
        )
        try? await Task.sleep(for: .milliseconds(40))
        let duringCompete = try #require(await rig.broker.positions().first { $0.contract.symbol == "AAPL" })
        #expect(duringCompete.marketPrice == initialPrice, "Competing session must not update position marketPrice")
        #expect(duringCompete.unrealizedPnL == initial.unrealizedPnL, "Competing session must not update position unrealizedPnL")
        let pnlEventsCompete = await rig.log.since(beforeCompete).filter {
            if case .positionPnLUpdated(_, let id, _, _, _, _) = $0 { id == initial.contract.id } else { false }
        }
        #expect(pnlEventsCompete.isEmpty)

        // Restore competing session, then break the price farm (2103).
        await rig.gateway.compete(false)
        try await rig.until("competing session cleared") {
            await rig.broker.gatewayInfo().usEquitiesPermission != .competingSessionPaused
        }
        let baseline = try #require(await rig.broker.positions().first { $0.contract.symbol == "AAPL" })
        let baselinePrice = try #require(baseline.marketPrice)

        await rig.gateway.setPriceFarm(isConnected: false)
        try await rig.until("usfarm is broken") {
            await rig.broker.gatewayInfo().farms.contains { $0.sendsPrices(of: .stock) && $0.connectivity == .broken }
        }
        let beforeFarm = await rig.log.count
        await rig.gateway.trade("AAPL", price: baselinePrice + 30)
        await rig.gateway.setAccount()
        await rig.broker.positionProfitChanged(
            conId: 265_598,
            IBPnLSingleEvent(reqId: 99, position: baseline.quantity, dailyPnL: 8_888, unrealizedPnL: 8_888, realizedPnL: nil, value: (baselinePrice + 30) * shares)
        )
        try? await Task.sleep(for: .milliseconds(40))
        let duringFarm = try #require(await rig.broker.positions().first { $0.contract.symbol == "AAPL" })
        #expect(duringFarm.marketPrice == baselinePrice, "Broken price farm must not move position marketPrice")
        #expect(duringFarm.unrealizedPnL == baseline.unrealizedPnL, "Broken price farm must not move position unrealizedPnL")
        let pnlEventsFarm = await rig.log.since(beforeFarm).filter {
            if case .positionPnLUpdated(_, let id, _, _, _, _) = $0 { id == baseline.contract.id } else { false }
        }
        #expect(pnlEventsFarm.isEmpty)
        await rig.end()
    }

    @Test("PRF-candles-2: mock gateway keeps one running weekly and monthly candle across trade dates in the same period")
    func mockKeepsOneCandlePerWeekAndMonth() async throws {
        // Tuesday Dec 22, 2026 10:30 AM ET -> next trade date is Wednesday Dec 23 (same week and same month).
        var scenario = WireScenarioBuilder.paperDay()
        let tuesday = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 10, minute: 30)
        scenario.moment = tuesday
        let rig = try await BrokerRig.connected(scenario)
        rig.holdsClock(true)
        for interval in [BarInterval.week1, .month1] {
            let initial = try await rig.broker.bars(
                contract: BrokerRig.apple,
                interval: interval,
                query: .latest(count: 6),
                extendedHours: false,
                keepUpToDate: true
            )
            let lastStart = try #require(initial.last?.timestamp)
            // Advance into the next trading day (Wednesday Dec 23, 10:30 AM ET, same week and month).
            let wednesday = TradeDate(year: 2026, month: 12, day: 23).easternDate(hour: 10, minute: 30)
            rig.clock.advance(by: .seconds(wednesday.timeIntervalSince(rig.clock.now)))
            let updated: Bar = try await rig.after {
                await rig.gateway.trade("AAPL", price: 235.00)
            } until: { event in
                if case .liveBarUpdated(let contract, let iv, _, let bar) = event,
                   contract.symbol == "AAPL", iv == interval {
                    return bar
                }
                return nil
            }
            #expect(updated.timestamp == lastStart, "\(interval) should keep period start \(lastStart), got \(updated.timestamp)")
        }
        await rig.end()
    }
}
