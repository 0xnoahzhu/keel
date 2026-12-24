import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// A109: the finds of `reviews/PROOF-1.md`, by the builder and the review alone.
@Suite("A109: orders, after the proof by hand")
struct OrdersAfterTheProofTests {
    typealias Fixture = TradingFixture

    private static func position(_ strike: Double, _ quantity: Int, _ right: OptionRight = .call) throws -> Position {
        try Position(contract: OptionsFixture.option(strike, right), quantity: Decimal(quantity), averagePrice: 3)
    }

    /// `legs` in contracts or, without a strike, in shares; more than zero is bought.
    private func builder(
        _ legs: [(Double?, Int, OptionRight)], held: Int = 0, options: [Position] = [], orders: [Order] = [], language: SupportedLanguage = .english
    ) throws -> StrategyBuilderViewModel {
        var builder = StrategyBuilderViewModel(
            environment: try OptionsFixture.environment(held: held, options: options, orders: orders, language: language), expiryId: "20261211"
        )
        for (strike, quantity, right) in legs {
            if let strike {
                builder.add(.option(right: right, strike: strike, quantity: 1, expiryId: "20261211", symbol: "NVDA"), quantity: quantity)
            } else {
                builder.add(.stock(quantity: 100, price: nil, symbol: "NVDA"), quantity: quantity)
            }
        }
        return builder
    }

    private func review(_ builder: StrategyBuilderViewModel, language: SupportedLanguage = .english) throws -> OrderReviewViewModel {
        Fixture.ready(OrderReviewViewModel.combination(try #require(builder.reviewSubject), environment: try Fixture.environment(language: language)))
    }

    private func value(_ id: StrategyFigureId, _ builder: StrategyBuilderViewModel) -> String? { builder.figures.first { $0.id == id }?.value }

    // MARK: 2

    @Test("The held spread of the proof: builder and review say that nothing is left, name the spread and both held legs", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func heldSpread(_ language: SupportedLanguage) throws {
        let held = [try Self.position(185, 5), try Self.position(195, -5)]
        let builder = try builder([(185, -5, .call), (195, 5, .call)], options: held, language: language)
        for id in [StrategyFigureId.largestProfit, .largestLoss, .breakevens, .chance] { #expect(value(id, builder) == KeelFormat.emDash, "\(id)") }
        #expect(value(.buyingPower, builder) == "$0")
        let payoff = try #require(builder.payoff(in: ChartBox(x: 0, y: 0, width: 300, height: 120)))
        #expect(payoff.highText == payoff.lowText || payoff.highText.hasSuffix("$0") && payoff.lowText.hasSuffix("$0"), "\(payoff.highText) \(payoff.lowText)")
        let review = try review(builder, language: language)
        #expect(review.comboFigures.dropFirst().map(\.value) == [KeelFormat.emDash, KeelFormat.emDash])
        #expect(review.legs.count == 4 && review.legs.filter(\.isHeld).map(\.quantityText).sorted() == ["5", KeelFormat.integer(-5)].sorted())
        #expect(!review.warnings.contains { $0.mustTick }, "\(review.warnings)")
        if language == .english {
            #expect(builder.name == "Bull call spread to close" && review.sentence.contains("Bull call spread to close"), "\(builder.name): \(review.sentence)")
        } else {
            #expect(!builder.name.contains("close") && builder.name != builder.environment.localizer.string("options.template.bull-call-spread"))
        }
    }

    @Test("IBKR's preview of an order that only closes: what comes free has a minus, and the commission alone is no buying power")
    func previewOfAClosingOrder() throws {
        var builder = try builder([(185, -5, .call), (195, 5, .call)], options: [Self.position(185, 5), Self.position(195, -5)])
        let asked = try #require(builder.previewSubject)
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: 0, equityWithLoanChange: -6.57, commissionMin: 6.57, commissionMax: 8.87), for: asked)
        #expect(value(.buyingPower, builder) == "$0", "\(value(.buyingPower, builder) ?? "")")
        builder.receive(preview: OrderWhatIfPreview(initMarginChange: -2_000, equityWithLoanChange: 0), for: asked)
        #expect(value(.buyingPower, builder) == "\u{2212}$2,000", "\(value(.buyingPower, builder) ?? "")")
    }

    @Test("What is held has no name of its own: the head of the builder begins with a capital letter, the row and the sentence go on in small ones")
    func closingWithoutAName() throws {
        let builder = try builder([(185, 5, .call), (195, -5, .call)], options: [Self.position(185, -5), Self.position(195, 5)])
        #expect(builder.name == "Combination to close")
        let sentence = try review(builder).sentence
        #expect(sentence.contains("NVDA combination to close"), "\(sentence)")
    }

    @Test("A covered call is ended with its shares: no naked shares and no naked call, and the shares are not said to be used")
    func coveredCallEnds() throws {
        let builder = try builder([(nil, -100, .call), (195, 1, .call)], held: 100, options: [Self.position(195, -1)])
        #expect(value(.largestLoss, builder) == KeelFormat.emDash && builder.warnings.isEmpty && builder.heldSharesText == nil, "\(builder.warnings)")
        #expect(builder.name == "Covered call to close")
        #expect(value(.buyingPower, builder) == "$0", "\(value(.buyingPower, builder) ?? "")")
        // A hundred of two hundred shares go; the others cover the call that is sold anew.
        let half = try self.builder([(nil, -100, .call), (195, 1, .call), (200, -1, .call)], held: 200, options: [Self.position(195, -1)])
        #expect(value(.largestLoss, half) != "Unlimited" && half.heldSharesText == "Uses the 100 NVDA shares you hold.", "\(half.heldSharesText ?? "")")
    }

    @Test("Only a part is held, and new legs beside held ones: what is new keeps its gain and its loss")
    func partsAndNewLegs() throws {
        // Three of five are short: two calls are new.
        let more = try builder([(185, 5, .call)], options: [Self.position(185, -3)])
        #expect(value(.largestProfit, more) == "Unlimited" && value(.largestLoss, more) == "\u{2212}$1,000" && value(.buyingPower, more) == "$1,000", "\(more.figures)")
        // The short put goes down: only the new one is left.
        let roll = try builder([(180, 2, .put), (175, -2, .put)], options: [Self.position(180, -2, .put)])
        let alone = try builder([(175, -2, .put)])
        for id in [StrategyFigureId.largestProfit, .largestLoss, .breakevens, .chance, .buyingPower] {
            #expect(value(id, roll) == value(id, alone), "\(id): \(value(id, roll) ?? "")")
        }
        #expect(try review(roll).legs.map(\.quantityText) == [KeelFormat.integer(-2), "2", "2"])
        // Another order buys two of the three back already: this one ends one and opens two.
        let working = try Order(
            id: "w", orderId: 9, contract: OptionsFixture.option(185), side: .buy, orderType: "LMT", totalQuantity: 2, limitPrice: 5, status: .submitted
        )
        let beside = try builder([(185, 3, .call)], options: [Self.position(185, -3)], orders: [working])
        #expect(value(.largestLoss, beside) == "\u{2212}$1,000")
    }

    // MARK: 5

    @Test("The long call goes and the sold calls stay: the review names them with a box to tick, for one order and for a strategy", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func coverOfTheCallGoes(_ language: SupportedLanguage) throws {
        let long = try OptionsFixture.option(185)
        let held = [try Self.position(185, 5), try Self.position(195, -5), try Position(contract: Fixture.nvda(), quantity: 200, averagePrice: 100)]
        var environment = try Fixture.environment(long, quote: Fixture.optionQuote(), held: 5, averagePrice: 3, language: language)
        environment.soldCallCover = SoldCallCover(of: "NVDA", positions: held, beside: [long])
        let closing = try OrderReviewViewModel.close(environment: environment, workingOrders: []).get()
        let line = try #require(closing.warnings.first { $0.id == "soldCalls" })
        #expect(line.mustTick && !line.isTicked && line.text.contains("3"))
        if language == .english { #expect(line.text.hasPrefix("After this order 3 NVDA calls that you have sold or offer for sale have neither a long call nor shares")) }
        else { #expect(!line.text.contains("calls")) }
        let two = try OrderReviewViewModel.close(quantity: 2, environment: environment, workingOrders: []).get()
        #expect(!two.warnings.contains { $0.id == "soldCalls" })
        // In the builder: alone it says the same, with the sold ones bought back it says nothing.
        let alone = try builder([(185, -5, .call)], held: 200, options: Array(held.prefix(2)), language: language)
        #expect(alone.warnings.contains(line.text))
        #expect(try review(alone, language: language).warnings.contains { $0.id == "soldCalls" && $0.mustTick })
        let both = try builder([(185, -5, .call), (195, 5, .call)], held: 200, options: Array(held.prefix(2)), language: language)
        #expect(both.warnings.isEmpty)
    }

    // MARK: 4

    @Test("A halt: a closing order that takes the stop along says that the position waits without it, and asks for a tick; the halt can come while the review is open")
    func haltedStock() throws {
        let stop = try OrderReviewFixture.stop()
        var environment = try Fixture.environment(held: 600)
        var review = Fixture.ready(try OrderReviewViewModel.close(environment: environment, workingOrders: [stop]).get())
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        #expect(review.footer.isConfirmEnabled && !review.warnings.contains { $0.id == "halted" })
        environment.isHalted = true
        review.receive(environment, workingOrders: [stop])
        let line = try #require(review.warnings.first { $0.id == "halted" })
        #expect(line.mustTick && !line.isTicked && !review.footer.isConfirmEnabled)
        #expect(line.text == "Trading in NVDA is halted: the closing order waits until it goes on, and the position has no stop until then.")
        #expect(review.hours?.status == "Trading in NVDA is halted: the order waits until it goes on.")
        review.toggleWarning("halted")
        #expect(review.footer.isConfirmEnabled)
        environment.isHalted = false
        review.receive(environment, workingOrders: [stop])
        #expect(!review.warnings.contains { $0.id == "halted" } && review.footer.isConfirmEnabled)
        // Without a stop nothing is lost by waiting: the hours say it.
        environment.isHalted = true
        let plain = try OrderReviewViewModel.close(environment: environment, workingOrders: []).get()
        #expect(!plain.warnings.contains { $0.id == "halted" })
        // The stop of another program stays: the position keeps one.
        let elsewhere = try Order(
            id: "tws", orderId: 0, clientId: 7, contract: Fixture.nvda(), side: .sell, orderType: "STP", totalQuantity: 600, auxPrice: 170, status: .submitted
        )
        let kept = try OrderReviewViewModel.close(environment: environment, workingOrders: [stop, elsewhere]).get()
        #expect(kept.ordersElsewhere.count == 1 && !kept.warnings.contains { $0.id == "halted" }, "\(kept.warnings)")
        // A combination has no line about hours.
        let subject = try #require(try builder([(185, 1, .call), (195, -1, .call)]).reviewSubject)
        let combination = OrderReviewViewModel.combination(subject, environment: environment)
        #expect(combination.warnings.contains { $0.id == "halted" && !$0.mustTick && $0.text.contains("the order waits") })
    }

    // MARK: 3

    @Test("A price typed into the quantity of a change is no number of shares", arguments: ["534.10", "10.5"])
    func noPriceAsQuantity(_ text: String) throws {
        let order = try Order(
            id: "c", orderId: 4, contract: Fixture.nvda(), side: .sell, orderType: "LMT", totalQuantity: 100, limitPrice: 190, status: .submitted
        )
        var change = OrderTicketViewModel(modifying: order, environment: try Fixture.environment(held: 100))
        change.focus(.size)
        change.type(text, in: .size)
        _ = change.commit(.size)
        #expect(change.draft.quantity == 100 && change.reviewDisabledReason != nil)
        #expect(change.error(for: .size)?.contains("whole number of shares") == true, "\(change.error(for: .size) ?? "")")
        change.type("90", in: .size)
        _ = change.commit(.size)
        #expect(change.draft.quantity == 90)
    }

    // MARK: 6

    @Test("The stop is gone after the closing order was given up: the sheet says so and offers Review Again, which asks IBKR once more")
    func lateEnd() throws {
        let stop = try OrderReviewFixture.stop()
        let environment = try Fixture.environment(held: 600)
        var review = Fixture.ready(try OrderReviewViewModel.close(environment: environment, workingOrders: [stop]).get())
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        let early = review.replacedOrderEnded(stop.id, text: "gone", isLast: true)
        #expect(!early, "Nothing was given up.")
        let submission = review.confirm()
        #expect(submission != nil)
        review.sendingFailed(BrokerError.closeStopped(blocking: stop, reason: nil, cancelled: []))
        #expect(review.preview.askAgainTitle == nil)
        let other = review.replacedOrderEnded("another", text: "gone", isLast: true)
        #expect(!other)
        let isSaid = review.replacedOrderEnded(stop.id, text: "Cancelled now.", isLast: true)
        #expect(isSaid && review.preview.refusalText == "Cancelled now." && review.preview.askAgainTitle == "Review Again")
        // The other answers of IBKR ask for a preview by themselves; this one waits for the user.
        #expect(!review.canAskAgain)
        review.receive(environment, workingOrders: [], finishedOrders: [])
        let isAsked = review.askAgain()
        #expect(isAsked && review.arming.previewPhase == .asking && review.preview.askAgainTitle == nil)
        #expect(!review.warnings.contains { $0.id == "cancels" })
    }
}

@Suite("A109: a stop that ends late, through the store", .timeLimit(.minutes(2)))
@MainActor
struct LateStopTests {
    typealias Fixture = TradingStoreFixture

    @Test("Its end stands on the page as a warning and at the bell with the position in the title")
    func toldWhereTheUserLooks() async throws {
        try await Fixture.run { store, clock in
            let broker = try #require(store.broker as? SimulatedBroker)
            let stop = try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell })
            await store.followCancels(ofFailedClose: .closeStopped(blocking: stop, reason: nil, cancelled: []), among: [stop], in: stop.accountId)
            try await broker.cancelOrder(id: stop.id, in: stop.accountId)
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            let entry = try #require(store.notificationEntries.first { $0.id.hasPrefix("ord-end-\(stop.id)-") })
            #expect(entry.item.title == "NVDA has no stop", "\(entry.item.title)")
            let note = try #require(store.undoSnapshot.note(for: KeelStore.orderNotes))
            #expect(note.kind == .warning && note.text.hasSuffix("The closing order was not sent. NVDA has no stop."), "\(note.text)")
            #expect(note.text.hasPrefix("Cancelled now: Sell stop"))
        }
    }

    @Test("Two orders went for the closing order and end one after the other: the end of the second does not take away the word that the stop is gone")
    func stopFirstThenTheOther() async throws {
        try await Fixture.run { store, clock in
            let broker = try #require(store.broker as? SimulatedBroker)
            let stop = try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell })
            let limit = try await store.placeOrder(BrokerOrderRequest(
                accountId: stop.accountId, contract: stop.contract, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 100
            ))
            await store.flushBrokerEvents()
            await store.followCancels(ofFailedClose: .closeStopped(blocking: stop, reason: nil, cancelled: []), among: [stop, limit], in: stop.accountId)
            for order in [stop, limit] {
                try await broker.cancelOrder(id: order.id, in: order.accountId)
                for _ in 0..<3 { await broker.stepTick() }
                await store.flushBrokerEvents()
                await Fixture.settle { store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(order.id)-") } }
            }
            await Fixture.settle { store.undoSnapshot.note(for: KeelStore.orderNotes)?.text.contains("Buy limit 100.00") == true }
            var note = try #require(store.undoSnapshot.note(for: KeelStore.orderNotes))
            #expect(note.kind == .warning && note.text.hasSuffix("NVDA has no stop."), "\(note.text)")
            #expect(note.text.contains("Sell stop") && note.text.contains("Buy limit 100.00"), "\(note.text)")
            #expect(store.notificationEntries.count { $0.item.title == "NVDA has no stop" } == 1)

            // The stop was confirmed in time and only the limit order came late: the stop is gone all the same.
            let second = try await store.placeOrder(BrokerOrderRequest(
                accountId: stop.accountId, contract: stop.contract, side: .buy, orderType: "LMT", quantity: 20, limitPrice: 101
            ))
            await store.flushBrokerEvents()
            await store.followCancels(ofFailedClose: .closeStopped(blocking: second, reason: nil, cancelled: [stop]), among: [stop, second], in: stop.accountId)
            try await broker.cancelOrder(id: second.id, in: second.accountId)
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            note = try #require(store.undoSnapshot.note(for: KeelStore.orderNotes))
            #expect(note.kind == .warning && note.text.contains("Buy limit 101.00") && note.text.hasSuffix("NVDA has no stop."), "\(note.text)")
            #expect(!note.text.contains("100.00"), "\(note.text)")

            // With a new stop the notice at the bell asks for nothing any more.
            @MainActor func isOver() -> Bool? { store.notificationEntries.first { $0.item.title == "NVDA has no stop" }?.isOver }
            #expect(isOver() == false)
            _ = try await store.placeOrder(BrokerOrderRequest(
                accountId: stop.accountId, contract: stop.contract, side: .sell, orderType: "STP", quantity: 600, auxPrice: 150
            ))
            await store.flushBrokerEvents()
            await store.followStopsGone()
            #expect(isOver() == true)
        }
    }
}
