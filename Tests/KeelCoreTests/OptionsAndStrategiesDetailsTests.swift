import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelCore

/// A104: what an exercise gives away, the preview of a strategy, and the small things of the options page.
@Suite("KeelCore A104: options and strategies, the details")
struct OptionsAndStrategiesDetailsTests {
    typealias Fixture = TradingFixture

    // MARK: 2: what an exercise gives away

    private func exercise(
        _ strike: Double = 170, _ action: OptionExerciseAction = .exercise, held: Int = 3, quantity: Int? = nil, sent: Int = 0,
        quote: Quote? = Quote(symbol: "NVDA", last: 15.60, bid: 15.50, ask: 15.70), orders: [Order] = [], language: SupportedLanguage = .english
    ) throws -> OrderReviewViewModel {
        var environment = try Fixture.environment(Fixture.call(strike), quote: quote, held: held, language: language)
        environment.conditionQuotes[try Fixture.nvda().id] = Fixture.quote()
        environment.exercisesSentToday = sent
        return try OrderReviewViewModel.exercise(action, quantity: quantity, environment: environment, workingOrders: orders).get()
    }

    private func sale(_ quantity: Int, of strike: Double = 170, side: OrderSide = .sell) throws -> Order {
        try Order(
            id: "sale", orderId: 71, clientId: 1, accountId: "DU0000000", contract: Fixture.call(strike), side: side, orderType: "LMT",
            totalQuantity: Decimal(quantity), limitPrice: 16
        )
    }

    private func line(_ id: String, _ review: OrderReviewViewModel) -> OrderReviewWarningRow? { review.warnings.first { $0.id == id } }

    @Test("An exercise names the sell order that still works on the same contracts, as soon as both are more than what is held")
    func workingSale() throws {
        let both = try #require(try line("exerciseOnSale", exercise(orders: [sale(2)])))
        #expect(both.mustTick && both.text.contains("16.00") && both.text.contains("that is 2 more than you hold"), "\(both.text)")
        #expect(try line("exerciseOnSale", exercise(quantity: 1, orders: [sale(2)])) == nil, "One exercised and two sold are the three held.")
        #expect(try line("exerciseOnSale", exercise(quantity: 1, sent: 1, orders: [sale(2)])) != nil, "The one sent before counts too.")
        #expect(try line("exerciseOnSale", exercise(orders: [sale(2, of: 185)])) == nil)
        #expect(try line("exerciseOnSale", exercise(orders: [sale(2, side: .buy)])) == nil)
    }

    @Test("An exercise says what selling at the bid would bring, and what is given up")
    func soldInstead() throws {
        // 184.12 less 170 is 14.12: 1.38 a share are time value.
        let gives = try #require(try line("exerciseSale", exercise(quantity: 1)))
        #expect(gives.text == "Sold at the bid of 15.50, these contracts bring $1,550.00 before commission. Exercised they are worth $1,412.00: you give up $138.00.")
        #expect(gives.mustTick)
        let deep = try #require(try line("exerciseSale", exercise(quantity: 1, quote: Quote(symbol: "NVDA", last: 14, bid: 14, ask: 14.30))))
        #expect(!deep.mustTick && !deep.text.contains("give up"), "\(deep.text)")
        let lapse = try #require(try line("exerciseSale", exercise(185, .lapse, quantity: 2, quote: Fixture.optionQuote())))
        #expect(lapse.mustTick && lapse.text.contains("$980.00") && lapse.text.contains("brings nothing"), "\(lapse.text)")
        let none = try #require(try line("exerciseSale", exercise(quote: Quote(symbol: "NVDA", last: 14))))
        #expect(!none.mustTick && none.text.contains("no bid"))
        let chinese = try #require(try line("exerciseSale", exercise(language: .simplifiedChinese)))
        #expect(!chinese.text.contains(/[a-z]{3,}/), "\(chinese.text)")
    }

    @Test("A bid that stands still is called the last known one, with since when and why")
    func standingBid() throws {
        var quote = Quote(symbol: "NVDA", last: 15.60, bid: 15.50, ask: 15.70)
        quote.standstill = QuoteStanding(since: Fixture.now.addingTimeInterval(-600), reason: .connection)
        let text = try #require(try line("exerciseSale", exercise(quote: quote))).text
        #expect(text.hasPrefix("Sold at the last known bid of 15.50"), "\(text)")

        // Nothing can be sold after the close of the options, although the quote bears no mark then.
        var review = try exercise()
        #expect(line("exerciseSale", review)?.text.hasPrefix("Sold at the bid of 15.50") == true)
        var evening = review.environment
        evening.now = Fixture.now.addingTimeInterval(4 * 3_600)
        #expect(!evening.schedule.session(at: evening.now).isOpen)
        review.receive(evening, workingOrders: [])
        #expect(line("exerciseSale", review)?.text.hasPrefix("Sold at the last known bid of 15.50") == true)
    }

    @Test("The amounts follow the market under a tick; a sell order that comes in the meantime has to be ticked")
    func followsTheMarket() throws {
        var review = try exercise()
        review.advanceTime(by: 0.6)
        review.toggleWarning("exerciseSale")
        #expect(review.footer.isConfirmEnabled)
        var environment = review.environment
        environment.quote = Quote(symbol: "NVDA", last: 16.10, bid: 16, ask: 16.20)
        review.receive(environment, workingOrders: [])
        #expect(line("exerciseSale", review)?.text.contains("$4,800.00") == true)
        #expect(review.footer.isConfirmEnabled, "The same line with other amounts keeps its tick.")
        review.receive(environment, workingOrders: [try sale(1)])
        #expect(line("exerciseOnSale", review) != nil && !review.footer.isConfirmEnabled)
    }

    // MARK: 10: closing or selling an option whose exercise was sent

    private func selling(_ quantity: Int, held: Int, sent: Int, closes: Bool) throws -> [OrderReviewWarningRow] {
        var environment = try Fixture.environment(Fixture.call(), quote: Fixture.optionQuote(), held: held)
        environment.exercisesSentToday = sent
        if closes { return try OrderReviewViewModel.close(environment: environment).get().warnings }
        var draft = OrderTicketViewModel.freshDraft(side: .sell, menuType: .limit, environment: environment)
        draft.quantity = quantity
        return OrderReviewViewModel.order(in: OrderTicketViewModel(draft: draft, environment: environment)).warnings
    }

    @Test("JN3-C8: selling what was exercised already is ticked as soon as both together are more than what is held")
    func sellingAfterExercise() throws {
        let closing = try #require(try selling(5, held: 5, sent: 5, closes: true).first { $0.id == "exerciseSent" })
        #expect(closing.mustTick && closing.text.contains("An exercise or lapse of 5"))
        #expect(try selling(3, held: 5, sent: 2, closes: false).allSatisfy { $0.id != "exerciseSent" })
        #expect(try selling(4, held: 5, sent: 2, closes: false).contains { $0.id == "exerciseSent" && $0.mustTick })
        #expect(try selling(5, held: 5, sent: 0, closes: true).allSatisfy { $0.id != "exerciseSent" })
    }

    // MARK: 6 and 7: the builder

    private func builder(_ legs: [(OptionRight, Double, Int)], steps: PriceIncrementRule? = nil) throws -> StrategyBuilderViewModel {
        var environment = try OptionsFixture.environment()
        if let steps, let first = legs.first { environment.priceRules[try OptionsFixture.option(first.1, first.0).id] = steps }
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: "20261211")
        for (right, strike, quantity) in legs {
            builder.add(.option(right: right, strike: strike, quantity: quantity, expiryId: "20261211", symbol: "NVDA"), quantity: quantity)
        }
        return builder
    }

    @Test("The price of a leg has two decimals, in the steps of its contract where they are known")
    func legPrices() throws {
        let phrases = TradingPhrases(localizer: .english, now: Fixture.now)
        let call = try Fixture.call()
        let nickels = try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.05), PriceIncrementBand(lowEdge: 3, increment: 0.1)])
        #expect(phrases.legPrice(ofOption: 9.68, contract: call, rule: nil) == "9.68")
        #expect(phrases.legPrice(ofOption: 0.74, contract: call, rule: nil) == "0.74")
        #expect(phrases.legPrice(ofOption: 9.68, contract: call, rule: nickels) == "9.70")
        let built = try builder([(.call, 185, 1), (.call, 200, -1)])
        #expect(built.legRows.map(\.priceText) == ["5.00", "0.80"])
        let subject = try #require(built.reviewSubject)
        let review = try OrderReviewViewModel.combination(subject, environment: Fixture.environment(subject.draft.contract))
        #expect(review.legs.map(\.priceText) == ["5.00", "0.80"])
    }

    @Test("The deepest and the highest point of the payoff are the numbers under it")
    func endsOfThePayoff() throws {
        for legs in [
            [(OptionRight.put, 170.0, 1), (.put, 175, -1), (.call, 195, -1), (.call, 200, 1)], [(.call, 185, 1), (.put, 185, 1)], [(.put, 150, -1), (.put, 155, 1)]
        ] {
            let built = try builder(legs)
            let picture = try #require(built.payoff(in: ChartBox(width: 300, height: 110)))
            let loss = try #require(built.figures.first { $0.id == .largestLoss }?.value)
            #expect(picture.lowText == loss, "\(legs)")
        }
    }

    // MARK: 8: words

    @Test("The chooser names the columns that have no room")
    func columnsWithoutRoom() throws {
        let model = OptionChainViewModel(environment: try OptionsFixture.environment())
        #expect(model.droppedColumnsText(width: 2_000) == nil)
        let shown = model.visibleColumns(width: 420)
        let text = try #require(model.droppedColumnsText(width: 420))
        for column in model.chosenColumns {
            let title = Localizer.english.string("options.column.\(column.rawValue)")
            if !shown.contains(column) { #expect(text.contains(title), "\(title) in \(text)") }
        }
        #expect(model.chosenColumns.contains { !shown.contains($0) })
    }

    @Test("What IBKR says to a sent strategy does not stand under IB preview")
    func refusedStrategy() throws {
        let subject = try #require(try builder([(.call, 185, 1), (.call, 195, -1)]).reviewSubject)
        func caption(after error: BrokerError?) throws -> String {
            var review = try Fixture.ready(OrderReviewViewModel.combination(subject, environment: Fixture.environment(subject.draft.contract)))
            if let error {
                for id in review.warnings.filter(\.mustTick).map(\.id) { review.toggleWarning(id) }
                _ = review.confirm()
                review.sendingFailed(error)
            }
            return review.preview.caption
        }
        let preview = try caption(after: nil)
        #expect(try caption(after: .orderRejected(code: 201, reason: "Margin")) == "IBKR refused the order")
        #expect(try caption(after: .notConnected) != preview)
    }

    @Test("PRF-strategies-9: after IBKR refused a strategy the line of its preview is gone; a connection that broke keeps it")
    func previewLineAfterRefusal() throws {
        let subject = try #require(try builder([(.call, 185, 1), (.call, 195, -1)]).reviewSubject)
        for (error, isKept) in [(BrokerError.orderRejected(code: 201, reason: "Margin"), false), (.notConnected, true)] {
            var review = try Fixture.ready(OrderReviewViewModel.combination(subject, environment: Fixture.environment(subject.draft.contract)))
            review.receive(preview: Fixture.preview(warning: "If your order is not immediately executable, it may be rejected later."))
            #expect(review.warnings.contains { $0.id == OrderReviewViewModel.previewWarningId })
            for id in review.warnings.filter(\.mustTick).map(\.id) { review.toggleWarning(id) }
            _ = review.confirm()
            review.sendingFailed(error)
            #expect(review.warnings.contains { $0.id == OrderReviewViewModel.previewWarningId } == isKept, "\(error)")
        }
    }

    // MARK: 4: the note about the legs

    @Test("A note that is forgotten takes its Undo with it; one that is closed keeps it")
    func forgottenNote() async {
        let stack = UndoStack()
        let area = await KeelStore.strategyNotes("NVDA")
        for forgets in [true, false] {
            _ = await stack.record(label: "Template", area: area, noteText: "Bull call spread: 2 legs.") {}
            let entry = await stack.record(label: "Clear", area: area, noteText: "Cleared 2 legs.") {}
            if forgets { await stack.forgetNote(entry.id, in: area) } else { await stack.dismissNote(in: area) }
            let snapshot = await stack.snapshot()
            #expect(snapshot.note(for: area) == nil && snapshot.canUndo == !forgets)
        }
    }

    @Test("The builder empties after its strategy was sent, and not after another one")
    func clearedAfterSending() throws {
        var built = try builder([(.call, 185, 1), (.call, 195, -1)])
        let subject = try #require(built.reviewSubject)
        var other = try builder([(.call, 185, 1)])
        let nothing = other.clear(after: SentStrategy(orderId: "1", subject: subject))
        #expect(nothing == nil && other.hasLegs)
        let cleared = built.clear(after: SentStrategy(orderId: "1", subject: subject))
        let note = try #require(cleared)
        #expect(!built.hasLegs && !note.undoLabel.isEmpty)
        built.restore(note.before)
        #expect(built.legRows.count == 2)
    }
}

/// The same through the store.
@Suite("KeelCore A104: the preview of a strategy", .serialized)
@MainActor
struct StrategyPreviewTests {
    private func withOrder(language: AppLanguageChoice = .english, _ body: (KeelStore, PeekPanelViewModel) async throws -> Void) async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, initialSettings: KeelSettings(language: language))
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)
        let legs = try [(620.0, OrderSide.buy), (630.0, .sell)].map { strike, side in
            try ComboOrderLeg(
                conId: Int(strike), ratio: 1, side: side,
                contract: CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: strike, right: .call)
            )
        }
        let order = try Order(
            id: "a104", orderId: 9_301, clientId: 1, accountId: "DU0000000", contract: .stock("SPY"), comboLegs: legs, side: .buy,
            orderType: "LMT", totalQuantity: 3, limitPrice: 0.50
        )
        broker.publishForTests([.ordersSnapshot(accountId: "DU0000000", open: store.liveOpenOrders + [order], completed: store.liveCompletedOrders)])
        await store.flushBrokerEvents()
        store.selectPortfolioTab(.orders)
        store.setSelection(.order(id: "a104"))
        store.openPeek()
        try await body(store, await store.settledPeekPanel())
        await store.shutdown()
    }

    private func texts(_ rows: [PeekFactRowViewModel]) -> [String: String] {
        Dictionary(rows.compactMap { row in
            guard case .text(let value, _, _, _, _) = row.kind else { return nil }
            return (row.id, value)
        }, uniquingKeysWith: { first, _ in first })
    }

    @Test("The preview of a working strategy says its name and legs and compares it with the price of the legs together")
    func strategy() async throws {
        try await withOrder { store, panel in
            #expect(panel.kind == .workingOrder)
            let facts = texts(panel.overviewFacts), details = texts(panel.detailGroups.flatMap(\.rows))
            #expect(facts["f-leg-0"]?.contains("620") == true && facts["f-leg-1"]?.contains("630") == true, "\(facts)")
            let quotes = try [620.0, 630].map { strike in
                try #require(store.quote(for: CanonicalMarket.optionContract(underlying: "SPY", expiry: "20261218", strike: strike, right: .call)))
            }
            let bid = try #require(quotes[0].bid) - (try #require(quotes[1].ask)), ask = try #require(quotes[0].ask) - (try #require(quotes[1].bid))
            #expect(details["da-net"] == "\(KeelFormat.decimal(bid)) \u{00D7} \(KeelFormat.decimal(ask))", "\(details)")
            let mid = try #require(Double(facts["f-mid"] ?? ""))
            #expect(abs(mid - (bid + ask) / 2) < 0.011)
            #expect(details["da-last"] == nil, "The price of the stock says nothing about the price of the strategy.")
        }
        try await withOrder(language: .simplifiedChinese) { _, panel in
            for value in texts(panel.overviewFacts + panel.detailGroups.flatMap(\.rows)).values { #expect(!value.contains(/[a-z]{4,}/), "\(value)") }
            for row in panel.overviewFacts + panel.detailGroups.flatMap(\.rows) { #expect(!row.label.contains(/[a-z]{4,}/), "\(row.label)") }
        }
    }
}
