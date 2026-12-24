import Foundation
import KeelDomain
@testable import KeelIB
import KeelMock
import Testing

/// A105: a closing order leaves when everything it takes the place of is gone and the position is still there. Over the mock gateway.
@Suite("A105: the way of a closing order out of Keel", .timeLimit(.minutes(2)))
struct ClosingOverTheGatewayTests {
    /// 300 are held at the start.
    private static let apple = try! Contract.stock("AAPL")

    private static func stop(_ rig: BrokerRig) async throws -> Order {
        try await rig.broker.placeOrder(BrokerOrderRequest(contract: apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190))
    }

    private static func closing(_ names: [String], quantity: Int = 300, limit: Double? = 230) -> BrokerOrderRequest {
        BrokerOrderRequest(
            contract: apple, side: .sell, orderType: "LMT", quantity: quantity, limitPrice: limit, closesPosition: true, cancelsWorkingOrderIds: names
        )
    }

    private static func sent(_ rig: BrokerRig) async -> Int { await rig.gateway.requests(named: "PlaceOrderRequest").count }

    private static func held(_ rig: BrokerRig) async -> Decimal {
        await rig.broker.currentPositions().first { $0.contract.id == apple.id }?.quantity ?? 0
    }

    // MARK: 1

    @Test("A strategy as IBKR sends it back sells the held call: named, it is gone before the call is sold; one that is not Keel's stays", arguments: [true, false])
    func strategyOnTheCall(_ isKeels: Bool) async throws {
        let rig = try await BrokerRig.connected()
        let low = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 220, right: .call)
        let high = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 230, right: .call)
        func spread(_ side: OrderSide, _ limit: Double) throws -> BrokerOrderRequest {
            BrokerOrderRequest(
                contract: Self.apple, comboLegs: [
                    try ComboOrderLeg(conId: 0, ratio: 1, side: side, contract: low),
                    try ComboOrderLeg(conId: 0, ratio: 1, side: side == .sell ? .buy : .sell, contract: high)
                ],
                side: side, orderType: "LMT", quantity: 2, limitPrice: limit
            )
        }
        let entry = try await rig.broker.placeOrder(try spread(.buy, 5.20))
        await rig.gateway.fill(orderId: entry.orderId, price: 5.20, venue: "CBOE")
        try await rig.until("two calls are held") { await rig.broker.currentPositions().contains { $0.contract.id == low.id && $0.quantity == 2 } }
        _ = try await rig.broker.placeOrder(try spread(.sell, 9))
        let strategy = try #require(await rig.broker.openOrders().first { $0.isCombo })
        #expect(strategy.effects(on: low) == [OrderEffect(side: .sell, quantity: 2)] && strategy.effects(on: high) == [OrderEffect(side: .buy, quantity: 2)])
        #expect(!strategy.works(on: Self.apple))
        let start = await rig.gateway.requests.count
        _ = try await rig.broker.placeOrder(BrokerOrderRequest(
            contract: low, side: .sell, orderType: "LMT", quantity: 2, limitPrice: 12, closesPosition: true, cancelsWorkingOrderIds: isKeels ? [strategy.id] : []
        ))
        let asked = await rig.gateway.requests.dropFirst(start).map(\.message.name).filter { $0 == "CancelOrderRequest" || $0 == "PlaceOrderRequest" }
        #expect(asked == (isKeels ? ["CancelOrderRequest", "PlaceOrderRequest"] : ["PlaceOrderRequest"]))
        #expect(await rig.broker.openOrders().contains { $0.id == strategy.id } == !isKeels)
        await rig.end()
    }

    // MARK: 2

    /// Buys 100 with a stop and a target.
    private static func entry(_ rig: BrokerRig) async throws -> (order: Order, all: [String]) {
        let entry = try await rig.broker.placeOrder(BrokerOrderRequest(
            contract: apple, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 200, bracket: BrokerBracketAttachment(stopPrice: 190, targetPrice: 260)
        ))
        try await rig.until("the three orders are there") {
            await rig.broker.openOrders().count { $0.id == entry.id || $0.parentId == entry.orderId } == 3
        }
        return (entry, await rig.broker.openOrders().filter { $0.id == entry.id || $0.parentId == entry.orderId }.map(\.id))
    }

    @Test("Stop and target of an entry that filled in part, or not at all: the closing order leaves after all three have ended", arguments: [40, 0])
    func entryInPart(_ filled: Int) async throws {
        let rig = try await BrokerRig.connected()
        let (entry, names) = try await Self.entry(rig)
        if filled > 0 {
            await rig.gateway.fill(orderId: entry.orderId, shares: Decimal(filled), price: 200)
            try await rig.until("the position has it") { await Self.held(rig) == Decimal(300 + filled) }
        }
        let start = await rig.gateway.requests.count
        let order = try await rig.broker.placeOrder(Self.closing(names, quantity: 300 + filled))
        let left = await rig.broker.openOrders().filter { names.contains($0.id) }
        #expect(left.isEmpty, "\(left.map(\.id))")
        let asked = await rig.gateway.requests.dropFirst(start).map(\.message.name)
        #expect(asked.count { $0 == "CancelOrderRequest" } == (filled > 0 ? 3 : 1), "What goes with the entry is not cancelled once more.")
        #expect(asked.last { $0 == "CancelOrderRequest" || $0 == "PlaceOrderRequest" } == "PlaceOrderRequest")
        #expect(await rig.broker.openOrders().contains { $0.id == order.id })
        await rig.end()
    }

    @Test("The entry fills just before Confirm: its stop and its target are cancelled although they still look held")
    func entryFillsBefore() async throws {
        let rig = try await BrokerRig.connected()
        let (entry, names) = try await Self.entry(rig)
        await rig.gateway.fill(orderId: entry.orderId, price: 200)
        try await rig.until("the position has it") { await Self.held(rig) == 400 }
        _ = try await rig.broker.placeOrder(Self.closing(names.filter { $0 != entry.id }, quantity: 400))
        #expect(await rig.broker.openOrders().allSatisfy { !names.contains($0.id) })
        await rig.end()
    }

    @Test("A stop of the entry that does not go keeps the closing order here, and is named")
    func heldStopStays() async throws {
        let rig = try await BrokerRig.connected { $0.cancelAnswerSeconds = 5 }
        let (entry, names) = try await Self.entry(rig)
        await rig.gateway.fill(orderId: entry.orderId, shares: 40, price: 200)
        try await rig.until("the position has it") { await Self.held(rig) == 340 }
        let orders = await Self.sent(rig)
        // The entry goes; of the two others one cancel stays without an answer.
        let sent = Task { try await rig.broker.placeOrder(Self.closing(names, quantity: 340)) }
        await rig.gateway.waitForRequest("CancelOrderRequest")
        await rig.gateway.interruptNext("CancelOrderRequest", .silence)
        let error = await #expect(throws: BrokerError.self) { _ = try await sent.value }
        guard case .closeStopped(let blocking, nil, let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(blocking.id != entry.id && names.contains(blocking.id) && cancelled.contains { $0.id == entry.id })
        #expect(await Self.sent(rig) == orders)
        await rig.end()
    }

    // MARK: 3

    @Test("Another program sells the shares while Keel waits for the end of its stop: the closing order stays here and the stop is named")
    func soldElsewhere() async throws {
        let rig = try await BrokerRig.connected()
        let stop = try await Self.stop(rig)
        let foreign = try #require(await rig.gateway.addForeignOrder("AAPL", "SELL", 300, "LMT", limit: 240))
        var timing = MockGateway.Timing()
        timing.cancellation = 5
        await rig.gateway.setTiming(timing)
        let orders = await Self.sent(rig)
        let sent = Task { try await rig.broker.placeOrder(Self.closing([stop.id])) }
        await rig.gateway.waitForRequest("CancelOrderRequest")
        await rig.gateway.fill(permId: foreign, price: 240)
        let error = await #expect(throws: BrokerError.self) { _ = try await sent.value }
        #expect(error == .closeNotSent(why: .invalidOrderRequest(BrokerError.positionChanged), cancelled: error?.cancelledByClosing ?? []))
        #expect(error?.cancelledByClosing.map(\.id) == [stop.id])
        #expect(await Self.sent(rig) == orders)
        await rig.end()
    }

    @Test("The stop has filled and is gone from the list, named by the review or not: nothing leaves", arguments: [true, false])
    func stopFilledBefore(_ isNamed: Bool) async throws {
        let rig = try await BrokerRig.connected { $0.settleSeconds = 2 }
        let stop = try await Self.stop(rig)
        let start = await rig.log.count
        let orders = await Self.sent(rig)
        await rig.gateway.fill(orderId: stop.orderId, price: 189)
        // As soon as the order is told as filled, whatever the position says by then.
        _ = try await rig.log.first(from: start) { if case .orderUpdated(let order) = $0, order.status == .filled { true } else { nil } }
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.closing(isNamed ? [stop.id] : [])) }
        #expect(await Self.sent(rig) == orders)
        await rig.end()
    }

    @Test("A fill that the position does not show yet holds a closing order back until the position comes, or for three seconds")
    func fillAheadOfThePosition() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.noteFill(of: Self.apple, at: rig.clock.now)
        let before = rig.clock.now
        _ = try await rig.broker.placeOrder(Self.closing([]))
        #expect(rig.clock.now.timeIntervalSince(before) >= IBBroker.patienceWithPosition)
        await rig.end()
    }

    @Test("The position comes while the closing order waits for it: the order goes on at once, or stays when the position is smaller now", arguments: ["BUY", "SELL"])
    func positionFollowsTheFill(_ side: String) async throws {
        let rig = try await BrokerRig.connected()
        let foreign = try #require(await rig.gateway.addForeignOrder("AAPL", side, 10, "LMT", limit: 240))
        let orders = await Self.sent(rig)
        await rig.broker.noteFill(of: Self.apple, at: rig.clock.now)
        let before = rig.clock.now
        let sent = Task { try await rig.broker.placeOrder(Self.closing([])) }
        await rig.gateway.fill(permId: foreign, price: 240)
        if side == "BUY" {
            _ = try await sent.value
            #expect(await Self.sent(rig) == orders + 1)
        } else {
            await #expect(throws: BrokerError.invalidOrderRequest(BrokerError.positionChanged)) { _ = try await sent.value }
            #expect(await Self.sent(rig) == orders)
        }
        #expect(rig.clock.now.timeIntervalSince(before) <= 2 * IBBroker.patienceWithPosition, "It waits for the position, not for longer.")
        await rig.end()
    }

    @Test("A fill that is told once more is no new one, and an old one holds nothing back; the clock of this Mac may be ahead of IBKR's")
    func onlyNewFillsCount() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.noteFill(of: Self.apple, at: rig.clock.now.addingTimeInterval(-600))
        #expect(await rig.broker.fillsAheadOfPosition.isEmpty)
        await rig.broker.noteFill(of: Self.apple, at: rig.clock.now.addingTimeInterval(-8))
        #expect(await rig.broker.fillsAheadOfPosition.count == 1)
        await rig.end()
    }

    // MARK: 4

    @Test("The connection breaks after the cancel of the stop has left: nobody says that it could not be cancelled")
    func cancelWithoutAWord() async throws {
        let rig = try await BrokerRig.connected { $0.autoReconnect = false }
        let stop = try await Self.stop(rig)
        await rig.gateway.interruptNext("CancelOrderRequest", .hangUpUnheard)
        let error = await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.closing([stop.id])) }
        guard case .closeStopped(let blocking, let reason, let cancelled)? = error else { Issue.record("\(String(describing: error))"); return }
        #expect(blocking.id == stop.id && reason == nil && cancelled.isEmpty, "\(reason ?? "")")
        await rig.end()
    }

    // MARK: 5

    @Test("A limit order without a limit is refused before anything is cancelled, and is not previewed either")
    func noLimit() async throws {
        let rig = try await BrokerRig.connected()
        let stop = try await Self.stop(rig)
        let orders = await Self.sent(rig)
        let refusal = BrokerError.invalidOrderRequest(BrokerError.limitMissing)
        await #expect(throws: refusal) { _ = try await rig.broker.placeOrder(Self.closing([stop.id], limit: nil)) }
        await #expect(throws: refusal) { _ = try await rig.broker.placeOrder(Self.closing([stop.id], limit: 0)) }
        await #expect(throws: refusal) { _ = try await rig.broker.previewOrder(Self.closing([stop.id], limit: nil)) }
        #expect(await Self.sent(rig) == orders)
        #expect(await rig.gateway.requests(named: "CancelOrderRequest").isEmpty)
        #expect(await rig.broker.openOrders().contains { $0.id == stop.id })
        await rig.end()
    }
}
