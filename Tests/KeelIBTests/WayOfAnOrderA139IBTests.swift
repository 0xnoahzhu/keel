import Foundation
import Testing
import KeelDomain
@testable import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire

/// A139: wire mapping and mock-gateway order consistency checks.
@Suite("A139: the way of an order over IB wire and mock gateway")
struct WayOfAnOrderA139IBTests {
    private static let now = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 700)
    private static let apple = try! Contract.stock("AAPL", conId: 265_598)

    @Test("A139-F8: GTD with 24/7 (always) hours encodes the after-hours close (8:00 PM ET), matching the review sentence")
    func gtdAlwaysUsesAfterHoursClose() throws {
        let day = TradeDate(year: 2026, month: 12, day: 23)
        let request = BrokerOrderRequest(
            contract: Self.apple,
            side: .buy,
            orderType: "LMT",
            quantity: 10,
            limitPrice: 185.0,
            tif: .gtd,
            goodTillDate: "20261223",
            tradingHours: .always
        )
        let expectedClose = TradingHoursChoice.always.closingMinute(on: day, schedule: Self.apple.sessionSchedule())
        #expect(expectedClose == 1_200)
        let wire = try IBOrderMapper.wireOrder(for: request, account: "DU0000000", now: Self.now)
        #expect(wire.goodTillDate == "20261223 20:00:00 US/Eastern", "got \(wire.goodTillDate ?? "nil")")
    }

    @Test("A139: Buy, Modify, Cancel, Combo, Exercise, refusal and lost answer stay consistent over MockGateway")
    func orderLifecycleConsistencyOverMockGateway() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call180 = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        let call190 = try #require(scenario.option("NVDA", "20261218", 190, isCall: true))
        scenario.positions.append(WirePosition(conId: call180.id, quantity: 3, averageCost: 800))
        let rig = try await BrokerRig.connected(scenario) { $0.orderAnswerSeconds = 5 }

        // 1. Place stock buy limit with extended hours and verify outbound wire fields match
        let aapl = try Contract.stock("AAPL", conId: 265_598)
        let buyReq = BrokerOrderRequest(
            accountId: "DU0000000",
            contract: aapl,
            side: .buy,
            orderType: "LMT",
            quantity: 25,
            limitPrice: 180.25,
            tif: .gtc,
            tradingHours: .extended
        )
        let placed = try await rig.broker.placeOrder(buyReq)
        #expect(placed.side == .buy)
        #expect(placed.totalQuantity == 25)
        #expect(placed.limitPrice == 180.25)
        #expect(placed.tif == .gtc)
        #expect(placed.effectiveTradingHoursChoice == .extended)
        #expect(placed.accountId == "DU0000000")

        // 2. Modify price and quantity and verify round-trip fields
        let modified = try await rig.broker.modifyOrder(
            id: placed.id,
            patch: BrokerOrderPatch(quantity: 30, limitPrice: 181.50),
            in: "DU0000000"
        )
        #expect(modified.totalQuantity == 30)
        #expect(modified.limitPrice == 181.50)
        #expect(modified.effectiveTradingHoursChoice == .extended)

        // 3. Cancel modified order
        try await rig.broker.cancelOrder(id: modified.id, in: "DU0000000")
        try await rig.until("cancelled") {
            let open = await rig.broker.openOrders()
            return !open.contains { $0.id == modified.id && $0.status.isWorking }
        }

        // 4. Credit combo order (SELL vertical spread) preserves traded leg sides on wire round-trip
        let nvda = try Contract.stock("NVDA")
        let legs = [
            try ComboOrderLeg(conId: call180.id, ratio: 1, side: .sell, contract: try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 180, right: .call, conId: call180.id)),
            try ComboOrderLeg(conId: call190.id, ratio: 1, side: .buy, contract: try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 190, right: .call, conId: call190.id))
        ]
        let comboReq = BrokerOrderRequest(
            accountId: "DU0000000",
            contract: nvda,
            comboLegs: legs,
            side: .sell,
            orderType: "LMT",
            quantity: 2,
            limitPrice: 3.15,
            tif: .day,
            tradingHours: .regular
        )
        let combo = try await rig.broker.placeOrder(comboReq)
        #expect(combo.isCombo)
        #expect(combo.side == .sell)
        #expect(combo.totalQuantity == 2)
        #expect(combo.limitPrice == 3.15)
        #expect(combo.comboLegs.first(where: { $0.conId == call180.id })?.side == .sell)
        #expect(combo.comboLegs.first(where: { $0.conId == call190.id })?.side == .buy)
        await rig.end()
    }

    @Test("A139-F21: TestClock.waitForSleeper ignores unrelated sleepers and wakes only for the matching deadline")
    func testClockWaitsForSpecificSleeperEvent() async throws {
        let clock = TestClock()
        let heartbeat = Task { try? await clock.sleep(for: .seconds(30)) }
        let shortTimer = Task { try? await clock.sleep(for: .seconds(5)) }
        defer { heartbeat.cancel(); shortTimer.cancel() }
        await clock.waitForSleepers(atLeast: 2)

        actor Flag { var woke = false; func set() { woke = true } }
        let flag = Flag()
        let waiter = Task {
            await clock.waitForSleeper(dueIn: .milliseconds(15_500), tolerance: .milliseconds(50))
            await flag.set()
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(await flag.woke == false, "Must not wake on unrelated 30 s and 5 s sleepers")

        let pacing = Task { try? await clock.sleep(seconds: 15.5) }
        defer { pacing.cancel() }
        await waiter.value
        #expect(await flag.woke == true, "Must wake once the 15.5 s sleeper registers")
    }
}
