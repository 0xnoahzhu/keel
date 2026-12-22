import Foundation
import Synchronization
import Testing
@testable import KeelDomain
@testable import KeelSimulate

// MARK: - Non-Blocking Deterministic Event Tap

private final class BrokerEventTap: Sendable {
    private struct State: Sendable {
        var totalReceived: Int = 0
        var events: [BrokerEvent] = []
    }

    private final class Buffer: Sendable {
        let mutex = Mutex<State>(State())
    }

    private let broker: SimulatedBroker
    private let streamId: UUID
    private let buffer = Buffer()
    private let readerTask: Task<Void, Never>

    init(broker: SimulatedBroker) {
        self.broker = broker
        let tracked = broker.makeTrackedEventStream()
        self.streamId = tracked.id
        let stream = tracked.stream
        let storage = buffer
        self.readerTask = Task {
            for await event in stream {
                storage.mutex.withLock { state in
                    state.totalReceived += 1
                    state.events.append(event)
                }
            }
        }
    }

    deinit {
        readerTask.cancel()
    }

    private func drainToYieldedWatermark() async {
        while !readerTask.isCancelled {
            let pending = broker.pendingEventCount(for: streamId)
            let delivered = broker.deliveredEventCount(for: streamId)
            let current = buffer.mutex.withLock { $0.totalReceived }
            if pending == 0 && current >= delivered {
                break
            }
            await Task.yield()
        }
    }

    func snapshot() async -> [BrokerEvent] {
        await drainToYieldedWatermark()
        return buffer.mutex.withLock { $0.events }
    }

    func clear() async {
        await drainToYieldedWatermark()
        buffer.mutex.withLock { $0.events.removeAll() }
    }

    func stop() async {
        readerTask.cancel()
        await readerTask.value
    }
}

// MARK: - SimulatedBrokerTests Suite

@Suite("KeelSimulate T14 — In-Memory SimulatedBroker Actor, Matching, What-If, and Outages")
struct SimulatedBrokerTests {

    // MARK: - 1. Price Ticks & Hold Prices on TestClock

    @Test("TestClock 1.5s price ticks stream quotes/depth/prints/bars/PnL and respect Hold Prices + manual stepTick + reset")
    func priceTicksAndHoldPricesOnTestClock() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)

        try await broker.connect()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        await broker.subscribeQuotes([nvda])
        await broker.subscribeDepth(nvda, rows: 10)
        await broker.subscribeTimeAndSales(nvda)
        let initialBars = try await broker.bars(
            contract: nvda,
            interval: .minute5,
            query: .latest(count: 10),
            extendedHours: false,
            keepUpToDate: true
        )
        #expect(initialBars.count == 10)

        let state0 = await broker.simulationState()
        #expect(state0.tick == 0)
        #expect(!state0.holdPrices)
        let acct0 = await broker.accountFigures()
        #expect(acct0.accountId == "DU0000000")
        #expect(acct0.dayPnL == 5_640.20)
        let q0 = try #require(await broker.quote(for: nvda))
        #expect(q0.last == 184.35)

        await tap.clear()

        // Advance TestClock by 1.5s -> 1 automatic tick fires.
        clock.advance(seconds: 1.5)
        let state1 = await broker.simulationState()
        #expect(state1.tick == 1)
        let q1 = try #require(await broker.quote(for: nvda))
        #expect(q1.last != q0.last)
        let acct1 = await broker.accountFigures()
        #expect(acct1.dayPnL != acct0.dayPnL)

        let tick1Events = await tap.snapshot()
        #expect(tick1Events.contains { if case .quoteUpdated(let cid, let q) = $0 { return cid == nvda.id && q.symbol == "NVDA" } else { return false } })
        #expect(tick1Events.contains { if case .depthUpdated(let cid, let b) = $0 { return cid == nvda.id && b.symbol == "NVDA" && b.bids.count == 10 } else { return false } })
        #expect(tick1Events.contains { if case .tradePrint(let cid, _) = $0 { return cid == nvda.id } else { return false } })
        #expect(tick1Events.contains { if case .liveBarUpdated(let c, let iv, let ext, _) = $0 { return c.id == nvda.id && iv == .minute5 && !ext } else { return false } })
        #expect(tick1Events.contains { if case .accountPnLUpdated = $0 { return true } else { return false } })

        // Enable Hold Prices -> advancing TestClock by 6.0s (4 intervals) holds tick & prices steady.
        await broker.setHoldPrices(true)
        await tap.clear()
        clock.advance(seconds: 6.0)
        let heldState = await broker.simulationState()
        #expect(heldState.tick == 1)
        #expect(heldState.holdPrices)
        let heldQuote = try #require(await broker.quote(for: nvda))
        #expect(heldQuote == q1)
        let heldEvents = await tap.snapshot()
        #expect(!heldEvents.contains { if case .quoteUpdated = $0 { return true } else { return false } })

        // Manual `Simulate › Next Price Tick` (`stepTick()`) advances 1 tick on demand even while Hold Prices is on.
        await broker.stepTick()
        #expect((await broker.simulationState()).tick == 2)

        // Disable Hold Prices -> advancing TestClock by 4.5s advances 3 more ticks (`2 -> 5`).
        await broker.setHoldPrices(false)
        clock.advance(seconds: 4.5)
        #expect((await broker.simulationState()).tick == 5)
        #expect((await broker.accountFigures()).dayPnL == 5_743.60)

        // Reset restores canonical Fri Dec 4 2026 1:52 PM ET state.
        await broker.resetToCanonicalMoment()
        let resetState = await broker.simulationState()
        #expect(resetState.tick == 0)
        #expect(!resetState.holdPrices)
        #expect((await broker.accountFigures()).dayPnL == 5_640.20)
        #expect((await broker.openOrders()).count == 4)

        await tap.stop()
        await broker.disconnect()
    }

    // MARK: - 2. All 18 Stock/ETF Order Types & 10 Option Order Types

    @Test("All 18 stock/ETF order types and 10 single-leg option order types match, snap, trigger, and respect auctions and conditions")
    func eighteenStockAndTenOptionOrderTypesMatching() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))

        // 1. MKT (Market): fills 1 tick after placement at the ask.
        let mkt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 10)
        )
        #expect(mkt.filledQuantity == 0)
        await broker.stepTick()
        let doneAfterMkt = await broker.completedOrders()
        #expect(doneAfterMkt.first(where: { $0.id == mkt.id })?.order.status == .filled)

        // 2. LMT (Limit): passive stays working; marketable fills at ask/bid with price improvement.
        let passiveLmt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 175.00)
        )
        let activeLmt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 190.00)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == passiveLmt.id }))
        let filledLmt = try #require((await broker.completedOrders()).first(where: { $0.id == activeLmt.id }))
        #expect(filledLmt.order.status == .filled)
        #expect((filledLmt.order.averageFillPrice ?? 999) < 190.00)

        // 3. MTL (Market to Limit) >= 500 shares: fills 30% (150) at first ask, converts remaining 350 into LMT at that price!
        await broker.setPriceOverride(221.00, for: aapl)
        let mtl500 = try await broker.placeOrder(
            BrokerOrderRequest(contract: aapl, side: .buy, orderType: "MTL", quantity: 500)
        )
        await broker.stepTick()
        let partialMtl = try #require((await broker.openOrders()).first(where: { $0.id == mtl500.id }))
        #expect(partialMtl.filledQuantity == 150)
        #expect(partialMtl.orderType == "LMT")
        #expect(partialMtl.limitPrice == 221.01)
        // If market jumps away above the locked limit, remainder waits instead of chasing; when price returns, remainder fills!
        await broker.setPriceOverride(222.50, for: aapl)
        await broker.stepTick()
        #expect((await broker.openOrders()).first(where: { $0.id == mtl500.id })?.filledQuantity == 150)
        await broker.setPriceOverride(220.95, for: aapl)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == mtl500.id })?.order.filledQuantity == 500)

        // 4. MIDPRICE (with and without price cap).
        await broker.setPriceOverride(184.40, for: nvda)
        let cappedMid = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MIDPRICE", quantity: 10, limitPrice: 184.10)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == cappedMid.id }))
        await broker.setPriceOverride(184.05, for: nvda)
        await broker.stepTick()
        let filledMid = try #require((await broker.completedOrders()).first(where: { $0.id == cappedMid.id }))
        #expect(filledMid.order.status == .filled)
        #expect(filledMid.order.averageFillPrice == 184.05)

        // 5 & 6. STP (with one-time adjustable stop) and STP LMT (including W5 pullback after trigger).
        await broker.setPriceOverride(185.00, for: nvda)
        let stp = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .sell,
                orderType: "STP",
                quantity: 10,
                auxPrice: 183.00,
                adjustableStop: OneTimeStopAdjustment(triggerPrice: 186.00, adjustedStopPrice: 184.80)
            )
        )
        #expect(stp.status == .preSubmitted)
        await broker.setPriceOverride(186.10, for: nvda)
        await broker.stepTick()
        // Stop adjusted once from 183.00 up to 184.80!
        #expect((await broker.openOrders()).first(where: { $0.id == stp.id })?.auxPrice == 184.80)
        await broker.setPriceOverride(184.75, for: nvda)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == stp.id })?.order.status == .filled)

        await broker.setPriceOverride(184.00, for: nvda)
        let stpLmt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "STP LMT", quantity: 10, limitPrice: 184.90, auxPrice: 185.00)
        )
        await broker.setPriceOverride(185.20, for: nvda) // Crosses stop 185.00, but ask 185.21 > limit 184.90 -> activates to Submitted.
        await broker.stepTick()
        #expect((await broker.openOrders()).first(where: { $0.id == stpLmt.id })?.status == .submitted)
        await broker.setPriceOverride(184.85, for: nvda) // Pulls back under limit 184.90 -> fills!
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == stpLmt.id })?.order.status == .filled)

        // 7, 8, 9. MIT and LIT (plus TRAIL/TRAIL LIMIT/TRAIL MIT tested in full below).
        await broker.setPriceOverride(185.00, for: nvda)
        let mit = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MIT", quantity: 10, auxPrice: 184.20)
        )
        let lit = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "LIT", quantity: 10, limitPrice: 185.80, auxPrice: 185.80)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == mit.id }))
        #expect((await broker.openOrders()).contains(where: { $0.id == lit.id }))
        await broker.setPriceOverride(184.15, for: nvda)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == mit.id })?.order.status == .filled)
        await broker.setPriceOverride(185.85, for: nvda)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == lit.id })?.order.status == .filled)

        // 10, 11, 12. REL (pegged to bid + offset), SNAP MID, and SNAP MKT.
        await broker.setPriceOverride(184.50, for: nvda) // bid 184.49, mid 184.50, ask 184.51
        let rel = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "REL", quantity: 10, auxPrice: 0.03)
        )
        let snapMid = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "SNAP MID", quantity: 10, auxPrice: 0.10)
        )
        let snapMkt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "SNAP MKT", quantity: 10, auxPrice: 0.00)
        )
        // SNAP MID snapped once at 184.50 - 0.10 = 184.40; SNAP MKT snapped once at bid 184.49.
        #expect(snapMid.limitPrice == 184.40)
        #expect(snapMkt.limitPrice == 184.49)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == rel.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == snapMkt.id })?.order.status == .filled)
        #expect((await broker.openOrders()).contains(where: { $0.id == snapMid.id }))
        await broker.setPriceOverride(184.35, for: nvda)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == snapMid.id })?.order.status == .filled)

        // 13, 14, 15, 16. MOC & LOC (closing auction at 4:00 PM ET) and MOO (MKT+OPG) & LOO (LMT+OPG) (opening auction at 9:30 AM ET).
        await broker.setPriceOverride(185.00, for: nvda)
        let moc = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MOC", quantity: 10, tif: .day)
        )
        let loc = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "LOC", quantity: 10, limitPrice: 184.50, tif: .day)
        )
        let moo = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 10, tif: .opg)
        )
        let loo = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 186.00, tif: .opg)
        )
        // Intraday at 1:52 PM ET none of the auction orders fill.
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == moc.id }))
        #expect((await broker.openOrders()).contains(where: { $0.id == loc.id }))
        #expect((await broker.openOrders()).contains(where: { $0.id == moo.id }))
        #expect((await broker.openOrders()).contains(where: { $0.id == loo.id }))

        // Move clock to today's 4:00 PM ET close (`minuteET == 960`) -> MOC & LOC fill!
        clock.setNow(BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 960))
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == moc.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == loc.id })?.order.status == .filled)
        #expect((await broker.openOrders()).contains(where: { $0.id == moo.id }))

        // Move clock to Monday Dec 7 2026 (`dayOffset == 3`) 9:30 AM ET open (`minuteET == 570`) -> MOO & LOO fill!
        clock.setNow(BarGenerator.easternTimestamp(dayOffset: 3, minuteET: 570))
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == moo.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == loo.id })?.order.status == .filled)

        // Reset to canonical regular-session moment to test conditions and all 10 single-leg option types + FOK/IOC.
        clock.setNow(TestClock.canonicalNow)
        await broker.resetToCanonicalMoment()

        // Price-conditioned send-when-met and cancel-when-met orders.
        await broker.setPriceOverride(184.00, for: nvda)
        let condSend = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .buy,
                orderType: "MKT",
                quantity: 10,
                conditions: [OrderConditionSpec(kind: .price, operator: .above, symbol: "NVDA", threshold: 185.00)]
            )
        )
        let condCancel = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                quantity: 10,
                limitPrice: 180.00,
                conditions: [OrderConditionSpec(kind: .price, operator: .above, symbol: "NVDA", threshold: 185.00)],
                conditionsCancelOrder: true
            )
        )
        #expect(condSend.status == .preSubmitted)
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == condSend.id }))
        #expect((await broker.openOrders()).contains(where: { $0.id == condCancel.id }))
        await broker.setPriceOverride(185.10, for: nvda)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == condSend.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == condCancel.id })?.order.status == .cancelled)

        // All 10 single-leg option order types (`LMT`, `MKT`, `MTL`, `STP`, `STP LMT`, `TRAIL`, `TRAIL LIMIT`, `MIT`, `LIT`, `REL`) + `FOK` & `IOC`.
        await broker.clearPriceOverrides()
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        await broker.setPriceOverride(6.00, for: nvdaCall) // inc = 0.05 -> bid 5.95, ask 6.05

        let optMkt = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "MKT", quantity: 2))
        let optLmt = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 6.10))
        let optMtl = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .sell, orderType: "MTL", quantity: 1))
        let optRel = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "REL", quantity: 1, auxPrice: 0.10))
        let optFokCancel = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 5.50, tif: .fok))
        let optFokFill = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 6.10, tif: .fok))
        let optIocCancel = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 5.50, tif: .ioc))

        let optStp = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "STP", quantity: 1, auxPrice: 6.40))
        let optStpLmt = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "STP LMT", quantity: 1, limitPrice: 6.60, auxPrice: 6.40))
        let optMit = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "MIT", quantity: 1, auxPrice: 5.60))
        let optLit = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LIT", quantity: 1, limitPrice: 5.70, auxPrice: 5.60))
        let optTrail = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .sell, orderType: "TRAIL", quantity: 1, auxPrice: 0.40))
        let optTrailLmt = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaCall, side: .sell, orderType: "TRAIL LIMIT", quantity: 1, auxPrice: 0.40, limitPriceOffset: 0.10))

        await broker.stepTick()
        let completed1 = await broker.completedOrders()
        #expect(completed1.first(where: { $0.id == optMkt.id })?.order.status == .filled)
        #expect(completed1.first(where: { $0.id == optLmt.id })?.order.status == .filled)
        #expect(completed1.first(where: { $0.id == optMtl.id })?.order.status == .filled)
        #expect(completed1.first(where: { $0.id == optRel.id })?.order.status == .filled)
        #expect(completed1.first(where: { $0.id == optFokFill.id })?.order.status == .filled)
        #expect(completed1.first(where: { $0.id == optFokCancel.id })?.order.status == .cancelled)
        #expect(completed1.first(where: { $0.id == optIocCancel.id })?.order.status == .cancelled)

        // Move option price up to 6.50 -> triggers `optStp` & `optStpLmt`, and ratchets `optTrail` / `optTrailLmt` up from 5.60 to 6.10!
        await broker.setPriceOverride(6.50, for: nvdaCall)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == optStp.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == optStpLmt.id })?.order.status == .filled)
        #expect((await broker.openOrders()).first(where: { $0.id == optTrail.id })?.trailStopPrice == 6.10)
        #expect((await broker.openOrders()).first(where: { $0.id == optTrailLmt.id })?.trailStopPrice == 6.10)

        // Drop option price to 6.05 (bid 6.00 <= 6.10) -> triggers `optTrail` & `optTrailLmt` (`limit = 6.00`)!
        await broker.setPriceOverride(6.05, for: nvdaCall)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == optTrail.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == optTrailLmt.id })?.order.status == .filled)

        // Drop option price to 5.60 (bid 5.55 <= 5.60, ask 5.65 <= 5.70) -> triggers & fills `optMit` & `optLit`!
        await broker.setPriceOverride(5.60, for: nvdaCall)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == optMit.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == optLit.id })?.order.status == .filled)

        await broker.disconnect()
    }

    // MARK: - 3. Trailing Ratchets, >= 500 Partial Fills, Parent/OCA Brackets, and BAG Combos

    @Test("Directional trailing ratchets, >= 500-share 30% partial fills, parent/OCA brackets, BAG combos, and option exercise")
    func trailingRatchetsPartialFillsBracketsAndCombos() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let msft = try #require(CanonicalMarket.contract(for: "MSFT"))

        // 1. >= 500-share partial fill: 600 shares -> first tick fills 180 (30%), second tick fills remaining 420.
        let mkt600 = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 600)
        )
        await broker.stepTick()
        let openAfter1 = try #require((await broker.openOrders()).first(where: { $0.id == mkt600.id }))
        #expect(openAfter1.filledQuantity == 180)
        #expect(openAfter1.remainingQuantity == 420)
        #expect(openAfter1.status == .submitted)

        await broker.stepTick()
        let filled600 = try #require((await broker.completedOrders()).first(where: { $0.id == mkt600.id }))
        #expect(filled600.order.status == .filled)
        #expect(filled600.order.filledQuantity == 600)
        let recentExecs = (await broker.executions(lastNDays: 1)).filter { $0.orderId == mkt600.orderId }
        #expect(recentExecs.count == 2)
        #expect(recentExecs.map(\.quantity).sorted() == [180, 420])

        // 2. Trailing ratchets: `TRAIL` (sell rises only), `TRAIL LIMIT` (buy falls only), `TRAIL MIT` (buy rises on rally, buys on dip).
        await broker.setPriceOverride(184.00, for: nvda)
        let sellTrail = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "TRAIL", quantity: 50, auxPrice: 1.50)
        )
        let buyTrailMit = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "TRAIL MIT", quantity: 50, trailingPercent: 1.0)
        )
        #expect(sellTrail.trailStopPrice == 182.50)
        #expect(buyTrailMit.trailStopPrice == 182.16)

        // Rally to 187.00 -> sellTrail ratchets up to 185.50; buyTrailMit ratchets up to 185.13.
        await broker.setPriceOverride(187.00, for: nvda)
        await broker.stepTick()
        #expect((await broker.openOrders()).first(where: { $0.id == sellTrail.id })?.trailStopPrice == 185.50)
        #expect((await broker.openOrders()).first(where: { $0.id == buyTrailMit.id })?.trailStopPrice == 185.13)

        // Mild pullback to 186.00 -> neither triggers, and neither stop/trigger falls backward!
        await broker.setPriceOverride(186.00, for: nvda)
        await broker.stepTick()
        #expect((await broker.openOrders()).first(where: { $0.id == sellTrail.id })?.trailStopPrice == 185.50)
        #expect((await broker.openOrders()).first(where: { $0.id == buyTrailMit.id })?.trailStopPrice == 185.13)

        // Drop to 185.10 -> crosses both 185.50 (sell TRAIL) and 185.13 (buy TRAIL MIT) -> both fill!
        await broker.setPriceOverride(185.10, for: nvda)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == sellTrail.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == buyTrailMit.id })?.order.status == .filled)

        // 3. Parent + OCA Bracket: held children scale with parent modify, activate on parent fill, and OCA cancels sibling on target hit.
        await broker.setPriceOverride(451.00, for: msft)
        let parentEntry = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: msft,
                side: .buy,
                orderType: "LMT",
                quantity: 20,
                limitPrice: 450.00,
                bracket: BrokerBracketAttachment(
                    stopPrice: 442.00,
                    stopOrderType: "STP LMT",
                    targetPrice: 460.00,
                    tif: .gtc
                )
            )
        )
        let childrenBefore = (await broker.openOrders()).filter { $0.parentId == parentEntry.orderId }
        #expect(childrenBefore.count == 2)
        #expect(childrenBefore.allSatisfy { $0.status == .preSubmitted && $0.parentPermId == parentEntry.permId && $0.ocaType == 3 })
        #expect(childrenBefore.first(where: { $0.orderType == "LMT" })?.whyHeld == "child")
        #expect(childrenBefore.first(where: { $0.orderType == "STP LMT" })?.whyHeld == "child,trigger")

        // Directly cancelling a held child before parent fill is refused.
        let heldStopChild = try #require(childrenBefore.first(where: { $0.orderType == "STP LMT" }))
        await #expect(throws: BrokerError.self) {
            try await broker.cancelOrder(id: heldStopChild.id)
        }

        // Modifying parent quantity propagates to both held children.
        _ = try await broker.modifyOrder(id: parentEntry.id, patch: BrokerOrderPatch(quantity: 35))
        let childrenResized = (await broker.openOrders()).filter { $0.parentId == parentEntry.orderId }
        #expect(childrenResized.allSatisfy { $0.totalQuantity == 35 })

        // Fill parent entry at 449.90 -> activates target (`Submitted`, `whyHeld == nil`) and arms stop (`PreSubmitted`, `whyHeld == "trigger"`).
        await broker.setPriceOverride(449.90, for: msft)
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == parentEntry.id })?.order.status == .filled)
        let activatedChildren = (await broker.openOrders()).filter { $0.parentId == parentEntry.orderId }
        #expect(activatedChildren.count == 2)
        #expect(activatedChildren.allSatisfy { $0.totalQuantity == 35 })
        #expect(activatedChildren.first(where: { $0.orderType == "LMT" })?.whyHeld == nil)
        #expect(activatedChildren.first(where: { $0.orderType == "STP LMT" })?.whyHeld == "trigger")

        // Hit 460.50 target -> profit-taker LMT fills and OCA cancels protective STP LMT!
        await broker.setPriceOverride(460.50, for: msft)
        await broker.stepTick()
        let targetChild = try #require(activatedChildren.first(where: { $0.orderType == "LMT" }))
        let stopChild = try #require(activatedChildren.first(where: { $0.orderType == "STP LMT" }))
        #expect((await broker.completedOrders()).first(where: { $0.id == targetChild.id })?.outcome == .filled)
        let latestCancel = try #require((await broker.completedOrders()).first(where: { $0.id == stopChild.id }))
        #expect(latestCancel.outcome == .cancelled)
        #expect(latestCancel.completedAt != nil)
        #expect(latestCancel.statusText == "Cancelled by IBKR: the other side of the bracket filled")

        // Also verify cancelling an unfilled bracket parent cancels its held children.
        await broker.setPriceOverride(451.00, for: msft)
        let cancelledParent = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: msft,
                side: .buy,
                orderType: "LMT",
                quantity: 10,
                limitPrice: 440.00,
                bracket: BrokerBracketAttachment(stopPrice: 430.00, targetPrice: 460.00)
            )
        )
        try await broker.cancelOrder(id: cancelledParent.id)
        #expect((await broker.openOrders()).first(where: { $0.id == cancelledParent.id })?.status == .pendingCancel)
        await broker.stepTick()
        let orphanCancelled = (await broker.completedOrders()).filter {
            $0.outcome == .cancelled && $0.statusText == "Cancelled with its entry order"
        }
        #expect(orphanCancelled.count == 2)

        // 4. Multi-leg `BAG` combination fill + long option exercise vs short option exercise refusal.
        await broker.clearPriceOverrides()
        let c185 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call, conId: 910_185)
        let c195 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 195.0, right: .call, conId: 910_195)
        let legs = [
            try ComboOrderLeg(conId: 910_185, ratio: 1, side: .buy, contract: c185),
            try ComboOrderLeg(conId: 910_195, ratio: 1, side: .sell, contract: c195)
        ]
        let comboPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 5.50)
        )
        #expect(comboPreview.commissionMin == 2.60)
        let comboPlaced = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 6.00)
        )
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == comboPlaced.id })?.order.status == .filled)
        let postComboPositions = await broker.positions()
        #expect(postComboPositions.first(where: { $0.contract == c185 })?.quantity == 2)
        #expect(postComboPositions.first(where: { $0.contract == c195 })?.quantity == -2)

        // Exercising 1 long `NVDA Dec 18 185 C` contract reduces call position to 1 and adds 100 NVDA shares.
        let nvdaSharesBefore = try #require(postComboPositions.first(where: { $0.id == "NVDA" })).quantity
        try await broker.exerciseOption(OptionExerciseRequest(contract: c185, action: .exercise, quantity: 1))
        let postExPositions = await broker.positions()
        #expect(postExPositions.first(where: { $0.contract == c185 })?.quantity == 1)
        #expect(postExPositions.first(where: { $0.id == "NVDA" })?.quantity == nvdaSharesBefore + 100)

        // Exercising the canonical short `TSLA Dec 18 340 P` (`-2` contracts) is refused with verbatim guidance.
        await #expect(throws: BrokerError.self) {
            try await broker.exerciseOption(
                OptionExerciseRequest(contract: CanonicalMarket.heldTSLAPutContract, action: .exercise, quantity: 1)
            )
        }

        await broker.disconnect()
    }

    // MARK: - 4. Margin Rejection 1 Tick After PreSubmitted

    @Test("Oversized order previews margin warning + suggestedSize, starts PreSubmitted, and rejects 1 tick later")
    func marginRejectionOneTickAfterPreSubmitted() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let hugeReq = BrokerOrderRequest(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 5_000,
            limitPrice: 185.00
        )

        let preview = try await broker.previewOrder(hugeReq)
        #expect(preview.warningText == "Initial margin would exceed equity with loan: IBKR would reject this order.")
        #expect((preview.initMarginAfter ?? 0) > (preview.equityWithLoanBefore ?? 0))
        let suggested = try #require(preview.suggestedSize)
        #expect(suggested == 336.0) // floor(248,840.30 * 0.25 / 185.00) == 336

        await tap.clear()
        let placed = try await broker.placeOrder(hugeReq)
        #expect(placed.status == .preSubmitted)
        #expect(placed.rejectReason == nil)
        #expect((await broker.openOrders()).contains(where: { $0.id == placed.id }))

        // 1 tick later: IB rejects the order (`status == .inactive`) and emits `.orderRejected`.
        await broker.stepTick()
        #expect(!(await broker.openOrders()).contains(where: { $0.id == placed.id }))

        let events = await tap.snapshot()
        let rejectionEvent = events.first {
            if case .orderRejected(let id, let code, let reason) = $0 {
                return id == placed.id && code == 201 && reason.contains("must exceed the initial margin")
            }
            return false
        }
        #expect(rejectionEvent != nil)

        let inactiveUpdate = events.compactMap { ev -> Order? in
            if case .orderUpdated(let ord) = ev, ord.id == placed.id, ord.status == .inactive {
                return ord
            }
            return nil
        }.first
        #expect(inactiveUpdate?.rejectReason?.contains("must exceed the initial margin") == true)

        await tap.stop()
        await broker.disconnect()
    }

    // MARK: - 5. 10378 Early + Day Refusal & Fix, OutsideRTH Margin, and 360 Gate

    @Test("10378 Early + Day refusal offers [.early, .extended] fixes; Extended populates OutsideRTH margin; sv < 228 gates Early and 360 combo preview")
    func earlyDay10378RefusalAndFixes() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let earlyDayReq = BrokerOrderRequest(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 100,
            limitPrice: 184.00,
            tif: .day,
            tradingHours: .earlyDay
        )

        let expectedRefusal = BrokerError.earlyDayUnsupported(
            code: 10_378,
            message: "IB did not accept Early + Day for this order (10378). Choose Early or Extended hours.",
            suggestedChoices: [.early, .extended]
        )
        await #expect(throws: expectedRefusal) {
            _ = try await broker.previewOrder(earlyDayReq)
        }
        await #expect(throws: expectedRefusal) {
            _ = try await broker.placeOrder(earlyDayReq)
        }

        // Fix 1: switch `tradingHours` to `.extended` -> succeeds and populates 1.5x OutsideRTH margin change.
        let extendedReq = BrokerOrderRequest(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 100,
            limitPrice: 184.00,
            tif: .day,
            tradingHours: .extended
        )
        let extPreview = try await broker.previewOrder(extendedReq)
        let regularChange = try #require(extPreview.initMarginChange)
        let outsideChange = try #require(extPreview.initMarginChangeOutsideRth)
        #expect(outsideChange == KDMath.r2(regularChange * 1.5))
        let placedExt = try await broker.placeOrder(extendedReq)
        #expect(placedExt.outsideRth)
        #expect(!placedExt.includeEarly)

        // Fix 2: switch `tradingHours` to `.early` -> succeeds on Gateway 10.53 (`sv == 228`).
        let earlyReq = BrokerOrderRequest(
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            quantity: 100,
            limitPrice: 184.00,
            tif: .day,
            tradingHours: .early
        )
        let earlyPreview = try await broker.previewOrder(earlyReq)
        #expect(earlyPreview.initMarginChangeOutsideRth == nil)
        let placedEarly = try await broker.placeOrder(earlyReq)
        #expect(placedEarly.includeEarly)

        await broker.disconnect()

        // On an older Gateway (`sv == 221`, 10.50), Early is blocked and BAG combo what-if throws `360`.
        let olderBroker = SimulatedBroker(clock: clock, serverVersion: 221)
        try await olderBroker.connect()
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.earlyNeedsGateway1053)) {
            _ = try await olderBroker.previewOrder(earlyReq)
        }

        let c185 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call, conId: 910_185)
        let c195 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 195.0, right: .call, conId: 910_195)
        let comboReq = BrokerOrderRequest(
            contract: nvda,
            comboLegs: [
                try ComboOrderLeg(conId: 910_185, ratio: 1, side: .buy, contract: c185),
                try ComboOrderLeg(conId: 910_195, ratio: 1, side: .sell, contract: c195)
            ],
            side: .buy,
            orderType: "LMT",
            quantity: 1,
            limitPrice: 3.50
        )
        await #expect(throws: BrokerError.self) {
            _ = try await olderBroker.previewOrder(comboReq)
        }
        await olderBroker.disconnect()
    }

    // MARK: - 6. 321 Read-Only Block & Foreign-clientId Single-Cancel Refusal

    @Test("321 Read-Only API blocks all order mutations; foreign-clientId orders refuse single modify/cancel while Cancel All cancels them")
    func readOnly321AndForeignClientIdRefusals() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock, clientId: 0)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let req = BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180.00)

        await broker.setReadOnly(true)
        #expect((await broker.connectionState()).isReadOnly)
        #expect((await broker.gatewayInfo()).isReadOnlyAPI)

        let expected321 = BrokerError.readOnlyAPI(
            code: 321,
            message: "View only: the Read-Only API is on in IB Gateway. Orders cannot be sent, changed or cancelled."
        )
        await #expect(throws: expected321) { _ = try await broker.previewOrder(req) }
        await #expect(throws: expected321) { _ = try await broker.placeOrder(req) }
        await #expect(throws: expected321) { _ = try await broker.modifyOrder(id: "o2", patch: BrokerOrderPatch(limitPrice: 135.00)) }
        await #expect(throws: expected321) { try await broker.cancelOrder(id: "o2") }
        await #expect(throws: expected321) { try await broker.cancelAllOrders() }
        await #expect(throws: expected321) {
            try await broker.exerciseOption(OptionExerciseRequest(contract: CanonicalMarket.heldTSLAPutContract, quantity: 1))
        }

        // Turn off Read-Only -> place a foreign-clientId order (`clientId == 42` != `0`).
        await broker.setReadOnly(false)
        let foreignOrder = try await broker.placeOrder(
            BrokerOrderRequest(
                clientId: 42,
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                quantity: 25,
                limitPrice: 175.00
            )
        )
        #expect((await broker.openOrders()).contains(where: { $0.id == foreignOrder.id && $0.clientId == 42 }))

        let expectedForeign = BrokerError.foreignClientOrderCannotModifyOrSingleCancel(
            orderId: foreignOrder.id,
            clientId: 42
        )
        #expect(expectedForeign.description == "Placed in another app. Keel can only cancel it with Cancel all.")
        await #expect(throws: expectedForeign) {
            _ = try await broker.modifyOrder(id: foreignOrder.id, patch: BrokerOrderPatch(limitPrice: 176.00))
        }
        await #expect(throws: expectedForeign) {
            try await broker.cancelOrder(id: foreignOrder.id)
        }

        // `cancelAllOrders()` (`reqGlobalCancel`) cancels all working orders, including `clientId == 42`!
        try await broker.cancelAllOrders()
        let pendingAll = await broker.openOrders()
        #expect(pendingAll.allSatisfy { $0.status == .pendingCancel })
        await broker.stepTick()
        #expect((await broker.openOrders()).isEmpty)
        #expect((await broker.completedOrders()).contains(where: { $0.id == foreignOrder.id && $0.outcome == .cancelled }))

        await broker.disconnect()
    }

    // MARK: - 7. Delayed F/PFE Quotes & Data-Budget Meters

    @Test("Delayed F/PFE subscriptions emit 10089 notices and .delayed quotes; budget meters enforce 3-book depth & 3-tape LRU and 10m history decay")
    func delayedQuotesAndBudgetMeters() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()

        let ford = try #require(CanonicalMarket.contract(for: "F"))
        let pfizer = try #require(CanonicalMarket.contract(for: "PFE"))
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        let msft = try #require(CanonicalMarket.contract(for: "MSFT"))
        let amd = try #require(CanonicalMarket.contract(for: "AMD"))
        let spx = try #require(CanonicalMarket.contract(for: "SPX"))

        await tap.clear()
        await broker.subscribeQuotes([ford, pfizer, nvda])

        let fordQuote = try #require(await broker.quote(for: ford))
        let pfizerQuote = try #require(await broker.quote(for: pfizer))
        let nvdaQuote = try #require(await broker.quote(for: nvda))
        #expect(fordQuote.feedKind == .delayed)
        #expect(pfizerQuote.feedKind == .delayed)
        #expect(nvdaQuote.feedKind == .live)

        let events = await tap.snapshot()
        let delayedNotices = events.filter {
            if case .brokerNotice(let code, _, _) = $0 { return code == 10_089 }
            return false
        }
        #expect(delayedNotices.count == 2)

        // Level 2 depth LRU cap of 3 (`NVDA`, `AAPL`, `MSFT`, `AMD` -> `NVDA` evicted; `SPX` index uses 0 depth lines).
        await broker.subscribeDepth(nvda, rows: 10)
        await broker.subscribeDepth(aapl, rows: 10)
        await broker.subscribeDepth(msft, rows: 10)
        await broker.subscribeDepth(spx, rows: 10)
        var budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 3)
        #expect(budget.depthLinesUsed == 3)
        #expect(budget.depthSubscribedSymbols == ["NVDA", "AAPL", "MSFT"])

        await broker.subscribeDepth(amd, rows: 10)
        budget = (await broker.gatewayInfo()).budget
        #expect(budget.depthLinesUsed == 3)
        #expect(budget.depthSubscribedSymbols == ["AAPL", "MSFT", "AMD"])

        // Time & Sales LRU cap of 3.
        await broker.subscribeTimeAndSales(nvda)
        await broker.subscribeTimeAndSales(aapl)
        await broker.subscribeTimeAndSales(msft)
        await broker.subscribeTimeAndSales(amd)
        budget = (await broker.gatewayInfo()).budget
        #expect(budget.tickByTickStreamsUsed == 3)

        // Scanners + historical data 10-minute rolling window (`bars` = 1, `quoteAtFill` BID_ASK = 2).
        _ = try await broker.runScanner(code: "TOP_PERC_GAIN", limit: 8)
        _ = try await broker.runScanner(code: "MOST_ACTIVE", limit: 8)
        _ = try await broker.bars(contract: nvda, interval: .minute5, query: .latest(count: 20), extendedHours: true, keepUpToDate: false)
        _ = try await broker.bars(contract: aapl, interval: .day1, query: .dailyHistory(days: 60), extendedHours: false, keepUpToDate: false)
        _ = await broker.quoteAtFill(contract: nvda, at: CanonicalMarket.canonicalTimestamp)

        budget = (await broker.gatewayInfo()).budget
        #expect(budget.scannersUsed == 2)
        #expect(budget.historyRequestsLast10Min == 4) // 1 + 1 + 2

        // Hold prices while advancing clock past 10 minutes (601s) -> historical request count decays back to 0!
        await broker.setHoldPrices(true)
        clock.advance(seconds: 601.0)
        let decayedBudget = (await broker.gatewayInfo()).budget
        #expect(decayedBudget.historyRequestsLast10Min == 0)

        await tap.stop()
        await broker.disconnect()
    }

    // MARK: - 8. Outage Freeze and Reconnect Catch-Up Bar & Fill Counts

    @Test("Simulated outage freezes quotes/account/positions, blocks orders, increments retry attempts, and replays missed bars/fills on reconnect")
    func outageFreezeAndReconnectCatchUp() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        await broker.subscribeQuotes([nvda])

        // Place a working buy limit at 183.50 while NVDA is at 184.35 (does not fill before outage).
        let workingBuy = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 40, limitPrice: 183.50)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == workingBuy.id }))

        let frozenQuoteBefore = try #require(await broker.quote(for: nvda))
        let frozenAcctBefore = await broker.accountFigures()
        let frozenPosBefore = await broker.positions()

        // Drop connection (`1100`).
        await tap.clear()
        await broker.setConnectionUp(false)

        let reconnectingState = await broker.connectionState()
        #expect(!reconnectingState.isConnected)
        #expect(reconnectingState.isReconnecting)
        let brokenGw = await broker.gatewayInfo()
        #expect(brokenGw.farms.allSatisfy { $0.connectivity == .broken })

        // Queries & order actions throw `.notConnected` while offline.
        await #expect(throws: BrokerError.notConnected) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 10)
            )
        }
        await #expect(throws: BrokerError.notConnected) {
            _ = try await broker.bars(contract: nvda, interval: .minute5, query: .latest(count: 5), extendedHours: false, keepUpToDate: false)
        }

        // Market moves at IBKR during a 75-second (`1:15`) outage (`50` ticks), crossing 183.50!
        await broker.setPriceOverride(183.20, for: nvda)
        clock.advance(seconds: 75.0)

        // While still disconnected, Keel's visible quotes, positions, and account figures remain frozen!
        #expect(await broker.quote(for: nvda) == frozenQuoteBefore)
        #expect(await broker.accountFigures() == frozenAcctBefore)
        #expect(await broker.positions() == frozenPosBefore)
        if case .reconnecting(_, let attempt) = await broker.connectionState() {
            #expect(attempt > 1)
        } else {
            Issue.record("Expected .reconnecting state during outage.")
        }
        let offlineEvents = await tap.snapshot()
        #expect(!offlineEvents.contains { if case .quoteUpdated = $0 { return true } else { return false } })

        // Restore connection (`1102`) -> unfreezes state, catches up missed fill & backfilled bars, emits `.outageRecovered`.
        await tap.clear()
        await broker.setConnectionUp(true)

        let restoredState = await broker.connectionState()
        #expect(restoredState.isConnected)
        #expect((await broker.gatewayInfo()).farms.allSatisfy { $0.connectivity == .connected })
        #expect((await broker.completedOrders()).first(where: { $0.id == workingBuy.id })?.order.status == .filled)

        let recoveryEvents = await tap.snapshot()
        let summary = recoveryEvents.compactMap { ev -> BrokerOutageRecoverySummary? in
            if case .outageRecovered(let s) = ev { return s }
            return nil
        }.first
        let unwrappedSummary = try #require(summary)
        #expect(unwrappedSummary.downDurationSeconds == 75)
        #expect(unwrappedSummary.formattedDuration == "1:15")
        #expect(unwrappedSummary.retryAttempts > 1)
        #expect(unwrappedSummary.backfilledBarsCount == 2) // ceil(75 / 60) == 2
        #expect(unwrappedSummary.missedFillsCount == 1)
        #expect(unwrappedSummary.subscriptionsPreservedByGateway)

        await tap.stop()
        await broker.disconnect()
    }

    // MARK: - 9. T21 Contract Identity (TSLA Stock vs TSLA Option), Ref-Counted Live Bars & Subscriptions, and Late/Slow Event Streams

    @Test("TSLA stock and a TSLA option subscribed together emit distinct Contract.id events across quotes, depth, prints, live bars, and greeks")
    func tslaStockAndOptionSubscriptionsDifferByContractId() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()

        let tslaStock = try #require(CanonicalMarket.contract(for: "TSLA"))
        let tslaOption = CanonicalMarket.heldTSLAPutContract
        #expect(tslaStock.symbol == "TSLA")
        #expect(tslaOption.symbol == "TSLA")
        #expect(tslaStock.id == "stock:TSLA")
        #expect(tslaOption.id == "TSLA-20261218-340-P")
        #expect(tslaStock.id != tslaOption.id)

        await tap.clear()
        await broker.subscribeQuotes([tslaStock, tslaOption])
        await broker.subscribeDepth(tslaStock, rows: 5)
        await broker.subscribeDepth(tslaOption, rows: 5)
        await broker.subscribeTimeAndSales(tslaStock)
        await broker.subscribeTimeAndSales(tslaOption)
        _ = try await broker.bars(
            contract: tslaStock,
            interval: .minute5,
            query: .latest(count: 6),
            extendedHours: true,
            keepUpToDate: true
        )
        _ = try await broker.bars(
            contract: tslaOption,
            interval: .minute5,
            query: .latest(count: 6),
            extendedHours: false,
            keepUpToDate: true
        )

        let budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 4) // 2 quotes + 2 live bar streams
        #expect(budget.liveBarStreamsUsed == 2)
        #expect(budget.depthLinesUsed == 2)
        #expect(budget.depthSubscribedContractIds == [tslaStock.id, tslaOption.id])
        #expect(budget.tickByTickStreamsUsed == 2)

        await tap.clear()
        await broker.stepTick()
        let tickEvents = await tap.snapshot()

        var quotesById: [String: Quote] = [:]
        var booksById: [String: OrderBookSnapshot] = [:]
        var printsById: [String: TradePrint] = [:]
        var liveBarsById: [String: (extendedHours: Bool, bar: Bar)] = [:]
        var greeksById: [String: OptionGreeks] = [:]

        for event in tickEvents {
            switch event {
            case .quoteUpdated(let cid, let quote):
                quotesById[cid] = quote
            case .depthUpdated(let cid, let book):
                booksById[cid] = book
            case .tradePrint(let cid, let print):
                printsById[cid] = print
            case .liveBarUpdated(let contract, let interval, let extendedHours, let bar) where interval == .minute5:
                liveBarsById[contract.id] = (extendedHours, bar)
            case .optionGreeksUpdated(let contract, let greeks):
                greeksById[contract.id] = greeks
            default:
                break
            }
        }

        let stockQuote = try #require(quotesById[tslaStock.id])
        let optionQuote = try #require(quotesById[tslaOption.id])
        #expect((stockQuote.last ?? 0) > 300.0)
        #expect((optionQuote.markPrice ?? 0) < 30.0)

        let stockBook = try #require(booksById[tslaStock.id])
        let optionBook = try #require(booksById[tslaOption.id])
        #expect((stockBook.bids.first?.price ?? 0) > 300.0)
        #expect((optionBook.bids.first?.price ?? 0) < 30.0)

        let stockPrint = try #require(printsById[tslaStock.id])
        let optionPrint = try #require(printsById[tslaOption.id])
        #expect(stockPrint.price > 300.0)
        #expect(optionPrint.price < 30.0)

        let stockBar = try #require(liveBarsById[tslaStock.id])
        let optionBar = try #require(liveBarsById[tslaOption.id])
        #expect(stockBar.extendedHours)
        #expect(!optionBar.extendedHours)
        #expect(stockBar.bar.close > 300.0)
        #expect(optionBar.bar.close < 30.0)

        #expect(greeksById[tslaOption.id] != nil)
        #expect(greeksById[tslaStock.id] == nil)

        await tap.stop()
        await broker.disconnect()
    }

    @Test("Ref-counted quotes, depth, prints, and stopLiveBars share one line across two readers, stay alive when one leaves, and stop + free the line when the last leaves")
    func referenceCountedSubscriptionsAndStopLiveBarsLifecycle() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))

        // Two readers subscribe to the same live bars (`nvda`, `.minute5`, `extendedHours: true`).
        _ = try await broker.bars(
            contract: nvda,
            interval: .minute5,
            query: .latest(count: 10),
            extendedHours: true,
            keepUpToDate: true
        )
        var budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 1)
        #expect(budget.liveBarStreamsUsed == 1)
        #expect(budget.historyRequestsLast10Min == 1)

        _ = try await broker.bars(
            contract: nvda,
            interval: .minute5,
            query: .latest(count: 10),
            extendedHours: true,
            keepUpToDate: true
        )
        budget = (await broker.gatewayInfo()).budget
        // Two readers share 1 subscription and 1 line of the budget!
        #expect(budget.marketDataLinesUsed == 1)
        #expect(budget.liveBarStreamsUsed == 1)
        #expect(budget.historyRequestsLast10Min == 1)

        // Two readers also share 1 quote line, 1 depth line, and 1 Time & Sales stream.
        await broker.subscribeQuotes([nvda])
        await broker.subscribeQuotes([nvda])
        await broker.subscribeDepth(nvda, rows: 5)
        await broker.subscribeDepth(nvda, rows: 10)
        await broker.subscribeTimeAndSales(nvda)
        await broker.subscribeTimeAndSales(nvda)

        budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 2) // 1 quote + 1 live bar
        #expect(budget.depthLinesUsed == 1)
        #expect(budget.tickByTickStreamsUsed == 1)

        // First reader leaves each subscription -> second reader keeps all four alive!
        await broker.stopLiveBars(contract: nvda, interval: .minute5, extendedHours: true)
        await broker.unsubscribeQuotes([nvda])
        await broker.unsubscribeDepth(nvda)
        await broker.unsubscribeTimeAndSales(nvda)

        budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 2)
        #expect(budget.liveBarStreamsUsed == 1)
        #expect(budget.depthLinesUsed == 1)
        #expect(budget.tickByTickStreamsUsed == 1)

        await tap.clear()
        await broker.stepTick()
        let aliveEvents = await tap.snapshot()
        #expect(aliveEvents.contains { if case .liveBarUpdated(let c, .minute5, true, _) = $0 { return c.id == nvda.id } else { return false } })
        #expect(aliveEvents.contains { if case .quoteUpdated(let cid, _) = $0 { return cid == nvda.id } else { return false } })
        #expect(aliveEvents.contains { if case .depthUpdated(let cid, let b) = $0 { return cid == nvda.id && b.bids.count == 10 } else { return false } })
        #expect(aliveEvents.contains { if case .tradePrint(let cid, _) = $0 { return cid == nvda.id } else { return false } })

        // Last reader leaves live bars -> line is freed and no further `liveBarUpdated` is sent!
        await broker.stopLiveBars(contract: nvda, interval: .minute5, extendedHours: true)
        budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 1) // Only the 1 quote line remains
        #expect(budget.liveBarStreamsUsed == 0)

        await tap.clear()
        await broker.stepTick()
        let afterBarStopEvents = await tap.snapshot()
        #expect(!afterBarStopEvents.contains { if case .liveBarUpdated = $0 { return true } else { return false } })
        #expect(afterBarStopEvents.contains { if case .quoteUpdated(let cid, _) = $0 { return cid == nvda.id } else { return false } })

        // Last reader leaves quotes, depth, and prints -> all lines drop to 0 and ticks send nothing more for NVDA.
        await broker.unsubscribeQuotes([nvda])
        await broker.unsubscribeDepth(nvda)
        await broker.unsubscribeTimeAndSales(nvda)
        budget = (await broker.gatewayInfo()).budget
        #expect(budget.marketDataLinesUsed == 0)
        #expect(budget.depthLinesUsed == 0)
        #expect(budget.tickByTickStreamsUsed == 0)

        await tap.clear()
        await broker.stepTick()
        let quietEvents = await tap.snapshot()
        #expect(!quietEvents.contains { $0.marketDataContractId == nvda.id })

        await tap.stop()
        await broker.disconnect()
    }

    @Test("Late caller of SimulatedBroker.events() receives current state first, and an idle reader across 10,000 quotes keeps every execution and at most one quote per contract")
    func lateEventsCallerAndSlowReaderOnSimulatedBroker() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        await broker.subscribeQuotes([nvda, aapl])

        // Mutate broker state before attaching the late stream: fill an order, advance ticks, and toggle read-only.
        let filledMkt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 10)
        )
        await broker.stepTicks(3)
        await broker.setReadOnly(true)

        let expectedConn = await broker.connectionState()
        let expectedGw = await broker.gatewayInfo()
        let expectedAcct = await broker.accountFigures()
        let expectedPos = await broker.positions()
        let expectedOpen = await broker.openOrders()
        let expectedCompleted = await broker.completedOrders()
        #expect(expectedCompleted.contains(where: { $0.id == filledMkt.id }))

        // Attach a late caller to `broker.events()` and verify its initial 5 events match the live state snapshot.
        let lateStream = broker.events()
        var initialFive: [BrokerEvent] = []
        for await event in lateStream {
            initialFive.append(event)
            if initialFive.count == 5 {
                break
            }
        }
        #expect(initialFive == [
            .connectionChanged(expectedConn),
            .gatewayInfoUpdated(expectedGw),
            .accountUpdated(expectedAcct),
            .positionsUpdated(expectedPos),
            .ordersSnapshot(open: expectedOpen, completed: expectedCompleted)
        ])

        // Turn off read-only and attach a slow reader that does NOT read while 10,000 quotes (25 contracts * 400 ticks) and 4 market fills occur.
        let batchContracts = CanonicalMarket.dataKitStockAndETFSymbols.prefix(25).compactMap { CanonicalMarket.contract(for: $0) }
        #expect(batchContracts.count == 25)
        await broker.subscribeQuotes(batchContracts)
        await broker.setReadOnly(false)
        let slowStream = broker.events()

        var placedOrderIds: [Int] = []
        for batch in 0..<4 {
            if batch > 0 {
                await broker.stepTicks(100)
            }
            let ord = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 5)
            )
            placedOrderIds.append(ord.orderId)
            await broker.stepTick()
        }
        await broker.stepTicks(96) // Total = 400 ticks * 25 subscribed contracts = 10,000 quotes!

        var expectedLatestByContractId: [String: Quote] = [:]
        for c in batchContracts {
            let latestQuote = try #require(await broker.quote(for: c))
            expectedLatestByContractId[c.id] = latestQuote
        }

        // Toggle read-only as a deterministic end-of-burst marker so we drain without hanging.
        await broker.setReadOnly(true)

        var drained: [BrokerEvent] = []
        for await event in slowStream {
            drained.append(event)
            if case .connectionChanged(let st) = event, st.isReadOnly {
                break
            }
        }

        let execOrderIds = drained.compactMap { ev -> Int? in
            if case .executionRecorded(let exec) = ev { return exec.orderId }
            return nil
        }
        #expect(execOrderIds == placedOrderIds)

        var quoteCountsByContractId: [String: Int] = [:]
        var receivedQuoteByContractId: [String: Quote] = [:]
        for event in drained {
            if case .quoteUpdated(let cid, let q) = event {
                quoteCountsByContractId[cid, default: 0] += 1
                receivedQuoteByContractId[cid] = q
            }
        }
        for c in batchContracts {
            #expect(quoteCountsByContractId[c.id] == 1)
            #expect(receivedQuoteByContractId[c.id] == expectedLatestByContractId[c.id])
        }

        await broker.disconnect()
    }

    // MARK: - 10. T22/T23 Four Option Session Groups, Pre-Market / 4:00-4:15 PM Matching, and Account Mode Inference

    @Test("T23 SimulatedBroker matches all four GATEWAY-FACTS option session groups (Group 1 AAPL, Group 2 SPY, Group 3 DIA, Group 4 QCOM) and infers paper/live from account ID")
    func extendedOptionOrdersPreMarketMatchingAndAccountModeFromId() async throws {
        // 1. Paper vs. live comes strictly from account ID prefix `D`, never from port:
        let paperOnLivePort = SimulatedBroker(port: 14_001, accountId: "D0000000", accountMode: .live)
        #expect(await paperOnLivePort.accountMode == .paper)
        #expect((await paperOnLivePort.gatewayInfo()).accountMode == .paper)
        #expect((await paperOnLivePort.accountFigures()).mode == .paper)
        #expect((await paperOnLivePort.accountFigures()).cushion == 0.490511)

        let liveOnPaperPort = SimulatedBroker(port: 14_002, accountId: "U0000000", accountMode: .paper)
        #expect(await liveOnPaperPort.accountMode == .live)
        #expect((await liveOnPaperPort.gatewayInfo()).accountMode == .live)
        #expect((await liveOnPaperPort.accountFigures()).mode == .live)

        // 2. Start clock at 8:00 AM ET (inside Group 1/2 7:30–9:25 AM pre-market, outside Group 3 DIA and Group 4 QCOM hours):
        let fri = CanonicalMarket.canonicalTradeDate
        let clock = TestClock(now: fri.easternDate(hour: 8, minute: 0))
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let aaplCall = try CanonicalMarket.optionContract(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call)
        let spyCall = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 615.0, right: .call)
        let diaCall = try CanonicalMarket.optionContract(underlying: "DIA", expiry: "20261218", strike: 450.0, right: .call)
        let qcomCall = try CanonicalMarket.optionContract(underlying: "QCOM", expiry: "20261218", strike: 175.0, right: .call)

        // At 8:00 AM ET, AAPL (Group 1) & SPY (Group 2) options have live bid/ask quotes; DIA (Group 3) & QCOM (Group 4) have nil bid/ask:
        let aaplPreQuote = try #require(await broker.quote(for: aaplCall))
        let spyPreQuote = try #require(await broker.quote(for: spyCall))
        let diaPreQuote = try #require(await broker.quote(for: diaCall))
        let qcomPreQuote = try #require(await broker.quote(for: qcomCall))
        #expect(aaplPreQuote.bid != nil && aaplPreQuote.ask != nil)
        #expect(spyPreQuote.bid != nil && spyPreQuote.ask != nil)
        #expect(diaPreQuote.bid == nil && diaPreQuote.ask == nil && diaPreQuote.bidSize == 0)
        #expect(qcomPreQuote.bid == nil && qcomPreQuote.ask == nil && qcomPreQuote.bidSize == 0)

        // At 8:00 AM ET, order book & live bars follow each option's session, and open option quotes move across ticks:
        #expect(!ChainAndBookGenerator.orderBook(contract: aaplCall, tick: 0, levels: 5, at: clock.now).bids.isEmpty)
        #expect(ChainAndBookGenerator.orderBook(contract: qcomCall, tick: 0, levels: 5, at: clock.now).bids.isEmpty)
        #expect(ChainAndBookGenerator.orderBook(contract: qcomCall, tick: 0, levels: 5, at: clock.now).asks.isEmpty)
        let driftedTicks = (1...12).compactMap { k in
            ChainAndBookGenerator.optionQuote(underlying: "AAPL", expiryId: "20261218", strike: 220.0, right: .call, tick: k, at: clock.now)?.last
        }
        #expect(Set(driftedTicks).count > 1)
        let frozenQcomTicks = (0...6).compactMap { k in
            ChainAndBookGenerator.optionQuote(underlying: "QCOM", expiryId: "20261218", strike: 175.0, right: .call, tick: k, at: clock.now)?.last
        }
        #expect(Set(frozenQcomTicks).count == 1)

        _ = try await broker.bars(contract: aaplCall, interval: .minute5, query: .latest(count: 5), extendedHours: true, keepUpToDate: true)
        _ = try await broker.bars(contract: qcomCall, interval: .minute5, query: .latest(count: 5), extendedHours: true, keepUpToDate: true)
        let preBarStream = broker.events()
        await broker.stepTick()
        await broker.setReadOnly(true)
        var preLiveBarContractIds: Set<String> = []
        for await ev in preBarStream {
            if case .liveBarUpdated(let c, .minute5, true, _) = ev {
                preLiveBarContractIds.insert(c.id)
            }
            if case .connectionChanged(let st) = ev, st.isReadOnly {
                break
            }
        }
        #expect(preLiveBarContractIds.contains(aaplCall.id))
        #expect(!preLiveBarContractIds.contains(qcomCall.id))
        await broker.setReadOnly(false)
        await broker.stopLiveBars(contract: aaplCall, interval: .minute5, extendedHours: true)
        await broker.stopLiveBars(contract: qcomCall, interval: .minute5, extendedHours: true)

        // Group 3 (DIA) and Group 4 (QCOM) options reject Extended hours; Early is rejected on AAPL option:
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.optionsRegularOnly)) {
            _ = try await broker.previewOrder(
                BrokerOrderRequest(contract: qcomCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 10.00, tradingHours: .extended)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.optionsRegularOnly)) {
            _ = try await broker.previewOrder(
                BrokerOrderRequest(contract: diaCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 10.00, tradingHours: .extended)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.earlyNotForOptions)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 10.00, tradingHours: .early)
            )
        }

        // Place two marketable AAPL option limit orders at 8:00 AM ET: one Extended hours (`outsideRth = true`), one Regular hours (`outsideRth = false`):
        let marketableLimit = (aaplPreQuote.ask ?? 10.00) + 1.00
        let aaplExtPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit, tradingHours: .extended)
        )
        #expect(aaplExtPreview.commissionMin == 0.65)

        let extOrder = try await broker.placeOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit, tradingHours: .extended)
        )
        #expect(extOrder.outsideRth)
        let regOrder = try await broker.placeOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit, tradingHours: .regular)
        )
        #expect(!regOrder.outsideRth)
        #expect(regOrder.status == .preSubmitted)
        #expect(regOrder.waitingReason(now: clock.now)?.text == "Waits for 9:30 AM ET.")

        // Step 1 tick at 8:00 AM ET: Extended hours order fills in `.pre`, Regular hours order waits!
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == extOrder.id })?.order.status == .filled)
        #expect((await broker.openOrders()).contains(where: { $0.id == regOrder.id }))
        let preExec = try #require((await broker.executions(lastNDays: 1)).first(where: { $0.orderId == extOrder.orderId }))
        #expect(preExec.session == SessionKind.pre.rawValue)

        // Jump to 9:27 AM ET (9:25–9:30 AM pre-open pause): neither regular nor a new extended order fills during the closed pause!
        clock.setNow(fri.easternDate(hour: 9, minute: 27))
        let pauseExtOrder = try await broker.placeOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit + 5.0, tradingHours: .extended)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == regOrder.id }))
        #expect((await broker.openOrders()).contains(where: { $0.id == pauseExtOrder.id }))

        // Jump to 9:30 AM ET: both waiting orders fill as regular hours open!
        clock.setNow(fri.easternDate(hour: 9, minute: 30))
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == regOrder.id })?.order.status == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == pauseExtOrder.id })?.order.status == .filled)

        // Jump to 4:05 PM ET:
        // - Group 1 (`AAPL`, `.extended`) fills in `.after`
        // - Group 2 (`SPY`, `.regular`) & Group 3 (`DIA`, `.regular`) fill in `.regular` (`9:30 AM–4:15 PM`)
        // - Group 4 (`QCOM`, `.regular`) is already closed at 4:00 PM and waits!
        clock.setNow(fri.easternDate(hour: 16, minute: 5))
        let afterOrder = try await broker.placeOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit + 5.0, tradingHours: .extended)
        )
        let spy405Order = try await broker.placeOrder(
            BrokerOrderRequest(contract: spyCall, side: .buy, orderType: "MKT", quantity: 1, tradingHours: .regular)
        )
        let dia405Order = try await broker.placeOrder(
            BrokerOrderRequest(contract: diaCall, side: .buy, orderType: "MKT", quantity: 1, tradingHours: .regular)
        )
        let qcom405Order = try await broker.placeOrder(
            BrokerOrderRequest(contract: qcomCall, side: .buy, orderType: "MKT", quantity: 1, tradingHours: .regular)
        )
        await broker.stepTick()
        #expect((await broker.completedOrders()).first(where: { $0.id == afterOrder.id })?.outcome == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == spy405Order.id })?.outcome == .filled)
        #expect((await broker.completedOrders()).first(where: { $0.id == dia405Order.id })?.outcome == .filled)
        #expect((await broker.openOrders()).contains(where: { $0.id == qcom405Order.id }))
        let afterExec = try #require((await broker.executions(lastNDays: 1)).first(where: { $0.orderId == afterOrder.orderId }))
        let diaExec = try #require((await broker.executions(lastNDays: 1)).first(where: { $0.orderId == dia405Order.orderId }))
        #expect(afterExec.session == SessionKind.after.rawValue)
        #expect(diaExec.session == SessionKind.regular.rawValue)

        clock.setNow(fri.easternDate(hour: 16, minute: 16))
        let closedOrder = try await broker.placeOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit + 5.0, tradingHours: .extended)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == closedOrder.id }))

        await broker.disconnect()
    }

    // MARK: - 11. T23 Commission-Inclusive Average Cost, Finished Orders, Night Waiting Reasons, and Bracket Grouping

    @Test("T23 SimulatedBroker preserves canonical average prices, includes commissions on opening and adding fills, keeps average cost on partial close, and returns CompletedOrder outcomes")
    func t23CommissionInclusiveAverageCostFinishedOrdersAndBracketGroups() async throws {
        let fri = CanonicalMarket.canonicalTradeDate
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        // 1. Canonical seed positions retain their exact figures before fills.
        let initialPositions = await broker.positions()
        #expect(initialPositions.first(where: { $0.id == "NVDA" })?.averagePrice == 176.20)
        #expect(initialPositions.first(where: { $0.id == "AAPL" })?.averagePrice == 214.50)

        // 2. Opening 1 share of COST at 145.58 (`mid = 145.57 -> ask = 145.58`) folds its 0.35 tiered commission into `averagePrice == 145.93`.
        let cost = try #require(CanonicalMarket.contract(for: "COST"))
        #expect(initialPositions.first(where: { $0.contract == cost }) == nil)
        await broker.setPriceOverride(145.57, for: cost)
        let openBuy = try await broker.placeOrder(
            BrokerOrderRequest(contract: cost, side: .buy, orderType: "MKT", quantity: 1)
        )
        await broker.stepTick()
        let openExec = try #require((await broker.executions(lastNDays: 1)).first(where: { $0.orderId == openBuy.orderId }))
        #expect(openExec.price == 145.58)
        #expect(openExec.commission == 0.35)
        let posAfterOpen = try #require((await broker.positions()).first(where: { $0.contract == cost }))
        #expect(posAfterOpen.quantity == 1)
        #expect(posAfterOpen.averagePrice == 145.93)

        let finishedOpen = try #require((await broker.completedOrders()).first(where: { $0.id == openBuy.id }))
        #expect(finishedOpen.outcome == .filled)
        #expect(finishedOpen.completedAt == openExec.timestamp)
        #expect(finishedOpen.statusText == "Filled Size: 1")

        // 3. Adding 1 share of COST at 148.42 (`mid = 148.41 -> ask = 148.42`) with 0.35 commission -> `(145.93 + 148.77) / 2 == 147.35`.
        await broker.setPriceOverride(148.41, for: cost)
        _ = try await broker.placeOrder(
            BrokerOrderRequest(contract: cost, side: .buy, orderType: "MKT", quantity: 1)
        )
        await broker.stepTick()
        let posAfterAdd = try #require((await broker.positions()).first(where: { $0.contract == cost }))
        #expect(posAfterAdd.quantity == 2)
        #expect(posAfterAdd.averagePrice == 147.35)

        // 4. Partially closing 1 share at 155.00 (`mid = 155.01 -> bid = 155.00`) with 0.35 commission keeps `averagePrice == 147.35`.
        await broker.setPriceOverride(155.01, for: cost)
        _ = try await broker.placeOrder(
            BrokerOrderRequest(contract: cost, side: .sell, orderType: "MKT", quantity: 1)
        )
        await broker.stepTick()
        let posAfterPartialClose = try #require((await broker.positions()).first(where: { $0.contract == cost }))
        #expect(posAfterPartialClose.quantity == 1)
        #expect(posAfterPartialClose.averagePrice == 147.35)

        // 5. Cancelled and margin-rejected orders appear in `completedOrders()` with `completedAt`, `outcome`, and broker words.
        let restingCancel = try await broker.placeOrder(
            BrokerOrderRequest(contract: cost, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 120.00)
        )
        try await broker.cancelOrder(id: restingCancel.id)
        await broker.stepTick()
        let finishedCancel = try #require((await broker.completedOrders()).first(where: { $0.id == restingCancel.id }))
        #expect(finishedCancel.outcome == .cancelled)
        #expect((finishedCancel.completedAt ?? .distantPast) >= clock.now)
        #expect(finishedCancel.statusText == "Cancelled by Trader")

        let oversizedReject = try await broker.placeOrder(
            BrokerOrderRequest(contract: cost, side: .buy, orderType: "LMT", quantity: 50_000, limitPrice: 155.00)
        )
        await broker.stepTick()
        let finishedReject = try #require((await broker.completedOrders()).first(where: { $0.id == oversizedReject.id }))
        #expect(finishedReject.outcome == .rejected)
        #expect((finishedReject.completedAt ?? .distantPast) >= (finishedCancel.completedAt ?? .distantFuture))
        #expect(!finishedReject.statusText.isEmpty)

        // 6. Night regular-hours `MKT` starts `PreSubmitted` with `whyHeld == nil` and names 9:30 AM ET; Keel's extended bracket forms one `OrderGroup` with no stop gap warning.
        clock.setNow(fri.easternDate(hour: 3, minute: 10))
        let nightMkt = try await broker.placeOrder(
            BrokerOrderRequest(contract: cost, side: .sell, orderType: "MKT", quantity: 1, tradingHours: .regular)
        )
        #expect(nightMkt.status == .preSubmitted)
        #expect(nightMkt.whyHeld == nil)
        #expect(nightMkt.waitingReason(now: clock.now)?.text == "Waits for 9:30 AM ET.")

        let extBracketEntry = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: cost,
                side: .buy,
                orderType: "LMT",
                quantity: 5,
                limitPrice: 130.00,
                tradingHours: .extended,
                bracket: BrokerBracketAttachment(stopPrice: 125.00, stopOrderType: "STP LMT", targetPrice: 140.00)
            )
        )
        let openGroups = OrderGroup.group(await broker.openOrders(), now: clock.now)
        let bracketGroup = try #require(openGroups.first(where: { $0.entry?.id == extBracketEntry.id }))
        #expect(bracketGroup.isLinkedGroup)
        #expect(bracketGroup.members.map(\.role) == [.entry, .target, .stop])
        #expect(bracketGroup.stop?.stopGapWarning == nil)
        #expect(bracketGroup.target?.waitingReason?.text == "Waits for the entry to fill.")
        #expect(bracketGroup.stop?.waitingReason?.text == "Waits for the entry to fill, then for its trigger price (125.00).")

        await broker.disconnect()
    }
}
