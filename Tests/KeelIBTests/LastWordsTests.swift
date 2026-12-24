import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire
import Testing

/// A87: what IBKR said last about an order is the reason when the order ends without one (REH-O8, REH-O9), and a fill knows the number
/// that its order keeps for good (REH-P1).
@Suite("A87: the last words of IBKR about an order", .timeLimit(.minutes(2)))
struct LastWordsTests {
    private static let limit = BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)

    @Test("An order that ends Inactive after a warning: the warning is the reason")
    func inactiveAfterWarning() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit)
        let start = await rig.log.count
        await rig.gateway.notify(404, "Shares for this order are not immediately available for short sale.", id: order.orderId)
        var booked = try #require(await rig.gateway.book.order(order.orderId, of: order.clientId))
        booked.status = "Inactive"
        await rig.gateway.say(await rig.gateway.statusMessage(booked))
        for _ in 0..<200 where await rig.broker.openOrders().contains(where: { $0.id == order.id }) { try await Task.sleep(for: .milliseconds(10)) }
        let ended = await rig.broker.completedOrders().first { $0.order.id == order.id }
        let events = await rig.log.since(start)
        #expect(ended?.outcome == .rejected)
        #expect(ended?.order.rejectReason?.contains("not immediately available") == true, "\(String(describing: ended)) \(events)")
        await rig.end()
    }

    @Test("A fill carries the number that IBKR keeps for the order")
    func fillKnowsItsOrder() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit)
        await rig.gateway.fill(orderId: order.orderId, price: 200)
        try await rig.until("the fill is there") { await rig.broker.executions(of: order.accountId).contains { $0.orderId == order.orderId } }
        let fill = try #require(await rig.broker.executions(of: order.accountId).first { $0.orderId == order.orderId })
        let permId = try #require(fill.permId)
        #expect(permId != 0)
        #expect(order.isOrder(of: fill))
        #expect(!order.isOrder(of: fill.withPermId(permId + 1)) || order.permId == nil)
        await rig.end()
    }
}
