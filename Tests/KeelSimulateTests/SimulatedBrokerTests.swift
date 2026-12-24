import Foundation
import Synchronization
import Testing
@testable import KeelDomain
@testable import KeelSimulate
import KeelTestSupport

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

    private func hasOpen(
        _ list: [Order],
        id: String,
        status: IBOrderStatus? = nil,
        whyHeld: String? = nil,
        requireChildHold: Bool = false
    ) -> Bool {
        list.contains { item in
            guard item.id == id else { return false }
            if let status, item.status != status { return false }
            if let whyHeld, item.whyHeld != whyHeld { return false }
            if requireChildHold, !OrderWaitingReason.hasChildHold(item.whyHeld) { return false }
            return true
        }
    }

    private func hasCompleted(
        _ list: [CompletedOrder],
        id: String,
        status: IBOrderStatus? = nil,
        outcome: CompletedOrderOutcome? = nil
    ) -> Bool {
        list.contains { item in
            guard item.id == id else { return false }
            if let status, item.order.status != status { return false }
            if let outcome, item.outcome != outcome { return false }
            return true
        }
    }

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
        let recentExecs = (await broker.executions()).filter { $0.orderId == mkt600.orderId }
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
            if case .orderRejected(_, let id, let code, let reason) = $0 {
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

    // MARK: - 5. 10378 Refusal of 24/7 & Fix, OutsideRTH Margin, and 360 Gate

    @Test("10378 for a stock that is not traded 24/7 offers Extended hours, which populates the OutsideRTH margin; sv < 228 gates 24/7 and 360 combo preview")
    func refusal10378AndItsFix() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        func always(_ contract: Contract) -> BrokerOrderRequest {
            BrokerOrderRequest(
                contract: contract, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 100.00, tif: .day, tradingHours: .always
            )
        }
        let expectedRefusal = BrokerError.notTradedAroundTheClock(
            code: 10_378,
            message: "IBKR does not trade this stock 24/7 (10378). Choose Extended hours.",
            suggestedChoices: [.extended]
        )
        // PLD says so with its hours too; the hours of BRK B do not say it.
        for symbol in ["PLD", "BRK B"] {
            let stock = try #require(CanonicalMarket.contract(for: symbol))
            await #expect(throws: expectedRefusal) { _ = try await broker.previewOrder(always(stock)) }
            await #expect(throws: expectedRefusal) { _ = try await broker.placeOrder(always(stock)) }
            #expect(try await broker.aroundTheClockHours(for: stock).isTraded == (symbol == "BRK B"))
        }

        // The fix: switch `tradingHours` to `.extended` -> succeeds and populates 1.5x OutsideRTH margin change.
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

        // 24/7 itself, for a stock that is traded around the clock: on SMART with its own flag (`sv == 228`).
        let alwaysReq = always(nvda)
        let alwaysPreview = try await broker.previewOrder(alwaysReq)
        #expect(alwaysPreview.initMarginChangeOutsideRth == nil && alwaysPreview.initMarginChange != nil)
        let placedAlways = try await broker.placeOrder(alwaysReq)
        #expect(placedAlways.contract.exchange == "SMART")
        #expect(!placedAlways.outsideRth && placedAlways.includeEarly)

        await broker.disconnect()

        // On an older Gateway (`sv == 221`), 24/7 is blocked and BAG combo what-if throws `360`.
        let olderBroker = SimulatedBroker(clock: clock, serverVersion: 221)
        try await olderBroker.connect()
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysNeedsNewerGateway)) {
            _ = try await olderBroker.previewOrder(alwaysReq)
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
        #expect(expectedForeign.description == "Placed in another app. Keel can only cancel it with Cancel All.")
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

        // Time & Sales LRU cap of 3, as many as IBKR gives a login with a hundred lines.
        for symbol in ["NVDA", "AAPL", "MSFT", "AMD", "TSLA", "QQQ"] {
            await broker.subscribeTimeAndSales(try #require(CanonicalMarket.contract(for: symbol)))
        }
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
            .positionsUpdated(accountId: .sample, positions: expectedPos),
            .ordersSnapshot(accountId: .sample, open: expectedOpen, completed: expectedCompleted)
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
        let paperOnLivePort = SimulatedBroker(port: 14_001, accountId: CanonicalMarket.accountId)
        #expect(await paperOnLivePort.accountMode == .paper)
        #expect((await paperOnLivePort.gatewayInfo()).accountMode == .paper)
        #expect((await paperOnLivePort.accountFigures()).mode == .paper)
        #expect((await paperOnLivePort.accountFigures()).cushion == 0.490511)

        let liveOnPaperPort = SimulatedBroker(port: 14_002, accountId: CanonicalMarket.liveAccountId)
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

        // Group 3 (DIA) and Group 4 (QCOM) options reject Extended hours; 24/7 is rejected on AAPL option:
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
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.optionsNotAroundTheClock)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 10.00, tradingHours: .always)
            )
        }

        // Place two marketable AAPL option limit orders at 8:00 AM ET: one Extended hours (`outsideRth = true`), one Regular hours (`outsideRth = false`):
        let marketableLimit = (aaplPreQuote.ask ?? 10.00) + 1.00
        let aaplExtPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: marketableLimit, tradingHours: .extended)
        )
        #expect(aaplExtPreview.commissionMin == TicketCalculator.optionCommission(contracts: 1).low)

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
        let preExec = try #require((await broker.executions()).first(where: { $0.orderId == extOrder.orderId }))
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
        let afterExec = try #require((await broker.executions()).first(where: { $0.orderId == afterOrder.orderId }))
        let diaExec = try #require((await broker.executions()).first(where: { $0.orderId == dia405Order.orderId }))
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
        let openExec = try #require((await broker.executions()).first(where: { $0.orderId == openBuy.orderId }))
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

    // MARK: - 12. T25 Order Validation, EARLY Routing, Tick Grid, MIDPRICE Half-Penny, and Modify Guards

    @Test("T25 SimulatedBroker validates order/hours/TIF/bracket/combo combinations, snaps tick grids, routes EARLY/IBEOS, fills MIDPRICE half-pennies, and guards modifyOrder")
    func orderValidationEarlyRoutingTickSnappingAndWorkingModifyRules() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let spy = try #require(CanonicalMarket.contract(for: "SPY"))
        let nvdaCall = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        let nvda195Call = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 195.0, right: .call)
        let spyCall = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 605.0, right: .call)

        // 1. Stock-only order types and invalid TIFs rejected on options (`ORDER-TYPES.md` §5.1–5.3, `ORDER-WINDOW-TYPES.md` §1.4–1.5):
        for stockOnlyType in ["MIDPRICE", "MOC", "TRAIL MIT", "SNAP MID", "SNAP MKT"] {
            await #expect(throws: BrokerError.self) {
                _ = try await broker.previewOrder(
                    BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: stockOnlyType, quantity: 1, limitPrice: 5.00, auxPrice: 0.10, trailingPercent: 5.0)
                )
            }
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LOC", quantity: 1, limitPrice: 5.00)
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "MKT", quantity: 1, tif: .opg)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.fokOptionsOnly)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00, tif: .fok)
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "STP", quantity: 1, auxPrice: 15.00, tif: .fok)
            )
        }

        // 2. 24/7, Extended hours, MOC/LOC TIF, bracket, More-from-IB, BAG combo, and wrong-side price gates (`HOURS-SPEC.md` §2):
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysLimitOnly)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 10, tradingHours: .always)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysDayAndGTCOnly)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00, tif: .gtd, goodTillDate: "20261218", tradingHours: .always)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysNoBracket)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 10,
                    limitPrice: 184.00,
                    tradingHours: .always,
                    bracket: BrokerBracketAttachment(stopPrice: 179.00, targetPrice: 192.00)
                )
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysNoIceberg)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 50, limitPrice: 184.00, tradingHours: .always, displaySize: 10)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysNoConditions)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 10,
                    limitPrice: 184.00,
                    tradingHours: .always,
                    conditions: [OrderConditionSpec(kind: .price, operator: .below, symbol: "NVDA", threshold: 183.00)]
                )
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.alwaysNoGoodAfterTime)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00, goodAfterTime: "20:15:00", tradingHours: .always)
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00, tradingHours: .always, allOrNone: true)
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MIDPRICE", quantity: 10, limitPrice: 185.00, tradingHours: .extended)
            )
        }
        await #expect(throws: BrokerError.invalidOrderRequest(HoursSentences.rthOnlyTifs)) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00, tif: .fok, tradingHours: .extended)
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .sell, orderType: "MOC", quantity: 10, tif: .gtc)
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    side: .buy,
                    orderType: "TRAIL",
                    quantity: 10,
                    auxPrice: 2.00,
                    bracket: BrokerBracketAttachment(stopPrice: 179.00, targetPrice: 192.00)
                )
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvdaCall,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 1,
                    limitPrice: 4.00,
                    bracket: BrokerBracketAttachment(stopPrice: 2.50, targetPrice: 6.00)
                )
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184.00, tradingHours: .extended, algoStrategy: "Adaptive")
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 10,
                    limitPrice: 184.00,
                    adjustableStop: OneTimeStopAdjustment(triggerPrice: 186.00, adjustedStopPrice: 184.50)
                )
            )
        }

        // BAG combo rejections (`ORDER-WINDOW-TYPES.md` §7):
        let legs = [
            try ComboOrderLeg(conId: nvdaCall.conId ?? 910_185, ratio: 1, side: .buy, contract: nvdaCall),
            try ComboOrderLeg(conId: nvda195Call.conId ?? 910_195, ratio: 1, side: .sell, contract: nvda195Call)
        ]
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "STP", quantity: 1, auxPrice: 2.00))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 2.00, tradingHours: .extended))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 2.00, tif: .fok))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    comboLegs: legs,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 1,
                    limitPrice: 2.00,
                    bracket: BrokerBracketAttachment(stopPrice: 1.00, targetPrice: 4.00)
                )
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 2.00, ocaGroup: "OCA-1"))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 2.00, displaySize: 1))
        }

        // Missing prices & wrong-side stops/brackets:
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "STP", quantity: 10, auxPrice: 180.00))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .sell, orderType: "STP", quantity: 10, auxPrice: 190.00))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 10,
                    limitPrice: 184.00,
                    bracket: BrokerBracketAttachment(stopPrice: 184.50, targetPrice: 190.00)
                )
            )
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(
                BrokerOrderRequest(
                    contract: nvda,
                    side: .buy,
                    orderType: "LMT",
                    quantity: 10,
                    limitPrice: 184.00,
                    bracket: BrokerBracketAttachment(stopPrice: 180.00, targetPrice: 183.50)
                )
            )
        }

        // 3. Option tick-grid snapping ($0.05 >= $3.00 on NVDA options, $0.01 < $3.00 & on penny-pilot SPY options) + IBKR's own trigger method:
        let snappedAbove3 = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 3.52)
        )
        #expect(snappedAbove3.limitPrice == 3.50)
        #expect(snappedAbove3.triggerMethod == 0)

        let snappedBelow3 = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvdaCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 2.524)
        )
        #expect(snappedBelow3.limitPrice == 2.52)

        let pennySpyOpt = try await broker.placeOrder(
            BrokerOrderRequest(contract: spyCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 3.13)
        )
        #expect(pennySpyOpt.limitPrice == 3.13)
        #expect(pennySpyOpt.triggerMethod == 0)

        // 4. MIDPRICE half-penny midpoint fill (e.g. `184.185` at tick 1, strictly below ask instead of rounding up to whole cent):
        let midOrder = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MIDPRICE", quantity: 20, limitPrice: 185.00)
        )
        await broker.stepTick()
        let nvdaQuoteAtFill = try #require(await broker.quote(for: nvda))
        let expectedHalfPenny = KDMath.rd(((nvdaQuoteAtFill.bid ?? 0.0) + (nvdaQuoteAtFill.ask ?? 0.0)) / 2.0, 3)
        let midExec = try #require((await broker.executions()).first(where: { $0.orderId == midOrder.orderId }))
        #expect(midExec.price == expectedHalfPenny)
        #expect(midExec.price < (nvdaQuoteAtFill.ask ?? 0.0))

        // 5. `cancelsWorkingOrderIds` cancels own working order while skipping foreign-clientId and held-child orders:
        let ownWorking = try await broker.placeOrder(
            BrokerOrderRequest(contract: spy, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 548.00)
        )
        let foreignWorking = try await broker.placeOrder(
            BrokerOrderRequest(clientId: 77, contract: spy, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 550.00)
        )
        let parentBracket = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: spy,
                side: .buy,
                orderType: "LMT",
                quantity: 10,
                limitPrice: 550.00,
                bracket: BrokerBracketAttachment(stopPrice: 540.00, targetPrice: 570.00)
            )
        )
        let heldChild = try #require((await broker.openOrders()).first(where: { $0.parentId == parentBracket.orderId }))
        _ = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: spy,
                side: .buy,
                orderType: "LMT",
                quantity: 10,
                limitPrice: 551.00,
                cancelsWorkingOrderIds: [ownWorking.id, foreignWorking.id, heldChild.id]
            )
        )
        #expect(hasCompleted(await broker.completedOrders(), id: ownWorking.id, status: .cancelled), "Gone before the closing order leaves.")
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: ownWorking.id, status: .cancelled))
        #expect(hasOpen(await broker.openOrders(), id: foreignWorking.id, status: .submitted))
        #expect(hasOpen(await broker.openOrders(), id: heldChild.id, status: .preSubmitted, requireChildHold: true))

        // An order that was filled meanwhile has changed the position: the closing order is not sent (A33).
        let filled = try await broker.placeOrder(BrokerOrderRequest(contract: spy, side: .buy, orderType: "MKT", quantity: 10))
        for _ in 0..<20 where !hasCompleted(await broker.completedOrders(), id: filled.id, status: .filled) { await broker.stepTick() }
        let working = await broker.openOrders().map(\.id)
        await #expect(throws: BrokerError.self) {
            _ = try await broker.placeOrder(BrokerOrderRequest(
                contract: spy, side: .sell, orderType: "LMT", quantity: 10, limitPrice: 700, cancelsWorkingOrderIds: [filled.id]
            ))
        }
        #expect(await broker.openOrders().map(\.id) == working)

        // 6. `modifyOrder` guards (OPG/Early->IOC and Extended->FOK TIF locks, bundled market-order price edit, no-op patch, wrong-side stop, option snap):
        let amendedOpt = try await broker.modifyOrder(id: snappedAbove3.id, patch: BrokerOrderPatch(limitPrice: 3.53))
        #expect(amendedOpt.limitPrice == 3.55)

        let looWorking = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 170.00, tif: .opg)
        )
        await #expect(throws: BrokerError.self) {
            _ = try await broker.modifyOrder(id: looWorking.id, patch: BrokerOrderPatch(tif: .ioc))
        }

        let extWorking = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 170.00, tif: .day, tradingHours: .extended)
        )
        await #expect(throws: BrokerError.self) {
            _ = try await broker.modifyOrder(id: extWorking.id, patch: BrokerOrderPatch(tif: .fok))
        }

        let mocWorking = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "MOC", quantity: 10)
        )
        await #expect(throws: BrokerError.self) {
            _ = try await broker.modifyOrder(id: mocWorking.id, patch: BrokerOrderPatch(quantity: 20, limitPrice: 185.00))
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.modifyOrder(id: extWorking.id, patch: BrokerOrderPatch())
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.modifyOrder(id: extWorking.id, patch: BrokerOrderPatch(limitPrice: 170.00))
        }
        await #expect(throws: BrokerError.self) {
            // `o1` is canonical NVDA sell stop; moving stop above market must be rejected:
            _ = try await broker.modifyOrder(id: "o1", patch: BrokerOrderPatch(stopPrice: 195.00))
        }

        // 7. Early session (`Thu Dec 10 2026 8:15 PM ET`, Friday trade date): `exchange == "EARLY"`, DAY and GTC only, `"IBEOS"` fill venue:
        let thuDec10 = TradeDate(year: 2026, month: 12, day: 10)
        clock.setNow(thuDec10.easternDate(hour: 20, minute: 15))
        let earlyQuote = try #require(await broker.quote(for: nvda))
        let earlyWorking = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 160.00, tradingHours: .earlyVenueOnly)
        )
        #expect(earlyWorking.contract.exchange == "EARLY")
        #expect(!earlyWorking.outsideRth)
        #expect(!earlyWorking.includeEarly)
        await #expect(throws: BrokerError.self) {
            _ = try await broker.modifyOrder(id: earlyWorking.id, patch: BrokerOrderPatch(tif: .ioc))
        }
        #expect(try await broker.modifyOrder(id: earlyWorking.id, patch: BrokerOrderPatch(tif: .gtc)).tif == .gtc)

        let earlyMarketable = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                quantity: 15,
                limitPrice: (earlyQuote.ask ?? 185.00) + 1.00,
                tradingHours: .earlyVenueOnly
            )
        )
        await broker.stepTick()
        let earlyExec = try #require((await broker.executions()).first(where: { $0.orderId == earlyMarketable.orderId }))
        #expect(earlyExec.venue == "IBEOS")
        #expect(earlyExec.session == SessionKind.early.rawValue)

        await broker.disconnect()
    }

    // MARK: - 13. T25 Cross-Session Outages, Auction Guards, Expirations, Good-After-Time, and Closed Quotes

    @Test("T25 Outages >64 ticks preserve historical fill timestamps across 4:00 PM close; auctions, DAY/Early/GTD expiry, goodAfterTime, and closed quotes obey schedules")
    func outageCrossSessionReplayAuctionGuardsDayEarlyGtdExpiryGoodAfterAndClosedQuotes() async throws {
        let fri = CanonicalMarket.canonicalTradeDate
        let clock = TestClock(now: fri.easternDate(hour: 15, minute: 59, second: 30))
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()
        await broker.setHoldPrices(false)

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let spx = try #require(CanonicalMarket.contract(for: "SPX"))
        let spyCall = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 615.0, right: .call)
        await broker.subscribeQuotes([nvda, spx])
        await broker.subscribeTimeAndSales(nvda)

        // Place a marketable Regular-hours LMT buy, a >=500-share MOC sell, an unmarketable LOC sell, and a SPY 4:15 PM option DAY order before 4:00 PM close:
        let preCloseQuote = try #require(await broker.quote(for: nvda))
        let regularBuy = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                quantity: 25,
                limitPrice: (preCloseQuote.ask ?? 185.00) + 2.00,
                tif: .day,
                tradingHours: .regular
            )
        )
        let largeMoc = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "MOC", quantity: 600)
        )
        let highLoc = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "LOC", quantity: 20, limitPrice: 999.00)
        )
        let spyOptDay = try await broker.placeOrder(
            BrokerOrderRequest(contract: spyCall, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 0.05, tif: .day, tradingHours: .regular)
        )

        // Drop connection at 3:59:30 PM ET and advance 150s (100 ticks > old 64-tick cap) across the 4:00 PM close into 4:02:00 PM After-hours:
        await broker.setConnectionUp(false)
        clock.advance(seconds: 150.0)
        await tap.clear()
        await broker.setConnectionUp(true)

        let closeTimestamp = fri.easternDate(hour: 16, minute: 0, second: 0)
        let execsAfterReconnect = await broker.executions()
        let regBuyExec = try #require(execsAfterReconnect.first(where: { $0.orderId == regularBuy.orderId }))
        #expect(regBuyExec.session == SessionKind.regular.rawValue)
        #expect(regBuyExec.timestamp <= closeTimestamp)

        // 600-share MOC crossed in full as a single auction execution at 4:00 PM close:
        let mocExecs = execsAfterReconnect.filter { $0.orderId == largeMoc.orderId }
        #expect(mocExecs.count == 1)
        #expect(mocExecs.first?.quantity == 600)
        #expect(mocExecs.first?.session == SessionKind.regular.rawValue)
        #expect((mocExecs.first?.timestamp ?? .distantFuture) <= closeTimestamp.addingTimeInterval(2.0))

        // Time & Sales replayed on reconnect:
        let reconnectEvents = await tap.snapshot()
        #expect(reconnectEvents.contains { if case .tradePrint(let cid, _) = $0 { return cid == nvda.id } else { return false } })

        // Unfilled LOC and canonical Regular DAY order `o4` (AAPL buy @ 224.00) expired at 4:00 PM, while SPY 4:15 PM ETF option DAY order is still working at 4:02 PM:
        let completedAt402 = await broker.completedOrders()
        #expect(hasCompleted(completedAt402, id: highLoc.id, status: .cancelled, outcome: .expired))
        #expect(hasCompleted(completedAt402, id: "o4", status: .cancelled, outcome: .expired))
        #expect(hasOpen(await broker.openOrders(), id: spyOptDay.id))

        // Placing an MOC at 4:02 PM ET (After-hours) must NOT fill during today's already-finished closing auction:
        let postCloseMoc = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MOC", quantity: 10)
        )
        await broker.stepTick()
        #expect(!hasCompleted(await broker.completedOrders(), id: postCloseMoc.id, status: .filled))

        // SPX index quote outside `.regular` (After-hours 4:02 PM ET) stays frozen across ticks:
        let spxAfter1 = try #require(await broker.quote(for: spx))
        await broker.stepTick()
        let spxAfter2 = try #require(await broker.quote(for: spx))
        #expect(spxAfter1.last == spxAfter2.last)
        #expect(spxAfter1.bid == nil && spxAfter1.ask == nil)

        // After 4:15 PM ET (`4:16 PM`), SPY 4:15 PM ETF option DAY order expires:
        clock.setNow(fri.easternDate(hour: 16, minute: 16))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: spyOptDay.id, outcome: .expired))

        // Saturday closed market (`Sat Dec 12 2026 12:00 PM ET`): stock quote has nil bid/ask, 0 sizes, and emits zero trade prints:
        let satDec12 = TradeDate(year: 2026, month: 12, day: 12)
        clock.setNow(satDec12.easternDate(hour: 12, minute: 0))
        // A stock that is not traded around the clock is closed; NVDA is quoted, with a wide market.
        let pld = try #require(CanonicalMarket.contract(for: "PLD"))
        let satQuote = try #require(await broker.quote(for: pld))
        #expect(satQuote.bid == nil && satQuote.ask == nil && satQuote.bidSize == 0 && satQuote.askSize == 0)
        await tap.clear()
        await broker.stepTick()
        let satEvents = await tap.snapshot()
        #expect(!satEvents.contains { if case .tradePrint(let id, _) = $0 { return id == pld.id } else { return false } })
        let weekendQuote = try #require(await broker.quote(for: nvda))
        #expect(try #require(weekendQuote.ask) - #require(weekendQuote.bid) > 0.2)

        // A Sunday evening, the end of the weekend (`Sun Dec 13 2026 6:30 PM ET` -> `9:01 PM ET`): an unmarketable order on EARLY cancels at 9:00 PM ET:
        let sunDec13 = TradeDate(year: 2026, month: 12, day: 13)
        clock.setNow(sunDec13.easternDate(hour: 18, minute: 30))
        let sunEarly = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 120.00, tradingHours: .earlyVenueOnly)
        )
        await broker.stepTick()
        #expect(hasOpen(await broker.openOrders(), id: sunEarly.id))
        clock.setNow(sunDec13.easternDate(hour: 21, minute: 1))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: sunEarly.id, status: .cancelled))

        // Overnight trade-date `goodAfterTime` & multi-day `.time` condition (`Sun Dec 13 9:30 PM ET` = Monday Dec 14 trade date):
        clock.setNow(sunDec13.easternDate(hour: 21, minute: 30))
        let gatMorning = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                quantity: 10,
                limitPrice: 250.00,
                tif: .gtc,
                goodAfterTime: "09:35:00",
                tradingHours: .extended
            )
        )
        #expect(gatMorning.status == .preSubmitted)
        #expect(gatMorning.whyHeld == "goodAfterTime")

        let tueTimeCond = try await broker.placeOrder(
            BrokerOrderRequest(
                contract: nvda,
                side: .buy,
                orderType: "LMT",
                quantity: 10,
                limitPrice: 250.00,
                tif: .gtc,
                tradingHours: .extended,
                conditions: [OrderConditionSpec(kind: .time, operator: .above, timeString: "20261215 10:00:00 US/Eastern")]
            )
        )
        await broker.stepTick()
        // At 9:30 PM Sunday evening, neither Monday 9:35 AM `goodAfterTime` nor Tuesday Dec 15 10:00 AM condition may fire:
        #expect(hasOpen(await broker.openOrders(), id: gatMorning.id, whyHeld: "goodAfterTime"))
        #expect(hasOpen(await broker.openOrders(), id: tueTimeCond.id))

        // Monday Dec 14 opening auction (`9:28 AM` -> `9:30 AM`): 700-share MOO fills in one print, unmarketable LOO cancels after open:
        let monDec14 = TradeDate(year: 2026, month: 12, day: 14)
        clock.setNow(monDec14.easternDate(hour: 9, minute: 28))
        let largeMoo = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 700, tif: .opg)
        )
        let lowLoo = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 100.00, tif: .opg)
        )
        let gtdMon = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 120.00, tif: .gtd, goodTillDate: "20261214")
        )

        clock.setNow(monDec14.easternDate(hour: 9, minute: 30, second: 3))
        await broker.stepTick()
        let mooExecs = (await broker.executions()).filter { $0.orderId == largeMoo.orderId }
        #expect(mooExecs.count == 1)
        #expect(mooExecs.first?.quantity == 700)

        // Advance past opening auction window (`9:31:15 AM`): unfilled LOO cancels, still before 9:35 AM `goodAfterTime`:
        clock.setNow(monDec14.easternDate(hour: 9, minute: 31, second: 15))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: lowLoo.id, status: .cancelled))
        #expect(hasOpen(await broker.openOrders(), id: gatMorning.id))

        // At 9:36 AM Monday: `gatMorning` ("09:35:00") releases and fills, while Tuesday Dec 15 `.time` condition still waits!
        clock.setNow(monDec14.easternDate(hour: 9, minute: 36))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: gatMorning.id, status: .filled))
        #expect(hasOpen(await broker.openOrders(), id: tueTimeCond.id))

        // Placing a new MOO at 11:00 AM Monday waits for Tuesday's 9:30 AM opening auction instead of filling mid-day:
        clock.setNow(monDec14.easternDate(hour: 11, minute: 0))
        let midDayMoo = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 10, tif: .opg)
        )
        await broker.stepTick()
        #expect(hasOpen(await broker.openOrders(), id: midDayMoo.id))

        // After Monday 4:00 PM regular close (`4:05 PM`), Regular `GTD` (`20261214`) expires; on Tuesday Dec 15 10:01 AM, `tueTimeCond` fills:
        clock.setNow(monDec14.easternDate(hour: 16, minute: 5))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: gtdMon.id, outcome: .expired))

        let tueDec15 = TradeDate(year: 2026, month: 12, day: 15)
        clock.setNow(tueDec15.easternDate(hour: 10, minute: 1))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: tueTimeCond.id, status: .filled))

        // Half-day `Thu Dec 24 2026` (1:00 PM regular close, 5:00 PM after-hours close) & Christmas `Fri Dec 25 2026`:
        let thuDec24 = TradeDate(year: 2026, month: 12, day: 24)
        clock.setNow(thuDec24.easternDate(hour: 12, minute: 45))
        let halfDayReg = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 120.00, tif: .day, tradingHours: .regular)
        )
        let halfDayExt = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 120.00, tif: .day, tradingHours: .extended)
        )
        clock.setNow(thuDec24.easternDate(hour: 13, minute: 5))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: halfDayReg.id, outcome: .expired))
        #expect(hasOpen(await broker.openOrders(), id: halfDayExt.id))

        clock.setNow(thuDec24.easternDate(hour: 17, minute: 5))
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: halfDayExt.id, outcome: .expired))
        let halfDayClosedQuote = try #require(await broker.quote(for: nvda))
        #expect(halfDayClosedQuote.bid == nil && halfDayClosedQuote.ask == nil)

        let friDec25 = TradeDate(year: 2026, month: 12, day: 25)
        clock.setNow(friDec25.easternDate(hour: 12, minute: 0))
        let xmasQuote = try #require(await broker.quote(for: nvda))
        #expect(xmasQuote.bid == nil && xmasQuote.ask == nil && xmasQuote.bidSize == 0)

        // Resetting to canonical moment after jumping forward to Dec 25 restarts automatic TestClock ticker cleanly:
        clock.setNow(TestClock.canonicalNow)
        await broker.resetToCanonicalMoment()
        #expect((await broker.simulationState()).tick == 0)
        clock.advance(seconds: 1.5)
        #expect((await broker.simulationState()).tick == 1)

        await tap.stop()
        await broker.disconnect()
    }

    // MARK: - 14. T25 Closed-Position Day P&L, Net-Credit BAG Combos, and Option Exercise / Lapse Ledger

    @Test("T25 Closing a position preserves its today dayPnL, net-credit BAG combos enforce true credit sign, and option exercise/lapse conserves dayPnL and stock margin")
    func closedPositionDayPnLConservationNetCreditCombosAndOptionExerciseMarginLedger() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        await broker.setHoldPrices(true)

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let amzn = try #require(CanonicalMarket.contract(for: "AMZN"))

        // 1. Closing canonical 600 NVDA shares (+$3,295.00 dayPnL) preserves its today P&L in AccountFigures.dayPnL (`core.js:716,735`):
        let nvdaPos0 = try #require((await broker.positions()).first(where: { $0.contract.symbol == "NVDA" }))
        #expect(nvdaPos0.quantity == 600)
        #expect(nvdaPos0.dayPnL == 3_295.00)

        let closeNvda = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .sell, orderType: "MKT", quantity: 600, closesPosition: true)
        )
        // 600 shares (>= 500) fills 30% (180 sh) on tick 1 and 70% (420 sh) on tick 2:
        await broker.stepTicks(2)
        let closeExecs = (await broker.executions()).filter { $0.orderId == closeNvda.orderId }
        #expect(closeExecs.reduce(0) { $0 + $1.quantity } == 600)
        #expect(!(await broker.positions()).contains(where: { $0.contract.symbol == "NVDA" }))

        let nvdaQuoteAtClose = try #require(await broker.quote(for: nvda))
        let acctAfterClose = await broker.accountFigures()
        // At tick 2, closed NVDA keeps its frozen today P&L (3295.00 + gross fill delta vs 184.35) instead of dropping ~$3,295 to zero:
        let nvdaRealizedToday = KDMath.r2(
            3_295.00 + closeExecs.reduce(0.0) { $0 + Double($1.quantity) * ($1.price - 184.35) }
        )
        let remainingOpenDayPnL = KDMath.r2((await broker.positions()).reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) })
        #expect(nvdaQuoteAtClose.last != nil)
        #expect(abs(acctAfterClose.dayPnL - KDMath.r2(remainingOpenDayPnL + nvdaRealizedToday)) <= 0.02)

        // Intraday round-trip on AMZN (+100 bought then closed after +$3.00 price move) keeps its realized gain in dayPnL:
        let buyAmzn = try await broker.placeOrder(BrokerOrderRequest(contract: amzn, side: .buy, orderType: "MKT", quantity: 100))
        await broker.stepTick()
        let buyAmznExec = try #require((await broker.executions()).first(where: { $0.orderId == buyAmzn.orderId }))
        let bumpedAmzn = KDMath.r2(buyAmznExec.price + 3.00)
        await broker.setPriceOverride(bumpedAmzn, for: amzn)
        let sellAmzn = try await broker.placeOrder(BrokerOrderRequest(contract: amzn, side: .sell, orderType: "MKT", quantity: 100))
        await broker.stepTick()
        let sellAmznExec = try #require((await broker.executions()).first(where: { $0.orderId == sellAmzn.orderId }))
        let amznRealizedToday = KDMath.r2(Double(100) * (sellAmznExec.price - buyAmznExec.price))
        #expect(amznRealizedToday > 250.00)
        let openDayPnLAfterAmzn = KDMath.r2((await broker.positions()).reduce(0.0) { $0 + ($1.dayPnL ?? 0.0) })
        let acctAfterAmznClose = await broker.accountFigures()
        #expect(abs(acctAfterAmznClose.dayPnL - KDMath.r2(openDayPnLAfterAmzn + nvdaRealizedToday + amznRealizedToday)) <= 0.02)

        // 2. Net-credit BAG combo sign check (`ORDER-TYPES.md` §4, `ORDER-WINDOW-TYPES.md` §7):
        let c185 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        let c195 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 195.0, right: .call)

        // `BUY 185C + SELL 195C` has positive net debit (`185C` > `195C`), so a `SELL` order demanding `$1.00` credit must NOT fill:
        let debitLegs = [
            try ComboOrderLeg(conId: c185.conId ?? 910_185, ratio: 1, side: .buy, contract: c185),
            try ComboOrderLeg(conId: c195.conId ?? 910_195, ratio: 1, side: .sell, contract: c195)
        ]
        let unmarketableCreditSell = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: debitLegs, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 1.00)
        )
        await broker.stepTick()
        #expect((await broker.openOrders()).contains(where: { $0.id == unmarketableCreditSell.id }))

        // `SELL 185C + BUY 195C` offers a true net credit, so both `SELL` @ `1.00` credit and `BUY` @ `-1.00` credit fill:
        let creditLegs = [
            try ComboOrderLeg(conId: c185.conId ?? 910_185, ratio: 1, side: .sell, contract: c185),
            try ComboOrderLeg(conId: c195.conId ?? 910_195, ratio: 1, side: .buy, contract: c195)
        ]
        let marketableCreditSell = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: creditLegs, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 1.00)
        )
        let negativeLimitCreditBuy = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: creditLegs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: -1.00)
        )
        await broker.stepTick()
        #expect(hasCompleted(await broker.completedOrders(), id: marketableCreditSell.id, status: .filled))
        #expect(hasCompleted(await broker.completedOrders(), id: negativeLimitCreditBuy.id, status: .filled))

        // 3. Option exercise & lapse ledger (`ΔNetLiq == ΔDayPnL`, stock margin deltas, and opposite-position realizedPnL):
        await broker.resetToCanonicalMoment()
        await broker.setHoldPrices(true)

        let aaplCall = try CanonicalMarket.optionContract(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call)
        let nvdaPut = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 190.0, right: .put)
        let amznQuote = try #require(await broker.quote(for: amzn))
        let amznStrike = Double(Int(((amznQuote.last ?? 210.0) / 5.0).rounded()) * 5)
        let amznPut = try CanonicalMarket.optionContract(underlying: "AMZN", expiry: "20261218", strike: amznStrike, right: .put)

        _ = try await broker.placeOrder(BrokerOrderRequest(contract: aaplCall, side: .buy, orderType: "MKT", quantity: 2))
        _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvdaPut, side: .buy, orderType: "MKT", quantity: 1))
        _ = try await broker.placeOrder(BrokerOrderRequest(contract: amznPut, side: .buy, orderType: "MKT", quantity: 1))
        await broker.stepTick()

        // Exercise 1 AAPL Call -> adds +100 AAPL shares (canonical 300 -> 400), increases margin, and conserves ΔNetLiq == ΔDayPnL:
        let preAaplQty = (await broker.positions()).first(where: { $0.contract.symbol == "AAPL" })?.quantity ?? 0
        let preCallEx = await broker.accountFigures()
        try await broker.exerciseOption(OptionExerciseRequest(contract: aaplCall, action: .exercise, quantity: 1))
        let postCallEx = await broker.accountFigures()
        #expect((await broker.positions()).first(where: { $0.contract.symbol == "AAPL" })?.quantity == preAaplQty + 100)
        #expect(postCallEx.initialMargin > preCallEx.initialMargin)
        #expect(abs((postCallEx.netLiquidation - preCallEx.netLiquidation) - (postCallEx.dayPnL - preCallEx.dayPnL)) <= 0.05)

        // Lapse the remaining 1 AAPL Call -> expires worthless, conserves ΔNetLiq == ΔDayPnL:
        let preLapse = await broker.accountFigures()
        try await broker.exerciseOption(OptionExerciseRequest(contract: aaplCall, action: .lapse, quantity: 1))
        let postLapse = await broker.accountFigures()
        #expect(!(await broker.positions()).contains(where: { $0.contract == aaplCall }))
        #expect(abs((postLapse.netLiquidation - preLapse.netLiquidation) - (postLapse.dayPnL - preLapse.dayPnL)) <= 0.05)

        // Exercise 1 NVDA Put against held +600 NVDA shares -> reduces NVDA to +500 shares, records realizedPnL, and conserves ΔNetLiq == ΔDayPnL:
        let prePutCloseEx = await broker.accountFigures()
        try await broker.exerciseOption(OptionExerciseRequest(contract: nvdaPut, action: .exercise, quantity: 1))
        let postPutCloseEx = await broker.accountFigures()
        #expect((await broker.positions()).first(where: { $0.contract.symbol == "NVDA" })?.quantity == 500)
        #expect(postPutCloseEx.realizedPnL != prePutCloseEx.realizedPnL)
        #expect(abs((postPutCloseEx.netLiquidation - prePutCloseEx.netLiquidation) - (postPutCloseEx.dayPnL - prePutCloseEx.dayPnL)) <= 0.05)

        // Exercise 1 AMZN Put with 0 held AMZN shares -> opens -100 short AMZN shares with increased short-stock margin:
        #expect(!(await broker.positions()).contains(where: { $0.contract == amzn }))
        let preShortPutEx = await broker.accountFigures()
        try await broker.exerciseOption(OptionExerciseRequest(contract: amznPut, action: .exercise, quantity: 1))
        let postShortPutEx = await broker.accountFigures()
        #expect((await broker.positions()).first(where: { $0.contract == amzn })?.quantity == -100)
        #expect(postShortPutEx.initialMargin > preShortPutEx.initialMargin)
        #expect(postShortPutEx.maintenanceMargin > preShortPutEx.maintenanceMargin)
        #expect(abs((postShortPutEx.netLiquidation - preShortPutEx.netLiquidation) - (postShortPutEx.dayPnL - preShortPutEx.dayPnL)) <= 0.05)

        await broker.disconnect()
    }

    // MARK: - 15. T25 Shared Market-Data Line Eviction, Competing Session 10197, and T21 Stream Hygiene

    @Test("T25 Subscribing a quote at full live-bar capacity evicts the oldest live-bar stream, setCompetingSessionPaused toggles 10197, and off-session/EOD streams stay clean")
    func sharedMarketDataLineEvictionCompetingSession10197AndT21StreamHygiene() async throws {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        let msft = try #require(CanonicalMarket.contract(for: "MSFT"))
        let amd = try #require(CanonicalMarket.contract(for: "AMD"))

        // 1. Direct tracker 3-line budget check: quotes evict oldest live-bar stream rather than self-evicting the newly subscribed quote:
        var tracker = SimulatedSubscriptionTracker(marketDataLinesLimit: 3)
        _ = tracker.registerLiveBars(contract: nvda, interval: .minute5, extendedHours: false)
        _ = tracker.registerLiveBars(contract: aapl, interval: .minute5, extendedHours: false)
        _ = tracker.registerLiveBars(contract: msft, interval: .minute5, extendedHours: false)
        #expect(tracker.liveBarSubscriptions.count == 3)
        let activeQuotes = tracker.subscribeQuotes([amd])
        #expect(activeQuotes == [amd])
        #expect(tracker.quoteContracts == [amd])
        #expect(tracker.liveBarSubscriptions.map(\.contract) == [aapl, msft])

        // 2. End-to-end SimulatedBroker check across its full 100-line shared market-data budget + competing-session `10197` pause/resume:
        let fri = CanonicalMarket.canonicalTradeDate
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()

        // Unsupported option EOD `bars(..., interval: .day1, keepUpToDate: true)` returns `[]` without leaking a live-bar budget line:
        let stdOpt = try CanonicalMarket.optionContract(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call)
        let optDaily = try await broker.bars(
            contract: stdOpt,
            interval: .day1,
            query: .latest(count: 10),
            extendedHours: false,
            keepUpToDate: true
        )
        #expect(optDaily.isEmpty)
        #expect((await broker.gatewayInfo()).budget.liveBarStreamsUsed == 0)
        #expect((await broker.gatewayInfo()).budget.marketDataLinesUsed == 0)

        // Option `volumeProfile` uses `BarGenerator.volumeProfile(contract:regularHoursOnly:)` (option's own < $30 prices, not TSLA's > $300 stock prices):
        let putProfile = try await broker.volumeProfile(contract: CanonicalMarket.heldTSLAPutContract, regularHoursOnly: true)
        #expect(putProfile.count == 24)
        #expect(putProfile.allSatisfy { $0.price > 0 && $0.price < 30.0 })
        #expect(putProfile == BarGenerator.volumeProfile(contract: CanonicalMarket.heldTSLAPutContract, regularHoursOnly: true))

        // `setPriceOverride` and `clearPriceOverrides` sync `events()` initial snapshots immediately for late subscribers:
        await broker.setPriceOverride(200.00, for: nvda)
        var overrideSnapshotPos: [Position] = []
        for await ev in broker.events() {
            if case .positionsUpdated(_, let pos) = ev {
                overrideSnapshotPos = pos
                break
            }
        }
        #expect(overrideSnapshotPos.first(where: { $0.id == "NVDA" })?.marketPrice == 200.00)
        await broker.clearPriceOverrides()
        var clearedSnapshotPos: [Position] = []
        for await ev in broker.events() {
            if case .positionsUpdated(_, let pos) = ev {
                clearedSnapshotPos = pos
                break
            }
        }
        #expect(clearedSnapshotPos.first(where: { $0.id == "NVDA" })?.marketPrice == 184.35)

        // Fill all 100 shared market-data lines with `keepUpToDate: true` live-bar streams (25 contracts x 4 intervals):
        let barContracts = CanonicalMarket.dataKitStockAndETFSymbols.prefix(25).compactMap { CanonicalMarket.contract(for: $0) }
        #expect(barContracts.count == 25)
        for interval in [BarInterval.minute1, .minute5, .minute15, .hour1] {
            for c in barContracts {
                _ = try await broker.bars(contract: c, interval: interval, query: .latest(count: 5), extendedHours: false, keepUpToDate: true)
            }
        }

        let fullBarBudget = (await broker.gatewayInfo()).budget
        #expect(fullBarBudget.marketDataLinesUsed == 100)
        #expect(fullBarBudget.liveBarStreamsUsed == 100)

        // Subscribe a live quote on AMD: quotes take priority over live bars, evicting oldest live-bar stream (`NVDA` 1m) rather than self-evicting `AMD`:
        await broker.subscribeQuotes([amd])
        let afterQuoteBudget = (await broker.gatewayInfo()).budget
        #expect(afterQuoteBudget.marketDataLinesUsed == 100)
        #expect(afterQuoteBudget.liveBarStreamsUsed == 99)

        await tap.clear()
        await broker.stepTick()
        let tickEvents = await tap.snapshot()
        #expect(tickEvents.contains { if case .quoteUpdated(let cid, _) = $0 { return cid == amd.id } else { return false } })
        #expect(!tickEvents.contains { if case .liveBarUpdated(let c, let iv, _, _) = $0 { return c.id == nvda.id && iv == .minute1 } else { return false } })
        #expect(tickEvents.contains { if case .liveBarUpdated(let c, let iv, _, _) = $0 { return c.id == msft.id && iv == .hour1 } else { return false } })

        // Pause market data via competing live/mobile session (`10197`):
        await tap.clear()
        await broker.setCompetingSessionPaused(true)
        let pausedInfo = await broker.gatewayInfo()
        #expect(pausedInfo.budget.isPausedByCompetingSession)
        #expect(pausedInfo.usEquitiesPermission == .competingSessionPaused)
        #expect(pausedInfo.usOptionsPermission == .competingSessionPaused)
        let pauseEvents = await tap.snapshot()
        #expect(pauseEvents.contains { if case .brokerNotice(let code, _, _) = $0 { return code == 10_197 } else { return false } })

        await tap.clear()
        await broker.subscribeDepth(amd, rows: 5)
        await broker.subscribeTimeAndSales(amd)
        await broker.stepTick()
        let quietDuringPause = await tap.snapshot()
        #expect(!quietDuringPause.contains { if case .quoteUpdated = $0 { return true } else { return false } })
        #expect(!quietDuringPause.contains { if case .depthUpdated = $0 { return true } else { return false } })
        #expect(!quietDuringPause.contains { if case .tradePrint = $0 { return true } else { return false } })
        #expect(!quietDuringPause.contains { if case .liveBarUpdated = $0 { return true } else { return false } })

        // Resume from competing session pause -> permissions restore and ticks stream again:
        await broker.setCompetingSessionPaused(false)
        let resumedInfo = await broker.gatewayInfo()
        #expect(!resumedInfo.budget.isPausedByCompetingSession)
        #expect(resumedInfo.usEquitiesPermission == .streaming)
        #expect(resumedInfo.usOptionsPermission == .streaming)

        await tap.clear()
        await broker.stepTick()
        let resumedEvents = await tap.snapshot()
        #expect(resumedEvents.contains { if case .quoteUpdated(let cid, _) = $0 { return cid == amd.id } else { return false } })

        // Off-session stream hygiene: at 8:00 AM ET (pre-market), stock `extendedHours: false` live bars stay quiet while `extendedHours: true` emits;
        // at 4:05 PM ET, SPY option (`9:30 AM–4:15 PM` regular session) tags trade prints `"regular"`, not `"after"`.
        await broker.resetToCanonicalMoment()
        clock.setNow(fri.easternDate(hour: 8, minute: 0))
        _ = try await broker.bars(contract: nvda, interval: .minute5, query: .latest(count: 4), extendedHours: false, keepUpToDate: true)
        _ = try await broker.bars(contract: nvda, interval: .minute5, query: .latest(count: 4), extendedHours: true, keepUpToDate: true)
        await tap.clear()
        await broker.stepTick()
        let preEvents = await tap.snapshot()
        #expect(!preEvents.contains {
            if case .liveBarUpdated(let c, .minute5, false, _) = $0 { return c.id == nvda.id }
            return false
        })
        #expect(preEvents.contains {
            if case .liveBarUpdated(let c, .minute5, true, _) = $0 { return c.id == nvda.id }
            return false
        })

        let spyCall = try CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: 615.0, right: .call)
        clock.setNow(fri.easternDate(hour: 16, minute: 5))
        await broker.subscribeTimeAndSales(spyCall)
        await tap.clear()
        await broker.stepTick()
        let spy405Print = (await tap.snapshot()).compactMap { ev -> TradePrint? in
            if case .tradePrint(let cid, let p) = ev, cid == spyCall.id { return p }
            return nil
        }.first
        #expect(spy405Print?.session == SessionKind.regular.rawValue)

        // Option Time & Sales forwards `at: timestamp` to `ChainAndBookGenerator.timeAndSales`, following the broker's clock even when `currentTick >= 6_000`:
        await broker.stepTicks(6_000)
        clock.setNow(fri.easternDate(hour: 10, minute: 0))
        await tap.clear()
        await broker.subscribeTimeAndSales(stdOpt)
        let aapl1000Print = (await tap.snapshot()).compactMap { ev -> TradePrint? in
            if case .tradePrint(let cid, let p) = ev, cid == stdOpt.id { return p }
            return nil
        }.first
        #expect(aapl1000Print?.session == SessionKind.regular.rawValue)
        #expect(aapl1000Print?.timestamp == fri.easternDate(hour: 10, minute: 0))

        // Explicit `disconnect()` publishes `.gatewayInfoUpdated` with broken farms to active subscribers:
        await tap.clear()
        await broker.disconnect()
        let disconnectEvents = await tap.snapshot()
        let disconnectGw = disconnectEvents.compactMap { ev -> GatewayInfoSnapshot? in
            if case .gatewayInfoUpdated(let gw) = ev { return gw }
            return nil
        }.last
        #expect(disconnectGw?.farms.allSatisfy { $0.connectivity == .broken } == true)

        await tap.stop()
    }

    // MARK: - 16. T25 Combination & Covered-Call Buying Power Preview (`StrategySummary.buyingPower`)

    @Test("T25 previewOrder uses StrategySummary.buyingPower for Iron Condor, Bull Call Spread, Covered Call with and without held shares, and 0 for closing a held spread")
    func combinationAndOptionPreviewUsesDomainStrategyBuyingPower() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        await broker.setHoldPrices(true)

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let amzn = try #require(CanonicalMarket.contract(for: "AMZN"))

        // 1. Iron Condor on NVDA ($5-wide wings = $500 width, 1.13 credit -> 387.00 buying power, NOT 7,374.00) for SELL and signed BUY alike:
        let p175 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 175.0, right: .put)
        let p180 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 180.0, right: .put)
        let c190 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 190.0, right: .call)
        let c195 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 195.0, right: .call)
        let condorLegs = [
            try ComboOrderLeg(conId: p175.conId ?? 910_175, ratio: 1, side: .buy, contract: p175),
            try ComboOrderLeg(conId: p180.conId ?? 910_180, ratio: 1, side: .sell, contract: p180),
            try ComboOrderLeg(conId: c190.conId ?? 910_190, ratio: 1, side: .sell, contract: c190),
            try ComboOrderLeg(conId: c195.conId ?? 910_195, ratio: 1, side: .buy, contract: c195)
        ]
        let condorSellPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: condorLegs, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 1.13)
        )
        #expect(condorSellPreview.initMarginChange == 387.00)
        #expect(condorSellPreview.maintMarginChange == KDMath.r2(387.00 * 0.8))

        let condorBuyNegativeLimitPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: condorLegs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: -1.13)
        )
        #expect(condorBuyNegativeLimitPreview.initMarginChange == 387.00)

        // 2. Bull Call Spread (`BUY 185C + SELL 195C`, 2 spreads @ 3.80 debit = 760.00 buying power):
        let c185 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        let bullCallLegs = [
            try ComboOrderLeg(conId: c185.conId ?? 910_185, ratio: 1, side: .buy, contract: c185),
            try ComboOrderLeg(conId: c195.conId ?? 910_195, ratio: 1, side: .sell, contract: c195)
        ]
        let bullCallPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: bullCallLegs, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 3.80)
        )
        #expect(bullCallPreview.initMarginChange == 760.00)

        // 3. Covered Call WITH held shares (canonical account holds +600 NVDA shares):
        //    Both single-leg `SELL 6 NVDA 195C @ 2.15` (as `StrategyBuilderViewModel` sends for Covered Call on held shares)
        //    and a 2-leg collar `[BUY 175P, SELL 195C]` @ 0.75 credit count the held NVDA shares -> `0.0` new buying power:
        let coveredSingleLegPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: c195, side: .sell, orderType: "LMT", quantity: 6, limitPrice: 2.15)
        )
        #expect(coveredSingleLegPreview.initMarginChange == 0.0)

        let collarWithHeldSharesLegs = [
            try ComboOrderLeg(conId: p175.conId ?? 910_175, ratio: 1, side: .buy, contract: p175),
            try ComboOrderLeg(conId: c195.conId ?? 910_195, ratio: 1, side: .sell, contract: c195)
        ]
        let collarPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: collarWithHeldSharesLegs, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 0.75)
        )
        #expect(collarPreview.initMarginChange == 0.0)

        // 4. Covered Call WITHOUT held shares (canonical account holds 0 AMZN shares):
        //    (a) Buy-Write combination (`BUY 100 AMZN stock + SELL 1 AMZN 220C` @ 205.50 net debit) -> 20,550.00 buying power;
        //    (b) Naked short call without shares (`SELL 1 AMZN 220C` @ 4.50) -> full naked-call buying power (`20 * spot + 450`):
        let amznSpot = try #require(await broker.quote(for: amzn)).last ?? 210.0
        let amzn220Call = try CanonicalMarket.optionContract(underlying: "AMZN", expiry: "20261218", strike: 220.0, right: .call)
        let buyWriteLegs = [
            try ComboOrderLeg(conId: amzn.conId ?? 3_691_937, ratio: 100, side: .buy, contract: amzn),
            try ComboOrderLeg(conId: amzn220Call.conId ?? 920_220, ratio: 1, side: .sell, contract: amzn220Call)
        ]
        let buyWritePreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: amzn, comboLegs: buyWriteLegs, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 205.50)
        )
        #expect(buyWritePreview.initMarginChange == 20_550.00)

        let nakedCallPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: amzn220Call, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 4.50)
        )
        #expect(nakedCallPreview.initMarginChange == KDMath.r2(20.0 * amznSpot + 450.0))

        // 5. Closing a held spread needs no margin of its own and sets free what its opening booked (O13):
        _ = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: bullCallLegs, side: .buy, orderType: "MKT", quantity: 2)
        )
        _ = try await broker.placeOrder(
            BrokerOrderRequest(contract: nvda, comboLegs: condorLegs, side: .sell, orderType: "MKT", quantity: 1)
        )
        await broker.stepTick()
        let heldAfterSpreadOpen = await broker.positions()
        #expect(heldAfterSpreadOpen.first(where: { $0.contract == c185 })?.quantity == 2)
        #expect(heldAfterSpreadOpen.first(where: { $0.contract == c195 })?.quantity == -1) // -2 from bull call + 1 from condor

        // Place another clean bull call spread on AAPL so both legs are pure held positions, then preview closing it:
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        let aapl220C = try CanonicalMarket.optionContract(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call)
        let aapl230C = try CanonicalMarket.optionContract(underlying: "AAPL", expiry: "20261218", strike: 230.0, right: .call)
        let openAaplSpreadLegs = [
            try ComboOrderLeg(conId: aapl220C.conId ?? 930_220, ratio: 1, side: .buy, contract: aapl220C),
            try ComboOrderLeg(conId: aapl230C.conId ?? 930_230, ratio: 1, side: .sell, contract: aapl230C)
        ]
        let marginBeforeOpening = await broker.accountFigures().initialMargin
        _ = try await broker.placeOrder(
            BrokerOrderRequest(contract: aapl, comboLegs: openAaplSpreadLegs, side: .buy, orderType: "MKT", quantity: 2)
        )
        await broker.stepTick()
        let bookedMargin = await broker.accountFigures().initialMargin - marginBeforeOpening
        #expect(bookedMargin > 0)
        let posWithAaplSpread = await broker.positions()
        #expect(posWithAaplSpread.first(where: { $0.contract == aapl220C })?.quantity == 2)
        #expect(posWithAaplSpread.first(where: { $0.contract == aapl230C })?.quantity == -2)

        let closeAaplSpreadLegs = [
            try ComboOrderLeg(conId: aapl220C.conId ?? 930_220, ratio: 1, side: .sell, contract: aapl220C),
            try ComboOrderLeg(conId: aapl230C.conId ?? 930_230, ratio: 1, side: .buy, contract: aapl230C)
        ]
        let closeSpreadPreview = try await broker.previewOrder(
            BrokerOrderRequest(contract: aapl, comboLegs: closeAaplSpreadLegs, side: .sell, orderType: "LMT", quantity: 2, limitPrice: 4.20)
        )
        #expect(abs((closeSpreadPreview.initMarginChange ?? 0) + bookedMargin) < 0.02)
        #expect(abs((closeSpreadPreview.maintMarginChange ?? 0) + bookedMargin * 0.8) < 0.02)

        await broker.disconnect()
    }

    @Test("The first answer to time and sales brings the last 30 prints, the oldest first; asking again repeats none")
    func timeAndSalesStartsWithTheLastPrints() async throws {
        let broker = SimulatedBroker(clock: TestClock())
        let tap = BrokerEventTap(broker: broker)
        try await broker.connect()
        let nvda = try Contract.stock("NVDA")
        await tap.clear()

        await broker.subscribeTimeAndSales(nvda)
        func prints() async -> [TradePrint] {
            await tap.snapshot().compactMap { if case .tradePrint(let id, let print) = $0, id == nvda.id { print } else { nil } }
        }
        let first = await prints()
        #expect(first.count == 30)
        #expect(first.map(\.timestamp) == first.map(\.timestamp).sorted())

        await tap.clear()
        await broker.unsubscribeTimeAndSales(nvda)
        await broker.subscribeTimeAndSales(nvda)
        #expect(await prints().count == 1)
        await broker.disconnect()
    }
}

// MARK: - A32: the account moves as the preview said

@Suite("KeelSimulate A32: preview and account name the same margin and commission")
struct PreviewAndAccountTests {
    /// Previews an order, lets it fill and tells what the preview said and what the account did.
    private func outcome(
        _ request: BrokerOrderRequest, in broker: SimulatedBroker
    ) async throws -> (said: Double, commission: Double, margin: Double, paid: Double) {
        let preview = try await broker.previewOrder(request)
        let before = await broker.accountFigures()
        let known = Set(await broker.executions().map(\.id))
        let order = try await broker.placeOrder(request)
        for _ in 0..<6 where !(await broker.completedOrders().contains { $0.id == order.id }) { await broker.stepTick() }
        let after = await broker.accountFigures()
        let fills = await broker.executions().filter { !known.contains($0.id) }
        #expect(!fills.isEmpty)
        return (
            try #require(preview.initMarginChange), try #require(preview.commissionMin),
            after.initialMargin - before.initialMargin, fills.reduce(0) { $0 + ($1.commission ?? 0) }
        )
    }

    private func connected() async throws -> SimulatedBroker {
        let broker = SimulatedBroker(clock: TestClock(now: TestClock.canonicalNow))
        try await broker.connect()
        await broker.setHoldPrices(true)
        return broker
    }

    private func leg(_ strike: Double, _ right: OptionRight, _ side: OrderSide) throws -> ComboOrderLeg {
        let contract = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: strike, right: right)
        return try ComboOrderLeg(conId: contract.conId ?? 1, ratio: 1, side: side, contract: contract)
    }

    @Test("O13: an iron condor raises the margin by what its review said, and closing it gives that back")
    func condor() async throws {
        let broker = try await connected()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let legs = [try leg(175, .put, .buy), try leg(180, .put, .sell), try leg(190, .call, .sell), try leg(195, .call, .buy)]
        let begin = await broker.accountFigures()
        let opened = try await outcome(
            BrokerOrderRequest(contract: nvda, comboLegs: legs, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 3.00), in: broker
        )
        // Five dollars between the strikes, less the credit.
        #expect(opened.said == 200)
        #expect(abs(opened.margin - opened.said) < 0.05)
        #expect(abs(opened.commission - 2.60) < 0.001 && abs(opened.paid - 2.60) < 0.001)

        let back = try legs.map { try ComboOrderLeg(conId: $0.conId, ratio: 1, side: $0.side.opposite, contract: $0.contract) }
        let closed = try await outcome(
            BrokerOrderRequest(contract: nvda, comboLegs: back, side: .buy, orderType: "MKT", quantity: 1), in: broker
        )
        #expect(abs(closed.margin - closed.said) < 0.05 && closed.said < 0)
        #expect(abs(await broker.accountFigures().initialMargin - begin.initialMargin) < 0.05)
    }

    @Test("O20: a single option costs in the account what footer and preview said")
    func singleOption() async throws {
        let broker = try await connected()
        let call = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261211", strike: 190, right: .call)
        for quantity in [1, 3] {
            let result = try await outcome(
                BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: quantity), in: broker
            )
            let expected = TicketCalculator.optionCommission(contracts: quantity).low
            #expect(abs(result.commission - expected) < 0.001 && abs(result.paid - expected) < 0.001)
            #expect(abs(result.margin - result.said) < 60)
        }
    }

    @Test("A84: a sale of shares or of an option pays the fees of a sale, as its preview said; a purchase does not")
    func feesOfASale() async throws {
        let broker = try await connected()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let sold = try await outcome(BrokerOrderRequest(contract: nvda, side: .sell, orderType: "MKT", quantity: 100), in: broker)
        let price = try #require(await broker.executions().first { $0.contract.id == nvda.id && $0.quantity == 100 }?.price)
        #expect(sold.commission > TicketCalculator.stockTieredCommission(shares: 100, price: price) + 0.3)
        #expect(abs(sold.paid - sold.commission) < 0.011)
        let bought = try await outcome(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 100), in: broker)
        #expect(abs(bought.paid - TicketCalculator.stockTieredCommission(shares: 100, price: price)) < 0.011)

        let call = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
        _ = try await outcome(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3), in: broker)
        let closed = try await outcome(BrokerOrderRequest(contract: call, side: .sell, orderType: "MKT", quantity: 3), in: broker)
        #expect(closed.paid > TicketCalculator.optionCommission(contracts: 3).low + 0.05 && abs(closed.paid - closed.commission) < 0.011)
    }

    @Test("O13: calls sold on shares need no margin until the shares run out")
    func coveredCalls() async throws {
        let broker = try await connected()
        let call = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 195, right: .call)
        let covered = try await outcome(BrokerOrderRequest(contract: call, side: .sell, orderType: "MKT", quantity: 6), in: broker)
        #expect(covered.said == 0 && abs(covered.margin) < 0.05)
        // The 600 shares are promised now: the next call stands alone.
        let preview = try await broker.previewOrder(BrokerOrderRequest(contract: call, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 2.15))
        #expect(try #require(preview.initMarginChange) > 3_000)
    }

    @Test("N90: with everything sold no margin is in use, nothing expires, and what was bought and sold today is a day trade")
    func flatAccount() async throws {
        let broker = try await connected()
        let begin = await broker.accountFigures()
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        for side in [OrderSide.buy, .sell] {
            _ = try await outcome(BrokerOrderRequest(contract: nvda, side: side, orderType: "MKT", quantity: 10), in: broker)
        }
        #expect(await broker.accountFigures().dayTradesRemaining == begin.dayTradesRemaining - 1)

        try await broker.cancelAllOrders()
        var margin = await broker.accountFigures().initialMargin
        for position in await broker.positions() {
            _ = try await outcome(BrokerOrderRequest(
                contract: position.contract, side: position.quantity > 0 ? .sell : .buy, orderType: "MKT", quantity: abs(position.quantity.wholeShares)
            ), in: broker)
            let next = await broker.accountFigures().initialMargin
            #expect(next < margin, "\(position.contract.displayLabel)")
            margin = next
        }
        #expect(await broker.positions().isEmpty)
        let flat = await broker.accountFigures()
        #expect(flat.initialMargin == 0 && flat.maintenanceMargin == 0)
        #expect(flat.excessLiquidity == flat.equityWithLoan)
        #expect(flat.lookAhead?.initialMargin == 0 && flat.lookAhead?.maintenanceMargin == 0)
        #expect(flat.postExpiration == nil)
        #expect(flat.buyingPower == KDMath.r2(4 * flat.availableFunds))
    }

    @Test("A49: margin, buying power and day trades of the second account are its own")
    func figuresOfTheSecondAccount() async throws {
        let broker = SimulatedBroker(clock: TestClock(now: TestClock.canonicalNow), heldQuantities: ["AAPL": 10.0371])
        try await broker.connect()
        await broker.setHoldPrices(true)
        let paper = await broker.accountFigures()
        #expect(await broker.positions().first { $0.contract.symbol == "AAPL" }?.quantity == 10.0371)

        let live = CanonicalMarket.liveAccountId
        await #expect(throws: BrokerError.accountNotReachable(live)) { try await broker.showAccount(live) }
        await broker.signIn(to: [CanonicalMarket.accountId, live])
        try await broker.showAccount(live)
        let begin = await broker.accountFigures()
        #expect(begin == CanonicalMarket.otherAccountFigures(of: live))
        #expect(await broker.positions().first { $0.contract.symbol == "AAPL" }?.quantity == 60)
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        let bought = try await outcome(BrokerOrderRequest(accountId: live, contract: nvda, side: .buy, orderType: "MKT", quantity: 10), in: broker)
        #expect(bought.said > 0 && abs(bought.margin - bought.said) < 5)
        _ = try await outcome(BrokerOrderRequest(accountId: live, contract: nvda, side: .sell, orderType: "MKT", quantity: 10), in: broker)
        for position in await broker.positions() {
            _ = try await outcome(BrokerOrderRequest(
                accountId: live, contract: position.contract, side: .sell, orderType: "MKT", quantity: position.quantity.wholeShares
            ), in: broker)
        }
        let flat = await broker.accountFigures()
        #expect(flat.initialMargin == 0 && flat.maintenanceMargin == 0)
        #expect(flat.buyingPower == KDMath.r2(4 * flat.availableFunds))
        #expect(flat.dayTradesRemaining == begin.dayTradesRemaining - 1)

        // Nothing of it reaches the first account.
        try await broker.showAccount(CanonicalMarket.accountId)
        let back = await broker.accountFigures()
        #expect(back.initialMargin == paper.initialMargin && back.buyingPower == paper.buyingPower)
        #expect(back.dayTradesRemaining == paper.dayTradesRemaining)
    }

    @Test("N91: the figures are as of the last regular update, or of the last fill")
    func timeOfTheFigures() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        #expect(await broker.accountFigures().asOfLabel == "1:50 PM")
        #expect(await broker.accountFigures() == CanonicalMarket.accountFigures())
        for _ in 0..<(4 * 60) { clock.advance(seconds: 1) }
        let later = await broker.accountFigures()
        #expect(later.asOfLabel == "1:56 PM")
        #expect(later.asOfMinuteET == 13 * 60 + 56)
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        for _ in 0..<60 { clock.advance(seconds: 1) }
        _ = try await outcome(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "MKT", quantity: 1), in: broker)
        let now = await broker.accountFigures()
        #expect(try #require(now.asOfTimestamp) > (try #require(later.asOfTimestamp)) && now.initialMargin > later.initialMargin)
    }

    @Test("A47 point 7: high and low of a quote follow the prices")
    func highAndLowFollow() async throws {
        let clock = TestClock(now: TestClock.canonicalNow)
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()
        for symbol in ["NVDA", "AAPL", "SPX"] {
            let contract = try #require(CanonicalMarket.contract(for: symbol))
            let start = try #require(await broker.quote(for: contract))
            let (high, low) = (try #require(start.high), try #require(start.low))
            await broker.setPriceOverride(high * 1.02, for: contract)
            await broker.stepTick()
            let top = try #require(await broker.quote(for: contract))
            #expect(try #require(top.high) >= (try #require(top.last)), "\(symbol)")
            await broker.setPriceOverride(low * 0.98, for: contract)
            await broker.stepTick()
            let bottom = try #require(await broker.quote(for: contract))
            #expect(try #require(bottom.low) <= (try #require(bottom.last)), "\(symbol)")
            // The high of before is not forgotten.
            #expect(bottom.high == top.high, "\(symbol)")
        }
    }

    @Test("A47 point 9: IBKR sends no headlines for an index")
    func headlinesOfAnIndex() async throws {
        let broker = try await connected()
        #expect(try await broker.headlines(symbol: "SPX", limit: 5).isEmpty)
        #expect(try await !broker.headlines(symbol: "NVDA", limit: 5).isEmpty)
    }
}
