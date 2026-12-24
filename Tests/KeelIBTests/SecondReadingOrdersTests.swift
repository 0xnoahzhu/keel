import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire
import Testing

/// A83: what IBKR answers to a change, to an order that it takes back, and to a closing order beside a preview (`READ-2.md`).
@Suite("A83: what IBKR says about an order is told once, and where it belongs", .timeLimit(.minutes(2)))
struct SecondReadingOrdersTests {
    private static let apple = BrokerRig.apple
    private static let limit = BrokerOrderRequest(contract: apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)

    /// What Keel makes of a code that it does not know.
    private static let words = "IBKR (9999): This cannot be done"

    private static func isNotice(_ event: BrokerEvent) -> Bool {
        if case .orderNotice(_, _, 9_999, _, _) = event { true } else { false }
    }

    /// Sends the change of a working order that IBKR does not answer by itself, and waits until it has left.
    private static func changing(_ rig: BrokerRig, _ order: Order) async throws -> Task<Order, any Error> {
        let before = await rig.gateway.requests(named: "PlaceOrderRequest").count
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        let change = Task { try await rig.broker.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: 201), in: order.accountId) }
        try await rig.until("the change left") { await rig.gateway.requests(named: "PlaceOrderRequest").count > before }
        return change
    }

    // MARK: - A change (OUT2-3, ORD2-1)

    @Test("A code without a meaning, and then the changed order: the change succeeded, and the words are a notice")
    func warningOnAChange() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit)
        let start = await rig.log.count
        let change = try await Self.changing(rig, order)
        await rig.gateway.notify(9_999, "Something to know about this change.", id: order.orderId)
        try await rig.until("the words are kept") { await rig.broker.changeDoubts.isEmpty == false }
        await rig.gateway.show(orderId: order.orderId, clientId: order.clientId, ["lmtPrice": 201.0])
        #expect(try await change.value.limitPrice == 201)
        _ = try await rig.log.first(from: start) { Self.isNotice($0) ? true : nil }
        #expect(await rig.log.since(start).filter(Self.isNotice).count == 1)
        await rig.end()
    }

    @Test("The same code, and the list still has the old order: the change is refused, with IBKR's words and without a second notice")
    func refusalOfAChange() async throws {
        let rig = try await BrokerRig.connected { $0.orderAnswerSeconds = 3 }
        let order = try await rig.broker.placeOrder(Self.limit)
        let start = await rig.log.count
        let change = try await Self.changing(rig, order)
        await rig.gateway.notify(9_999, "This cannot be done.", id: order.orderId)
        let error = await #expect(throws: BrokerError.self) { _ = try await change.value }
        #expect(error == .changeRefused(id: order.id, code: 9_999, reason: Self.words))
        #expect(await !rig.log.since(start).contains(where: Self.isNotice))
        #expect(await rig.broker.openOrders().first { $0.id == order.id }?.limitPrice == 200)
        await rig.end()
    }

    @Test("A plain refusal of a change ends the wait at once", arguments: [201, 104])
    func plainRefusal(_ code: Int) async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit)
        let change = try await Self.changing(rig, order)
        let start = rig.clock.now
        await rig.gateway.notify(code, "Order rejected - reason:No", id: order.orderId)
        let error = await #expect(throws: BrokerError.self) { _ = try await change.value }
        guard case .changeRefused(_, code, _)? = error else { Issue.record("\(String(describing: error))"); return }
        // Without the code in the classifier the answer comes after the 100,000 seconds of this broker.
        #expect(rig.clock.now.timeIntervalSince(start) < 50_000)
        await rig.end()
    }

    // MARK: - An order that comes back refused (ORD2-6)

    @Test("A code without a meaning, and then the order inactive without a reason: the words are the reason, told once", arguments: [true, false])
    func inactive(_ hasReasonOfItsOwn: Bool) async throws {
        let rig = try await BrokerRig.connected { $0.orderAnswerSeconds = 6 }
        let (start, before) = (await rig.log.count, await rig.gateway.requests(named: "PlaceOrderRequest").count)
        await rig.gateway.interruptNext("PlaceOrderRequest", .silence)
        let placing = Task { try await rig.broker.placeOrder(Self.limit) }
        try await rig.until("it left") { await rig.gateway.requests(named: "PlaceOrderRequest").count > before }
        let number = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last?.integer("orderId"))
        await rig.gateway.notify(9_999, "This cannot be done.", id: number)
        try await rig.until("the words are kept") { await rig.broker.doubts.isEmpty == false }
        let reason = hasReasonOfItsOwn ? "Another reason" : nil
        await rig.gateway.showInactive(orderId: number, clientId: await rig.broker.gatewayInfo().clientId, reason: reason)
        let error = await #expect(throws: BrokerError.self) { _ = try await placing.value }
        #expect(error == .orderRejected(code: hasReasonOfItsOwn ? nil : 9_999, reason: reason ?? Self.words))
        let news = await rig.log.since(start)
        let told = news.compactMap { if case .orderRejected(_, _, let code, let reason) = $0 { "\(code ?? 0) \(reason)" } else { nil } }
        #expect(told == [hasReasonOfItsOwn ? "0 Another reason" : "9999 \(Self.words)"])
        #expect(news.contains(where: Self.isNotice) == hasReasonOfItsOwn)
        await rig.end()
    }

    // MARK: - Numbers (OUT2-X1)

    @Test("The mock refuses the number of a new order that is not above the last one it saw from this client")
    func lowerNumber() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(Self.limit)
        _ = try await rig.broker.previewOrder(Self.limit)
        #expect(await rig.gateway.errors(ofNumber: order.orderId + 1) == [103], "The preview had it.")
        #expect(await rig.gateway.errors(ofNumber: order.orderId + 2) == [])
        await rig.end()
    }

    @Test("A preview that leaves while a closing order waits for the cancel of its stop does not take its number")
    func closeBesideAPreview() async throws {
        let rig = try await BrokerRig.connected()
        var timing = MockGateway.Timing.immediate
        timing.cancellation = 2
        await rig.gateway.setTiming(timing)
        let stop = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190))
        let closing = Task {
            try await rig.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 260, closesPosition: true,
                cancelsWorkingOrderIds: [stop.id]
            ))
        }
        _ = await rig.gateway.waitForRequest("CancelOrderRequest")
        _ = try await rig.broker.previewOrder(Self.limit)
        let closed = try await closing.value
        #expect(closed.status.isWorking)
        let sent = await rig.gateway.requests(named: "PlaceOrderRequest").suffix(2)
        #expect(sent.map { $0.group("order")?.flag("whatIf") } == [true, false])
        #expect(sent.compactMap { $0.integer("orderId") } == [stop.orderId + 1, stop.orderId + 2])
        await rig.end()
    }

    @Test("Orders with their parts and previews sent at the same moment leave in the order of their numbers")
    func numbersLeaveInTurn() async throws {
        let rig = try await BrokerRig.connected()
        let bracket = BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180,
            bracket: BrokerBracketAttachment(stopPrice: 170, stopOrderType: "STP", targetPrice: 250)
        )
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask { _ = try await rig.broker.placeOrder(bracket) }
                group.addTask { _ = try await rig.broker.previewOrder(Self.limit) }
            }
            try await group.waitForAll()
        }
        let numbers = await rig.gateway.requests(named: "PlaceOrderRequest").compactMap { $0.integer("orderId") }
        #expect(numbers.count == 24 && numbers == numbers.sorted())
        await rig.end()
    }

    // MARK: - An answer that came late (OUT2-X4, ORD2-X2)

    @Test("An order that IBKR showed late ends as cancelled; one that it never showed ends as unknown", arguments: [true, false])
    func lateEcho(_ isShown: Bool) throws {
        var registry = IBOrderRegistry(accountId: "DU0000000")
        let (book, now) = (IBContractBook(), Date(timeIntervalSince1970: 1_797_000_000))
        func wire(_ type: String) -> IBWireOrder { IBWireOrder(action: "BUY", totalQuantity: 10, orderType: type, lmtPrice: 200, auxPrice: 190, tif: "DAY") }
        func echo(_ orderId: Int32, _ type: String) -> IBOpenOrderEvent {
            var order = wire(type)
            (order.permId, order.orderId, order.clientId) = (Int64(900 + orderId), orderId, 0)
            var state = IBWireOrderState()
            state.status = "Submitted"
            return IBOpenOrderEvent(orderId: orderId, contract: IBContractMapper.wire(Self.apple), order: order, orderState: state)
        }
        for (id, type) in [(Int32(5), "LMT"), (6, "STP"), (7, "LMT")] {
            _ = try registry.register(orderId: id, clientId: 0, contract: IBContractMapper.wire(Self.apple), wire: wire(type), book: book)
        }
        _ = registry.apply(echo(5, "LMT"), ownClientId: 0, at: now, book: book)
        // The entry and its stop were sent together; the third order is on its way at the same moment.
        registry.doubtUnanswered([5, 6], book: book)
        #expect(registry["order-7"]?.isAcknowledged == false)
        if isShown {
            _ = registry.apply(echo(6, "STP"), ownClientId: 0, at: now, book: book)
            let status = IBOrderStatusEvent(orderId: 6, status: "Cancelled", filled: 0, remaining: 10, avgFillPrice: 0, permId: 906, parentId: 0, lastFillPrice: 0, clientId: 0, whyHeld: "", mktCapPrice: 0)
            _ = registry.apply(status, ownClientId: 0, at: now, book: book)
        } else {
            for _ in 0..<2 { _ = registry.sweep(listed: [echo(5, "LMT")], ownClientId: 0, at: now, book: book) }
        }
        let words = try #require(registry["order-6"]?.finished?.statusText)
        #expect(isShown ? words == "Cancelled" : words.contains("does not know"), "\(words)")
    }
}

extension MockGateway {
    /// The working order as the Gateway shows it with these fields.
    fileprivate func show(orderId: Int, clientId: Int, _ fields: [String: Double]) {
        guard var booked = book.order(orderId, of: clientId) else { return }
        for (name, value) in fields { booked.order.set(name, value) }
        say(orderMessage(booked))
        say(statusMessage(booked))
    }

    /// An order that comes back inactive, with or without a reason.
    fileprivate func showInactive(orderId: Int, clientId: Int, reason: String?) {
        guard let apple = market.instrument("AAPL") else { return }
        var state = WireMessage("OrderState", ["status": "Inactive"])
        if let reason { state.set("rejectReason", reason) }
        say(WireMessage("OpenOrder", [
            "orderId": orderId, "contract": apple.contract(exchange: "SMART"), "order": WireMessage("Order", [
                "clientId": clientId, "orderId": orderId, "permId": 777_000_111, "account": market.accountId, "action": "BUY",
                "totalQuantity": Decimal(5), "orderType": "LMT", "lmtPrice": 200.0, "tif": "DAY"
            ]), "orderState": state
        ]))
    }

    /// The errors that a new order under this number is answered with.
    fileprivate func errors(ofNumber orderId: Int) -> [Int] {
        guard let apple = market.instrument("AAPL"), let client = sessions.values.first?.clientId else { return [] }
        let effects = book.place(
            orderId: orderId, clientId: client, contract: apple.contract(exchange: "SMART"),
            order: WireMessage("Order", ["action": "BUY", "totalQuantity": Decimal(1), "orderType": "LMT", "lmtPrice": 200.0]),
            in: market, serverVersion: 228, at: clock.now
        )
        return effects.compactMap { if case .error(_, _, let code, _) = $0 { code } else { nil } }
    }
}
