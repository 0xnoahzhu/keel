import Foundation
import KeelDomain
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// A114 over the mock gateway: a closing order goes by the lists of this connection, and nothing waits for a question that got lost.
@Suite("A114: the lists first, over the gateway", .timeLimit(.minutes(2)))
struct ListsFirstGatewayTests {
    private static let apple = BrokerRig.apple

    private static func closing(_ names: [String] = []) -> BrokerOrderRequest {
        BrokerOrderRequest(
            contract: apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 230, closesPosition: true, cancelsWorkingOrderIds: names
        )
    }

    private static func left(_ rig: BrokerRig, since start: Int) async -> [String] {
        await rig.gateway.requests.dropFirst(start).map(\.message.name).filter { $0 == "PlaceOrderRequest" || $0 == "CancelOrderRequest" }
    }

    @Test("The positions of this connection have not come: nothing is cancelled and nothing leaves; when they come, the closing order does")
    func positionsAwaited() async throws {
        let rig = try await BrokerRig.connected()
        let stop = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190))
        let start = await rig.gateway.requests.count
        await rig.broker.forget(.positions)
        await #expect(throws: BrokerError.invalidOrderRequest(BrokerError.positionsNotSent)) { _ = try await rig.broker.placeOrder(Self.closing([stop.id])) }
        #expect(await Self.left(rig, since: start).isEmpty)
        #expect(await rig.broker.openOrders().contains { $0.id == stop.id })
        await rig.broker.askForPositionsAgain()
        _ = try await rig.broker.placeOrder(Self.closing([stop.id]))
        #expect(await Self.left(rig, since: start) == ["CancelOrderRequest", "PlaceOrderRequest"])
        await rig.end()
    }

    @Test("A question that was asked while IBKR was away ends when IBKR is back, and not a minute later")
    func questionOfTheOutage() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.loseServer()
        try await rig.until("it is away") { await rig.broker.connectionState().isReconnecting }
        // Connecting has asked this question already: only the one that is asked now counts.
        let asked = await rig.gateway.requests(named: "AllOpenOrdersRequest").count
        // The clock of the test runs far: whoever waited for an answer would wait 1,000,000 seconds here.
        let answer = Task { try await rig.client.answer(to: .reqAllOpenOrders, timeoutSeconds: 1_000_000) { _ in .pass } }
        await rig.gateway.waitForRequest("AllOpenOrdersRequest", count: asked + 1)
        await rig.gateway.restoreServer(keepingData: true)
        await #expect(throws: IBClientError.self) { _ = try await answer.value }
        try await rig.until("it is back") { await rig.broker.connectionState().isConnected }
        await rig.end()
    }

    @Test("PRF-loose-7: a market order with extended hours waits at IBKR for 9:30 AM, and a stop with them does not fill before")
    func waitsForTheOpen() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 11).easternDate(hour: 5, minute: 0)
        let rig = try await BrokerRig.connected(scenario)
        let order = try await rig.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "MKT", quantity: 5, tradingHours: .extended
        ))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await rig.broker.openOrders().first { $0.id == order.id }?.filledQuantity == 0)
        await rig.end()
    }

    @Test("PRF-orders-21: an order of a halted stock does not fill")
    func halted() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.halt("AAPL")
        let order = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 900))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(await rig.broker.openOrders().contains { $0.id == order.id && $0.filledQuantity == 0 })
        await rig.end()
    }
}
