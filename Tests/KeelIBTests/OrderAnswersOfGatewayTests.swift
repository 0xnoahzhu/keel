import Foundation
import KeelDomain
import KeelIB
import KeelWire
import Testing
@testable import KeelMock

/// G01: a cancel that IB refuses, and what IB says about an order that it works on.
@Suite("G01: what the Gateway says about a working order", .timeLimit(.minutes(2)))
struct OrderAnswersOfGatewayTests {
    private static func limit(_ price: Double = 200) -> BrokerOrderRequest {
        BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: price)
    }

    private static func refusal(_ event: BrokerEvent) -> (id: String, code: Int?, reason: String)? {
        if case .orderCancelRefused(_, let id, let code, let reason) = event { (id, code, reason) } else { nil }
    }

    @Test("A refused cancel is told with the order and IB's reason, and the order works on", arguments: [161, 10_147, 10_148])
    func refused(_ code: Int) async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        let start = await rig.log.count
        await rig.gateway.refuseNext("CancelOrderRequest", code: code, text: "Cancel attempted when order is not in a cancellable state")
        try await rig.broker.cancelOrder(id: order.id)
        let told = try await rig.log.first(from: start, Self.refusal)
        #expect(told.id == order.id && told.code == code)
        #expect(told.reason.hasPrefix("Cancel attempted when order is not"))
        #expect(await rig.broker.openOrders().first { $0.id == order.id }?.status == order.status)
        #expect(await !rig.log.since(start).contains { if case .orderCancelled = $0 { true } else { false } })
        // The next one goes through.
        try await rig.broker.cancelOrder(id: order.id)
        _ = try await rig.log.first(from: start) { if case .orderCancelled(_, order.id, _, _) = $0 { true } else { nil } }
        await rig.end()
    }

    @Test("A refusal that comes later, after the cancel seemed to be taken")
    func refusedLater() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        await rig.gateway.interruptNext("CancelOrderRequest", .silence)
        try await rig.broker.cancelOrder(id: order.id)
        #expect(await rig.broker.openOrders().first { $0.id == order.id }?.status == .pendingCancel)
        let start = await rig.log.count
        await rig.gateway.notify(10_148, "OrderId that needs to be cancelled can not be cancelled, state: PreSubmitted.", id: order.orderId)
        let told = try await rig.log.first(from: start, Self.refusal)
        #expect(told.id == order.id)
        #expect(await rig.broker.openOrders().first { $0.id == order.id }?.status == order.status)
        await rig.end()
    }

    @Test("Refused because it filled: the lists say so before the refusal is told")
    func filledMeanwhile() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        await rig.gateway.interruptNext("CancelOrderRequest", .silence)
        try await rig.broker.cancelOrder(id: order.id)
        let start = await rig.log.count
        await rig.gateway.fill(orderId: order.orderId, price: 200)
        await rig.gateway.notify(10_148, "OrderId that needs to be cancelled can not be cancelled, state: Filled.", id: order.orderId)
        try await rig.until("the order is a filled one") {
            await rig.broker.completedOrders().contains { $0.order.id == order.id && $0.outcome == .filled }
        }
        let events = await rig.log.since(start)
        if let told = events.lastIndex(where: { Self.refusal($0) != nil }) {
            #expect(events[..<told].contains { if case .ordersSnapshot(_, let open, _) = $0 { !open.contains { $0.id == order.id } } else { false } })
        }
        #expect(await !rig.broker.openOrders().contains { $0.id == order.id })
        await rig.end()
    }

    @Test("The connection breaks under a cancel: no refusal is told, and the next lists show the order working")
    func connectionLost() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        await rig.gateway.interruptNext("CancelOrderRequest", .hangUp)
        let start = await rig.log.count
        _ = try? await rig.broker.cancelOrder(id: order.id)
        try await rig.until("it is connected again, with the lists") {
            await rig.log.since(start).contains { if case .connectionChanged(let state) = $0 { !state.isConnected } else { false } }
        }
        try await rig.until("the order works as before") {
            let isConnected = await rig.broker.connectionState().isConnected
            return await rig.broker.openOrders().first { $0.id == order.id }?.status == order.status && isConnected
        }
        #expect(await !rig.log.since(start).contains { Self.refusal($0) != nil })
        await rig.end()
    }

    @Test("A read-only Gateway refuses a cancel: the order is not taken for a rejected one")
    func readOnlyError() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        let start = await rig.log.count
        await rig.gateway.refuseNext("CancelOrderRequest", code: 321, text: "Error validating request.-'b' : cause - Order cannot be cancelled now")
        try await rig.broker.cancelOrder(id: order.id)
        #expect(try await rig.log.first(from: start, Self.refusal).id == order.id)
        #expect(await !rig.log.since(start).contains { if case .orderRejected = $0 { true } else { false } })
        #expect(await rig.broker.openOrders().contains { $0.id == order.id })
        await rig.end()
    }

    @Test("A notice about an accepted order names the order, and the order works on", arguments: [399, 404, 2_109, 2_161])
    func notice(_ code: Int) async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        let start = await rig.log.count
        await rig.gateway.notify(code, "Order Message:\nBUY 5 AAPL\nWarning: text", id: order.orderId)
        let told: (String, Int, String) = try await rig.log.first(from: start) {
            if case .orderNotice(_, let id, let code, let message, _) = $0 { (id, code, message) } else { nil }
        }
        #expect(told.0 == order.id && told.1 == code && told.2.hasSuffix("Warning: text"))
        #expect(await rig.broker.openOrders().contains { $0.id == order.id })
        await rig.end()
    }

    @Test("A margin warning is told with whatever number it comes")
    func marginWarning() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        for id in [-1, order.orderId] {
            let start = await rig.log.count
            await rig.gateway.notify(2_148, "The account is close to its margin requirement.", id: id)
            let words = try await rig.log.first(from: start) { if case .marginWarning(_, let words, _) = $0 { words } else { nil } }
            #expect(words == "The account is close to its margin requirement.")
        }
        await rig.end()
    }

    @Test("An order of TWS with the numbers 0 and 0 stands in the list, and is not Keel's")
    func orderOfTWS() async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.gateway.addForeignOrder(orderId: 0, clientId: 0, "AAPL", "BUY", 3, "LMT", limit: 100)
        try await rig.until("the list has it") { await rig.broker.openOrders().contains { $0.orderId == 0 } }
        let order = try #require(await rig.broker.openOrders().first { $0.orderId == 0 })
        #expect(!order.isPlacedByKeel(clientId: await rig.broker.gatewayInfo().clientId))
        #expect(!order.isPlacedByKeel(clientId: 0))
        await rig.end()
    }
}
