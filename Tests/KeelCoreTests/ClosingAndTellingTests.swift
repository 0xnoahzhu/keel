import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// A87: closing, changing and telling, through the store and its view models.
@Suite("A87: closing, changing and telling", .timeLimit(.minutes(2)))
@MainActor
struct ClosingAndTellingTests {
    typealias Fixture = TradingStoreFixture

    private func run(_ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void) async throws {
        try await Fixture.run { store, clock in try await body(store, try #require(store.broker as? SimulatedBroker), clock) }
    }

    private func passes(_ seconds: Int, _ store: KeelStore, _ clock: TestClock) async {
        for _ in 0..<seconds {
            for _ in 0..<50 { await Task.yield() }
            clock.advance(seconds: 1)
        }
        for _ in 0..<50 { await Task.yield() }
        await store.flushBrokerEvents()
    }

    /// NVDA: the shares of the day and two calls bought in the simulated market.
    private func buysTwoCalls(_ store: KeelStore, _ broker: SimulatedBroker) async throws -> [Position] {
        for strike in [170.0, 180.0] {
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: .call)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
        }
        for _ in 0..<3 { await broker.stepTick() }
        await store.flushBrokerEvents()
        let calls = store.effectivePositions.filter { $0.contract.symbol == "NVDA" && $0.contract.kind == .option }
        try #require(calls.count == 2)
        return calls
    }

    // MARK: 1. A row acts on its own contract

    @Test("Closing one of two options of a stock that is held too is about that option; by the symbol alone it is about the shares")
    func ownContract() async throws {
        try await run { store, broker, _ in
            for held in try await buysTwoCalls(store, broker) {
                #expect(await store.openClosingReview(contractId: held.contract.id))
                let draft = try #require(store.openedReview()?.review.ticket?.draft)
                #expect(draft.contract.id == held.contract.id && draft.quantity == 3 && draft.side == .sell)
                _ = await store.handleEscape()
            }
            #expect(await store.openClosingReview(contractId: "stock:NVDA"))
            #expect(store.openedReview()?.review.ticket?.draft.contract.kind == .stock)
            _ = await store.handleEscape()
            // Of TSLA only an option is held: there are no shares to close.
            #expect(await !store.openClosingReview(contractId: "stock:TSLA"))
        }
    }

    @Test("B and S, as keys and in the menu Trade, name and trade the option of the selected row; on Trade they are about the symbol in sight")
    func lettersOfTheSelectedRow() async throws {
        try await run { store, broker, _ in
            @MainActor func titles() -> [String] { [CommandId.buy, .sell].compactMap { CommandRouter.find($0, in: store.menus())?.title } }
            await store.navigate(to: .portfolio)
            let calls = try await buysTwoCalls(store, broker)
            for call in calls {
                store.setSelection(.position(id: call.id))
                let strike = try #require(call.contract.option?.strikeLabel)
                #expect(titles() == ["Buy NVDA Dec 11 \(strike) Call\u{2026}", "Sell NVDA Dec 11 \(strike) Call\u{2026}"])
                for (command, side) in [(CommandId.buy, OrderSide.buy), (.sell, .sell)] {
                    #expect(await store.dispatchCommand(command))
                    #expect(store.activeOrderDraft?.contract.id == call.contract.id && store.activeOrderDraft?.side == side)
                    _ = await store.handleEscape()
                }
            }
            let shares = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
            store.setSelection(.position(id: shares.id))
            #expect(titles() == ["Buy NVDA\u{2026}", "Sell NVDA\u{2026}"])
            // On Trade the chart shows the stock, whatever row was selected before.
            store.setSelection(.position(id: calls[0].id))
            await store.navigate(to: .trade)
            #expect(titles() == ["Buy NVDA\u{2026}", "Sell NVDA\u{2026}"])
            #expect(await store.dispatchCommand(.buy))
            #expect(store.activeOrderDraft?.contract.kind == .stock)
        }
    }

    // MARK: 3. The closing order follows the market

    private func environment(bid: Double?, ask: Double? = 184.14, feed: MarketDataFeedKind = .live) throws -> OrderTicketEnvironment {
        var environment = try TradingFixture.environment(
            quote: Quote(symbol: "NVDA", last: 184.12, bid: bid, ask: ask, previousClose: 181.01, feedKind: feed), held: 600
        )
        environment.quoteTime = TradingFixture.now
        return environment
    }

    @Test("The limit is the bid of the moment, and a limit of the user's own stands")
    func followsTheBid() throws {
        let stop = try TradingFixture.workingOrder()
        var review = try OrderReviewViewModel.close(environment: try environment(bid: 184.10), workingOrders: [stop]).get()
        #expect(review.ticket?.draft.limitPrice == 184.10)
        review.receive(try environment(bid: 183.40), workingOrders: [stop])
        #expect(review.ticket?.draft.limitPrice == 183.40 && review.sentence.contains("183.40"))
        #expect(!review.warnings.contains { ["price", "moved", "beyond"].contains($0.id) })

        var own = try OrderReviewViewModel.close(limitPrice: 184.10, environment: try environment(bid: 184.10), workingOrders: [stop]).get()
        own.receive(try environment(bid: 183.40), workingOrders: [stop])
        #expect(own.ticket?.draft.limitPrice == 184.10)
        let beyond = try #require(own.warnings.first { $0.id == "beyond" })
        #expect(beyond.mustTick && beyond.text.contains("184.10") && beyond.text.contains("183.40"))
        #expect(beyond.text.contains("has no stop until it fills"), "\(beyond.text)")
    }

    @Test("A price that does not move holds the limit still, and the review says of when it is", arguments: [MarketDataFeedKind.frozen, .delayed])
    func standsStill(_ feed: MarketDataFeedKind) throws {
        var review = try OrderReviewViewModel.close(environment: try environment(bid: 184.10), workingOrders: []).get()
        review.receive(try environment(bid: 183.40, feed: feed), workingOrders: [])
        #expect(review.ticket?.draft.limitPrice == 184.10)
        let line = try #require(review.warnings.first { $0.id == "price" })
        #expect(line.text.contains("183.40") && line.text.contains("ET") && !line.mustTick, "\(line.text)")
        review.receive(try environment(bid: nil), workingOrders: [])
        #expect(review.ticket?.draft.limitPrice == 184.10)
        #expect(review.warnings.first { $0.id == "price" }?.text.contains("no bid now") == true)
    }

    @Test("A market that left the limit when Confirm comes: held back, the limit goes along and the review says so; the second time it goes out")
    func heldBack() throws {
        let stop = try TradingFixture.workingOrder()
        var review = try OrderReviewViewModel.close(environment: try environment(bid: 184.10), workingOrders: [stop]).get()
        let risen = try environment(bid: 184.60)
        let isHeldByRise = review.holdBackClosing(risen, workingOrders: [stop])
        #expect(!isHeldByRise, "A better price is no reason to wait.")
        let fallen = try environment(bid: 183.40)
        let isHeldByFall = review.holdBackClosing(fallen, workingOrders: [stop])
        #expect(isHeldByFall)
        #expect(review.ticket?.draft.limitPrice == 183.40)
        #expect(review.warnings.first { $0.id == "moved" }?.text.contains("Nothing was cancelled and nothing sent") == true)
        let isHeldTwice = review.holdBackClosing(fallen, workingOrders: [stop])
        #expect(!isHeldTwice)
    }

    @Test("A stop cancelled for the close is named after the sending; after ten seconds without a fill the note says so and offers the change")
    func toldAfterSending() async throws {
        try await run { store, broker, clock in
            let nvda = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
            let stop = try #require(store.liveOpenOrders.first { $0.id == "o1" })
            // What the review sends, with a limit far above the market: it waits.
            let order = try await broker.placeOrder(BrokerOrderRequest(
                contract: nvda, side: .sell, orderType: "LMT", quantity: 600, limitPrice: 230,
                closesPosition: true, cancelsWorkingOrderIds: [stop.id]
            ))
            await store.flushBrokerEvents()
            try #require(!store.liveOpenOrders.contains { $0.id == stop.id })
            store.trading.replacedOrders[order.id] = [stop]
            await store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 600 NVDA, limit 230.00.")
            await store.refreshTradingNotes()
            await store.startFollowingSentOrder(id: order.id, sentence: "Sell 600 NVDA, limit 230.00")
            let sent = try #require(store.trading.sentNote)
            @MainActor func note() -> InlineNote? { store.undoSnapshot.note(for: KeelStore.orderNotes) }
            let first = try #require(note())
            #expect(first.text.hasPrefix("Sent to IBKR") && first.text.contains("Sell stop 172.00 \u{00D7} 600 was cancelled for it"), "\(first.text)")
            #expect(first.text.contains("the position has no stop until this order fills"))
            #expect(store.orderToChange(from: first) == nil)
            await passes(11, store, clock)
            let later = try #require(note())
            #expect(later.kind == .warning && later.text.contains("It has not filled yet. The bid was"), "\(later.text)")
            #expect(store.orderToChange(from: later) == sent.orderId)
            #expect(store.liveOpenOrders.contains { $0.id == sent.orderId && $0.contract.id == nvda.id })
            // Cancelled after all: the position is held without a stop, and the note says that.
            _ = try await broker.cancelOrder(id: sent.orderId)
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            await passes(1, store, clock)
            #expect(note()?.text.hasSuffix("was cancelled for it before: the position has no stop.") == true, "\(note()?.text ?? "none")")
            #expect(store.orderToChange(from: note()) == nil)
        }
    }

    @Test("News of an order that comes while its note is being written does not end the note: it goes on telling what became of the order")
    func newsWhileWriting() async throws {
        try await run { store, broker, _ in
            let nvda = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
            let stop = try #require(store.liveOpenOrders.first { $0.id == "o1" })
            let order = try await broker.placeOrder(BrokerOrderRequest(
                contract: nvda, side: .sell, orderType: "LMT", quantity: 600, limitPrice: 230,
                closesPosition: true, cancelsWorkingOrderIds: [stop.id]
            ))
            await store.flushBrokerEvents()
            store.trading.replacedOrders[order.id] = [stop]
            await store.postTradingNote("Sent to IBKR: Sell 600 NVDA, limit 230.00.", in: KeelStore.orderNotes)
            // A message about the order at every moment at which the writing waits.
            let news = Task { @MainActor in
                for _ in 0..<200 {
                    await store.followSentOrder()
                    await Task.yield()
                }
            }
            await store.startFollowingSentOrder(id: order.id, sentence: "Sell 600 NVDA, limit 230.00")
            await news.value
            #expect(store.trading.sentNote?.orderId == order.id)
            #expect(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text.contains("was cancelled for it") == true)
        }
    }

    @Test("The note about an option that has not filled writes the bid as option prices are written, with two decimals")
    func optionPriceInTheNote() async throws {
        try await run { store, broker, clock in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 200, right: .call)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            for _ in 0..<3 { await broker.stepTick() }
            let order = try await broker.placeOrder(BrokerOrderRequest(
                contract: call, side: .sell, orderType: "LMT", quantity: 3, limitPrice: 50,
                orderRef: OrderReviewViewModel.closingReference, closesPosition: true
            ))
            await store.flushBrokerEvents()
            let bid = try #require(store.quote(for: call)?.bid)
            try #require(bid > 0 && bid < 1)
            await store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 3 NVDA Dec 11 200 Calls, limit 50.00.")
            await store.refreshTradingNotes()
            await store.startFollowingSentOrder(id: order.id, sentence: "Sell 3 NVDA Dec 11 200 Calls, limit 50.00")
            await passes(11, store, clock)
            let text = try #require(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text)
            #expect(text.contains(#/The bid was 0\.\d\d at /#), "\(text)")
        }
    }

    // MARK: 4. The stop

    @Test("The stop lies 2 % from the bid, for a short position from the ask")
    func stopDistance() throws {
        let long = try Position(contract: TradingFixture.nvda(), quantity: 600, averagePrice: 176)
        let short = try Position(contract: TradingFixture.nvda(), quantity: -600, averagePrice: 176)
        let quote = Quote(symbol: "NVDA", last: 105, bid: 100, ask: 110)
        #expect(ProtectiveStop.proposedPrice(for: long, quote: quote) == 98)
        #expect(ProtectiveStop.proposedPrice(for: short, quote: quote) == 112.2)
        #expect(ProtectiveStop.proposedPrice(for: long, quote: Quote(symbol: "NVDA")) == nil)
        // An option's has more room, and an old last trade does not move it to the wrong side of the market (`REH-O34`).
        let call = try TradingFixture.call(), wide = Quote(symbol: "NVDA", last: 9, bid: 4.50, ask: 4.70)
        #expect(ProtectiveStop.proposedPrice(for: try Position(contract: call, quantity: 2, averagePrice: 4), quote: wide) == 3.90)
        #expect(ProtectiveStop.proposedPrice(for: try Position(contract: call, quantity: -2, averagePrice: 4), quote: wide) == 5.30)
        let stop = try TradingFixture.workingOrder()
        #expect(ProtectiveStop.working(for: long, in: [stop], clientId: 0)?.id == stop.id)
        #expect(ProtectiveStop.working(for: short, in: [stop], clientId: 0) == nil)
    }

    // MARK: 6. Which order is meant

    @Test("Orders and fills belong together by the number IBKR gives for good, else by number and program, and never by 0")
    func belonging() throws {
        func order(_ id: Int, permId: Int?, client: Int = 0) throws -> Order {
            try Order(orderId: id, permId: permId, clientId: client, contract: Contract.stock("NVDA"), side: .buy, orderType: "LMT", totalQuantity: 1, limitPrice: 1)
        }
        func fill(_ id: Int, permId: Int?, client: Int = 0) throws -> OrderExecution {
            try OrderExecution(
                execId: "e", orderId: id, clientId: client, contract: Contract.stock("NVDA"), side: .buy, quantity: 1, price: 1, venue: "ARCA",
                timestamp: TradingFixture.now
            ).withPermId(permId)
        }
        #expect(try order(0, permId: 7).isOrder(of: fill(0, permId: 7)))
        #expect(try !order(5, permId: 7).isOrder(of: fill(5, permId: 8)))
        #expect(try order(5, permId: nil).isOrder(of: fill(5, permId: 8)))
        #expect(try !order(5, permId: nil).isOrder(of: fill(5, permId: nil, client: 3)))
        #expect(try !order(0, permId: nil).isOrder(of: fill(0, permId: nil)))
    }

    // MARK: 9. Stop and target of another size

    @Test("A stop of another size than its entry: a notice of Keel's own that needs action, over when the sizes agree, and told once more when the entry fills", arguments: [false, true])
    func partsDiffer(_ fills: Bool) async throws {
        try await run { store, broker, clock in
            let entry = try await broker.placeOrder(BrokerOrderRequest(
                contract: Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 150,
                bracket: BrokerBracketAttachment(stopPrice: 140, stopOrderType: "STP", targetPrice: 250)
            ))
            await store.flushBrokerEvents()
            await broker.keepSizeOfParts()
            _ = try await store.modifyOrder(id: entry.id, patch: BrokerOrderPatch(quantity: 150), in: entry.accountId)
            await passes(20, store, clock)
            @MainActor func notice() -> StoredNotificationEntry? { store.notificationEntries.first { $0.id == "parts-\(entry.id)" } }
            let told = try #require(notice())
            #expect(told.item.title.hasPrefix("Stop or target of another size") && !told.item.title.contains("message from IBKR"))
            #expect(told.activeNeedsAction && !told.isOver)
            // Its words exist in Chinese too: no English is left but the names.
            let words = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: told.item.timestamp)
            #expect(!words.title(of: try #require(told.item.order)).contains("another size"))

            if fills {
                // It fills with 150 while its stop is for 100: told once more, because now the stop can be changed.
                let parts = store.liveOpenOrders.filter { $0.parentId == entry.orderId }
                let filled = try Order(
                    id: entry.id, orderId: entry.orderId, clientId: entry.clientId, accountId: entry.accountId, contract: entry.contract,
                    side: .buy, orderType: "LMT", totalQuantity: 150, filledQuantity: 150, limitPrice: 150, status: .filled
                )
                await broker.say([.ordersSnapshot(
                    accountId: entry.accountId, open: parts, completed: [CompletedOrder(order: filled, completedAt: clock.now, statusText: "Filled")]
                )])
                await store.flushBrokerEvents()
                await passes(1, store, clock)
                let again = try #require(store.notificationEntries.first { $0.id == "parts-filled-\(entry.id)" })
                #expect(again.activeNeedsAction && again.item.body.contains("filled with 150, and its stop or target is for 100"), "\(again.item.body)")
            } else {
                _ = try await store.modifyOrder(id: entry.id, patch: BrokerOrderPatch(quantity: 100), in: entry.accountId)
                await store.flushBrokerEvents()
                await passes(1, store, clock)
            }
            #expect(notice()?.isOver == true)
        }
    }

    // MARK: 10. "Closest"

    @Test("Closest: by its sign, only since the order was placed and in its hours; else nothing")
    func closest() throws {
        let day = TradingFixture.now
        func bar(_ minutes: Double, low: Double, high: Double) -> Bar {
            Bar(timestamp: day.addingTimeInterval(minutes * 60), open: low, high: high, low: low, close: high, volume: 1)
        }
        let order = try Order(orderId: 1, contract: Contract.stock("NVDA"), side: .buy, orderType: "LMT", totalQuantity: 1, limitPrice: 100)
        func closest(placed: Double?) -> PeekClosestPrice? {
            PeekClosestPrice.of(
                order, placedAt: placed.map { day.addingTimeInterval($0 * 60) }, waitsForLower: true,
                fiveMinuteBars: [bar(-20, low: 90, high: 91), bar(-10, low: 101, high: 102), bar(-5, low: 103, high: 104)], dailyBars: [],
                last: 105, now: day, schedule: .usEquities
            )
        }
        #expect(closest(placed: -15)?.price == 101)
        #expect(closest(placed: -15)?.distance(from: 100) == "1.00 above")
        #expect(closest(placed: -15)?.distance(from: 101.5) == "0.50 below")
        #expect(closest(placed: nil) == nil)
    }

    // MARK: 2, 7. The preview

    private func preview(_ store: KeelStore) -> [String: PeekCommandButtonViewModel] {
        Dictionary(uniqueKeysWithValues: store.peekPanelViewModel().commandBar.buttons.map { ($0.id, $0) })
    }

    @Test("Orders of a strategy or of another program are no protection that a close would cancel")
    func ordersThatStay() async throws {
        try await run { store, broker, _ in
            let foreign = try Order(
                id: "tws-1", orderId: 0, permId: 900_001, clientId: 99, contract: Contract.stock("QQQ"), side: .sell, orderType: "LMT",
                totalQuantity: 10, limitPrice: 900, status: .submitted
            )
            await broker.addOrder(ofOtherProgram: foreign)
            await store.flushBrokerEvents()
            let position = try #require(store.effectivePositions.first { $0.contract.symbol == "QQQ" })
            store.setSelection(.position(id: position.id))
            store.openPeek()
            #expect("\(store.peekPanelViewModel())".contains("Closing leaves Sell limit 900.00 \u{00D7} 10 working: it was placed in another app."))
            #expect(preview(store)["cmd-add"]?.keyCap == "B" && preview(store)["cmd-reduce"]?.keyCap == "S")
            // Beside a stop of Keel's own: that one goes, the other stays.
            await broker.addOrder(ofOtherProgram: try Order(
                id: "tws-2", orderId: 0, permId: 900_002, clientId: 99, contract: Contract.stock("NVDA"), side: .sell, orderType: "LMT",
                totalQuantity: 10, limitPrice: 900, status: .submitted
            ))
            await store.flushBrokerEvents()
            let nvda = try #require(store.effectivePositions.first { $0.contract.symbol == "NVDA" })
            store.setSelection(.position(id: nvda.id))
            #expect("\(store.peekPanelViewModel())".contains("Closing cancels 1 of the 2 orders on NVDA: the rest was placed in another app."))
        }
    }

    // MARK: 13. Exercise as many as wanted

    @Test("Exercise and lapse ask for the number of contracts: all are proposed, fewer change the whole review, and what is not held is refused", arguments: [
        OptionExerciseAction.exercise, .lapse
    ])
    func numberOfContracts(_ action: OptionExerciseAction) throws {
        let call = try TradingFixture.call()
        let environment = try TradingFixture.environment(call, quote: TradingFixture.optionQuote(), held: 60)
        var review = try OrderReviewViewModel.exercise(action, environment: environment).get()
        #expect(review.contractsText == "60" && review.contractsOfText == "of 60 held" && review.contractsProblem == nil)
        review.advanceTime(by: 0.6)
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        #expect(review.footer.isConfirmEnabled)

        let isTaken = review.typeContracts("5")
        #expect(isTaken && review.exercise?.quantity == 5 && review.sentence.contains(" 5 NVDA"), "\(review.sentence)")
        #expect(!review.footer.isConfirmEnabled, "Another number arms Confirm anew.")
        for text in ["", "0", "61", "five", "-3", "2.5"] {
            _ = review.typeContracts(text)
            review.advanceTime(by: 0.6)
            #expect(review.contractsProblem?.contains("from 1 to 60") == true && review.contractsText == text)
            // The store sends the state of the account at every moment: the fault stays.
            review.receive(environment, workingOrders: [])
            #expect(!review.footer.isConfirmEnabled && review.footer.statusText.contains("from 1 to 60"), "\(text)")
        }
        _ = review.stepContracts(1, isLarge: false)
        #expect(review.contractsText == "6" && review.contractsProblem == nil)
        _ = review.stepContracts(-1, isLarge: true)
        #expect(review.contractsText == "1")
        review.advanceTime(by: 0.6)
        for warning in review.warnings where warning.mustTick && !warning.isTicked { review.toggleWarning(warning.id) }
        guard case .exercise(let request)? = review.confirm() else { Issue.record("not armed: \(review.footer.statusText)"); return }
        #expect(request.quantity == 1 && request.action == action)
        let isTakenWhileSending = review.typeContracts("9")
        #expect(!isTakenWhileSending)
    }

    @Test("An exercise that costs more than the buying power says so, and its figures are Keel's estimate", arguments: SupportedLanguage.allCases)
    func moneyForShares(_ language: SupportedLanguage) throws {
        let call = try TradingFixture.call()
        let strike = try #require(call.option?.strike)
        let environment = try TradingFixture.environment(call, quote: TradingFixture.optionQuote(), held: 200, language: language)
        let affordable = Int(environment.account.buyingPower / (strike * 100))
        try #require(affordable >= 1 && affordable < 200)
        var review = try OrderReviewViewModel.exercise(.exercise, environment: environment).get()
        let warning = try #require(review.warnings.first { $0.id == "exerciseMoney" })
        #expect(warning.mustTick && warning.text.contains(KeelFormat.usd(strike * 20_000)))
        _ = review.typeContracts("\(affordable)")
        #expect(!review.warnings.contains { $0.id == "exerciseMoney" })
        #expect(review.preview.caption == Localizer(language: language).string("phrase.estimate"))
        #expect(try !OrderReviewViewModel.exercise(.lapse, environment: environment).get().warnings.contains { $0.id == "exerciseMoney" })
        let put = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .put)
        let selling = try TradingFixture.environment(put, quote: TradingFixture.optionQuote(), held: 200)
        #expect(try !OrderReviewViewModel.exercise(.exercise, environment: selling).get().warnings.contains { $0.id == "exerciseMoney" })
    }

    // MARK: 14. Cancel All

    @Test("Cancel All names the orders in its one question, and a note says afterwards how many went, in place of an older one")
    func cancelAll() async throws {
        try await run { store, broker, clock in
            let orders = store.ordersOfCancelAll
            try #require(orders.count > 1)
            await store.undoStack.postNote(in: KeelStore.orderNotes, text: "Not cancelled: an older note.")
            await store.refreshTradingNotes()
            #expect(store.askCancelAllOrders())
            let message = try #require(store.overlays.confirmationAlert?.message)
            for order in orders { #expect(message.contains(order.contract.symbol), "\(message)") }
            #expect(message.contains("Sell stop 172.00 \u{00D7} 600 NVDA\n"), "\(message)")
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            await passes(1, store, clock)
            #expect(store.liveOpenOrders.allSatisfy { !$0.status.isWorking })
            #expect(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text == "Cancel All: \(orders.count) orders cancelled.")
        }
    }

    @Test("A long list in the question of Cancel All ends with the number of the rest")
    func longList() async throws {
        try await run { store, _, _ in
            let order = try TradingFixture.workingOrder()
            let twelve = store.namesOfOrders(Array(repeating: order, count: 12))
            #expect(twelve.count == 12 && twelve.last?.contains("NVDA") == true)
            let thirty = store.namesOfOrders(Array(repeating: order, count: 30))
            #expect(thirty.count == 12 && thirty.last == "and 19 more")
        }
    }

    // MARK: 15. What a closing order cancels

    @Test("All orders that go for a closing order stand in one line with one tick, once, the protective stop first", arguments: SupportedLanguage.allCases)
    func oneTick(_ language: SupportedLanguage) throws {
        let limit = try TradingFixture.workingOrder(id: 4_022, type: "LMT", quantity: 100, aux: nil, limit: 200)
        let entry = try TradingFixture.workingOrder(id: 4_023, side: .buy, type: "LMT", quantity: 50, aux: nil, limit: 150)
        let stop = try TradingFixture.workingOrder()
        let environment = try TradingFixture.environment(held: 600, language: language)
        let review = try OrderReviewViewModel.close(environment: environment, workingOrders: [limit, entry, stop]).get()
        let boxes = review.warnings.filter { $0.text.contains("172.00") || $0.text.contains("200.00") || $0.text.contains("150.00") }
        #expect(boxes.count == 1 && boxes.first?.mustTick == true)
        let lines = try #require(boxes.first?.text.split(separator: "\n"))
        #expect(lines.count == 4 && lines[0].contains("3") && lines[1].contains("172.00"), "\(lines)")
        #expect(!review.notes.contains { $0.contains("172.00") })
        #expect(Set(review.previewRequest?.cancelsWorkingOrderIds ?? []) == [limit.id, entry.id, stop.id])
    }

    @Test("VoiceOver reads a closing review once, not again at every price")
    func readOnce() throws {
        let stop = try TradingFixture.workingOrder()
        var review = try OrderReviewViewModel.close(environment: try environment(bid: 184.10), workingOrders: [stop]).get()
        let first = review.speech
        review.receive(try environment(bid: 183.40), workingOrders: [stop])
        #expect(review.speech.sentence.contains("183.40"))
        #expect(review.speech.news(since: first).isEmpty, "\(review.speech.news(since: first))")
        let isHeld = review.holdBackClosing(try environment(bid: 182.00), workingOrders: [stop])
        #expect(isHeld && review.speech.news(since: first).contains { $0.contains("confirm again") })
    }
}
