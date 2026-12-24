import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelWire
import Testing

/// A76: what the reports of the steps had left open about orders at IB Gateway.
@Suite("A76: small things at the Gateway", .timeLimit(.minutes(2)))
struct SmallThingsOfTheGatewayTests {
    @Test("A stop or a target waits for its entry from the moment Keel sends it, and until IBKR says that it works")
    func heldFromTheStart() throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let request = BrokerOrderRequest(
            contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180,
            bracket: BrokerBracketAttachment(stopPrice: 170, stopOrderType: "STP", targetPrice: 250)
        )
        let contract = try IBOrderMapper.wireContract(for: request), book = IBContractBook(), now = Date(timeIntervalSince1970: 1_798_000_000)
        let parent = try IBOrderMapper.wireOrder(for: request, account: "DU0000000", now: now)
        let entry = try registry.register(orderId: 7, clientId: 1, contract: contract, wire: parent, book: book)
        #expect(entry.whyHeld == nil)
        for (place, child) in IBOrderMapper.wireChildren(of: request, account: "DU0000000", parentId: 7).enumerated() {
            let part = try registry.register(orderId: 8 + Int32(place), clientId: 1, contract: contract, wire: child, book: book)
            #expect(OrderWaitingReason.hasChildHold(part.whyHeld), "\(part.orderType)")
        }
    }

    /// The Gateway takes the request and never says a word. No word in time is no refusal, and nothing is sent again.
    @Test("An order that a silent Gateway never answers stays on its way: it is not refused and never sent a second time")
    func silentGateway() async throws {
        let rig = try await BrokerRig.connected { $0.orderAnswerSeconds = 30 }
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        let sentAt = rig.clock.now
        let order = try await rig.broker.placeOrder(BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200))
        #expect(rig.clock.now.timeIntervalSince(sentAt) >= 30, "It waited for the answer first.")
        #expect(order.permId == nil && order.filledQuantity == 0 && order.status == .pendingSubmit, "\(order)")
        #expect(await rig.broker.connectionState().isConnected, "The line is up: only the answer is missing.")
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == 1)
        await rig.end()
    }
}
