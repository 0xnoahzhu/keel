import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

/// G04: Keel is quit between the loss of the connection and the next one, and the question about an order outlives it.
@Suite("KeelCore G04 — an order without an answer outlives Keel")
@MainActor
struct OrderQuestionsTests {
    private typealias Fixture = TradingStoreFixture

    /// One folder and one market for several starts of Keel.
    private struct Days {
        let clock = TestClock()
        let broker: SimulatedBroker
        let root: URL

        init() throws {
            broker = SimulatedBroker(clock: clock)
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g04-days")
        }

        @MainActor func start(connects: Bool = true) async throws -> KeelStore {
            let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, rootDirectory: root)
            await store.open()
            if connects { await store.connect() }
            return store
        }

        func kept(_ account: AccountNumber = CanonicalMarket.accountId) async throws -> [OrderQuestion] {
            try await DiskStore(rootDirectory: root).orderQuestions(of: account)
        }
    }

    private func days(_ body: (Days) async throws -> Void) async throws {
        let days = try Days()
        defer { try? FileManager.default.removeItem(at: days.root) }
        try await body(days)
    }

    private func review(_ store: KeelStore, _ clock: TestClock) async throws {
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
        var ticket = try #require(store.orderTicket())
        ticket.type("170", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        #expect(store.openReview(of: ticket))
        await Fixture.arm(try #require(store.openedReview()), clock)
    }

    private func titles(_ store: KeelStore) -> [String] { store.notificationEntries.map(\.item.title) }

    /// Waits until the lists have told what became of the order: the question leaves the disk last.
    private func isAnswered(_ store: KeelStore, _ days: Days) async throws {
        for _ in 0..<1000 {
            if try await days.kept().isEmpty, store.trading.unanswered.isEmpty { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        await store.flushBrokerEvents()
        for _ in 0..<200 { await Task.yield() }
    }

    @Test("Quit without an answer: after the next start the order has arrived, or its draft is offered again; nothing is sent", arguments: [true, false])
    func newOrder(_ arrives: Bool) async throws {
        try await days { days in
            var store = try await days.start()
            let before = store.liveOpenOrders.count
            try await review(store, days.clock)
            await days.broker.meetNextOrder(with: .answerLost(arrives: arrives))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            let question = try #require(try await days.kept().first)
            #expect(!question.isChange && question.draft?.limitPrice == 170 && question.told != nil)
            await store.shutdown()

            store = try await days.start(connects: false)
            #expect(try await days.kept().count == 1 && store.parkedOrderDraftsByKey.isEmpty, "Without lists nobody knows.")
            #expect(!titles(store).contains { $0.hasSuffix("did not reach IBKR") })
            await store.connect()
            try await isAnswered(store, days)
            #expect(store.liveOpenOrders.count == before + (arrives ? 1 : 0))
            #expect(store.parkedOrderDraftsByKey.values.map(\.limitPrice) == (arrives ? [] : [170]))
            #expect(titles(store).filter { $0.hasSuffix("NVDA placed") }.count == (arrives ? 1 : 0))
            #expect(titles(store).filter { $0.hasSuffix("did not reach IBKR") }.count == (arrives ? 0 : 1))
            #expect(try await days.kept().isEmpty)
            await store.shutdown()
        }
    }

    @Test("A changed order: the lists show the change, or the order as it was", arguments: [true, false])
    func change(_ arrives: Bool) async throws {
        try await days { days in
            var store = try await days.start()
            let order = try #require(store.liveOpenOrders.first { $0.contract.kind == .stock && $0.limitPrice != nil })
            let price = try #require(order.limitPrice) - 1
            await days.broker.meetNextOrder(with: .answerLost(arrives: arrives))
            await #expect(throws: BrokerError.answerUnknown(id: order.id, isChange: true)) {
                _ = try await store.modifyOrder(id: order.id, patch: BrokerOrderPatch(limitPrice: price), in: order.accountId)
            }
            #expect(try await days.kept().first?.isChange == true)
            await store.shutdown()
            store = try await days.start()
            try await isAnswered(store, days)
            #expect(store.liveOpenOrders.first { $0.id == order.id }?.limitPrice == (arrives ? price : order.limitPrice))
            #expect(titles(store).contains { $0.hasSuffix("not changed") } == !arrives, "\(titles(store))")
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            #expect(try await days.kept().isEmpty)
            await store.shutdown()
        }
    }

    @Test("Keel is quit while the order is on its way: the question is on the disk before Keel is gone")
    func quitWhileSending() async throws {
        try await days { days in
            var store = try await days.start()
            try await review(store, days.clock)
            await days.broker.meetNextOrder(with: .late)
            let sending = Task { await store.confirmReview(shown: store.openedReview()?.shownIdentity) }
            await Fixture.settle { store.accountDesk.ordersOnTheirWay == 1 }
            for _ in 0..<200 { await Task.yield() }
            await store.shutdown()
            #expect(try await days.kept().count == 1)
            await sending.value
            store = try await days.start()
            try await isAnswered(store, days)
            #expect(store.parkedOrderDraftsByKey.values.map(\.limitPrice) == [170])
            await store.shutdown()
        }
    }

    @Test("On a later day in New York the lists tell nothing about an order they do not have: it is unknown, and no draft is offered")
    func laterDay() async throws {
        try await days { days in
            var store = try await days.start()
            try await review(store, days.clock)
            await days.broker.meetNextOrder(with: .answerLost(arrives: false))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.shutdown()
            days.clock.advance(seconds: 24 * 3600)
            store = try await days.start()
            try await isAnswered(store, days)
            #expect(store.parkedOrderDraftsByKey.isEmpty)
            #expect(!titles(store).contains { $0.hasSuffix("did not reach IBKR") })
            let told = store.notificationEntries.map(\.item).first { $0.order?.news == .answerLost }
            #expect(told?.needsAction == true && told?.body.contains("do not tell what became of the order") == true, "\(titles(store))")
            #expect(try await days.kept().isEmpty)
            await store.shutdown()
        }
    }

    @Test("Another account is on show at the next start: the question waits for its own")
    func anotherAccount() async throws {
        try await days { days in
            var store = try await days.start()
            try await review(store, days.clock)
            await days.broker.meetNextOrder(with: .answerLost(arrives: false))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            await store.shutdown()
            await days.broker.signIn(to: [CanonicalMarket.liveAccountId])
            store = try await days.start()
            #expect(store.shownAccount == CanonicalMarket.liveAccountId)
            #expect(store.trading.unanswered.isEmpty && store.parkedOrderDraftsByKey.isEmpty)
            #expect(try await days.kept().count == 1)
            await store.gatewaySignsIn(to: [CanonicalMarket.accountId])
            try await isAnswered(store, days)
            #expect(try await days.kept().isEmpty)
            #expect(store.parkedOrderDraftsByKey.values.map(\.limitPrice) == [170])
            #expect(titles(store).filter { $0.hasSuffix("did not reach IBKR") }.count == 1)
            await store.shutdown()
        }
    }

    @Test("A question of an order whose number IBKR gave to another one since is not answered with that one")
    func numberGivenAgain() throws {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA")), aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        func order(_ contract: Contract, _ quantity: Decimal) throws -> Order {
            try Order(id: "order-7", orderId: 7, clientId: 0, accountId: CanonicalMarket.accountId, contract: contract, side: .buy,
                      orderType: "LMT", totalQuantity: quantity, limitPrice: 170, status: .submitted)
        }
        let question = OrderQuestion(
            id: "order-7", account: CanonicalMarket.accountId, sentAt: TestClock.canonicalNow,
            message: .order(BrokerOrderRequest(accountId: CanonicalMarket.accountId, contract: nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 170)),
            draft: nil, told: nil
        )
        #expect(question.finding(in: []) == .notArrived(nil))
        #expect(question.finding(in: [try order(aapl, 100)]) == .notArrived(nil))
        #expect(question.finding(in: [try order(nvda, 50)]) == .unknown, "The same stock, another size: nobody can say.")
        #expect(question.finding(in: [try order(nvda, 100)]) == .arrived(try order(nvda, 100)))
    }

    @Test("The lists answer while the question is still being written to the disk: the answer waits for it")
    func answerBeforeTheQuestion() async throws {
        try await days { days in
            let store = try await days.start()
            store.accountDesk.ordersOnTheirWay = 1
            let answering = Task { await store.resolveUnansweredOrder(id: "early", isChange: false, hasArrived: false, order: nil) }
            for _ in 0..<200 { await Task.yield() }
            store.trading.unanswered["early"] = UnansweredOrder(draft: nil, sentence: "", order: nil, sentAt: days.clock.now)
            store.accountDesk.ordersOnTheirWay = 0
            store.ordersAreAnswered()
            await answering.value
            #expect(store.trading.unanswered.isEmpty)
            await store.shutdown()
        }
    }

    @Test("A change is judged by what it touches: a trailing stop that moved by itself is no change")
    func whatAChangeTouches() throws {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        func order(_ type: String = "TRAIL LIMIT", quantity: Decimal = 100, limit: Double? = 170, offset: Double? = 0.5, tif: TimeInForce = .day) throws -> Order {
            try Order(id: "order-7", orderId: 7, clientId: 0, accountId: CanonicalMarket.accountId, contract: nvda, side: .sell, orderType: type,
                      totalQuantity: quantity, limitPrice: limit, auxPrice: 2, limitPriceOffset: offset, tif: tif, status: .submitted)
        }
        func finding(_ patch: BrokerOrderPatch, before: Order, now: Order) -> OrderFinding {
            OrderQuestion(id: "order-7", account: before.accountId, sentAt: TestClock.canonicalNow, message: .change(before: before, patch), draft: nil, told: nil)
                .finding(in: [now])
        }
        let before = try order()
        let moved = try order(limit: 171)
        #expect(finding(BrokerOrderPatch(quantity: 50), before: before, now: moved) == .notArrived(moved))
        #expect(finding(BrokerOrderPatch(initialStop: 168), before: before, now: moved) == .unknown, "Nobody can say who moved it.")
        let smaller = try order(quantity: 50, limit: 171)
        #expect(finding(BrokerOrderPatch(quantity: 50), before: before, now: smaller) == .arrived(smaller))
        let nearer = try order(offset: 0.3)
        #expect(finding(BrokerOrderPatch(limitPriceOffset: 0.3), before: before, now: nearer) == .arrived(nearer))
        let plain = try order("LMT", offset: nil), dearer = try order("LMT", limit: 171, offset: nil), longer = try order("LMT", offset: nil, tif: .gtc)
        #expect(finding(BrokerOrderPatch(limitPrice: 171), before: plain, now: dearer) == .arrived(dearer))
        #expect(finding(BrokerOrderPatch(limitPrice: 171), before: plain, now: plain) == .notArrived(plain))
        #expect(finding(BrokerOrderPatch(tif: .gtc), before: plain, now: longer) == .arrived(longer))
    }
}
