import Foundation
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire
import Testing

/// G04: Keel was quit after the loss of an answer. A client that has never heard of the order asks the lists of IB Gateway for it.
@Suite("G04: the client finds the orders of an earlier run", .timeLimit(.minutes(2)))
struct OrderQuestionTests {
    private static let request = BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)

    private static let paper = AccountNumber(written: "DU0000000")

    /// Another run of Keel at the same Gateway.
    private static func nextRun(_ rig: BrokerRig, isReadOnly: Bool = false) async throws -> IBBroker {
        await rig.broker.disconnect()
        var session = MockGatewayRig.wideOpen()
        session.isReadOnly = isReadOnly
        session.heartbeatIntervalSeconds = 1_000_000
        session.handshakeTimeoutSeconds = 1_000_000
        var configuration = IBBrokerConfiguration(host: "gateway.test", port: 9)
        configuration.answerSeconds = 1_000_000
        configuration.loadSeconds = 1_000_000
        let broker = IBBroker(
            client: IBClient(transportFactory: rig.gateway.transportFactory, configuration: session, clock: rig.clock), configuration: configuration
        )
        try await broker.connect()
        return broker
    }

    private static func question(_ id: String, _ message: OrderQuestion.Message, _ rig: BrokerRig) -> OrderQuestion {
        OrderQuestion(id: id, account: Self.paper, sentAt: rig.clock.now, message: message, draft: nil, told: nil)
    }

    @Test("A new order that arrived is found, one that never arrived is not, and nothing is sent", arguments: [true, false])
    func newOrder(_ arrives: Bool) async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        await rig.gateway.interruptNext("PlaceOrderRequest", arrives ? .hangUpUnheard : .hangUp)
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.request) }
        guard case .answerUnknown(let id, false, _)? = error else { Issue.record("\(String(describing: error))"); return }
        let sent = await rig.gateway.requests(named: "PlaceOrderRequest").count
        let broker = try await Self.nextRun(rig)
        let found = try await broker.findOrders([Self.question(id, .order(Self.request), rig)], in: Self.paper)
        if arrives, case .arrived(let order)? = found.first {
            #expect(order.limitPrice == 200 && order.totalQuantity == 5 && order.contract.symbol == BrokerRig.apple.symbol)
        } else {
            #expect(!arrives && found == [.notArrived(nil)], "\(found)")
        }
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == sent)
        await broker.disconnect()
        await rig.end()
    }

    @Test("A run that may only read finds the order as well: the questions leave, and nothing that changes anything (H01)")
    func whileKeelMayOnlyRead() async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        await rig.gateway.interruptNext("PlaceOrderRequest", .hangUpUnheard)
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.request) }
        guard case .answerUnknown(let id, false, _)? = error else { Issue.record("\(String(describing: error))"); return }
        let before = await NothingLeavesTests.harmful(rig.gateway)
        let broker = try await Self.nextRun(rig, isReadOnly: true)
        #expect(await broker.gatewayInfo().readOnlyReasons == [.keel])
        let found = try await broker.findOrders([Self.question(id, .order(Self.request), rig)], in: Self.paper)
        guard case .arrived? = found.first else { Issue.record("\(found)"); return }
        #expect(await NothingLeavesTests.harmful(rig.gateway) == before)
        await broker.disconnect()
        await rig.end()
    }

    @Test("A Gateway that hides its orders knows no answer, and is not asked again and again (H01)")
    func hiddenOrders() async throws {
        let rig = await BrokerRig()
        await rig.gateway.setReadOnly(true)
        try await rig.broker.connect()
        let question = Self.question("order-1", .order(Self.request), rig)
        await #expect(throws: BrokerError.notConnected) { _ = try await rig.broker.findOrders([question], in: Self.paper) }
        #expect(await !rig.broker.gatewayInfo().showsOrders)
        // The broker still asks for the profit of each position in the background, which has nothing to do with the question.
        func questions() async -> Int { await rig.gateway.requests.count { $0.message.name != "PnLSingleRequest" } }
        let asked = await questions()
        await #expect(throws: BrokerError.notConnected) { _ = try await rig.broker.findOrders([question], in: Self.paper) }
        #expect(await questions() == asked)
        await rig.end()
    }

    @Test("A change: the open order shows it, or stands as it was", arguments: [true, false])
    func change(_ arrives: Bool) async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        let before = try await rig.broker.placeOrder(Self.request)
        let patch = BrokerOrderPatch(limitPrice: 201)
        if arrives { _ = try await rig.broker.modifyOrder(id: before.id, patch: patch, in: Self.paper) }
        let broker = try await Self.nextRun(rig)
        let found = try await broker.findOrders([Self.question(before.id, .change(before: before, patch), rig)], in: Self.paper)
        switch found.first {
        case .arrived(let order): #expect(arrives && order.limitPrice == 201)
        case .notArrived(let order): #expect(!arrives && order?.limitPrice == 200)
        default: Issue.record("\(found)")
        }
        await broker.disconnect()
        await rig.end()
    }

    @Test("Without a connection, or for another account, there is no answer")
    func noLists() async throws {
        let rig = try await BrokerRig.connected()
        let question = Self.question("order-1", .order(Self.request), rig)
        await #expect(throws: BrokerError.notConnected) {
            _ = try await rig.broker.findOrders([question], in: AccountNumber(written: "U1234567"))
        }
        await rig.broker.disconnect()
        await #expect(throws: BrokerError.notConnected) { _ = try await rig.broker.findOrders([question], in: Self.paper) }
        await rig.end()
    }
}
