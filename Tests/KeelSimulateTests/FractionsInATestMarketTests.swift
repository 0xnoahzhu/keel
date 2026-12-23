import Foundation
import KeelDomain
import KeelSimulate
import Testing

/// The canonical day has whole shares; a test market may hold a part of one (`PLAN.md` A48).
@Suite("KeelSimulate A48: parts of a share in a test market")
struct FractionsInATestMarketTests {
    @Test("Nothing of the canonical day is a part of a share")
    func canonicalDay() async {
        let broker = SimulatedBroker()
        #expect(await broker.positions().allSatisfy { $0.quantity.isWholeShares })
        #expect(await broker.openOrders().allSatisfy { $0.totalQuantity.isWholeShares })
        #expect(await broker.executions().allSatisfy { $0.quantity.isWholeShares })
    }

    @Test("Ten of 10.0371 shares are sold and 0.0371 stay, with the average price they had")
    func sellsTen() async throws {
        let broker = SimulatedBroker(heldQuantities: ["NVDA": Decimal(string: "10.0371")!])
        try await broker.connect()
        let held = try #require(await broker.positions().first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
        #expect(held.quantity == Decimal(string: "10.0371"))
        _ = try await broker.placeOrder(BrokerOrderRequest(contract: held.contract, side: .sell, orderType: "MKT", quantity: 10))
        await broker.stepTick()
        let left = try #require(await broker.positions().first { $0.id == held.id })
        #expect(left.quantity == Decimal(string: "0.0371") && left.averagePrice == held.averagePrice)
    }
}
