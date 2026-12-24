import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire
import Testing

/// A95: an order whose answer is lost although it arrived, one that never arrives, and the name that is written down before either leaves.
@Suite("A95: orders without IBKR's first word", .timeLimit(.minutes(2)))
struct LostWordTests {
    private static let request = BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
    private actor Names { var all: [(String, Int)] = []; func add(_ id: String, _ sent: Int) { all.append((id, sent)) } }

    @Test("The name comes before the first byte, for an order and for a change")
    func beforeItLeaves() async throws {
        let rig = try await BrokerRig.connected()
        let names = Names()
        let order = try await OrderDeparture.$writeDown.withValue({ id in
            await names.add(id, await rig.gateway.requests(named: "PlaceOrderRequest").count)
        }) {
            let order = try await rig.broker.placeOrder(Self.request)
            _ = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 201))
            return order
        }
        let all = await names.all
        #expect(all.map(\.0) == [order.id, order.id] && all.map(\.1) == [0, 1])
        #expect(!order.isUnconfirmed && order.permId != nil)
        await rig.end()
    }

    @Test("The order arrived and its answer is lost: it is not confirmed until a list shows it, and it is sent once")
    func arrived() async throws {
        // The sweep of the open orders comes after the time for an answer; as Keel is set it is often quicker, and then nobody notices.
        let rig = try await BrokerRig.connected { ($0.orderAnswerSeconds, $0.openOrdersInterval) = (3, 10) }
        await rig.gateway.loseNextAnswer()
        let start = await rig.log.count
        let order = try await rig.broker.placeOrder(Self.request)
        #expect(order.isUnconfirmed && order.permId == nil)
        let shown: Order = try await rig.log.first(from: start) {
            if case .orderUpdated(let other) = $0, other.id == order.id, other.permId != nil { other } else { nil }
        }
        #expect(!shown.isUnconfirmed && shown.status.isWorking)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == 1)
        await rig.end()
    }

    @Test("IBKR never knew the order: it did not arrive, and nobody says that it was cancelled")
    func neverArrived() async throws {
        let rig = try await BrokerRig.connected { $0.orderAnswerSeconds = 3 }
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        let start = await rig.log.count
        let order = try await rig.broker.placeOrder(Self.request)
        #expect(order.isUnconfirmed)
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 201)) }
        let words: String = try await rig.log.first(from: start) { if case .orderCancelled(_, order.id, let words, _) = $0 { words } else { nil } }
        #expect(words == CompletedOrder.neverArrivedText)
        let ended = try #require(await rig.broker.completedOrders().first { $0.order.id == order.id })
        #expect(ended.neverArrived)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == 1)
        await rig.end()
    }

    @Test("A refused cancel leaves the order at work", arguments: [(161, "Cancel attempted when order is not in a cancellable state"), (10147, "OrderId that needs to be cancelled is not found.")])
    func refusedCancel(_ code: Int, _ text: String) async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.request)
        await rig.gateway.refuseNextCancel(code: code, text: text)
        _ = try? await rig.broker.cancelOrder(id: order.id)
        let working = await rig.gateway.book.working.map(\.orderId)
        #expect(working.contains(order.orderId))
        await rig.end()
    }

    @Test("IBKR says cancelled (202) of an order that goes on working: the next list brings it back")
    func cancelledAndStillWorking() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.request)
        let start = await rig.log.count
        await rig.gateway.refuseNextCancel(code: 202, text: "Order Canceled - reason:")
        _ = try? await rig.broker.cancelOrder(id: order.id)
        // The simulated IBKR still has it.
        #expect(await rig.gateway.book.working.contains { $0.orderId == order.orderId })
        let shown: Order = try await rig.log.first(from: start) {
            if case .orderUpdated(let other) = $0, other.id == order.id, other.status == .submitted || other.status == .preSubmitted { other } else { nil }
        }
        #expect(shown.permId == order.permId)
        #expect(await rig.broker.openOrders().contains { $0.id == order.id && $0.status.isWorking })
        await rig.end()
    }
}
