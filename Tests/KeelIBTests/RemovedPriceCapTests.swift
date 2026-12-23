import Foundation
import KeelDomain
import KeelMock
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelIB

/// Taking the price cap of a working order away (`PLAN.md` G06). That IBKR takes it is not known: no real Gateway was asked.
@Suite("KeelIB G06: a price cap that is taken away")
struct RemovedPriceCapTests {
    private func order(_ type: String, on rig: BrokerRig) async throws -> Order {
        try await rig.broker.placeOrder(BrokerOrderRequest(
            contract: BrokerRig.apple, side: .buy, orderType: type, quantity: 10, limitPrice: 180, auxPrice: type == "REL" ? 0.01 : nil
        ))
    }

    @Test("The order goes out without lmtPrice, alone and with a quantity, and comes back without a cap", arguments: ["MIDPRICE", "REL"], [nil, 12])
    func removed(type: String, quantity: Int?) async throws {
        let rig = try await BrokerRig.connected()
        let placed = try await order(type, on: rig)
        #expect(placed.relevantPriceCap == 180)
        let changed = try await rig.broker.modifyOrder(id: placed.id, patch: BrokerOrderPatch(quantity: quantity, removesPriceCap: true))
        #expect(changed.relevantPriceCap == nil && changed.id == placed.id)
        #expect(changed.totalQuantity == Decimal(quantity ?? 10))
        if type == "REL" { #expect(changed.auxPrice == 0.01) }
        let sent = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
        #expect(!sent.has("lmtPrice") && sent.text("orderType") == type)
        #expect(await rig.broker.openOrders().first { $0.id == placed.id }?.relevantPriceCap == nil)
        await rig.end()
    }

    @Test("A Gateway that refuses it: the order keeps its cap, and the reason is told")
    func refused() async throws {
        let rig = try await BrokerRig.connected()
        let placed = try await order("MIDPRICE", on: rig)
        await rig.gateway.refuseNextOrder(code: 201, text: "Order rejected - reason:The price cap cannot be removed.")
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.modifyOrder(id: placed.id, patch: BrokerOrderPatch(removesPriceCap: true))
        }
        #expect(error?.description.contains("The price cap cannot be removed") == true, "\(String(describing: error))")
        #expect(await rig.broker.openOrders().first { $0.id == placed.id }?.relevantPriceCap == 180)
        await rig.end()
    }

    @Test("A limit order has no cap to take away")
    func otherTypes() throws {
        let order = try Order(orderId: 1, contract: BrokerRig.apple, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180)
        let wire = IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 180)
        let changed = try IBOrderMapper.applying(
            BrokerOrderPatch(quantity: 11, removesPriceCap: true), to: wire, of: order, contract: order.contract, now: Date(timeIntervalSince1970: 0)
        )
        #expect(changed.lmtPrice == 180 && changed.totalQuantity == 11)
    }
}
