import Foundation
import KeelDomain
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// What the paper Gateway showed, the second list, over the mock gateway (`PLAN.md` A116).
@Suite("A116: the second list of the paper Gateway, over the gateway", .timeLimit(.minutes(2)))
struct SecondListFromPaperTests {
    private static let apple = BrokerRig.apple

    // MARK: - 5. The Line Under the Book

    @Test("5: SMART is the router and no exchange: IBKR names it among those without depth, the line under the book does not")
    func noRouter() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.missingDepth = ["SMART", "NYSE", "ARCA"]
        let rig = try await BrokerRig.connected(scenario)
        await rig.gateway.setBook("AAPL", bids: [.init(99, 100, "IEX")], asks: [.init(99.1, 100, "BATS")])
        let book = try await rig.after({ await rig.broker.subscribeDepth(Self.apple, rows: 10) }, until: { event -> OrderBookSnapshot? in
            if case .depthUpdated(_, let book) = event, book.note != nil { book } else { nil }
        })
        #expect(book.note?.hasPrefix("Without the depth of NYSE, ARCA.") == true && book.note?.contains("SMART") == false, "\(book.note ?? "")")
        await rig.end()
    }

    // MARK: - 6. A Stock That Is Opened Again

    /// The mock's prints of the past have whole hundreds as sizes: those of a test are told by theirs.
    private static func prints(_ rig: BrokerRig, since start: Int) async -> [TradePrint] {
        await rig.log.since(start).compactMap { if case .tradePrint(apple.id, let print) = $0 { print } else { nil } }
    }

    @Test("6: a stock is opened again: prints that nobody read leave one mark with the time of the last one seen; none missing, none marked", arguments: [true, false])
    func gapOfThePrints(isLong: Bool) async throws {
        let rig = try await BrokerRig.connected()
        var start = await rig.log.count
        await rig.broker.subscribeTimeAndSales(Self.apple)
        await rig.gateway.waitForRequest("TickByTickRequest")
        await rig.gateway.trade("AAPL", price: 221.25, size: 1_234)
        try await rig.until("the first print is there") { await Self.prints(rig, since: start).contains { $0.size == 1_234 } }
        await rig.broker.unsubscribeTimeAndSales(Self.apple)
        try await rig.until("the line is closed") { await rig.gateway.requests(named: "CancelTickByTick").count == 1 }

        // More prints than IBKR sends of the past, or only a few of them.
        for _ in 0..<(isLong ? 1_100 : 5) {
            rig.clock.advance(by: .seconds(1))
            await rig.gateway.trade("AAPL", price: 221.30, size: 700)
        }
        // Read only now: what the closed line still brought has reached the log as well.
        let first = await Self.prints(rig, since: start)
        #expect(first.allSatisfy { $0.missingSince == nil })
        let last = try #require(first.map(\.timestamp).max())
        start = await rig.log.count
        await rig.broker.subscribeTimeAndSales(Self.apple)
        // Any print will do: the mock makes up the sizes of the past, and sometimes none of them is one of the test.
        try await rig.until("the past has come") { await !Self.prints(rig, since: start).isEmpty }
        await rig.gateway.trade("AAPL", price: 221.31, size: 1_235)
        try await rig.until("the newest print is there") { await Self.prints(rig, since: start).contains { $0.size == 1_235 } }
        let marked = await Self.prints(rig, since: start).filter { $0.missingSince != nil }
        if isLong {
            #expect(marked.count == 1, "\(marked.count)")
            let since = try #require(marked.first?.missingSince), after = try #require(marked.first?.timestamp)
            #expect(abs(since.timeIntervalSince(last)) < 1.5 && after > since.addingTimeInterval(1), "\(since) \(last) \(after)")
        } else {
            #expect(marked.isEmpty, "\(marked)")
        }
        await rig.end()
    }

    @Test("6: the prints of before come in two messages, or not at all: there is one mark with the time of the last print seen", arguments: [2, 0])
    func gapHoweverTheyCome(parts: Int) async throws {
        let rig = try await BrokerRig.connected()
        var start = await rig.log.count
        await rig.broker.subscribeTimeAndSales(Self.apple)
        await rig.gateway.waitForRequest("TickByTickRequest")
        await rig.gateway.trade("AAPL", price: 221.25, size: 1_234)
        try await rig.until("the first print is there") { await Self.prints(rig, since: start).contains { $0.size == 1_234 } }
        await rig.broker.unsubscribeTimeAndSales(Self.apple)
        try await rig.until("the line is closed") { await rig.gateway.requests(named: "CancelTickByTick").count == 1 }
        let last = try #require(await Self.prints(rig, since: start).map(\.timestamp).max())
        await rig.gateway.setPartsOfEarlierPrints(parts)
        rig.clock.advance(by: .seconds(360))
        start = await rig.log.count
        await rig.broker.subscribeTimeAndSales(Self.apple)
        try await rig.until("the line is open again") { await rig.gateway.requests(named: "TickByTickRequest").count == 2 }
        await rig.gateway.trade("AAPL", price: 221.31, size: 1_235)
        try await rig.until("the newest print is there") { await Self.prints(rig, since: start).contains { $0.size == 1_235 } }
        let prints = await Self.prints(rig, since: start)
        #expect(parts == 0 ? prints.count == 1 : prints.count > 40, "\(prints.count)")
        #expect(prints.compactMap(\.missingSince) == [last], "\(prints.compactMap(\.missingSince)) \(last)")
        #expect(prints.first?.missingSince == last, "\(prints.prefix(4).map(\.timestamp)) \(prints.prefix(4).map(\.size))")
        await rig.end()
    }

    // MARK: - 9. A Silent List

    private static func left(_ rig: BrokerRig, since start: Int) async -> [String] {
        await rig.gateway.requests.dropFirst(start).map(\.message.name).filter { ["PlaceOrderRequest", "CancelOrderRequest", "ExerciseOptionsRequest"].contains($0) }
    }

    /// Connected, the account there, and IBKR silent about the open orders from now on.
    private static func withSilentOrders(_ scenario: WireScenario = WireScenarioBuilder.paperDay()) async throws -> BrokerRig {
        let rig = await BrokerRig(scenario, configure: {
            $0.loadSeconds = 15
            $0.answerSeconds = 5
            $0.orderAnswerSeconds = 5
        })
        for _ in 0..<40 {
            await rig.gateway.interruptNext("AllOpenOrdersRequest", .silence)
            await rig.gateway.interruptNext("OpenOrdersRequest", .silence)
        }
        try await rig.broker.connect()
        #expect(await rig.broker.connectionState().isConnected)
        #expect(await !rig.broker.hasReadOrders)
        return rig
    }

    @Test("9: the list of open orders does not come: a closing order is held back as before, and goes out for who has ticked that it is not known")
    func closing() async throws {
        let rig = try await Self.withSilentOrders()
        var request = BrokerOrderRequest(contract: Self.apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 230, closesPosition: true)
        let start = await rig.gateway.requests.count
        await #expect(throws: BrokerError.invalidOrderRequest(BrokerError.ordersNotSent)) { _ = try await rig.broker.placeOrder(request) }
        #expect(await Self.left(rig, since: start).isEmpty)
        request.acceptsUnknownOrders = true
        let order = try await rig.broker.placeOrder(request)
        #expect(await Self.left(rig, since: start) == ["PlaceOrderRequest"])
        #expect(order.totalQuantity == 300 && order.side == .sell)
        await rig.end()
    }

    @Test("9: a silent list of open orders does not hold up the connection for a whole minute; it follows when it comes")
    func connectsWithoutTheList() async throws {
        let rig = await BrokerRig(WireScenarioBuilder.paperDay(), configure: {
            $0.loadSeconds = 15
            $0.answerSeconds = 60
        })
        await rig.gateway.holdBackOrders(true)
        let start = rig.clock.now
        try await rig.broker.connect()
        let seconds = rig.clock.now.timeIntervalSince(start)
        #expect(await rig.broker.connectionState().isConnected)
        #expect(await !rig.broker.hasReadOrders)
        #expect(seconds < 50, "\(seconds)")
        #expect(await !rig.broker.positions().isEmpty)
        await rig.gateway.holdBackOrders(false)
        try await rig.until("the list has come") { await rig.broker.hasReadOrders }
        #expect(await !rig.broker.openOrders().isEmpty)
        await rig.end()
    }

    @Test("9: the same for an exercise")
    func exercise() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let call = try #require(scenario.option("NVDA", "20261218", 180, isCall: true))
        scenario.positions.append(WirePosition(conId: call.id, quantity: 3, averageCost: 800))
        let rig = try await Self.withSilentOrders(scenario)
        let long = try #require(await rig.broker.positions().first { $0.contract.kind == .option && $0.quantity > 0 })
        var request = OptionExerciseRequest(contract: long.contract, quantity: 1)
        let start = await rig.gateway.requests.count
        let refusal = await #expect(throws: BrokerError.self) { try await rig.broker.exerciseOption(request) }
        #expect("\(try #require(refusal))".contains(BrokerError.ordersNotSent))
        #expect(await Self.left(rig, since: start).isEmpty)
        request.acceptsUnknownOrders = true
        try await rig.broker.exerciseOption(request)
        #expect(await rig.gateway.exercises.count == 1)
        await rig.end()
    }

    @Test("9: the tick speaks of the orders only: without the positions nothing leaves")
    func positionsStillCount() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.forget(.positions)
        let start = await rig.gateway.requests.count
        var request = BrokerOrderRequest(contract: Self.apple, side: .sell, orderType: "LMT", quantity: 300, limitPrice: 230, closesPosition: true)
        request.acceptsUnknownOrders = true
        await #expect(throws: BrokerError.invalidOrderRequest(BrokerError.positionsNotSent)) { _ = try await rig.broker.placeOrder(request) }
        #expect(await Self.left(rig, since: start).isEmpty)
        await rig.end()
    }
}
