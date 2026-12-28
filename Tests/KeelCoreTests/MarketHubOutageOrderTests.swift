import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// A131: deterministic regression tests for `MarketHub` live-bar outage ordering and option-chain ATM selection.
@Suite("A131: MarketHub outage ordering and ATM volatility", .timeLimit(.minutes(1)))
@MainActor
struct MarketHubOutageOrderTests {
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    private func makeHub(now: Date = OtherMarketBroker.referenceNow) async throws -> (
        clock: TestClock, broker: OtherMarketBroker, hub: MarketHub, root: URL
    ) {
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a131-hub")
        try await broker.connect()
        let hub = MarketHub(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root))
        await hub.start()
        return (clock, broker, hub, root)
    }

    @Test("A131: a new live bar request after an outage waits for the old stopLiveBars to finish")
    func fetchBarSeriesWaitsForStopLiveBarsFromOutage() async throws {
        let (clock, broker, hub, root) = try await makeHub()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = MarketBarSeriesKey(contract: Self.zzta, interval: .minute5, extendedHours: true, isLive: true)

        hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(await broker.activeLiveBarSeriesKeys().count == 1)

        await broker.setHoldNextStopLiveBars(true)
        await broker.emit(.connectionChanged(.reconnecting(lostAt: clock.now, attempt: 1)))
        await broker.waitForHeldStopLiveBars()

        await broker.emit(.connectionChanged(await broker.connectionState()))
        // Give the reconnect fetch a chance to overtake the held stop if ordering is missing.
        for _ in 0..<20 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(5))
        }
        await broker.releaseHeldStopLiveBars()
        await hub.settled()

        #expect(await broker.recordedLiveBarOrder() == ["start", "stop-enter", "stop-exit", "start"])
        #expect(await broker.activeLiveBarSeriesKeys().count == 1)
        await hub.stop()
    }

    @Test("A131: fetchBarSeries retries once when the broker reports gateway code 1100 while connected")
    func fetchBarSeriesRetriesOnGatewayConnectionLossCode() async throws {
        let (_, broker, hub, root) = try await makeHub()
        defer { try? FileManager.default.removeItem(at: root) }
        let key = MarketBarSeriesKey(contract: Self.zzta, interval: .minute5, extendedHours: true, isLive: true)

        await broker.failNextBars(
            for: "ZZTA", interval: .minute5,
            with: .gatewayError(code: 1_100, message: "Connectivity between IBKR and Trader Workstation has been lost.")
        )
        hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        await hub.settled()

        #expect(hub.bars(key).isReady)
        #expect(await broker.counts().bars == 2)
        await hub.stop()
    }

    @Test("A131: volatilityAtTheMoney prefers a live streaming leg over a standing one-time quote")
    func volatilityAtTheMoneyPrefersLiveLegOverStandingLeg() throws {
        let now = OtherMarketBroker.referenceNow
        let call = OptionChainQuote(bid: 4.0, ask: 4.2, impliedVolatility: 0.90).standing(since: now)
        let put = OptionChainQuote(bid: 4.0, ask: 4.2, impliedVolatility: 0.60)
        let row = OptionChainRow(strike: 220, call: call, put: put, spot: 220, expectedMove: 10)
        let chain = OptionChain(
            symbol: "AAPL", expiryId: "20270618", expiryDate: TradeDate(year: 2027, month: 6, day: 18),
            expiryLabel: "Jun 18, 2027", dte: 31, spot: 220, impliedVolatility: 0.90, ivRank: 50,
            expectedMove: 10, strikeStep: 5, rows: [row], atmIndex: 0
        )
        #expect(chain.volatilityAtTheMoney(price: 220) == 0.60)
    }

    @Test("A131: optionAtTheMoney keeps the call while its live line is still opening, even if a standing put quote already has IV")
    func optionAtTheMoneyKeepsCallWhileStreamingOpens() async throws {
        let now = OtherMarketBroker.referenceNow
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a131-atm")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root), effects: .silent())
        try await store.start()

        let expiry = "20270618"
        let fallbackExpiry = "20270716"
        func snapshot(expiry expiryId: String, call: OptionChainQuote, put: OptionChainQuote) throws -> OptionChainSnapshot {
            let callContract = try Contract.option(underlying: "ZZTA", expiry: expiryId, strike: 7.5, right: .call)
            let putContract = try Contract.option(underlying: "ZZTA", expiry: expiryId, strike: 7.5, right: .put)
            let row = OptionChainRow(
                strike: 7.5, call: call, put: put, spot: 7.5, expectedMove: 1,
                callContract: callContract, putContract: putContract
            )
            let chain = OptionChain(
                symbol: "ZZTA", expiryId: expiryId, expiryDate: TradeDate(yyyymmdd: expiryId),
                expiryLabel: expiryId, dte: 31, spot: 7.5, impliedVolatility: 0.90, ivRank: 50,
                expectedMove: 1, strikeStep: 0.5, rows: [row], atmIndex: 0
            )
            return OptionChainSnapshot(chain: chain, historicalVolatility: 0.4, feedKind: .live, asOfTimestamp: now)
        }

        // Case 1: call has not answered yet; put already got a standing one-time quote with IV.
        await broker.setOptionChain(
            try snapshot(
                expiry: expiry,
                call: OptionChainQuote(bid: nil, ask: nil),
                put: OptionChainQuote(bid: 0.40, ask: 0.45, impliedVolatility: 0.90).standing(since: now)
            ),
            for: "ZZTA", expiryId: expiry
        )
        store.market.setNeeds([.chain(Self.zzta, expiry: expiry)], for: .optionChain)
        await store.market.settled()
        #expect(store.optionAtTheMoney(of: Self.zzta, expiry: expiry)?.option?.right == .call)

        // Case 2: call finished a standing one-time quote without IV while put has IV -> fall back to put.
        await broker.setOptionChain(
            try snapshot(
                expiry: fallbackExpiry,
                call: OptionChainQuote(bid: 0.40, ask: 0.45, impliedVolatility: nil).standing(since: now),
                put: OptionChainQuote(bid: 0.40, ask: 0.45, impliedVolatility: 0.90).standing(since: now)
            ),
            for: "ZZTA", expiryId: fallbackExpiry
        )
        store.market.setNeeds([.chain(Self.zzta, expiry: fallbackExpiry)], for: .optionChain)
        await store.market.settled()
        #expect(store.optionAtTheMoney(of: Self.zzta, expiry: fallbackExpiry)?.option?.right == .put)

        await store.shutdown()
    }

    @Test("A131: flushBrokerEvents does not livelock while live broker quotes arrive continuously", .timeLimit(.minutes(1)))
    func flushBrokerEventsDoesNotLivelockUnderContinuousQuotes() async throws {
        let now = OtherMarketBroker.referenceNow
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a131-flush")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root), effects: .silent())
        try await store.start()

        let accountId = try #require(store.shownAccount)
        let streamer = Task.detached {
            var dayPnL = 1.0
            while !Task.isCancelled {
                dayPnL += 1
                await broker.emit(.accountPnLUpdated(
                    accountId: accountId,
                    pnl: LiveAccountPnLUpdate(dayPnL: dayPnL, unrealizedPnL: dayPnL, realizedPnL: 0)
                ))
                try? await Task.sleep(for: .microseconds(200))
            }
        }
        defer { streamer.cancel() }
        try? await Task.sleep(for: .milliseconds(10))

        let started = ContinuousClock.now
        let flushTask = Task { await store.flushBrokerEvents() }
        let completedInTime = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await flushTask.value
                return true
            }
            group.addTask {
                // A livelock has no end. Among all the other tests the same few turns have taken nine seconds.
                try? await Task.sleep(for: .seconds(40))
                flushTask.cancel()
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        streamer.cancel()
        await streamer.value
        let elapsed = ContinuousClock.now - started
        #expect(completedInTime, "flushBrokerEvents livelocked for \(elapsed) while live events arrived")
        await store.shutdown()
    }

    @Test("A131: flushBrokerEvents still processes events emitted before it started while live traffic continues", .timeLimit(.minutes(1)))
    func flushBrokerEventsProcessesPriorEventUnderContinuousTraffic() async throws {
        let now = OtherMarketBroker.referenceNow
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a131-flush-order")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root), effects: .silent())
        try await store.start()

        let accountId = try #require(store.shownAccount)
        let marker = try Contract.stock("ZZZM")
        let streamer = Task.detached {
            var dayPnL = 1.0
            while !Task.isCancelled {
                dayPnL += 1
                await broker.emit(.accountPnLUpdated(
                    accountId: accountId,
                    pnl: LiveAccountPnLUpdate(dayPnL: dayPnL, unrealizedPnL: dayPnL, realizedPnL: 0)
                ))
                try? await Task.sleep(for: .microseconds(200))
            }
        }
        defer { streamer.cancel() }

        await broker.emit(.positionsUpdated(
            accountId: accountId,
            positions: store.livePositions + [try Position(contract: marker, quantity: 7, averagePrice: 12)]
        ))
        await store.flushBrokerEvents()
        #expect(store.effectivePositions.contains { $0.contract.id == marker.id })

        streamer.cancel()
        await streamer.value
        await store.shutdown()
    }

    @Test("A131: TestClock never strands a sleeper whose deadline is passed concurrently", .timeLimit(.minutes(1)))
    func testClockConcurrentSleepAndAdvanceNeverStrands() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let advancer = Task.detached {
            while !Task.isCancelled {
                clock.advance(by: .milliseconds(1))
                await Task.yield()
            }
        }
        defer { advancer.cancel() }

        for _ in 0..<200 {
            try await clock.sleep(for: .milliseconds(1))
        }
        advancer.cancel()
        await advancer.value
        #expect(clock.pendingSleeperCount == 0)
    }
}
