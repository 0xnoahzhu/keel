import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock

/// IBKR counts positions, fills and the orders of its own apps as decimals; Keel's orders have whole shares (`PLAN.md` A48).
@Suite("KeelIB A48: parts of a share from the Gateway", .timeLimit(.minutes(2)))
struct FractionsFromTheGatewayTests {
    private static let held = Decimal(string: "10.0371")!

    private static func scenario() -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.positions = [WirePosition(conId: 4_815_747, quantity: held, averageCost: 176.20)]
        return scenario
    }

    @Test("A position of 10.0371 shares arrives whole; closing sells 10 and leaves 0.0371")
    func position() async throws {
        let rig = try await BrokerRig.connected(Self.scenario())
        let position = try #require(await rig.broker.positions().first { $0.contract.symbol == "NVDA" })
        #expect(position.quantity == Self.held)
        let plan = PortfolioCalculator.closePlan(for: position, workingOrders: [], now: Date())
        let order = try await rig.broker.placeOrder(BrokerOrderRequest(
            contract: position.contract, side: .sell, orderType: "LMT", quantity: plan.closeQuantity, limitPrice: 180
        ))
        #expect(order.totalQuantity == 10)
        await rig.gateway.fill(orderId: order.orderId, price: 180)
        try await rig.until("0.0371 shares are left") {
            await rig.broker.positions().first { $0.contract.symbol == "NVDA" }?.quantity == Decimal(string: "0.0371")
        }
        await rig.end()
    }

    @Test("An order in dollars from another app keeps its size, its fills and what is left")
    func orderOfAnotherApp() async throws {
        let rig = try await BrokerRig.connected(Self.scenario())
        let start = await rig.log.count
        let permId = try #require(await rig.gateway.addForeignOrder("AAPL", "BUY", Decimal(string: "2.4571")!, "LMT", limit: 180))
        try await rig.until("the order is in the list") { await rig.broker.openOrders().contains { $0.totalQuantity == Decimal(string: "2.4571") } }
        await rig.gateway.fill(permId: permId, shares: Decimal(string: "1.2"), price: 180)
        let fill = try await rig.log.first(from: start) { if case .executionRecorded(let fill) = $0 { fill } else { nil } }
        #expect(fill.quantity == Decimal(string: "1.2"))
        try await rig.until("the order knows what is left") {
            await rig.broker.openOrders().contains { $0.filledQuantity == Decimal(string: "1.2") && $0.remainingQuantity == Decimal(string: "1.2571") }
        }
        await rig.end()
    }
}
