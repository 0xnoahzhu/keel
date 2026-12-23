import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

/// A33: what the app says about an order when IBKR refuses, the connection breaks, or something comes late.
@Suite("KeelCore A33 — orders stay true")
@MainActor
struct OrdersStayTrueTests {
    typealias Fixture = TradingStoreFixture

    private func broker(_ store: KeelStore) throws -> SimulatedBroker { try #require(store.broker as? SimulatedBroker) }

    private func orderNews(_ store: KeelStore) -> [String] { store.notificationEntries.map(\.item.title) }

    /// The review of `Buy 100 NVDA` at 170, armed.
    private func reviewOfAnOrder(_ store: KeelStore, _ clock: TestClock) async throws -> OrderReviewSession {
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
        var ticket = try #require(store.orderTicket())
        ticket.type("170", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        #expect(store.openReview(of: ticket))
        let session = try #require(store.openedReview())
        await Fixture.arm(session, clock)
        return session
    }

    @Test("Sent, and no answer: the review says that nobody knows, and the draft is not offered again until the lists were read", arguments: [true, false])
    func answerLost(_ arrives: Bool) async throws {
        try await Fixture.run { store, clock in
            let before = store.liveOpenOrders.count
            let session = try await reviewOfAnOrder(store, clock)
            try await broker(store).meetNextOrder(with: .answerLost(arrives: arrives))
            await store.confirmReview()
            await store.flushBrokerEvents()
            #expect(store.openedReview() === session, "The sheet stays and says it.")
            #expect(session.review.preview.refusalText?.contains("It is not known whether the order arrived.") == true)
            store.cancelReview()
            #expect(store.overlays.sheet == nil)
            #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey.isEmpty, "It could be sent a second time.")
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            #expect(store.liveOpenOrders.count == before + (arrives ? 1 : 0))
            #expect(store.parkedOrderDraftsByKey.values.map(\.limitPrice) == (arrives ? [] : [170]))
            let news = orderNews(store)
            #expect(news.contains { $0.hasSuffix("NVDA placed") } == arrives)
            #expect(news.contains("An order did not reach IBKR") == !arrives)
            #expect(store.trading.unanswered.isEmpty)
        }
    }

    @Test("The sheet was left while the order was on its way and the answer is lost: no draft is left that could be sent twice")
    func answerLostAfterLeaving() async throws {
        try await Fixture.run { store, clock in
            let session = try await reviewOfAnOrder(store, clock)
            try await broker(store).meetNextOrder(with: .answerLost(arrives: false))
            let sending = Task { await store.confirmReview() }
            await Fixture.settle { session.review.arming.isSending || session.review.isAnswerUnknown }
            await store.closeOrderWindow()
            await sending.value
            #expect(store.activeOrderDraft == nil && store.parkedOrderDraftsByKey.isEmpty)
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            #expect(store.parkedOrderDraftsByKey.values.map(\.limitPrice) == [170])
        }
    }

    @Test("The same with the sheet still open: it closes with the note of a sent order, or gives the order back", arguments: [true, false])
    func answerLostInTheOpenSheet(_ arrives: Bool) async throws {
        try await Fixture.run { store, clock in
            let session = try await reviewOfAnOrder(store, clock)
            try await broker(store).meetNextOrder(with: .answerLost(arrives: arrives))
            await store.confirmReview()
            await store.setSimulatedConnection(up: true)
            await store.flushBrokerEvents()
            if arrives {
                #expect(store.overlays.sheet == nil && store.activeOrderDraft == nil && store.parkedOrderDraftsByKey.isEmpty)
                #expect(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text == session.review.sentText)
            } else {
                #expect(session.review.preview.refusalText == "The order did not reach IBKR. Nothing was placed.")
                store.cancelReview()
                #expect(store.activeOrderDraft?.limitPrice == 170 && store.overlays.sheet?.id == "orderWindow", "Back in its window.")
            }
        }
    }

    @Test("A change IBKR refuses comes out in its review as a sentence, and a late refusal as a notification; the order works on")
    func refusedChange() async throws {
        try await Fixture.run { store, clock in
            let order = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
            #expect(await store.openOrderChange(id: order.id))
            var ticket = try #require(store.orderTicket())
            ticket.type("173", in: .stopPrice)
            #expect(ticket.commit(.stopPrice) == true)
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            let broker = try broker(store)
            let rejections = orderNews(store).count { $0.hasPrefix("Order rejected") }
            await broker.meetNextOrder(with: .refused(code: 201, reason: "Margin exceeded"))
            await store.confirmReview()
            #expect(session.review.preview.refusalText == "IBKR refused the change: Margin exceeded. The order stays as it was.")
            #expect(store.liveOpenOrders.first { $0.id == order.id }?.auxPrice == order.auxPrice)

            await broker.say([.orderChangeRefused(orderId: order.id, code: 201, reason: "Margin exceeded")])
            await store.flushBrokerEvents()
            let note = try #require(store.notificationEntries.first?.item)
            #expect(note.kind == .order && note.title.hasSuffix("NVDA not changed"))
            #expect(note.body == "IBKR refused the change: Margin exceeded. The order stays as it was.")
            let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: store.clock.now)
            #expect(!chinese.title(of: note).contains("changed") && !chinese.body(of: note).contains("refused"))
            #expect(orderNews(store).count { $0.hasPrefix("Order rejected") } == rejections)
        }
    }

    @Test("A closing order refused after its stop was cancelled names the stop that is gone", arguments: [true, false])
    func closeRefused(_ isLate: Bool) async throws {
        try await Fixture.run { store, clock in
            let stop = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
            #expect(store.openClosePositionReview(symbol: "NVDA"))
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            let broker = try broker(store)
            if !isLate { await broker.meetNextOrder(with: .refused(code: 201, reason: "Margin exceeded")) }
            await store.confirmReview()
            await store.flushBrokerEvents()
            #expect(!store.liveOpenOrders.contains { $0.id == stop.id })
            let words: String
            if isLate {
                let id = try #require(store.trading.sentOrderId)
                await broker.say([.orderRejected(orderId: id, code: 201, reason: "Margin exceeded")])
                await store.flushBrokerEvents()
                words = try #require(store.notificationEntries.first { $0.item.kind == .reject }?.item.body)
            } else {
                words = try #require(session.review.preview.refusalText)
            }
            #expect(words.contains("Margin exceeded. Cancelled before that, and no longer working: "))
            #expect(words.contains("172.00 \u{00D7} 600 NVDA"), "\(words)")
        }
    }

    @Test("A stop that could not be cancelled is named, in the user's language too")
    func closeStopped() async throws {
        try await Fixture.run { store, _ in
            let stop = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
            let now = store.clock.now
            func text(_ language: SupportedLanguage, _ reason: String?) -> String {
                OrderReviewViewModel.message(
                    for: BrokerError.closeStopped(blocking: stop, reason: reason, cancelled: []),
                    phrases: TradingPhrases(localizer: Localizer(language: language), now: now)
                )
            }
            #expect(text(.english, nil).hasPrefix("Not sent: IBKR did not confirm in time that this order is cancelled: "))
            #expect(text(.english, "OrderId 7 is not found").contains("172.00 \u{00D7} 600 NVDA. The reason: OrderId 7 is not found."))
            #expect(!text(.simplifiedChinese, nil).contains("Not sent"))
        }
    }

    @Test("Every sentence of these errors is in the catalog")
    func sentences() {
        let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: TestClock().now)
        let errors: [BrokerError] = [
            .answerUnknown(id: "1", isChange: true), .answerUnknown(id: "1", isChange: false), .changeUnconfirmed(id: "1"),
            .changeRefused(id: "1", code: nil, reason: "x"), .gatewayError(code: 0, message: "IB Gateway did not answer in time."),
            .accountNotInDollars(currency: "HKD"),
            .exerciseNotAllowed(reason: "The connection broke before IBKR answered. The position shows whether the exercise arrived."),
            .orderNotModifiable(id: "1", reason: "The order ended before the change arrived.")
        ]
        for error in errors { #expect(phrases.untranslated(in: error.description) == [], "\(error.description)") }
    }

    @Test("A late commission and a corrected price change the fill the app has: one row, one note, no second sound")
    func changedFill() async throws {
        try await Fixture.run { store, clock in
            let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
            func fill(_ correction: String, _ price: Double, _ commission: Double?, _ realized: Double?) throws -> OrderExecution {
                try OrderExecution(
                    execId: "0000e0d5.261204.000777.\(correction)", orderId: 777, clientId: 0, accountId: "DU0000000", contract: nvda, side: .sell,
                    quantity: 100, price: price, venue: "ARCA", timestamp: clock.now, session: "regular", tradeDayOffset: 0,
                    commission: commission, realizedPnL: realized
                )
            }
            let broker = try broker(store)
            let before = store.liveExecutions.count
            await broker.say([.executionRecorded(try fill("01", 10.50, nil, nil))])
            await store.flushBrokerEvents()
            let notes = store.notificationEntries.count
            await broker.say([.executionUpdated(try fill("01", 10.50, 1.05, 42))])
            await store.flushBrokerEvents()
            #expect(store.liveExecutions.first { $0.orderId == 777 }?.realizedPnL == 42)
            await broker.say([.executionUpdated(try fill("02", 10.05, 1.05, -3))])
            await store.flushBrokerEvents()
            let rows = store.liveExecutions.filter { $0.orderId == 777 }
            #expect(rows.map(\.price) == [10.05] && rows.first?.realizedPnL == -3 && store.liveExecutions.count == before + 1)
            #expect(store.notificationEntries.count == notes)
            let kept = try await store.orderLedger.allExecutions(currentTradeDate: SessionSchedule.usEquities.tradeDate(at: clock.now))
            #expect(kept.filter { $0.orderId == 777 }.map(\.price) == [10.05])
        }
    }

    @Test("When the trade date rolls the broker is asked for two days: the one that is over is the second")
    func rolledTradeDate() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a33")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(
            broker: broker, clock: clock, diskStore: DiskStore(rootDirectory: root), effects: .silent(), accountId: OtherMarketBroker.accountId
        )
        try await store.start()
        await store.market.settled()
        let source = try #require(store.replayEngine.source as? ReplayHistorySource)
        let count = await broker.askedExecutionDays.count
        source.tradeDateRolled(from: OtherMarketBroker.referenceTradeDate)
        for _ in 0..<4_000 where await broker.askedExecutionDays.count == count { await Task.yield() }
        #expect(await broker.askedExecutionDays.last == 2)
        await store.shutdown()
    }

    @Test("The Connection pane counts the messages Keel did not understand, and says nothing when there are none")
    func unreadMessages() async throws {
        try await Fixture.run { store, _ in
            let model = SettingsViewModel(store: store)
            model.choosePane(.connection)
            @MainActor func row() -> SettingsRow? {
                model.sections.flatMap { section -> [SettingsRow] in
                    if case .rows(let rows) = section.content { rows } else { [] }
                }.first { $0.id == "gateway.unread" }
            }
            #expect(row() == nil)
            await (try broker(store)).say([.gatewayInfoUpdated(GatewayInfoSnapshot(unreadMessages: 3))])
            await store.flushBrokerEvents()
            #expect(row()?.control == .info("3"))
        }
    }
}
