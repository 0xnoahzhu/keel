import Foundation
import Synchronization
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire

/// Does something to every message that leaves, right after it has left: what happens "between two messages" happens there.
private final class WatchedTransport: IBTransport {
    let inner: any IBTransport
    let afterSending: @Sendable (Data) -> Void

    init(_ inner: any IBTransport, afterSending: @escaping @Sendable (Data) -> Void) {
        self.inner = inner
        self.afterSending = afterSending
    }

    var isConnected: Bool { get async { await inner.isConnected } }
    func connect() async throws { try await inner.connect() }
    func send(_ data: Data) async throws {
        try await inner.send(data)
        afterSending(data)
    }
    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

/// While Keel may only read, no message leaves that places, changes, cancels or exercises (`H01`). What counts is what the mock
/// gateway received, not what Keel believes.
@Suite("H01: nothing leaves while Keel may only read", .timeLimit(.minutes(3)))
struct NothingLeavesTests {
    enum Cause: CaseIterable { case switchedOn, forced }

    private static func limit(_ quantity: Int, _ price: Double) -> BrokerOrderRequest {
        BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: quantity, limitPrice: price)
    }

    private static let entry = BrokerOrderRequest(
        contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180,
        bracket: BrokerBracketAttachment(stopPrice: 170, stopOrderType: "STP", targetPrice: 250)
    )

    /// Everything the mock ever got that is no question: an order without the word what-if, a cancel, an exercise, a change of the Gateway.
    static func harmful(_ gateway: MockGateway) async -> [String] {
        await gateway.requests.map(\.message).filter { message in
            switch message.name {
            case "PlaceOrderRequest": message.group("order")?.flag("whatIf") != true || message.has("attachedOrders")
            case "CancelOrderRequest", "GlobalCancelRequest", "ExerciseOptionsRequest", "UpdateConfigRequest", "SetServerLogLevelRequest",
                 "AutoOpenOrdersRequest": true
            default: false
            }
        }.map(\.name)
    }

    /// The messages of Keel's own kinds, as a caller past the broker would send them.
    private static let raw: [IBRequest] = {
        let apple = IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
        func order(whatIf: Bool?) -> IBWireOrder {
            IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 100, tif: "DAY", account: "DU0000000", whatIf: whatIf, transmit: true)
        }
        return [
            .placeOrder(IBPlaceOrderRequest(orderId: 7_001, contract: apple, order: order(whatIf: nil))),
            .placeOrder(IBPlaceOrderRequest(orderId: 7_002, contract: apple, order: order(whatIf: false))),
            .placeOrder(IBPlaceOrderRequest(orderId: 7_003, contract: apple, order: order(whatIf: true), attachedOrders: IBWireAttachedOrders())),
            .cancelOrder(IBCancelOrderRequest(orderId: 4_021)), .reqGlobalCancel(IBGlobalCancelRequest()),
            .exerciseOptions(IBExerciseOptionsRequest(
                orderId: 7_004, contract: apple, exerciseAction: 1, exerciseQuantity: 1, account: "DU0000000", override: false
            )),
            .updateConfig(IBUpdateConfigRequest(reqId: 7_005)), .setServerLogLevel(IBSetServerLogLevelRequest(logLevel: 5)),
            .reqAutoOpenOrders(IBAutoOpenOrdersRequest(autoBind: true))
        ]
    }()

    /// Every way a message can leave that does something, each with what its caller gets.
    private static func tryEverything(_ rig: BrokerRig, _ when: String) async throws {
        let broker = rig.broker
        func isKeptBack(_ what: String, _ action: () async throws -> Void) async {
            do {
                try await action()
                Issue.record("\(when): \(what) went through")
            } catch BrokerError.readOnlyAPI {
            } catch IBClientError.readOnly {
            } catch {
                Issue.record("\(when): \(what) ended with \(error)")
            }
        }
        let orders = await broker.openOrders()
        let stop = try #require(orders.first { $0.contract.symbol == "NVDA" })
        let target = try #require(orders.first { $0.contract.symbol == "AMD" })
        let long = try #require(await broker.positions().first { $0.contract.kind == .option && $0.quantity == 3 })
        await isKeptBack("a new order") { _ = try await broker.placeOrder(limit(1, 200)) }
        await isKeptBack("an entry with target and stop") { _ = try await broker.placeOrder(entry) }
        await isKeptBack("a change of the target") { _ = try await broker.modifyOrder(id: target.id, patch: BrokerOrderPatch(limitPrice: 135)) }
        await isKeptBack("a change of the stop") { _ = try await broker.modifyOrder(id: stop.id, patch: BrokerOrderPatch(stopPrice: 171)) }
        await isKeptBack("a cancel") { try await broker.cancelOrder(id: stop.id) }
        await isKeptBack("a closing order that first cancels a stop") {
            _ = try await broker.placeOrder(BrokerOrderRequest(
                contract: stop.contract, side: .sell, orderType: "MKT", quantity: 1, closesPosition: true, cancelsWorkingOrderIds: [stop.id]
            ))
        }
        await isKeptBack("Cancel All") { try await broker.cancelAllOrders() }
        for action in [OptionExerciseAction.exercise, .lapse] {
            await isKeptBack("\(action)") {
                try await broker.exerciseOption(OptionExerciseRequest(accountId: .sample, contract: long.contract, action: action, quantity: 1))
            }
        }
        for request in raw { await isKeptBack("past the broker, \(request.messageId)") { try await rig.client.send(request) } }
        // A preview is a question, and passes.
        #expect(try await (broker.previewOrder(limit(1, 200)).initMarginAfter ?? 0) > 0, "\(when)")
        #expect(await harmful(rig.gateway) == [], "\(when)")
        // Nothing waits for an answer: the lists show the orders as they were.
        #expect(await broker.openOrders().map(\.status) == orders.map(\.status), "\(when)")
    }

    private static func rig(_ cause: Cause, accounts: Int = 1) async throws -> BrokerRig {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        if accounts > 1 { scenario.cashAccounts = [("DU7659876", 10_000)] }
        return try await BrokerRig.connected(scenario, configureClient: {
            $0.isReadOnly = cause == .switchedOn
            $0.isForcedReadOnly = cause == .forced
        })
    }

    @Test("Every way a message can leave: first, after an outage, after 1101, and at another place", arguments: Cause.allCases)
    func everyWay(_ cause: Cause) async throws {
        let rig = try await Self.rig(cause)
        if cause == .forced { await rig.broker.setReadOnly(false) }
        let reasons: Set<ReadOnlyReason> = cause == .forced ? [.forced] : [.keel]
        #expect(await rig.broker.gatewayInfo().readOnlyReasons == reasons)
        #expect(await rig.broker.connectionState().isReadOnly)
        #expect(await !rig.broker.gatewayInfo().isReadOnlyAPI, "The Gateway's own switch is off.")
        try await Self.tryEverything(rig, "first")

        await rig.gateway.dropConnections()
        try await rig.until("the outage is noticed") { await !rig.broker.connectionState().isConnected }
        try await rig.until("Keel is back") { await rig.broker.connectionState().isConnected }
        try await Self.tryEverything(rig, "after an outage")

        await rig.gateway.loseServer()
        try await rig.until("1100 is noticed") { await !rig.broker.connectionState().isConnected }
        await rig.gateway.restoreServer(keepingData: false)
        try await rig.until("1101 is through") { await rig.broker.connectionState().isConnected }
        try await Self.tryEverything(rig, "after 1101")

        await rig.broker.disconnect()
        try await rig.broker.use(GatewayPlace(host: "other.test", port: 10, clientId: 41))
        try await rig.broker.connect()
        #expect(await rig.broker.gatewayInfo().readOnlyReasons == reasons)
        try await Self.tryEverything(rig, "at another place")
        await rig.end()
    }

    @Test("Cancel All with two accounts at one sign-in", arguments: Cause.allCases)
    func twoAccounts(_ cause: Cause) async throws {
        let rig = try await Self.rig(cause, accounts: 2)
        #expect(await rig.broker.accounts().count == 2)
        try await Self.tryEverything(rig, "with two accounts")
        await rig.end()
    }

    @Test("The switch goes on between a cancel and the closing order that waited for it: nothing more leaves")
    func closingOrderIsStopped() async throws {
        let rig = try await switching(atMessage: 204)
        let stop = try #require(await rig.broker.openOrders().first { $0.contract.symbol == "NVDA" })
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(
                contract: stop.contract, side: .sell, orderType: "MKT", quantity: 1, closesPosition: true, cancelsWorkingOrderIds: [stop.id]
            ))
        }
        // The stop is gone, and the person is told so.
        guard case .closeRefused(nil, _, let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(cancelled.map(\.id) == [stop.id])
        #expect(await Self.harmful(rig.gateway) == ["CancelOrderRequest"])
        #expect(await rig.broker.openOrders().allSatisfy { $0.orderType != "MKT" })
        await rig.end()
    }

    /// A rig whose switch goes on right after the first message with this number has left.
    private func switching(atMessage number: UInt8) async throws -> BrokerRig {
        let holder = SwitchHolder()
        let rig = await BrokerRig(wrap: { inner in
            WatchedTransport(inner) { data in
                if data.count > 8, Array(data[data.startIndex + 4..<data.startIndex + 8]) == [0, 0, 0, number] { holder.turnOn() }
            }
        })
        holder.set(rig.client.readOnly)
        try await rig.broker.connect()
        return rig
    }

    private final class SwitchHolder: Sendable {
        private let held = Mutex<IBReadOnlySwitch?>(nil)
        func set(_ value: IBReadOnlySwitch) { held.withLock { $0 = value } }
        func turnOn() { held.withLock { $0 }?.set(true) }
    }

    @Test("The switch goes on between the parts of an entry with target and stop: the first part never works, and the lists tell of it")
    func betweenTheParts() async throws {
        let rig = try await switching(atMessage: 203)
        let start = await rig.log.count
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.entry) }
        guard case .answerUnknown(_, isChange: false, _)? = error else { Issue.record("\(String(describing: error))"); return }
        // Once the lists have answered, the gateway has surely read what left before that question.
        _ = try await rig.log.first(from: start) { if case .sentOrderResolved = $0 { true } else { nil } }
        let sent = await rig.gateway.requests(named: "PlaceOrderRequest").compactMap { $0.group("order") }
        #expect(sent.count == 1 && sent.first?.flag("transmit") == false, "It lies at the Gateway and is not transmitted.")

        await rig.broker.setReadOnly(false)
        #expect(await rig.broker.gatewayInfo().readOnlyReasons.isEmpty)
        // The switch of this rig goes on with the first part of every order: with the order alone it is one part.
        let alone = try await rig.broker.placeOrder(Self.limit(1, 200))
        #expect(alone.status.isWorking)
        await rig.end()
    }

    @Test("The switch goes off, and the same order goes through")
    func switchedOff() async throws {
        let rig = try await Self.rig(.switchedOn)
        await #expect(throws: BrokerError.readOnlyAPI(code: 0, message: BrokerError.viewOnlyMessage)) { _ = try await rig.broker.placeOrder(Self.entry) }
        let start = await rig.log.count
        await rig.broker.setReadOnly(false)
        _ = try await rig.log.first(from: start) { if case .connectionChanged(let state) = $0, !state.isReadOnly { true } else { nil } }
        #expect(try await rig.broker.placeOrder(Self.entry).status.isWorking)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == 3)
        await rig.end()
    }

    @Test("The Gateway's own switch and Keel's are kept apart")
    func causesStandApart() async throws {
        let rig = await BrokerRig(configureClient: { $0.isReadOnly = true })
        await rig.gateway.setReadOnly(true)
        try await rig.broker.connect()
        #expect(await rig.broker.gatewayInfo().readOnlyReasons == [.keel, .gateway])
        await rig.broker.setReadOnly(false)
        #expect(await rig.broker.gatewayInfo().readOnlyReasons == [.gateway])
        #expect(await rig.broker.connectionState().isReadOnly)
        #expect(await !rig.broker.gatewayInfo().showsOrders)
        await rig.broker.disconnect()
        await rig.gateway.setReadOnly(false)
        await rig.broker.setReadOnly(true)
        try await rig.broker.connect()
        #expect(await rig.broker.gatewayInfo().readOnlyReasons == [.keel], "A load does not overwrite Keel's own.")
        #expect(await rig.broker.gatewayInfo().showsOrders)
        #expect(await Self.harmful(rig.gateway) == [])
        await rig.end()
    }

    @Test("What the lock keeps back names the switch that is on: the one of the Gateway, or Keel's own")
    func namesTheSwitch() async throws {
        let rig = try await BrokerRig.connected()
        // Its settings say the same: Keel asks them again after 321, and an answer "not read-only" would open the lock.
        await rig.gateway.setReadOnly(true)
        await rig.gateway.say(WireMessage("ErrorMessage", [
            "id": -1, "errorCode": 321, "errorMsg": "Error validating request.-'bN' : cause - The API interface is currently in Read-Only mode."
        ]))
        try await rig.until("the Gateway's switch is known") { await rig.broker.gatewayInfo().isReadOnlyAPI }
        for request in Self.raw { await #expect(throws: IBClientError.readOnly) { try await rig.client.send(request) } }
        #expect(await Self.harmful(rig.gateway) == [])
        #expect(await rig.broker.told(IBClientError.readOnly) as? BrokerError == .readOnlyAPI(code: 0, message: BrokerError.defaultReadOnlyMessage))
        await rig.broker.setReadOnly(true)
        #expect(await rig.broker.told(IBClientError.readOnly) as? BrokerError == .readOnlyAPI(code: 0, message: BrokerError.viewOnlyMessage))
        await rig.end()
    }

    @Test("An order that waits for its turn is stopped when the switch goes on meanwhile")
    func whileItWaits() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing = IBPacingConfiguration(initialMaxMessagesPerSecond: 3)
        let rig = await MockGatewayRig(configuration: configuration)
        try await rig.client.connect()
        // The seconds of the connection are over; then three questions take all the turns of the next one.
        rig.clock.advance(seconds: 2)
        for _ in 0..<3 { try await rig.client.send(.reqCurrentTimeInMillis) }
        let before = rig.clock.pendingSleeperCount
        let order = Task { try await rig.client.send(Self.raw[0]) }
        try await rig.sleepers(before + 1)
        rig.client.readOnly.set(true)
        rig.clock.advance(seconds: 2)
        await #expect(throws: IBClientError.readOnly) { try await order.value }
        #expect(await Self.harmful(rig.gateway) == [])
        await rig.end()
    }
}
