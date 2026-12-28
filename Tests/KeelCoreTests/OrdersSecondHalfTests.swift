import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

/// A114 by the order window and the review alone.
@Suite("A114: orders, the second half")
struct OrdersSecondHalfTests {
    typealias Fixture = TradingFixture

    private static func environment(
        bid: Double?, ask: Double?, last: Double = 184.12, held: Int = 600, language: SupportedLanguage = .english, contract: Contract? = nil
    ) throws -> OrderTicketEnvironment {
        var environment = try Fixture.environment(
            contract, quote: Quote(symbol: "NVDA", last: last, bid: bid, ask: ask, previousClose: 181.01), held: held, language: language
        )
        environment.quoteTime = Fixture.now
        return environment
    }

    private static func review(
        _ type: OrderMenuEntryId, side: OrderSide = .buy, _ environment: OrderTicketEnvironment, change: (inout OrderDraft) -> Void = { _ in },
        orders: [Order] = []
    ) -> OrderReviewViewModel {
        var draft = OrderTicketViewModel.freshDraft(side: side, menuType: type, environment: environment)
        change(&draft)
        return OrderReviewViewModel.order(in: OrderTicketViewModel(draft: draft, environment: environment), workingOrders: orders)
    }

    // MARK: 2. One word about the hours

    @Test("Extended hours do not make a market order, a stop or a trailing stop fill outside regular hours; a limit does", arguments: [
        ("MKT", TradingHoursChoice.regular), ("STP", .regular), ("TRAIL", .regular), ("MIT", .regular), ("LMT", .extended), ("STP LMT", .extended),
        ("TRAIL LIMIT", .extended)
    ])
    func fillingHours(_ type: String, _ expected: TradingHoursChoice) {
        #expect(TradingHoursChoice.extended.filling(type) == expected)
        #expect(TradingHoursChoice.regular.filling(type) == .regular)
        #expect(TradingHoursChoice.always.filling(type) == .always, "24/7 takes no such order: that is another problem.")
    }

    @Test("A market order with Extended hours says in the review that it fills in regular hours only, in both languages; nothing says that it can fill before")
    func marketWithExtendedHours() throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            var environment = try Self.environment(bid: 184.10, ask: 184.14, language: language)
            environment.now = TradeDate(year: 2026, month: 12, day: 11).easternDate(hour: 5, minute: 0)
            let review = Self.review(.market, environment) { $0.tradingHours = .extended }
            let line = try #require(review.warnings.first { $0.id == "hours" })
            #expect(!review.sentence.contains("extended hours"), "\(review.sentence)")
            if language == .english { #expect(line.text.contains("regular hours only"), "\(line.text)") }
            else { #expect(line.text.contains("\u{5E38}\u{89C4}\u{65F6}\u{6BB5}") && EnglishLeftovers.words(in: line.text).isEmpty, "\(line.text)") }
        }
    }

    // MARK: 3. Closing without a bid or without prices

    @Test("No bid beside an ask: the limit of a sale is never a stale last price above the ask")
    func noBid() throws {
        let review = try OrderReviewViewModel.close(environment: try Self.environment(bid: nil, ask: 180, last: 184.12)).get()
        if let limit = review.ticket?.draft.limitPrice { #expect(limit <= 180) }
        #expect(review.warnings.contains { $0.text.contains("nobody is buying") }, "\(review.warnings.map(\.text))")
        let draft = OrderTicketViewModel.freshDraft(side: .sell, menuType: .limit, environment: try Self.environment(bid: nil, ask: 180, last: 184.12))
        #expect(try #require(draft.limitPrice) <= 180)
    }

    @Test("No price at all: Confirm waits, the review says why, and offers to enter one")
    func noPrices() throws {
        var environment = try Fixture.environment(quote: nil, held: 600)
        environment.reasonForNoPrice = "Not subscribed"
        let review = try OrderReviewViewModel.close(environment: environment).get()
        #expect(review.canEnterClosingPrice && !review.arming.isArmed)
        #expect(review.arming.problems.contains { $0.contains("Not subscribed") }, "\(review.arming.problems)")
        #expect(!(try OrderReviewViewModel.close(environment: try Self.environment(bid: 184.10, ask: 184.14)).get().canEnterClosingPrice))
    }

    @Test("A limit far beyond the last price that Keel knows is to be ticked; without any price the review says that nothing was compared")
    func limitWithoutPrice() throws {
        var environment = try Fixture.environment(quote: nil, held: 0)
        environment.lastKnownPrice = LastKnownPrice(price: 100, time: Fixture.now)
        let far = Self.review(.limit, environment) { $0.limitPrice = 120 }
        let line = try #require(far.warnings.first { $0.id == "limitWithoutPrice" })
        #expect(line.mustTick && line.text.contains("20.0% above") && line.text.contains("100.00"), "\(line.text)")
        #expect(!Self.review(.limit, environment) { $0.limitPrice = 101 }.warnings.contains { $0.id == "limitWithoutPrice" })
        environment.lastKnownPrice = nil
        let unknown = try #require(Self.review(.limit, environment) { $0.limitPrice = 120 }.warnings.first { $0.id == "limitWithoutPrice" })
        #expect(!unknown.mustTick)
    }

    // MARK: 4. Not known yet is not nothing

    @Test("Positions or orders of this connection have not come: a closing order is held back and says which; it goes on when they come")
    func listsAreAwaited() throws {
        var environment = try Self.environment(bid: 184.10, ask: 184.14)
        environment.areOrdersKnown = false
        var review = try OrderReviewViewModel.close(environment: environment).get()
        #expect(review.arming.problems.contains { $0.hasPrefix("The orders have not arrived yet") }, "\(review.arming.problems)")
        environment.arePositionsKnown = false
        review.receive(environment, workingOrders: [])
        #expect(review.arming.problems.contains { $0.hasPrefix("The positions have not arrived yet") })
        environment.arePositionsKnown = true
        environment.areOrdersKnown = true
        let stop = try OrderReviewFixture.stop()
        review.receive(environment, workingOrders: [stop])
        #expect(review.arming.problems.isEmpty, "\(review.arming.problems)")
    }

    @Test("A second stop while the orders have not come has a line to tick")
    func secondStop() throws {
        var environment = try Self.environment(bid: 184.10, ask: 184.14)
        environment.areOrdersKnown = false
        let line = Self.review(.stop, side: .sell, environment).warnings.first { $0.id == OrderReviewViewModel.ordersNotKnownId }
        #expect(line?.mustTick == true)
        #expect(!Self.review(.limit, environment).warnings.contains { $0.id == OrderReviewViewModel.ordersNotKnownId })
    }

    // MARK: 5. The sheet can be left

    @Test("While a closing order waits for its cancels the sheet can be left with the button and with Esc; once it has left, not")
    func canBeLeft() async throws {
        var environment = try Self.environment(bid: 184.10, ask: 184.14)
        var review = try OrderReviewViewModel.close(environment: environment).get()
        review.receive(preview: Fixture.preview())
        review.advanceTime(by: 1)
        for warning in review.warnings where warning.mustTick && !warning.isTicked { review.toggleWarning(warning.id) }
        let submission = review.confirm()
        try #require(submission != nil)
        #expect(!review.footer.isCancelEnabled && review.handleKey(KeyInputEvent(key: .escape)) == .ignored)
        environment.waitsForCancels = true
        review.receive(environment)
        #expect(review.footer.isCancelEnabled && review.footer.cancelTitle == "Leave" && review.handleKey(KeyInputEvent(key: .escape)) == .cancel)
    }

    // MARK: 7. Exercises and shares

    private static func order(
        _ id: Int, _ side: OrderSide, _ quantity: Int, type: String = "LMT", filled: Int = 0, limit: Double? = 200, stop: Double? = nil, whyHeld: String? = nil
    ) throws -> Order {
        try Order(
            id: "order-\(id)", orderId: id, contract: Fixture.nvda(), side: side, orderType: type, totalQuantity: Decimal(quantity),
            filledQuantity: Decimal(filled), limitPrice: limit, auxPrice: stop, status: .submitted, whyHeld: whyHeld
        )
    }

    @Test("JN4-O2: the exercise of a put says what becomes a short position, which orders sell the same shares, and which calls lose their shares")
    func exerciseOfAPut() throws {
        let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 200, right: .put)
        var environment = try Fixture.environment(put, quote: Fixture.optionQuote(), held: 5, averagePrice: 3)
        let cover = SoldCallCover(of: "NVDA", positions: [
            try Position(contract: Fixture.nvda(), quantity: 200, averagePrice: 176.20),
            try Position(contract: Fixture.call(200), quantity: -2, averagePrice: 2)
        ])
        environment.sharesBesideExercise = SharesBesideExercise(held: 200, selling: [try Self.order(7, .sell, 200)], cover: cover)
        let lines = try OrderReviewViewModel.exercise(.exercise, quantity: 5, environment: environment).get().warnings
        #expect(lines.first { $0.id == "exerciseShort" }?.text == "The exercise sells 500 NVDA and you hold 200: 300 of them become a short position.")
        #expect(lines.first { $0.id == "exerciseWorking" }?.text.contains("500 more than you hold") == true)
        #expect(lines.first { $0.id == "exerciseCalls" }?.mustTick == true)
        environment.sharesBesideExercise = SharesBesideExercise(held: 500)
        let covered = try OrderReviewViewModel.exercise(.exercise, quantity: 5, environment: environment).get().warnings
        #expect(!covered.contains { ["exerciseShort", "exerciseWorking", "exerciseCalls"].contains($0.id) })
    }

    @Test("A lapse is reviewed as one, not as an exercise")
    func lapse() throws {
        let environment = try Fixture.environment(Fixture.call(), quote: Fixture.optionQuote(), held: 5, averagePrice: 3)
        #expect(try OrderReviewViewModel.exercise(.lapse, environment: environment).get().title == "Let the Option Lapse")
        #expect(try OrderReviewViewModel.exercise(.exercise, environment: environment).get().title == "Exercise Option")
    }

    @Test("JN4-O3: another program changes the order while its change is written: what was not edited follows, what was edited stays")
    func changedElsewhere() throws {
        let environment = try Self.environment(bid: 184.10, ask: 184.14)
        var ticket = OrderTicketViewModel(modifying: try Self.order(7, .buy, 100, limit: 170), environment: environment)
        ticket.type("171", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        let sameAgain = ticket.renew(modified: try Self.order(7, .buy, 100, limit: 170))
        #expect(!sameAgain)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [try Self.order(7, .buy, 100, limit: 170)])
        let now = try Self.order(7, .buy, 300, filled: 50, limit: 172)
        let hasChanged = ticket.renew(modified: now)
        #expect(hasChanged)
        #expect(ticket.draft.quantity == 300 && ticket.draft.limitPrice == 171 && ticket.patch.quantity == nil && ticket.patch.limitPrice == 171)
        review.receive(environment, workingOrders: [now], finishedOrders: [])
        let startsAnew = review.takeMustStartAnew()
        #expect(review.ticket?.draft.quantity == 300 && startsAnew)
    }

    @Test("JN4-O4: an order beside the reviewed one is gone and nobody has said how it ended: IBKR is asked for the preview again")
    func goneWithoutAWord() throws {
        let environment = try Self.environment(bid: 184.10, ask: 184.14), beside = try Self.order(9, .sell, 300)
        for isTold in [true, false] {
            var review = Self.review(.limit, side: .sell, environment, orders: [beside])
            try #require(review.otherOrders.contains { $0.id == beside.id })
            let end = try Order(
                id: beside.id, orderId: beside.orderId, contract: beside.contract, side: .sell, orderType: "LMT", totalQuantity: 300, limitPrice: 200,
                status: .cancelled
            )
            let ends = isTold ? [CompletedOrder(order: end, completedAt: Fixture.now, outcome: .cancelled, statusText: "")] : []
            review.receive(environment, workingOrders: [], finishedOrders: ends)
            let startsAnew = review.takeMustStartAnew()
            #expect(startsAnew == !isTold)
        }
    }

    @Test("JN4-O-X2: a change that sells more shares names the sold calls that lose theirs, and only the ones more")
    func soldCallsOfAChange() throws {
        var environment = try Self.environment(bid: 184.10, ask: 184.14)
        environment.soldCallCover = SoldCallCover(of: "NVDA", positions: [
            try Position(contract: Fixture.nvda(), quantity: 600, averagePrice: 176.20),
            try Position(contract: Fixture.call(200), quantity: -3, averagePrice: 2)
        ])
        let working = try Self.order(7, .sell, 300)
        var ticket = OrderTicketViewModel(modifying: working, environment: environment)
        ticket.type("201", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        #expect(!OrderReviewViewModel.order(in: ticket, workingOrders: [working]).warnings.contains { $0.id == "soldCalls" })
        ticket.type("500", in: .size)
        #expect(ticket.commit(.size) == true)
        let line = OrderReviewViewModel.order(in: ticket, workingOrders: [working]).warnings.first { $0.id == "soldCalls" }
        #expect(line?.text.contains("2") == true, "\(line?.text ?? "none")")
    }

    @Test("JN4-O-X3: the stop of an entry that has not filled protects nothing")
    func stopOfAnEntry() throws {
        let position = try Position(contract: Fixture.nvda(), quantity: 600, averagePrice: 176.20)
        let held = try Self.order(8, .sell, 100, type: "STP", limit: nil, stop: 170, whyHeld: "child"), own = try Self.order(9, .sell, 600, type: "STP", limit: nil, stop: 172)
        #expect(ProtectiveStop.working(for: position, in: [held], clientId: 0) == nil)
        #expect(ProtectiveStop.working(for: position, in: [held, own], clientId: 0)?.id == own.id)
    }

    @Test("PRF-fates-24: the question that Cancel All asks once more names what was added")
    func cancelAllAsksAgain() {
        let alert = CancelOrderAlerts.all(count: 3, orders: ["A", "B", "C"], added: ["C"], localizer: .english)
        #expect(alert.message.hasPrefix("Since you opened this question, one order has been added: C."), "\(alert.message)")
        #expect(!CancelOrderAlerts.all(count: 2, orders: ["A", "B"], localizer: .english).message.contains("added"))
    }
}

/// A114 through the store and the simulated market.
@Suite("A114: orders, the second half, through the store", .timeLimit(.minutes(2)))
@MainActor
struct OrdersSecondHalfStoreTests {
    private struct Days {
        let clock = TestClock()
        let broker: SimulatedBroker
        let root: URL

        init() throws {
            broker = SimulatedBroker(clock: clock)
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a114-days")
        }

        @MainActor func start() async throws -> KeelStore {
            let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, rootDirectory: root)
            await store.open()
            await store.connect()
            await store.flushBrokerEvents()
            return store
        }

        var disk: DiskStore { get throws { try DiskStore(rootDirectory: root) } }
        func kept() async throws -> [OrderQuestion] { try await disk.orderQuestions(of: CanonicalMarket.accountId) }
    }

    private func days(_ body: (Days) async throws -> Void) async throws {
        let days = try Days()
        defer { try? FileManager.default.removeItem(at: days.root) }
        try await body(days)
    }

    private func comes(_ what: String, _ isSo: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<1000 {
            if try await isSo() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
    }

    private func stop(_ store: KeelStore) throws -> Order {
        try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell })
    }

    /// The closing order of the shares, as the disk has it before the first cancel leaves.
    private func question(_ stop: Order, _ clock: TestClock) throws -> OrderQuestion {
        var draft = OrderDraft(contract: stop.contract, side: .sell, orderType: "LMT", quantity: stop.totalQuantity.wholeShares, limitPrice: 184.10)
        draft.isTouched = true
        let request = BrokerOrderRequest(
            contract: stop.contract, side: .sell, orderType: "LMT", quantity: draft.quantity, limitPrice: 184.10, closesPosition: true,
            cancelsWorkingOrderIds: [stop.id]
        )
        return OrderQuestion(
            id: OrderQuestion.newClosingId(), account: CanonicalMarket.accountId, sentAt: clock.now, message: .order(request), draft: nil, told: draft,
            cancelled: [stop], clientId: stop.clientId
        )
    }

    @Test("Keel ended between the cancel of the stop and the sale: the next start says that the position stands without its stop", arguments: [true, false])
    func endedWhileClosing(_ stopIsGone: Bool) async throws {
        try await days { days in
            let first = try await days.start()
            let stop = try stop(first)
            try await days.disk.keepOrderQuestion(try question(stop, days.clock))
            if stopIsGone { try await days.broker.cancelOrder(id: stop.id, in: CanonicalMarket.accountId) }
            await first.shutdown()
            let next = try await days.start()
            let ticking = Task { while !Task.isCancelled { days.clock.advance(seconds: 1); try? await Task.sleep(for: .milliseconds(5)) } }
            defer { ticking.cancel() }
            if stopIsGone {
                try await comes("the disk has nothing any more") { try await days.kept().isEmpty }
            } else {
                // IBKR can still cancel it: the entry stays as long as the stop works (A216).
                try await comes("the entry is marked as told") { try await days.kept().first?.wasToldAsLost == true }
            }
            guard case .anotherMac(let title, _, let isProblem, _)? = next.connectionBanner else {
                Issue.record("\(String(describing: next.connectionBanner))")
                return
            }
            #expect(title.contains("NVDA was not closed") && isProblem, "\(title)")
            #expect(title.contains("no stop") == stopIsGone, "\(title)")
            let entry = try #require(next.notificationEntries.first { $0.item.id.hasPrefix("sent-closing-") }?.item)
            #expect(entry.needsAction && entry.isUnread, "\(entry.title): \(entry.body)")
            await next.shutdown()
        }
    }

    @Test("A closing order with a stop to cancel is on the disk before its first cancel leaves, and gone when it is answered")
    func writtenDownFirst() async throws {
        try await days { days in
            let store = try await days.start()
            let stop = try stop(store)
            #expect(await store.openClosingReview(contractId: stop.contract.id))
            await TradingStoreFixture.arm(try #require(store.openedReview()), days.clock)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(try await days.kept().allSatisfy { !$0.isClosingUnderWay } && store.trading.closingsUnderWay.isEmpty)
            #expect(!store.liveOpenOrders.contains { $0.id == stop.id && $0.status.isWorking })
            await store.shutdown()
        }
    }

    @Test("The question at quitting says that the sale has not left and that the stop goes; without a closing order it says what is on its way")
    func quitQuestion() async throws {
        try await days { days in
            let store = try await days.start()
            let stop = try stop(store), closing = try question(stop, days.clock)
            #expect(!store.asksBeforeQuitting())
            store.trading.closingsUnderWay[closing.id] = closing
            #expect(store.asksBeforeQuitting())
            let alert = try #require(store.overlays.confirmationAlert)
            #expect(alert.title == "A position is being closed" && alert.message.contains("Not sent yet:") && alert.message.contains("without a stop"), "\(alert.message)")
            store.trading.closingsUnderWay = [:]
            await store.shutdown()
        }
    }

    @Test("An exercise that was sent stays at the bell; one without an answer is an entry that needs action", arguments: [true, false])
    func exerciseAtTheBell(_ isLost: Bool) async throws {
        try await days { days in
            let store = try await days.start()
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            _ = try await days.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            for _ in 0..<3 { await days.broker.stepTick() }
            await store.flushBrokerEvents()
            let option = try #require(store.livePositions.first { $0.contract.id == call.id })
            if isLost { await days.broker.meetNextOrder(with: .answerLost(arrives: false)) }
            let request = OptionExerciseRequest(accountId: CanonicalMarket.accountId, contract: option.contract, action: .exercise, quantity: 1)
            do { try await store.exerciseOption(request) } catch { #expect(isLost) }
            let entry = try #require(store.notificationEntries.first { $0.item.id.hasPrefix("ex") }?.item)
            #expect(entry.isUnread && entry.needsAction == isLost, "\(entry.title)")
            #expect(entry.title.hasPrefix(isLost ? "Not confirmed: the exercise of 1" : "Exercise sent: 1"), "\(entry.title)")
            let words = Localizer(language: .simplifiedChinese), chinese = EngineText(localizer: words, now: entry.timestamp)
            let start = words.string(isLost ? "notifications.fact.exerciseLost" : "notifications.fact.exerciseSent").components(separatedBy: "%@")[0]
            #expect(!start.isEmpty && chinese.title(of: entry).hasPrefix(start), "\(chinese.title(of: entry))")
            #expect(chinese.body(of: entry) == words.string(isLost ? "exercise.lost.text" : "exercise.sent.text"), "\(chinese.body(of: entry))")
            await store.shutdown()
        }
    }

    @Test("Every title about an exercise ends with what is exercised: the bell reads it back by how it begins")
    func titlesOfExercisesAreReadBack() {
        for key in EngineText.exerciseTitleKeys {
            #expect(Localizer.english.string(key).hasSuffix("%@"), "\(key)")
            #expect(Localizer(language: .simplifiedChinese).string(key) != Localizer.english.string(key), "\(key)")
        }
    }

    @Test("PRF-orders-18: the question before the only stop goes says so; with a second stop it does not")
    func onlyStop() async throws {
        try await days { days in
            let store = try await days.start()
            let stop = try stop(store)
            #expect(store.askCancelOrder(id: stop.id))
            #expect(store.overlays.confirmationAlert?.message.contains("It is the only stop of your") == true, "\(store.overlays.confirmationAlert?.message ?? "")")
            _ = try await days.broker.placeOrder(BrokerOrderRequest(contract: stop.contract, side: .sell, orderType: "STP", quantity: 10, auxPrice: 150))
            await store.flushBrokerEvents()
            #expect(store.askCancelOrder(id: stop.id))
            #expect(store.overlays.confirmationAlert?.message.contains("only stop") == false)
            await store.shutdown()
        }
    }

    @Test("PRF-loose-12: a working order that sells more than is held says how much more in its row")
    func moreThanHeld() async throws {
        try await days { days in
            let store = try await days.start()
            let held = try #require(store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })
            let order = try await days.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: held.quantity.wholeShares + 150, limitPrice: 210
            ))
            await store.flushBrokerEvents()
            let row = await store.portfolioViewModel().ordersTab.workingRows.first { $0.orderId == order.id }
            #expect(row?.statusDetailText == "150 more than you hold" && row?.isStatusWarning == true, "\(row?.statusDetailText ?? "no row") held \(held.quantity)")
            await store.shutdown()
        }
    }

    @Test("PRF-fates-12: IBKR refuses an exercise after it was sent: the note says so in place of the one that it was sent")
    func refusedExerciseReplacesTheNote() async throws {
        try await days { days in
            let store = try await days.start()
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            let request = OptionExerciseRequest(accountId: CanonicalMarket.accountId, contract: call, action: .exercise, quantity: 2)
            await store.postTradingNote("sent to IBKR: exercise", in: KeelStore.orderNotes)
            await days.broker.say([.exerciseAnswered(accountId: CanonicalMarket.accountId, exercise: request, code: 201, message: "Not today", isRefused: false)])
            await store.flushBrokerEvents()
            #expect(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text == "sent to IBKR: exercise", "A word of IBKR that is no refusal leaves it.")
            await days.broker.say([.exerciseAnswered(accountId: CanonicalMarket.accountId, exercise: request, code: 201, message: "Not today", isRefused: true)])
            await store.flushBrokerEvents()
            let note = store.undoSnapshot.note(for: KeelStore.orderNotes)
            #expect(note?.text.hasPrefix("IBKR refused the exercise of 2") == true && note?.kind == .warning, "\(note?.text ?? "no note")")
            await store.shutdown()
        }
    }

    @Test("JN4-O6: IBKR cancels an entry late and its stop a moment after it: the stop is not told as one that works on; one that stays is, five seconds later")
    func partsOfACancelledEntry() async throws {
        try await days { days in
            let store = try await days.start(), account = CanonicalMarket.accountId
            @MainActor func order(_ id: Int, _ side: OrderSide, _ type: String, status: IBOrderStatus, held: String? = nil) throws -> Order {
                try Order(
                    orderId: id, permId: 9000 + id, clientId: store.gatewayInfo?.clientId ?? 0, contract: Contract.stock("AMD"), side: side,
                    orderType: type, totalQuantity: 10, limitPrice: type == "LMT" ? 100 : nil, auxPrice: type == "STP" ? 90 : nil, status: status, whyHeld: held
                )
            }
            let entry = try order(901, .buy, "LMT", status: .submitted), part = try order(902, .sell, "STP", status: .preSubmitted, held: "child")
            await days.broker.say([.ordersSnapshot(accountId: account, open: [entry, part], completed: [])])
            await store.flushBrokerEvents()
            await store.cancelAllAndTell()
            for _ in 0..<50 { await Task.yield() }
            days.clock.advance(seconds: OrderAnswers.patience)
            for _ in 0..<50 { await Task.yield() }
            @MainActor func isTold() -> Bool { store.notificationEntries.contains { $0.item.order?.news == .cancelRefused && $0.item.body.contains("still working") } }
            // The simulated market still answers Cancel All, with lists that know neither order: only when its last word is read do these count.
            try await comes("the simulated Cancel All is settled") { store.trading.answers.questions.isEmpty }
            await store.flushBrokerEvents()
            await days.broker.say([.ordersSnapshot(accountId: account, open: [entry, part], completed: [])])
            await store.flushBrokerEvents()
            // The entry has ended, and the stop is in the list for one moment more.
            store.trading.answers.questions = [OrderAnswers.Question(number: 77, orders: [entry, part], isAll: true, isDue: true)]
            let ended = CompletedOrder(order: try order(901, .buy, "LMT", status: .cancelled), completedAt: days.clock.now, outcome: .cancelled)
            await days.broker.say([.ordersSnapshot(accountId: account, open: [part], completed: [ended])])
            await store.flushBrokerEvents()
            #expect(!isTold() && store.trading.answers.questions.first?.hasWaitedForParts == true)
            for _ in 0..<50 { await Task.yield() }
            days.clock.advance(seconds: OrderAnswers.patience)
            try await comes("the stop that stays is told") { store.trading.answers.questions.isEmpty && isTold() }
            await store.shutdown()
        }
    }

    @Test("PRF-fates-21: an order that did not arrive in an outage: the line above the pages does not say that nothing was missed")
    func outageWithALostOrder() async throws {
        try await days { days in
            let store = try await days.start()
            @MainActor func sentence(lost: Date?) async throws -> String {
                store.trading.lastNotArrivedAt = lost
                await days.broker.say([.outageRecovered(BrokerOutageRecoverySummary(
                    lostAt: days.clock.now.addingTimeInterval(-34), restoredAt: days.clock.now, backfilledBarsCount: 0, missedFillsCount: 0, fillsWereRead: true
                ))])
                await store.flushBrokerEvents()
                guard case .restored(_, _, _, let body, _)? = store.connectionBanner else { return "\(String(describing: store.connectionBanner))" }
                return body
            }
            let nothing = try await sentence(lost: nil)
            #expect(nothing.contains("Nothing was missed"), "\(nothing)")
            #expect(try await sentence(lost: days.clock.now.addingTimeInterval(-3600)) == nothing, "One of an earlier outage is no matter of this one.")
            let lost = try await sentence(lost: days.clock.now)
            #expect(!lost.contains("Nothing was missed") && lost.contains("did not reach IBKR"), "\(lost)")
            await store.shutdown()
        }
    }

    @Test("JN4-S5: lists that have not come are a dash and a reason, not a zero and an empty account")
    func notZero() async throws {
        try await days { days in
            let store = try await days.start()
            await days.broker.say([
                .positionsUpdated(accountId: CanonicalMarket.accountId, positions: []),
                .ordersSnapshot(accountId: CanonicalMarket.accountId, open: [], completed: [])
            ])
            await store.flushBrokerEvents()
            @MainActor func count(_ tab: PortfolioTabId) async -> String? { await store.portfolioViewModel().tabs.first { $0.id == tab }?.countText }
            #expect(await count(.positions) == "0")
            #expect(await count(.orders) == "0")
            store.alertWatch.lineWasLost()
            store.positionsCame()
            store.ordersCame()
            #expect(await count(.positions) == KeelFormat.emDash)
            #expect(await count(.orders) == KeelFormat.emDash)
            let reason = await store.portfolioViewModel().ordersTab.cancelAllDisabledReason
            #expect(reason != nil && reason == store.ordersNotKnownText, "\(reason ?? "none")")
            await store.shutdown()
        }
    }

    @Test("JN4-S1: the broker's word that it knows the lists is not the list: until it comes the old one counts for nothing")
    func listsOfThisConnection() async throws {
        try await days { days in
            let store = try await days.start()
            await store.flushBrokerEvents()
            #expect(store.arePositionsKnown && store.areOrdersKnown)
            store.alertWatch.lineWasLost()
            store.positionsCame()
            store.ordersCame()
            #expect(!store.arePositionsKnown && !store.areOrdersKnown)
            await days.broker.say([
                .positionsUpdated(accountId: CanonicalMarket.accountId, positions: store.livePositions),
                .ordersSnapshot(accountId: CanonicalMarket.accountId, open: store.liveOpenOrders, completed: store.liveCompletedOrders)
            ])
            await store.flushBrokerEvents()
            #expect(store.arePositionsKnown && store.areOrdersKnown)
            await store.shutdown()
        }
    }
}
