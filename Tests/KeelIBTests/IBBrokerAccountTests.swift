import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// Whose an answer is (`PLAN.md` A49): a Gateway signed in to another account, one with several, and what comes too late.
@Suite("A49: one account at a time over IB Gateway", .timeLimit(.minutes(2)))
struct IBBrokerAccountTests {
    private static let other: AccountNumber = "U0000001"
    private static let second: AccountNumber = "DU0000009"
    private static let order = BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200)

    /// The same market, another account: two holdings and no orders.
    private static var otherDay: WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.accountId = other.text
        scenario.positions = Array(scenario.positions.prefix(2))
        (scenario.workingOrders, scenario.finishedOrders, scenario.fills) = ([], [], [])
        return scenario
    }

    private static var twoAccounts: WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.cashAccounts = [(second.text, 10_000)]
        return scenario
    }

    private static func isConnected(to number: AccountNumber) -> @Sendable (BrokerEvent) -> Bool? {
        { if case .connectionChanged(let state) = $0, state.accountId == number { true } else { nil } }
    }

    /// Every account that the events after the new connection name.
    private static func accounts(in events: [BrokerEvent], after number: AccountNumber) -> Set<AccountNumber> {
        guard let start = events.firstIndex(where: { isConnected(to: number)($0) == true }) else { return [] }
        return Set(events[start...].compactMap(\.accountId))
    }

    @Test("Somebody signs in to another account in the Gateway: the broker names it, and nothing it tells from then on is of the first one")
    func signedInToAnother() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.admitsLiveAccounts = true })
        #expect(await rig.broker.positions(of: .sample).count == 8)
        #expect(await !rig.broker.openOrders(of: .sample).isEmpty)
        let start = await rig.log.count
        await rig.gateway.signIn(to: Self.otherDay)
        _ = try await rig.log.first(from: start, Self.isConnected(to: Self.other))
        let state = await rig.broker.connectionState()
        #expect(state.accountId == Self.other && state.mode == .live)
        #expect(await rig.broker.gatewayInfo().accountMode == .live)
        #expect(await rig.broker.positions(of: Self.other).count == 2)
        #expect(await rig.broker.openOrders(of: Self.other).isEmpty)
        #expect(await rig.broker.executions(of: Self.other).isEmpty)
        #expect(await rig.broker.completedOrders(of: Self.other).isEmpty)
        #expect(await rig.broker.accountFigures(of: Self.other)?.accountId == Self.other)
        // Of the first one there is nothing any more, whoever asks.
        #expect(await rig.broker.positions(of: .sample).isEmpty)
        #expect(await rig.broker.openOrders(of: .sample).isEmpty)
        #expect(await rig.broker.accountFigures(of: .sample) == nil)
        #expect(await rig.broker.executions(of: .sample).isEmpty)

        _ = try await rig.after { await rig.gateway.trade("AAPL", price: 231) } until: { if case .accountPnLUpdated = $0 { true } else { nil } }
        #expect(await Self.accounts(in: rig.log.since(start), after: Self.other) == [Self.other])
        await rig.end()
    }

    @Test("The answer about an order was lost, and the Gateway comes back with another account: nobody says that the order never arrived")
    func lostAnswer() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.admitsLiveAccounts = true })
        let start = await rig.log.count
        await rig.gateway.interruptNext("PlaceOrderRequest", .hangUp)
        let sending = Task { try await rig.broker.placeOrder(Self.order) }
        await rig.gateway.waitForRequest("PlaceOrderRequest")
        await rig.gateway.signIn(to: Self.otherDay)
        let error = await #expect(throws: BrokerError.self) { _ = try await sending.value }
        guard case .answerUnknown? = error else { Issue.record("\(String(describing: error))"); return }
        _ = try await rig.log.first(from: start, Self.isConnected(to: Self.other))
        _ = try await rig.after { await rig.gateway.trade("AAPL", price: 231) } until: { if case .accountPnLUpdated = $0 { true } else { nil } }
        let told = await rig.log.since(start)
        #expect(!told.contains { if case .sentOrderResolved = $0 { true } else { false } })
        #expect(!told.contains { if case .orderCancelled = $0 { true } else { false } })
        #expect(Self.accounts(in: told, after: Self.other) == [Self.other])
        await rig.end()
    }

    @Test("A Gateway with two accounts shows the one that was picked, on the same connection, and the first one again as it was")
    func severalAccounts() async throws {
        let rig = try await BrokerRig.connected(Self.twoAccounts)
        #expect(await rig.broker.accounts().map(\.number) == [.sample, Self.second])
        let positions = await rig.broker.positions(of: .sample)
        let orders = await rig.broker.openOrders(of: .sample).map(\.id)
        #expect(await rig.broker.connectionState().accountId == .sample && positions.count == 8 && !orders.isEmpty)

        let starts = await rig.gateway.requests(named: "StartApiRequest").count
        let start = await rig.log.count
        try await rig.broker.showAccount(Self.second)
        #expect(await rig.broker.connectionState().accountId == Self.second)
        #expect(await rig.broker.accountFigures(of: Self.second)?.netLiquidation == 10_000)
        #expect(await rig.broker.positions(of: Self.second).isEmpty)
        #expect(await rig.broker.openOrders(of: Self.second).isEmpty)
        #expect(await rig.broker.completedOrders(of: Self.second).isEmpty)
        #expect(await rig.broker.executions(of: Self.second).isEmpty)
        #expect(await rig.gateway.requests(named: "StartApiRequest").count == starts, "The market data goes on.")

        // The orders and the prices of the first account go on at IBKR. Nothing of it is told.
        let working = try #require(Self.twoAccounts.workingOrders.first { $0.conId == 265_598 } ?? Self.twoAccounts.workingOrders.first)
        await rig.gateway.fill(permId: working.permId, price: 200)
        await rig.gateway.trade("AAPL", price: 231)
        let returning = await rig.log.count
        try await rig.broker.showAccount(.sample)
        _ = try await rig.log.first(from: returning, Self.isConnected(to: .sample))
        let told = await rig.log.since(start)
        let back = try #require(told.lastIndex { Self.isConnected(to: .sample)($0) == true })
        let there = told[..<back]
        #expect(Self.accounts(in: Array(there), after: Self.second) == [Self.second])
        #expect(!there.contains { if case .executionRecorded = $0 { true } else { false } })
        // Back in the first one: all of it, with what happened meanwhile.
        #expect(await rig.broker.positions(of: .sample).count >= positions.count - 1)
        #expect(await rig.broker.openOrders(of: .sample).count == orders.count - 1)
        #expect(await rig.broker.executions(of: .sample).contains { $0.price == 200 })
        await rig.end()
    }

    @Test("An account that the Gateway is not signed in to cannot be reached; the connection is not left standing with the wrong one")
    func unreachable() async throws {
        let rig = try await BrokerRig.connected()
        await #expect(throws: BrokerError.accountNotReachable(Self.other)) { try await rig.broker.showAccount(Self.other) }
        #expect(await !rig.broker.connectionState().isConnected)
        #expect(await rig.broker.positions(of: Self.other).isEmpty)
        try await rig.broker.showAccount(.sample)
        #expect(await rig.broker.connectionState().accountId == .sample)
        #expect(await rig.broker.positions(of: .sample).count == 8)
        await rig.end()
    }

    @Test("IB refuses a cancel and says something about an order whose account is not on show any more: nothing of it is told in the other one")
    func lateWordsAboutAnOrder() async throws {
        let rig = try await BrokerRig.connected(Self.twoAccounts)
        let mine = try await rig.broker.placeOrder(Self.order)
        await rig.gateway.interruptNext("CancelOrderRequest", .silence)
        try await rig.broker.cancelOrder(id: mine.id, in: .sample)
        try await rig.broker.showAccount(Self.second)
        let start = await rig.log.count
        await rig.gateway.notify(10_148, "OrderId that needs to be cancelled can not be cancelled, state: PreSubmitted.", id: mine.orderId)
        await rig.gateway.notify(2_109, "Order Event Warning: ignored.", id: mine.orderId)
        await rig.gateway.notify(2_148, "The account is close to its margin requirement.", id: -1)
        let warned = try await rig.log.first(from: start) { if case .marginWarning(let number, _, _) = $0 { number } else { nil } }
        #expect(warned == Self.second)
        #expect(await !rig.log.since(start).contains {
            switch $0 { case .orderCancelRefused, .orderNotice: true; default: false }
        })
        try await rig.broker.showAccount(.sample)
        #expect(await rig.broker.openOrders(of: .sample).contains { $0.orderId == mine.orderId && $0.status == .submitted })
        await rig.end()
    }

    @Test("IBKR refuses an exercise of an account of this login that is not on show any more: it is told, with the account it is of (JOIN2-X3)")
    func exerciseOfTheOtherAccount() async throws {
        var scenario = Self.twoAccounts
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await BrokerRig.connected(scenario) { $0.orderAnswerSeconds = 2 }
        let long = try #require(await rig.broker.positions().first { $0.contract.kind == .option && $0.quantity == 3 })
        try await rig.broker.exerciseOption(OptionExerciseRequest(accountId: .sample, contract: long.contract, quantity: 2))
        let number = try #require(await rig.gateway.exercises.last?.integer("orderId"))
        try await rig.broker.showAccount(Self.second)
        let start = await rig.log.count
        await rig.gateway.notify(201, "Not today.", id: number)
        let owner = try await rig.log.first(from: start) {
            if case .exerciseAnswered(let account, _, _, _, true) = $0 { account } else { nil }
        }
        #expect(owner == .sample)
        await rig.end()
    }

    @Test("Cancel All with two accounts goes order by order, and leaves alone what TWS placed under the number 0")
    func cancelAllOfOneAccount() async throws {
        let rig = try await BrokerRig.connected(Self.twoAccounts)
        let mine = try await rig.broker.placeOrder(Self.order)
        _ = await rig.gateway.addForeignOrder(orderId: 0, clientId: 0, "AAPL", "BUY", 3, "LMT", limit: 100)
        try await rig.until("the list has it") { await rig.broker.openOrders().contains { $0.orderId == 0 } }
        try await rig.broker.cancelAllOrders(in: .sample)
        try await rig.until("Keel's order is gone") { await !rig.broker.openOrders().contains { $0.id == mine.id } }
        #expect(await rig.broker.openOrders().contains { $0.orderId == 0 && $0.status != .pendingCancel })
        #expect(await rig.gateway.requests(named: "GlobalCancelRequest").isEmpty)
        await rig.end()
    }

    @Test("Nothing for another account leaves Keel: no order, no preview, no change, no cancel, no exercise")
    func onlyForTheShownOne() async throws {
        let rig = try await BrokerRig.connected(Self.twoAccounts)
        let mine = try await rig.broker.placeOrder(Self.order)
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order")?.text("account") == "DU0000000")
        func sent() async -> Int {
            await rig.gateway.requests(named: "PlaceOrderRequest").count + rig.gateway.requests(named: "CancelOrderRequest").count
                + rig.gateway.requests(named: "GlobalCancelRequest").count + rig.gateway.requests(named: "ExerciseOptionsRequest").count
        }
        let before = await sent()
        try await rig.broker.showAccount(Self.second)
        let refusal = BrokerError.anotherAccount(.sample)
        await #expect(throws: refusal) { _ = try await rig.broker.placeOrder(Self.order) }
        await #expect(throws: refusal) { _ = try await rig.broker.previewOrder(Self.order) }
        await #expect(throws: refusal) { _ = try await rig.broker.modifyOrder(id: mine.id, patch: BrokerOrderPatch(limitPrice: 201), in: .sample) }
        await #expect(throws: refusal) { try await rig.broker.cancelOrder(id: mine.id, in: .sample) }
        await #expect(throws: refusal) { try await rig.broker.cancelAllOrders(in: .sample) }
        let option = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 220, right: .call)
        await #expect(throws: refusal) { try await rig.broker.exerciseOption(OptionExerciseRequest(contract: option, quantity: 1)) }
        // Under the name of the shown account the order of the other one is not known either.
        await #expect(throws: BrokerError.self) { try await rig.broker.cancelOrder(id: mine.id, in: Self.second) }
        #expect(await sent() == before)
        await rig.end()
    }
}
