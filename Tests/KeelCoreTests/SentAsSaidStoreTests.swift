import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelCore

/// A72: the words of the order window, of the review and of the notifications follow what is sent and what IBKR answers.
@Suite("KeelCore A72: the words follow the order")
struct SentAsSaidWordsTests {
    typealias Fixture = TradingFixture

    private func sentence(_ ticket: OrderTicketViewModel) -> String { OrderReviewViewModel.order(in: ticket).sentence }

    // MARK: The one-time move of a stop (ORD-3)

    @Test("The one-time move says what becomes of each kind of stop", arguments: [
        (OrderMenuEntryId.stop, "the stop moves to 181.00 once"), (.stopLimit, "a plain stop at 181.00, without its limit"),
        (.trailingStop, "a fixed stop at 181.00 and stops trailing"), (.trailingStopLimit, "a fixed stop at 181.00 and stops trailing")
    ])
    func adjustedStop(_ type: OrderMenuEntryId, _ words: String) throws {
        var draft = try Fixture.ticket(type, side: .sell, environment: Fixture.environment(held: 600)).draft
        draft.adjustableStop = OneTimeStopAdjustment(triggerPrice: 190, adjustedStopPrice: 181)
        let ticket = try OrderTicketViewModel(draft: draft, environment: Fixture.environment(held: 600))
        #expect(sentence(ticket).contains(words), "\(sentence(ticket))")
        let request = BrokerOrderRequest(draft: draft, resolvedQuantity: 100, quote: Fixture.quote())
        #expect(request.adjustableStop == draft.adjustableStop, "Only the words differ.")
    }

    // MARK: Conditions (ORD-10)

    private func conditions(_ cancels: Bool, and: Bool, language: SupportedLanguage = .english) throws -> String {
        let order = try Order(
            orderId: 7, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180, tif: .gtc,
            conditions: [
                OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 620, conjunctionIsAnd: and),
                OrderConditionSpec(kind: .price, operator: .below, symbol: "NVDA", threshold: 170)
            ],
            conditionsCancelOrder: cancels
        )
        let phrases = TradingPhrases(localizer: Localizer(language: language), now: Fixture.now)
        return phrases.sentence(for: order, quote: Fixture.quote(), schedule: .usEquities, now: Fixture.now)
    }

    @Test("Several conditions are joined as IBKR joins them, and all of those that cancel are named", arguments: [true, false], [true, false])
    func joinedConditions(_ cancels: Bool, _ and: Bool) throws {
        let text = try conditions(cancels, and: and)
        #expect(text.contains("SPY") && text.contains("170"), "\(text)")
        #expect(text.contains(" or ") == !and, "\(text)")
        let chinese = try conditions(cancels, and: and, language: .simplifiedChinese)
        // U+6216 is "or", U+4E14 is "and".
        #expect(chinese.contains("\u{6216}") == !and && chinese.contains("\u{4E14}") == and, "\(chinese)")
    }

    // MARK: Changes of an order that filled in part (ORD-9)

    @Test("A change counts only what is left of the order: what filled is in the position and in the buying power already")
    func partlyFilled() throws {
        let sell = try Fixture.workingOrder(type: "LMT", quantity: 100, filled: 60, aux: nil, limit: 190)
        let selling = try OrderTicketViewModel(modifying: sell, environment: Fixture.environment(held: 40))
        #expect(!String(describing: selling.metrics).contains("but you hold"))
        #expect(selling.metrics.positionAfter.quantity == 0)

        let buy = try Fixture.workingOrder(side: .buy, type: "LMT", quantity: 1_000, filled: 600, aux: nil, limit: 180)
        let whole = try Fixture.workingOrder(side: .buy, type: "LMT", quantity: 400, aux: nil, limit: 180)
        let environment = try Fixture.environment(held: 600)
        let rest = OrderTicketViewModel(modifying: buy, environment: environment).metrics
        #expect(rest.buyingPowerAfter == OrderTicketViewModel(modifying: whole, environment: environment).metrics.buyingPowerAfter)
    }

    // MARK: The preview of a change (ORD-4)

    private func change() throws -> OrderReviewViewModel {
        let order = try Fixture.workingOrder(type: "LMT", quantity: 100, aux: nil, limit: 190)
        var ticket = try OrderTicketViewModel(modifying: order, environment: Fixture.environment(held: 600))
        ticket.type("191", in: .limitPrice)
        return OrderReviewViewModel.order(in: ticket, workingOrders: [order])
    }

    @Test("A refused margin in the preview of a change is a warning to be ticked; a price step or a new order is still stopped")
    func previewOfAChange() throws {
        for isError in [true, false] {
            var review = try change()
            if isError {
                review.receive(previewFailure: BrokerError.orderRejected(code: 201, reason: "Margin exceeded"))
            } else {
                review.receive(preview: OrderWhatIfPreview(rejectReason: "Margin exceeded"))
            }
            review.advanceTime(by: 0.6)
            let warning = try #require(review.warnings.first { $0.id == OrderReviewViewModel.previewWarningId })
            #expect(warning.mustTick && warning.text.contains("Margin exceeded") && review.preview.refusalText == nil)
            #expect(!review.footer.isConfirmEnabled)
            for id in review.warnings.filter(\.mustTick).map(\.id) { review.toggleWarning(id) }
            #expect(review.footer.isConfirmEnabled)
        }
        var step = try change()
        step.receive(previewFailure: BrokerError.orderRejected(code: 110, reason: "The price does not conform to the minimum price variation"))
        step.advanceTime(by: 0.6)
        #expect(step.preview.refusalText != nil && !step.footer.isConfirmEnabled)
        var new = OrderReviewViewModel.order(in: try Fixture.ticket())
        new.receive(previewFailure: BrokerError.orderRejected(code: 201, reason: "Margin exceeded"))
        #expect(new.preview.refusalText != nil)
    }

    // MARK: Strategies (ORD-5, ORD-8)

    private func builder(
        _ legs: [(OptionRight, Double, Int)], steps: PriceIncrementRule? = nil, account: AccountFigures? = nil
    ) throws -> StrategyBuilderViewModel {
        var environment = try OptionsFixture.environment()
        if let steps, let first = legs.first { environment.priceRules[try OptionsFixture.option(first.1, first.0).id] = steps }
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: "20261211")
        for (right, strike, quantity) in legs {
            builder.add(.option(right: right, strike: strike, quantity: quantity, expiryId: "20261211", symbol: "NVDA"), quantity: quantity)
        }
        return builder
    }

    private func review(_ builder: StrategyBuilderViewModel) throws -> OrderReviewViewModel {
        let subject = try #require(builder.reviewSubject)
        let isSingle = subject.draft.comboLegs.isEmpty
        return try Fixture.ready(OrderReviewViewModel.combination(subject, environment: Fixture.environment(
            subject.draft.contract, quote: isSingle ? Fixture.optionQuote() : Fixture.quote()
        )))
    }

    @Test("A sold call, a sold put and a ratio spread are ticked before they go; a bull call spread goes as before")
    func riskOfStrategies() throws {
        for legs in [[(OptionRight.call, 195.0, -1)], [(.put, 175, -1)], [(.call, 185, 1), (.call, 195, -2)]] {
            var risky = try review(builder(legs))
            #expect(!risky.footer.isConfirmEnabled, "\(legs)")
            #expect(risky.warnings.contains { $0.mustTick }, "\(legs)")
            for id in risky.warnings.filter(\.mustTick).map(\.id) { risky.toggleWarning(id) }
            #expect(risky.footer.isConfirmEnabled, "\(legs)")
        }
        #expect(try review(builder([(.call, 195, -1)])).warnings.contains { $0.id == "short" })
        let safe = try review(builder([(.call, 185, 1), (.call, 195, -1)]))
        #expect(safe.warnings.allSatisfy { !$0.mustTick } && safe.footer.isConfirmEnabled)
    }

    @Test("A combination moves in cents, a single leg in the steps of its contract")
    func steps() throws {
        let nickels = try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.05), PriceIncrementBand(lowEdge: 3, increment: 0.1)])
        var single = try builder([(.call, 185, 1)], steps: nickels)
        single.typeNet("4.00")
        single.commitNet()
        single.stepNet(by: 1)
        #expect(single.net.fieldText == "4.10")
        #expect(single.singleLegContract == (try OptionsFixture.option(185)))
        var spread = try builder([(.call, 185, 1), (.call, 195, -1)], steps: nickels)
        spread.typeNet("3.50")
        spread.commitNet()
        spread.stepNet(by: 1)
        #expect(spread.net.fieldText == "3.51" && spread.singleLegContract == nil)
    }

    // MARK: Exercise (OUT-X2)

    @Test("A second exercise on the same day says that one was sent")
    func exercisedAlready() throws {
        let call = try Fixture.call(170)
        var environment = try Fixture.environment(call, quote: Fixture.optionQuote(), held: 3)
        #expect(try !OrderReviewViewModel.exercise(.exercise, environment: environment).get().warnings.contains { $0.id == "exerciseSent" })
        environment.exercisesSentToday = 2
        let warning = try #require(try OrderReviewViewModel.exercise(.exercise, environment: environment).get().warnings.first { $0.id == "exerciseSent" })
        #expect(warning.mustTick && warning.text.contains("An exercise or lapse of 2"))
    }
}

/// The same through the store: what it tells after IBKR has spoken.
@Suite("KeelCore A72: what the store tells", .serialized)
@MainActor
struct SentAsSaidStoreTests {
    typealias Fixture = TradingStoreFixture

    private func run(_ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void) async throws {
        try await Fixture.run { store, clock in
            try await body(store, try #require(store.broker as? SimulatedBroker), clock)
        }
    }

    private func bracket(_ store: KeelStore) async throws -> (entry: Order, stop: Order) {
        let entry = try await store.broker.placeOrder(BrokerOrderRequest(
            contract: try Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 150,
            bracket: BrokerBracketAttachment(stopPrice: 140, stopOrderType: "STP", targetPrice: 250)
        ))
        await store.flushBrokerEvents()
        let stop = try #require(store.liveOpenOrders.first { $0.parentId == entry.orderId && $0.orderType == "STP" })
        return (entry, stop)
    }

    @Test("A refused stop: the notification is a rejected order that names the entry and says that its position has no stop (ORD-2)")
    func refusedStop() async throws {
        try await run { store, broker, _ in
            let (entry, stop) = try await bracket(store)
            await broker.say([.orderRejected(accountId: entry.accountId, orderId: stop.id, code: 201, reason: "No stop today")])
            await store.flushBrokerEvents()
            let item = try #require(store.notificationEntries.map(\.item).first { $0.kind == .reject })
            #expect(item.needsAction && item.body.contains("No stop today"))
            #expect(item.body.contains("the position of that order has no stop") && item.body.contains("It was the stop of Buy limit 150.00 \u{00D7} 100 NVDA"), "\(item.body)")
            #expect(store.liveOpenOrders.contains { $0.id == entry.id }, "Keel cancels nothing by itself.")
            let words = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: item.timestamp)
                .body(of: try #require(item.order), at: item.timestamp)
            // "has no stop"
            #expect(words.contains("\u{6CA1}\u{6709}\u{6B62}\u{635F}"), "\(words)")
        }
    }

    @Test("IBKR refuses an exercise after it was sent: a notification with its words, and the exercise counts no more (OUT-X1)")
    func refusedExercise() async throws {
        try await run { store, broker, _ in
            let contract = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 180, right: .call)
            let account = try #require(store.shownAccount)
            let request = OptionExerciseRequest(accountId: account, contract: contract, quantity: 2)
            store.trading.sentExercises = [SentExercise(request: request, sentAt: store.clock.now, held: nil)]
            for isRefused in [false, true] {
                #expect(store.orderTicketEnvironment(for: contract)?.exercisesSentToday == 2)
                await broker.say([.exerciseAnswered(accountId: account, exercise: request, code: 201, message: "Not today", isRefused: isRefused)])
                await store.flushBrokerEvents()
                let item = try #require(store.notificationEntries.map(\.item).first {
                    $0.body == "IBKR: Not today." && $0.kind == (isRefused ? .reject : .order)
                })
                #expect(item.needsAction == isRefused && item.title.contains(isRefused ? "Exercise refused" : "IBKR about the exercise"))
                let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: item.timestamp).title(of: item)
                // The word for exercise, and the day as Chinese writes it.
                #expect(chinese.contains("\u{884C}\u{6743}") && chinese.contains("12\u{6708}18\u{65E5}"), "\(chinese)")
            }
            #expect(store.orderTicketEnvironment(for: contract)?.exercisesSentToday == 0)
        }
    }

    @Test("Cancel All with several accounts at one login names what stays, and asks nothing when nothing is Keel's own (OUT-10)")
    func cancelAllNamesWhatStays() async throws {
        try await run { store, broker, _ in
            let account = try #require(store.shownAccount)
            #expect(store.askCancelAllOrders())
            #expect(store.overlays.confirmationAlert?.title.contains("placed by Keel") == false)
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 0)

            store.accountDesk.login = [account, "DU7654321"]
            let foreign = try Order(
                orderId: 0, permId: 5, clientId: 99, contract: Contract.stock("AMD"), side: .buy, orderType: "LMT", totalQuantity: 5,
                limitPrice: 100, status: .submitted
            )
            await broker.say([.ordersSnapshot(accountId: account, open: store.liveOpenOrders + [foreign], completed: [])])
            await store.flushBrokerEvents()
            let own = store.ordersOfCancelAll.count
            #expect(own > 0 && !store.ordersOfCancelAll.contains { $0.id == foreign.id })
            #expect(store.askCancelAllOrders())
            let alert = try #require(store.overlays.confirmationAlert)
            #expect(alert.title == (own == 1 ? "Cancel the working order placed by Keel?" : "Cancel the \(own) working orders placed by Keel?"))
            #expect(alert.message.contains("One order placed in another app goes on working"))

            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 0)
            await broker.say([.ordersSnapshot(accountId: account, open: [foreign], completed: [])])
            await store.flushBrokerEvents()
            #expect(!store.askCancelAllOrders())
            #expect(store.overlays.confirmationAlert?.kind != .cancelAllOrders)
        }
    }

    @Test("Lock Keel puts the screen away once: a question that was open and is not about orders comes back after the PIN, whoever saw the closed lock first")
    func questionComesBack() async throws {
        for _ in 0..<10 {
            try await run { store, _, _ in
                // One about orders is asked anew instead (A106, `WhatBecameOfAnOrderTests`).
                store.raiseAlert(.informational, title: "A question", message: "It has nothing to do with orders.")
                let question = try #require(store.overlays.confirmationAlert)
                async let isLocked = store.lockWorkspace()
                async let first = store.updateLock { try await $0.state() }
                async let second = store.updateLock { try await $0.state() }
                _ = await (isLocked, first, second)
                #expect(store.isLocked && store.overlays.confirmationAlert == nil)
                _ = await store.enterLockPINText("123456")
                #expect(!store.isLocked && store.overlays.confirmationAlert == question)
            }
        }
    }

    @Test("A stop that keeps its old size after the entry was changed is told some seconds later, one that follows is not (ORD-6)", arguments: [false, true])
    func partsOfAChange(_ follows: Bool) async throws {
        try await run { store, broker, clock in
            let (entry, stop) = try await bracket(store)
            #expect(stop.totalQuantity == 100)
            if !follows { await broker.keepSizeOfParts() }
            _ = try await store.modifyOrder(id: entry.id, patch: BrokerOrderPatch(quantity: 150), in: entry.accountId)
            let sizes = await broker.openOrders().filter { $0.parentId == entry.orderId }.map(\.totalQuantity)
            #expect(sizes == (follows ? [150, 150] : [100, 100]))
            for _ in 0..<20 {
                for _ in 0..<50 { await Task.yield() }
                clock.advance(seconds: 1)
            }
            await store.flushBrokerEvents()
            let told = store.notificationEntries.map(\.item).filter { $0.body.contains("Its stop or target is still for 100, and the order is for 150") }
            #expect(told.count == (follows ? 0 : 1), "\(store.notificationEntries.map(\.item.body))")
        }
    }

    @Test("An exercise whose answer was lost may have arrived: the next review counts it (OUT-X2)")
    func unansweredExercise() async throws {
        try await run { store, broker, _ in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            let held = try #require(store.effectivePositions.first { $0.contract.option?.strike == 170 })
            await broker.meetNextOrder(with: .answerLost(arrives: false))
            await #expect(throws: BrokerError.exerciseNotAllowed(reason: BrokerError.exerciseUnanswered)) {
                try await store.exerciseOption(OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: 1))
            }
            #expect(store.trading.sentExercises.map(\.request.quantity) == [1])
        }
    }

    @Test("The orders that a close took the place of are named when the close does not leave, whatever kept it (OUT-2)")
    func closeNotSent() throws {
        let phrases = TradingPhrases(localizer: .english, now: TradingFixture.now)
        let stop = try TradingFixture.workingOrder()
        for error in [
            BrokerError.closeNotSent(why: .notConnected, cancelled: [stop]), .answerUnknown(id: "order-1", isChange: false, cancelled: [stop])
        ] {
            let text = OrderReviewViewModel.message(for: error, phrases: phrases)
            #expect(text.contains("Cancelled before that, and no longer working") && text.contains("NVDA"), "\(text)")
        }
    }
}
