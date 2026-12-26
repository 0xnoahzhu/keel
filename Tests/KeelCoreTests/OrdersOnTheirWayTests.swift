import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

/// A95: an order is written down before it leaves, is told as sent at IBKR's first word, and is found again after a restart.
@Suite("KeelCore A95 — orders on their way", .timeLimit(.minutes(2)))
@MainActor
struct OrdersOnTheirWayTests {
    private typealias Fixture = TradingStoreFixture

    private struct Days {
        let clock = TestClock()
        let broker: SimulatedBroker
        let root: URL

        init() throws {
            broker = SimulatedBroker(clock: clock)
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a95-days")
        }

        @MainActor func start() async throws -> KeelStore {
            let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, rootDirectory: root)
            await store.open()
            await store.connect()
            return store
        }

        func kept() async throws -> [OrderQuestion] { try await DiskStore(rootDirectory: root).orderQuestions(of: CanonicalMarket.accountId) }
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

    private func comes(_ what: String, _ isSo: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 {
            if try await isSo() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
    }

    private func titles(_ store: KeelStore) -> [String] { store.notificationEntries.map(\.item.title) }
    private func note(_ store: KeelStore) -> String { store.undoSnapshot.note(for: KeelStore.orderNotes)?.text ?? "" }

    @Test("Without IBKR's first word an order is not sent, but not confirmed yet; the word ends that, or tells that it never arrived", arguments: [true, false])
    func firstWord(_ arrives: Bool) async throws {
        try await days { days in
            let store = try await days.start()
            try await review(store, days.clock)
            await days.broker.meetNextOrder(with: .noWord)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            let order = try #require(store.liveOpenOrders.first { $0.isUnconfirmed })
            #expect(note(store).hasPrefix("Not confirmed by IBKR yet:") && note(store).hasSuffix("Do not send it again."), "\(note(store))")
            #expect(titles(store).contains { $0.hasSuffix("not confirmed by IBKR yet") } && !titles(store).contains { $0.hasSuffix("NVDA placed") })
            #expect(try await days.kept().map(\.id) == [order.id])
            #expect(store.wayWords(of: order) == "not confirmed")

            // A second one like it says what is out already.
            try await review(store, days.clock)
            let warning = store.openedReview()?.review.warnings.first { $0.id == "withoutWord" }
            #expect(warning?.mustTick == true && warning?.text.contains("NVDA") == true)
            // It stays open while the word comes.
            store.openedReview()?.toggleWarning("withoutWord")

            try await days.broker.endSilence(arrives: arrives)
            try await comes("it is struck out") { try await days.kept().isEmpty }
            await store.flushBrokerEvents()
            #expect(store.trading.withoutWord.isEmpty)
            try await comes("the review knows it") { store.openedReview()?.review.warnings.contains { $0.id == "withoutWord" } == false }
            let line = store.openedReview()?.review.warnings.first { $0.id == "arrivedBeside" }
            #expect((line != nil) == arrives)
            #expect(line?.isTicked != true && line?.text.contains("NVDA") != false)
            store.cancelReview()
            #expect(store.trading.arrivedBesideReview.isEmpty)
            #expect(!titles(store).contains { $0.hasSuffix("not confirmed by IBKR yet") }, "The later notice takes its place.")
            #expect(titles(store).filter { $0.hasSuffix("NVDA placed") }.count == (arrives ? 1 : 0))
            #expect(titles(store).filter { $0.hasSuffix("did not reach IBKR") }.count == (arrives ? 0 : 1))
            #expect(!titles(store).contains { $0.hasSuffix("cancelled") })
            #expect(note(store).hasPrefix(arrives ? "Sent to IBKR:" : "Did not reach IBKR:"), "\(note(store))")
            if !arrives {
                let ended = try #require(store.liveCompletedOrders.first { $0.order.id == order.id })
                #expect(ended.neverArrived && ended.endLabel == "Did not arrive")
            }
            await store.shutdown()
        }
    }

    @Test("It stands on the disk before the answer: Keel ends hard, and the next start names it by its sentence")
    func endedHard() async throws {
        try await days { days in
            let first = try await days.start()
            try await review(first, days.clock)
            await days.broker.meetNextOrder(with: .late)
            let sending = Task { await first.confirmReview(shown: first.openedReview()?.shownIdentity) }
            try await comes("it is written down") { try await days.kept().count == 1 }
            #expect(first.asksBeforeQuitting() && first.overlays.confirmationAlert?.kind == .quitWithOrderOnItsWay)
            let question = try #require(try await days.kept().first)
            #expect(!question.isChange && question.told?.limitPrice == 170 && question.draft != nil)
            // Nothing of the first run is closed.
            let next = try await days.start()
            try await comes("the lists have told") { try await days.kept().isEmpty }
            let banner = next.connectionBanner
            guard case .anotherMac(let title, _, let isProblem, _)? = banner else { Issue.record("\(String(describing: banner))"); return }
            #expect(title.hasPrefix("Did not reach IBKR:") && title.contains("NVDA") && isProblem, "\(title)")
            #expect(titles(next).filter { $0.hasSuffix("did not reach IBKR") }.count == 1)
            // The line at the bell says the same, and leads to the chart where the order can be written again.
            let line = try #require(next.notificationEntries.first { $0.item.title.hasSuffix("did not reach IBKR") }?.item)
            #expect(title.hasSuffix(line.title.replacingOccurrences(of: " did not reach IBKR", with: "")) && line.destination == "chart", "\(title)")
            next.dismissConnectionBanner()
            #expect(next.trading.found.isEmpty)
            await next.shutdown()
            await days.broker.setConnectionUp(false)
            await sending.value
            await first.shutdown()
        }
    }

    @Test("Not confirmed when Keel was quit: after the next start the bell has one line about the order, not the old one beside it", arguments: [true, false])
    func oneLine(_ arrives: Bool) async throws {
        try await days { days in
            let first = try await days.start()
            try await review(first, days.clock)
            await days.broker.meetNextOrder(with: .noWord)
            await first.confirmReview(shown: first.openedReview()?.shownIdentity)
            #expect(titles(first).filter { $0.contains("NVDA") && $0.hasSuffix("not confirmed by IBKR yet") }.count == 1)
            let question = try #require(try await days.kept().first)
            await first.shutdown()
            if arrives { try await days.broker.endSilence(arrives: true) }
            let next = try await days.start()
            try await comes("the lists have told") { try await days.kept().isEmpty }
            let ofOrder = titles(next).filter { $0.contains("NVDA") && $0.contains("170") }
            #expect(ofOrder.count == 1 && ofOrder.first?.hasSuffix(arrives ? "placed" : "did not reach IBKR") == true, "\(ofOrder)")
            #expect(next.notificationEntries.contains { $0.id == next.noticeId(ofSent: question.id, at: question.sentAt) })
            await next.shutdown()
        }
    }

    @Test("The moment of sending is kept by IBKR's own number and shown after a restart")
    func sentTime() async throws {
        try await days { days in
            var store = try await days.start()
            try await review(store, days.clock)
            let before = Set(store.liveOpenOrders.map(\.id))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            let sentAt = days.clock.now
            let order = try #require(store.liveOpenOrders.first { !before.contains($0.id) })
            #expect(try await days.kept().isEmpty)
            #expect(store.peekState.sessionOrderPlacedAtById[order.id] == sentAt)
            await store.shutdown()
            days.clock.advance(by: .seconds(120))
            store = try await days.start()
            try await comes("the time is back") { store.peekState.sessionOrderPlacedAtById[order.id] == sentAt }
            #expect(store.peekState.sessionOrderPlacedAtById.count == 1, "Of the others nobody knows it.")
            await store.shutdown()
        }
    }

    @Test("It was cancelled while Keel was closed: the bell says so, as the banner does, and it keeps its time")
    func endedMeanwhile() async throws {
        try await days { days in
            let first = try await days.start()
            try await review(first, days.clock)
            let sentAt = days.clock.now
            await days.broker.meetNextOrder(with: .answerLost(arrives: true))
            await first.confirmReview(shown: first.openedReview()?.shownIdentity)
            let id = try #require(try await days.kept().first?.id)
            await first.shutdown()
            try await days.broker.connect()
            try await days.broker.cancelOrder(id: id, in: CanonicalMarket.accountId)
            for _ in 0..<4 { await days.broker.stepTick() }
            await days.broker.disconnect()
            let next = try await days.start()
            try await comes("the lists have told") { try await days.kept().isEmpty }
            #expect(next.trading.found.map(\.fate) == [.ended])
            #expect(titles(next).filter { $0.hasSuffix("NVDA cancelled") }.count == 1 && !titles(next).contains { $0.hasSuffix("NVDA placed") }, "\(titles(next))")
            #expect(next.peekState.sessionOrderPlacedAtById[id] == sentAt)
            await next.shutdown()
        }
    }

    @Test("The answer is lost with the connection and comes with the next one: the order keeps the time of sending, not the one of the answer")
    func timeOfALostAnswer() async throws {
        try await days { days in
            let store = try await days.start()
            try await review(store, days.clock)
            let sentAt = days.clock.now
            await days.broker.meetNextOrder(with: .answerLost(arrives: true))
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            let id = try #require(try await days.kept().first?.id)
            days.clock.advance(by: .seconds(90))
            await days.broker.setConnectionUp(true)
            try await comes("it is struck out") { try await days.kept().isEmpty }
            #expect(store.peekState.sessionOrderPlacedAtById[id] == sentAt)
            #expect(store.trading.found.isEmpty, "Keel was open all the time: no banner.")
            await store.shutdown()
        }
    }

    @Test("What this run has just written down is no question of an earlier run")
    func writtenDownNow() async throws {
        try await days { days in
            let store = try await days.start()
            let account = CanonicalMarket.accountId, contract = try Contract.stock("NVDA"), now = days.clock.now
            let request = BrokerOrderRequest(accountId: account, contract: contract, side: .buy, orderType: "LMT", quantity: 7, limitPrice: 170)
            let slip = DepartureSlip(account: account) {
                OrderQuestion(id: $0, account: account, sentAt: now, message: .order(request), draft: nil, told: nil)
            }
            try await store.writingDown(slip) {
                await OrderDeparture.isAboutToLeave("k77777")
                // The line comes back at this moment.
                await store.findKeptOrders()
            }
            #expect(try await days.kept().map(\.id) == ["k77777"])
            #expect(store.trading.unanswered.isEmpty)
            await store.strikeOut(slip)
            #expect(try await days.kept().isEmpty)
            await store.shutdown()
        }
    }

    @Test("The word came while the broker was coming back: told once, and never as placed when it did not arrive")
    func wordInBetween() async throws {
        try await days { days in
            let store = try await days.start()
            let order = try Order(
                id: "k77777", orderId: 77_777, clientId: 1, accountId: CanonicalMarket.accountId, contract: .stock("NVDA"), side: .buy, orderType: "LMT",
                totalQuantity: 7, limitPrice: 170, tif: .day, status: .pendingSubmit, whyHeld: OrderWaitingReason.unconfirmedToken
            )
            #expect(order.isUnconfirmed)
            let before = titles(store)
            await store.tellSent(order)
            #expect(titles(store) == before)
            await store.shutdown()
        }
    }

    @Test("The disk refuses: the order goes all the same, and the person is told")
    func diskRefuses() async throws {
        try await days { days in
            let store = try await days.start()
            try await review(store, days.clock)
            // A folder stands where the file belongs.
            let config = days.root.appendingPathComponent("config", isDirectory: true)
            try FileManager.default.createDirectory(at: config.appendingPathComponent("unanswered-orders.json/x"), withIntermediateDirectories: true)
            let before = store.liveOpenOrders.count
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(store.liveOpenOrders.count == before + 1)
            try await comes("the person is told") { titles(store).contains { $0.hasSuffix("not written down") } }
            await store.shutdown()
        }
    }

    @Test("Whoever quits with an order on its way is asked; the answer takes the question away")
    func quitting() async throws {
        try await days { days in
            let store = try await days.start()
            #expect(!store.asksBeforeQuitting())
            try await review(store, days.clock)
            await days.broker.meetNextOrder(with: .noWord)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(store.asksBeforeQuitting())
            let alert = try #require(store.overlays.confirmationAlert)
            #expect(alert.message.contains("NVDA") && alert.buttons.map(\.id) == ["stay", "quit"])
            try await days.broker.endSilence(arrives: true)
            try await comes("the question is gone") { store.overlays.confirmationAlert == nil }
            #expect(!store.asksBeforeQuitting())
            await store.shutdown()
        }
    }

    @Test("A preview without an answer: one button asks again, and Keel asks once by itself")
    func previewAgain() async throws {
        try await days { days in
            let store = try await days.start()
            await days.broker.refusePreviews(with: .gatewayError(code: 0, message: "IB Gateway did not answer in time."))
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            try await comes("the order has a limit") { store.orderTicket()?.reviewDisabledReason == nil }
            #expect(store.openReview(of: try #require(store.orderTicket())))
            let session = try #require(store.openedReview())
            // Any word of the Gateway makes Keel ask a second time.
            try await comes("it was refused") { session.review.canAskAgain }
            #expect(session.review.preview.askAgainTitle == "Ask Again" && !session.review.footer.isConfirmEnabled)
            store.askPreviewAgain(after: .brokerNotice(code: 2104, message: "OK", timestamp: days.clock.now))
            try await comes("it was asked again") { session.hasAskedByItself && session.review.canAskAgain }
            let asked = await days.broker.previewsAsked
            store.askPreviewAgain(after: .brokerNotice(code: 2104, message: "OK", timestamp: days.clock.now))
            for _ in 0..<100 { await Task.yield() }
            #expect(await days.broker.previewsAsked == asked, "Once by itself.")
            await days.broker.refusePreviews(with: nil)
            store.askPreviewAgain()
            try await comes("it is answered") { session.review.arming.previewPhase != .asking && !session.review.canAskAgain }
            #expect(session.review.preview.refusalText == nil)
            // A real refusal is an answer.
            await days.broker.refusePreviews(with: .gatewayError(code: 201, message: "Margin exceeded"))
            store.cancelReview()
            await store.shutdown()
        }
    }
}
