import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// What the app is told stays true when IB refuses, the connection breaks, or an answer comes late or never.
@Suite("A33: orders, positions and the connection stay true", .timeLimit(.minutes(2)))
struct IBBrokerTruthTests {
    private static let apple = BrokerRig.apple
    private static let refusal = "Order rejected - reason:Margin exceeded."

    private static func limit(_ side: OrderSide = .buy, _ quantity: Int = 5, _ price: Double = 200) -> BrokerOrderRequest {
        BrokerOrderRequest(contract: apple, side: side, orderType: "LMT", quantity: quantity, limitPrice: price)
    }

    /// A Gateway with the pause between the unchanged order and the reason that a real one makes.
    private static func slowToRefuse(_ rig: BrokerRig, _ seconds: Double = 0.5) async {
        var timing = MockGateway.Timing()
        timing.refusal = seconds
        await rig.gateway.setTiming(timing)
    }

    private static func isRejection(_ event: BrokerEvent) -> Bool { if case .orderRejected = event { true } else { false } }

    // MARK: - Changes (orders-1)

    @Test("A change IB refuses, first with the unchanged order and then with the reason: it fails, the order works on, its fill is told")
    func refusedChange() async throws {
        let rig = try await BrokerRig.connected()
        await Self.slowToRefuse(rig)
        let order = try await rig.broker.placeOrder(Self.limit())
        let start = await rig.log.count
        await rig.gateway.refuseNextOrder(code: 201, text: Self.refusal)
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(quantity: 500))
        }
        #expect(error == .changeRefused(id: order.id, code: 201, reason: "Margin exceeded"))
        let polls = await rig.gateway.requests(named: "AllOpenOrdersRequest").count
        try await rig.until("the lists were read again") { await rig.gateway.requests(named: "AllOpenOrdersRequest").count > polls + 1 }
        #expect(await !rig.log.since(start).contains(where: Self.isRejection))
        #expect(await rig.broker.openOrders().first { $0.id == order.id }?.totalQuantity == 5)
        await rig.gateway.fill(orderId: order.orderId, price: 200)
        _ = try await rig.log.first(from: start) { if case .orderUpdated(let ended) = $0, ended.id == order.id, ended.status == .filled { true } else { nil } }
        #expect(await rig.broker.completedOrders().contains { $0.order.id == order.id && $0.outcome == .filled })
        await rig.end()
    }

    @Test("A refusal that comes after IB showed the change is told as one of the change, not as the end of the order")
    func lateRefusalOfAChange() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        var timing = MockGateway.Timing()
        timing.change = 1_000_000
        await rig.gateway.setTiming(timing)
        let changed = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 201))
        #expect(changed.limitPrice == 201)
        let start = await rig.log.count
        await rig.gateway.notify(201, Self.refusal, id: order.orderId)
        let told: (String, String) = try await rig.log.first(from: start) {
            if case .orderChangeRefused(_, let id, _, let reason) = $0 { (id, reason) } else { nil }
        }
        #expect(told == (order.id, "Margin exceeded"))
        #expect(await !rig.log.since(start).contains(where: Self.isRejection))
        #expect(await rig.broker.openOrders().contains { $0.id == order.id })
        await rig.end()
    }

    @Test("An order that was ended by mistake comes back with the list of open orders, and its real end is told")
    func endTakenBack() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        let start = await rig.log.count
        // A refusal nobody can place: the lists show that the order works all the same.
        await rig.gateway.notify(201, Self.refusal, id: order.orderId)
        _ = try await rig.log.first(from: start) { Self.isRejection($0) ? true : nil }
        try await rig.until("the list brings it back") { await rig.broker.openOrders().contains { $0.id == order.id } }
        let later = await rig.log.count
        await rig.gateway.cancelFromOutside(permId: Int64(try #require(order.permId)))
        _ = try await rig.log.first(from: later) { if case .orderCancelled(_, order.id, _, _) = $0 { true } else { nil } }
        await rig.end()
    }

    @Test("A change without any answer: the list of the open orders decides whether it was taken")
    func changeWithoutAnswer() async throws {
        let rig = try await BrokerRig.connected { $0.orderAnswerSeconds = 3 }
        let order = try await rig.broker.placeOrder(Self.limit())
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 201))
        }
        #expect(error == .changeUnconfirmed(id: order.id))
        #expect(try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 202)).limitPrice == 202)
        await rig.end()
    }

    // MARK: - Sent, and no answer yet (orders-6)

    @Test("The connection breaks after an order left: not known whether it arrived, until the lists of the next one tell", arguments: [true, false])
    func answerLost(_ arrives: Bool) async throws {
        let rig = try await BrokerRig.connected()
        let start = await rig.log.count
        await rig.gateway.interruptNext("PlaceOrderRequest", arrives ? .hangUpUnheard : .hangUp)
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.limit()) }
        guard case .answerUnknown(let id, false, _)? = error else { Issue.record("\(String(describing: error))"); return }
        let fate: (Bool, Order?) = try await rig.log.first(from: start) {
            if case .sentOrderResolved(_, id, false, let hasArrived, let order) = $0 { (hasArrived, order) } else { nil }
        }
        #expect(fate.0 == arrives && fate.1?.limitPrice == (arrives ? 200 : nil))
        #expect(await rig.broker.openOrders().contains { $0.id == id } == arrives)
        #expect(await !rig.log.since(start).contains { if case .orderCancelled = $0 { true } else { false } }, "It never was an order.")
        await rig.end()
    }

    @Test("The same for a change, and an order that never left is still just not sent")
    func changeLost() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit())
        let start = await rig.log.count
        await rig.gateway.interruptNext("PlaceOrderRequest", .hangUp)
        let error = await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 201))
        }
        #expect(error == .answerUnknown(id: order.id, isChange: true))
        let fate: (Bool, Order?) = try await rig.log.first(from: start) {
            if case .sentOrderResolved(_, order.id, true, let hasArrived, let order) = $0 { (hasArrived, order) } else { nil }
        }
        #expect(!fate.0 && fate.1?.limitPrice == 200, "It works as before.")
        await rig.broker.disconnect()
        await #expect(throws: BrokerError.notConnected) { _ = try await rig.broker.placeOrder(Self.limit()) }
        await rig.end()
    }

    // MARK: - Closing a position (orders-7)

    private static func closing(_ stop: Order) -> BrokerOrderRequest {
        BrokerOrderRequest(
            contract: apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 230, closesPosition: true, cancelsWorkingOrderIds: [stop.id]
        )
    }

    private static func stop(_ rig: BrokerRig) async throws -> Order {
        try await rig.broker.placeOrder(BrokerOrderRequest(contract: apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190))
    }

    @Test("A closing order leaves only when the stop is confirmed cancelled; refused then, the error names the stop that is gone")
    func closeRefused() async throws {
        let rig = try await BrokerRig.connected()
        let stop = try await Self.stop(rig)
        var timing = MockGateway.Timing()
        timing.cancellation = 1
        await rig.gateway.setTiming(timing)
        await rig.gateway.refuseNextOrder(code: 201, text: Self.refusal)
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.closing(stop)) }
        guard case .closeRefused(201, "Margin exceeded", let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(cancelled.map(\.id) == [stop.id])
        let received = await rig.gateway.requests
        let cancel = try #require(received.last { $0.message.name == "CancelOrderRequest" })
        let close = try #require(received.last { $0.message.name == "PlaceOrderRequest" })
        #expect(close.at.timeIntervalSince(cancel.at) >= 1, "It waited for the confirmation.")
        await rig.end()
    }

    @Test("A cancellation that fails, or that nobody answers, stops the closing order", arguments: [true, false])
    func closeStopped(_ isRefused: Bool) async throws {
        let rig = try await BrokerRig.connected { $0.cancelAnswerSeconds = 5 }
        let stop = try await Self.stop(rig)
        let orders = await rig.gateway.requests(named: "PlaceOrderRequest").count
        if isRefused {
            await rig.gateway.refuseNext("CancelOrderRequest", code: 10_148, text: "OrderId \(stop.orderId) that needs to be cancelled cannot be cancelled, state: PreSubmitted.")
        } else {
            await rig.gateway.interruptNext("CancelOrderRequest", .silence)
        }
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.closing(stop)) }
        guard case .closeStopped(let blocking, let reason, let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(blocking.id == stop.id && (reason != nil) == isRefused && cancelled.isEmpty)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == orders, "Nothing was sent.")
        await rig.end()
    }

    @Test("The stop fills while it is being cancelled: the closing order does not go out")
    func stopFillsMeanwhile() async throws {
        let rig = try await BrokerRig.connected()
        let stop = try await Self.stop(rig)
        let orders = await rig.gateway.requests(named: "PlaceOrderRequest").count
        await rig.gateway.interruptNext("CancelOrderRequest", .silence)
        let sent = Task { try await rig.broker.placeOrder(Self.closing(stop)) }
        await rig.gateway.waitForRequest("CancelOrderRequest")
        await rig.gateway.fill(orderId: stop.orderId, price: 189)
        let error = await #expect(throws: BrokerError.self) { _ = try await sent.value }
        guard case .closeStopped? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == orders)
        await rig.end()
    }

    @Test("A part of the stop fills before it is cancelled: the closing order was made for more shares than are left, and stays here")
    func stopFillsInPart() async throws {
        let rig = try await BrokerRig.connected()
        let stop = try await Self.stop(rig)
        var timing = MockGateway.Timing()
        timing.cancellation = 5
        await rig.gateway.setTiming(timing)
        let sent = Task { try await rig.broker.placeOrder(Self.closing(stop)) }
        await rig.gateway.waitForRequest("CancelOrderRequest")
        await rig.gateway.fill(orderId: stop.orderId, shares: 100, price: 189)
        let error = await #expect(throws: BrokerError.self) { _ = try await sent.value }
        guard case .closeStopped(let blocking, _, let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(blocking.filledQuantity == 100)
        #expect(cancelled.map(\.id) == [stop.id], "The rest of it is gone: what is left of the position has no stop (A105).")
        await rig.end()
    }

    // MARK: - Requests without an answer (orders-11, client-7)

    @Test("A preview IB never answers fails after a few seconds and can be asked for again")
    func previewWithoutAnswer() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.previewAnswerSeconds = 10 })
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.previewOrder(Self.limit()) }
        #expect(try await rig.broker.previewOrder(Self.limit()).initMarginAfter != nil)
        await rig.end()
    }

    @Test("The trading days are refused with 162 because another session is active, or not answered at all: the bars come all the same", arguments: [true, false])
    func scheduleRefused(_ isRefused: Bool) async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.requestAnswerSeconds = isRefused ? 1_000_000 : 60 })
        if isRefused {
            await rig.gateway.refuseNext(
                "HistoricalDataRequest", code: 162,
                text: "Historical Market Data Service error message:Trading TWS session is connected from a different IP address"
            )
        } else {
            await rig.gateway.interruptNext("HistoricalDataRequest", .silence)
        }
        let start = await rig.gateway.requests(named: "HistoricalDataRequest").count
        let bars = try await rig.broker.bars(contract: Self.apple, interval: .minute5, query: .latest(), extendedHours: false, keepUpToDate: false)
        #expect(!bars.isEmpty)
        let asked = await rig.gateway.requests(named: "HistoricalDataRequest").dropFirst(start)
        #expect(asked.first?.text("whatToShow") == "SCHEDULE", "The refused one was the question for the days.")
        await rig.end()
    }

    @Test("A message rate error that names a request ends that request", arguments: [100, 101])
    func rateErrorNamesARequest(_ code: Int) async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.refuseNext("ContractDataRequest", code: code, text: "Max rate of messages per second has been exceeded:max=50 rec=51 (1)")
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.contractMetadata(for: Contract.stock("ORCL")) }
        await rig.end()
    }

    // MARK: - The connection has one state (client-4, messages-2)

    @Test("The connection breaks while the broker loads: connecting fails", arguments: [
        "AllOpenOrdersRequest", "CompletedOrdersRequest", "ExecutionRequest", "NewsProvidersRequest"
    ])
    func brokenWhileLoading(_ request: String) async throws {
        let rig = await BrokerRig()
        await rig.gateway.interruptNext(request, .hangUp)
        await #expect(throws: BrokerError.self) { try await rig.broker.connect() }
        #expect(await !rig.broker.connectionState().isConnected)
        try await rig.broker.connect()
        #expect(await rig.broker.connectionState().isConnected)
        await rig.end()
    }

    @Test("It breaks again while a reconnection loads: the attempts go on")
    func brokenWhileReloading() async throws {
        let rig = try await BrokerRig.connected()
        let start = await rig.log.count
        await rig.gateway.interruptNext("CompletedOrdersRequest", .hangUp)
        await rig.gateway.dropConnections()
        _ = try await rig.log.first(from: start) { if case .outageRecovered = $0 { true } else { nil } }
        let order = try await rig.broker.placeOrder(Self.limit())
        #expect(order.status.isWorking, "It really is connected.")
        await rig.end()
    }

    @Test("Disconnect while a reconnection loads stays disconnected")
    func disconnectedWhileReloading() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.interruptNext("CompletedOrdersRequest", .silence)
        let asked = await rig.gateway.requests(named: "CompletedOrdersRequest").count
        await rig.gateway.dropConnections()
        await rig.gateway.waitForRequest("CompletedOrdersRequest", count: asked + 1)
        await rig.broker.disconnect()
        let now = rig.clock.now
        try await rig.until("a minute went by") { rig.clock.now.timeIntervalSince(now) > 60 }
        #expect(await rig.broker.connectionState() == .disconnected)
        await rig.end()
    }

    @Test("A Gateway without IB's servers (2110) is an outage, not a connection; it ends with 1102", arguments: [true, false])
    func outageAtConnect(_ keepsData: Bool) async throws {
        let rig = await BrokerRig()
        await rig.gateway.loseServer()
        async let connected: Void = rig.broker.connect()
        try await rig.until("the outage shows") { await rig.broker.connectionState().isReconnecting }
        try await connected
        await rig.gateway.restoreServer(keepingData: keepsData)
        try await rig.until("it is connected") { await rig.broker.connectionState().isConnected }
        #expect(await rig.broker.positions().count == 8)
        #expect(await rig.broker.accountFigures().netLiquidation > 0)
        #expect(try await rig.broker.placeOrder(Self.limit()).status.isWorking)
        await rig.end()
    }

    @Test("IB's servers go away while the broker loads (1100): an outage, and everything is read when they are back", arguments: [true, false])
    func outageWhileLoading(_ keepsData: Bool) async throws {
        let rig = await BrokerRig()
        await rig.gateway.interruptNext("ExecutionRequest", .silence)
        async let connected: Void = rig.broker.connect()
        await rig.gateway.waitForRequest("ExecutionRequest")
        await rig.gateway.loseServer()
        try await connected
        #expect(await rig.broker.connectionState().isReconnecting)
        await rig.gateway.restoreServer(keepingData: keepsData)
        try await rig.until("it is connected") { await rig.broker.connectionState().isConnected }
        #expect(await rig.broker.positions().count == 8)
        #expect(await !rig.broker.openOrders().isEmpty)
        await rig.end()
    }

    // MARK: - Positions of a new connection (client-5, messages-1)

    @Test("A position that ended while Keel was away is gone after the reconnection", arguments: [0, 1, 2])
    func positionGone(_ way: Int) async throws {
        let rig = try await BrokerRig.connected()
        #expect(await rig.broker.positions().contains { $0.contract.symbol == "AAPL" })
        let conId = try #require(await rig.gateway.market.instrument("AAPL")?.id)
        let start = await rig.log.count
        switch way {
        case 0:
            await rig.gateway.forgetPosition(conId: conId)
            await rig.gateway.dropConnections()
        case 1:
            await rig.broker.disconnect()
            await rig.gateway.forgetPosition(conId: conId)
            try await rig.broker.connect()
        default:
            await rig.gateway.loseServer()
            await rig.gateway.forgetPosition(conId: conId)
            await rig.gateway.restoreServer(keepingData: false)
        }
        if way != 1 { _ = try await rig.log.first(from: start) { if case .outageRecovered = $0 { true } else { nil } } }
        try await rig.until("it is gone") { await rig.broker.positions().count == 7 }
        let told: [Position] = try await rig.log.first(from: start) {
            if case .positionsUpdated(_, let all) = $0, all.count == 7 { all } else { nil }
        }
        #expect(!told.contains { $0.contract.symbol == "AAPL" })
        await rig.end()
    }

    // MARK: - Messages Keel does not know (messages-3)

    @Test("A bond in the account is left out, and the connection holds")
    func bond() async throws {
        let rig = await BrokerRig()
        await rig.gateway.hold(bond: 500_001, "T", 10, cost: 995)
        try await rig.broker.connect()
        #expect(await rig.broker.positions().count == 8)
        #expect(await rig.gateway.requests(named: "ContractDataRequest").allSatisfy { $0.group("contract")?.integer("conId") != 500_001 })
        #expect(await rig.broker.gatewayInfo().unreadMessages == 0)
        // A message with a sound frame that Keel does not know: counted, and nothing else happens.
        await rig.gateway.say(WireMessage("BondContractData", ["reqId": 1, "contract": WireMessage("Contract", ["conId": 500_001])]))
        try await rig.until("it is counted") { await rig.broker.gatewayInfo().unreadMessages == 1 }
        #expect(try await rig.broker.placeOrder(Self.limit()).status.isWorking)
        await rig.end()
    }

    // MARK: - Another currency (messages-4)

    @Test("An account that is not kept in dollars is refused with a sentence, and no figure of it is shown")
    func otherCurrency() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.account.currency = "HKD"
        let rig = await BrokerRig(scenario)
        let error = await #expect(throws: BrokerError.self) { try await rig.broker.connect() }
        #expect(error?.description.contains("HKD") == true)
        #expect(await rig.broker.gatewayInfo().problem == .notInDollars)
        #expect(await !rig.broker.connectionState().isConnected)
        #expect(await rig.broker.accountFigures(of: .sample) == nil)
        #expect(await !rig.log.since(0).contains { if case .accountUpdated = $0 { true } else { false } })
        await rig.end()
    }

    // MARK: - Fills that change (messages-5, money-4)

    @Test("A commission that comes late and a corrected price reach the app as changes of the fill it knows")
    func changedFill() async throws {
        let rig = try await BrokerRig.connected { $0.commissionSeconds = 2 }
        var timing = MockGateway.Timing()
        timing.commission = 5
        await rig.gateway.setTiming(timing)
        let start = await rig.log.count
        await rig.gateway.trade("AAPL", price: 222)
        let order = try await rig.broker.placeOrder(Self.limit(.sell, 5, 400))
        await rig.gateway.fill(orderId: order.orderId, price: 400)
        let first: OrderExecution = try await rig.log.first(from: start) { if case .executionRecorded(let fill) = $0 { fill } else { nil } }
        #expect(first.commission == nil && first.price == 400)
        let paid: OrderExecution = try await rig.log.first(from: start) { if case .executionUpdated(let fill) = $0 { fill } else { nil } }
        #expect(paid.execId == first.execId && paid.commission != nil && paid.realizedPnL != nil)
        await rig.gateway.correctFill(orderId: order.orderId, price: 399.5)
        let corrected: OrderExecution = try await rig.log.first(from: start) {
            if case .executionUpdated(let fill) = $0, fill.price == 399.5 { fill } else { nil }
        }
        #expect(corrected.execId != first.execId && corrected.orderId == order.orderId)
        #expect(await rig.log.since(start).count { if case .executionRecorded = $0 { true } else { false } } == 1, "Told as new only once.")
        #expect(await rig.broker.executions().count { $0.orderId == order.orderId } == 1)
        await rig.end()
    }
}

/// Orders go first, and a burst of refusals slows the queue once.
@Suite("A33: the pace of the messages", .timeLimit(.minutes(1)))
struct PacingOfOrdersTests {
    private static func filled(_ clock: TestClock) async throws -> PacingScheduler {
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 10), clock: clock)
        for _ in 0..<10 { try await pacing.acquire(for: .reqPositions) }
        return pacing
    }

    @Test("A cancellation goes out in the next free place, before a hundred requests that wait")
    func ordersFirst() async throws {
        let clock = TestClock()
        let pacing = try await Self.filled(clock)
        let order = AsyncStream.makeStream(of: String.self)
        let bulk = (0..<100).map { _ in
            Task {
                try await pacing.acquire(for: .reqPositions)
                order.continuation.yield("bulk")
            }
        }
        while await pacing.queuedGeneralMessageCount < 100 { await Task.yield() }
        let cancel = Task {
            try await pacing.acquire(for: .cancelOrder(IBCancelOrderRequest(orderId: 7)))
            order.continuation.yield("cancel")
        }
        while await pacing.queuedGeneralMessageCount < 101 { await Task.yield() }
        clock.advance(seconds: 1.51)
        try await cancel.value
        #expect(await pacing.queuedGeneralMessageCount >= 91, "Nine places at most were left for the others.")
        for task in bulk { task.cancel() }
    }

    @Test("Three errors 100 within a second halve the rate once; after a quiet time it is back, but after a second burst only to a half")
    func oneBurst() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(clock: clock)
        for _ in 0..<3 { await pacing.noteMaxRateExceeded() }
        #expect(await pacing.metrics().currentMaxMessagesPerSecond == 22)
        clock.advance(seconds: 2)
        await pacing.noteMaxRateExceeded()
        #expect(await pacing.metrics().currentMaxMessagesPerSecond == 11)
        clock.advance(seconds: 60)
        #expect(await pacing.metrics().currentMaxMessagesPerSecond == 22, "IB ends the session at the third time.")
        await pacing.resetMessageRate()
        #expect(await pacing.metrics().currentMaxMessagesPerSecond == 45, "A new session begins anew.")

        await pacing.noteMaxRateExceeded()
        clock.advance(seconds: 60)
        #expect(await pacing.metrics().currentMaxMessagesPerSecond == 45, "Once is forgiven.")
    }
}
