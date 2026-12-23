import Foundation
import KeelDomain
@testable import KeelSimulate
import Testing

@Suite("KeelSimulate G06: a price cap that is taken away")
struct RemovedPriceCapSimulatedTests {
    @Test("The simulated broker drops the cap, alone and with a quantity", arguments: ["MIDPRICE", "REL"], [nil, 12])
    func removed(type: String, quantity: Int?) async throws {
        let broker = SimulatedBroker()
        try await broker.connect()
        let nvda = try Contract.stock("NVDA")
        let placed = try await broker.placeOrder(BrokerOrderRequest(
            contract: nvda, side: .buy, orderType: type, quantity: 10, limitPrice: 150, auxPrice: type == "REL" ? 0.01 : nil
        ))
        #expect(placed.relevantPriceCap == 150)
        let changed = try await broker.modifyOrder(id: placed.id, patch: BrokerOrderPatch(quantity: quantity, removesPriceCap: true))
        #expect(changed.relevantPriceCap == nil && changed.totalQuantity == Decimal(quantity ?? 10))
        let working = await broker.openOrders().first { $0.id == placed.id }
        #expect(working == nil || working?.relevantPriceCap == nil)
    }
}
