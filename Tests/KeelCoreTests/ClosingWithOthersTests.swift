import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// A105: what a closing order meets, by the review alone.
@Suite("A105: closing, and what works beside it")
struct ClosingWithOthersTests {
    typealias Fixture = TradingFixture

    static func option(_ strike: Double) throws -> Contract {
        try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: .call)
    }

    /// Sells `quantity` calls 200 and buys as many calls 210: a strategy that closes a held spread.
    static func spread(
        id: Int = 31, _ quantity: Int = 5, sells: Double = 200, buys: Double = 210, side: OrderSide = .sell, clientId: Int = 0, isNamed: Bool = true,
        filled: Int = 0
    ) throws -> Order {
        try Order(
            id: "order-\(id)", orderId: clientId == 0 ? id : 0, permId: 900_000 + id, clientId: clientId, contract: Fixture.nvda(),
            comboLegs: [
                ComboOrderLeg(conId: 0, ratio: 1, side: .sell, contract: isNamed ? option(sells) : nil),
                ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: option(buys))
            ],
            side: side, orderType: "LMT", totalQuantity: Decimal(quantity), filledQuantity: Decimal(filled), limitPrice: 1.20, status: .submitted
        )
    }

    private static func ended(_ order: Order, filled: Int, outcome: CompletedOrderOutcome) throws -> CompletedOrder {
        let end = try Order(
            id: order.id, orderId: order.orderId, contract: order.contract, side: order.side, orderType: order.orderType,
            totalQuantity: order.totalQuantity, filledQuantity: Decimal(filled), auxPrice: order.auxPrice, status: outcome == .filled ? .filled : .cancelled
        )
        return CompletedOrder(order: end, completedAt: Fixture.now, outcome: outcome, statusText: "")
    }

    private func calls(_ held: Int, quote: Quote? = Fixture.optionQuote()) throws -> OrderTicketEnvironment {
        try Fixture.environment(Self.option(200), quote: quote, held: held, averagePrice: 3)
    }

    private func close(_ environment: OrderTicketEnvironment, _ orders: [Order], quantity: Int? = nil) throws -> OrderReviewViewModel {
        try OrderReviewViewModel.close(quantity: quantity, environment: environment, workingOrders: orders).get()
    }

    // MARK: 1

    @Test("What an order still does with a contract: a single one by its contract, a strategy by its legs, whatever side the strategy has")
    func effects() throws {
        let call = try Self.option(200), upper = try Self.option(210)
        for side in [OrderSide.sell, .buy] {
            let order = try Self.spread(side: side, filled: 2)
            #expect(order.effects(on: call) == [OrderEffect(side: .sell, quantity: 3)])
            #expect(order.effects(on: upper) == [OrderEffect(side: .buy, quantity: 3)])
            #expect(order.effects(on: try Fixture.nvda()).isEmpty, "The contract of a strategy is the stock, which it does not trade.")
        }
        let unnamed = try Self.spread(isNamed: false)
        #expect(unnamed.effects(on: call) == [OrderEffect(side: .sell, quantity: 5, isCertain: false)])
        #expect(unnamed.effects(on: try Contract.option(underlying: "AAPL", expiry: "20261211", strike: 200, right: .call)).isEmpty)
        let stop = try OrderReviewFixture.stop()
        // An ETF comes as a stock until IBKR has said what it is: the same shares.
        let spy = try Order(orderId: 5, contract: Contract.stock("SPY"), side: .sell, orderType: "LMT", totalQuantity: 9, limitPrice: 700, status: .submitted)
        #expect(spy.works(on: try Contract.etf("SPY")))
        #expect(stop.effects(on: try Fixture.nvda()) == [OrderEffect(side: .sell, quantity: 600)] && stop.effects(on: call).isEmpty)
    }

    @Test("A full close names a strategy that sells the same option, with its legs, and cancels it first")
    func strategyIsCancelled() throws {
        let spread = try Self.spread()
        let review = try close(calls(5), [spread])
        #expect(review.previewRequest?.cancelsWorkingOrderIds == [spread.id])
        let line = try #require(review.warnings.first { $0.id == OrderReviewViewModel.cancelledOrdersId })
        #expect(line.mustTick && line.text.contains("Sell 5 NVDA Dec 11 200 C, Buy 5 NVDA Dec 11 210 C"), "\(line.text)")
        // Of two the line counts both and says on what.
        let stop = try Order(
            orderId: 40, contract: Self.option(200), side: .sell, orderType: "STP", totalQuantity: 5, auxPrice: 2, status: .submitted
        )
        let both = try #require(try close(calls(5), [spread, stop]).warnings.first { $0.id == OrderReviewViewModel.cancelledOrdersId })
        #expect(both.text.hasPrefix("Closing cancels your 2 orders on NVDA Dec 11 200 C:"), "\(both.text)")
    }

    @Test("A part of the calls, or an ordinary sale of them, beside such a strategy has the line to tick; one of another program too")
    func strategyBesideAPart() throws {
        let part = try close(calls(5), [Self.spread()], quantity: 3)
        #expect(part.previewRequest?.cancelsWorkingOrderIds == [])
        let line = try #require(part.warnings.first { $0.id == "working" })
        #expect(line.mustTick && line.text.contains("this sells 3 more than you hold"), "\(line.text)")

        var ticket = try Fixture.ticket(side: .sell, environment: calls(5))
        ticket.receive(draft: ticket.draft.editing { $0.sizeMode = .shares; $0.quantity = 5 })
        let sale = OrderReviewViewModel.order(in: ticket, workingOrders: [try Self.spread()])
        #expect(sale.warnings.first { $0.id == "working" }?.text.contains("this sells 5 more than you hold") == true)

        let foreign = try Self.spread(clientId: 99)
        let beside = try close(calls(5), [foreign])
        #expect(beside.previewRequest?.cancelsWorkingOrderIds == [])
        #expect(beside.warnings.first { $0.id == "elsewhere" }?.mustTick == true)
    }

    @Test("Closing the shares leaves a strategy without a leg of them alone, and takes a buy order of Keel along")
    func sharesLeaveTheSpread() throws {
        let stop = try OrderReviewFixture.stop(), spread = try Self.spread()
        let buy = try Order(orderId: 41, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: 170, status: .submitted)
        let review = try close(Fixture.environment(held: 600), [stop, spread, buy])
        #expect(review.previewRequest?.cancelsWorkingOrderIds == [stop.id, buy.id])
        #expect(!review.warnings.contains { $0.id == "working" || $0.id == "elsewhere" })
        #expect(OrderReviewViewModel.ordersCancelled(byClosing: try Fixture.nvda(), among: [stop, spread, buy], clientId: 0).map(\.id) == [stop.id, buy.id])
    }

    @Test("A strategy that comes while the review of a part is open gets its line")
    func strategyComes() throws {
        var review = Fixture.ready(try close(calls(5), [], quantity: 3))
        #expect(!review.warnings.contains { $0.id == "working" })
        review.receive(try calls(5), workingOrders: [try Self.spread()])
        #expect(review.warnings.contains { $0.id == "working" && $0.mustTick } && !review.footer.isConfirmEnabled)
    }

    // MARK: 3

    @Test("An order that was to be cancelled has filled and the position does not show it yet: nothing can be confirmed; cancelled as it stood, it is out of the way")
    func filledBeforeThePosition() throws {
        let stop = try OrderReviewFixture.stop()
        let environment = try Fixture.environment(held: 600)
        func opened() throws -> OrderReviewViewModel {
            var review = Fixture.ready(try close(environment, [stop]))
            for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
            #expect(review.footer.isConfirmEnabled)
            return review
        }
        var filled = try opened()
        // The list says first that the order is gone, and later how.
        filled.receive(environment, workingOrders: [], finishedOrders: [])
        #expect(!filled.footer.isConfirmEnabled && filled.footer.statusText.hasPrefix("Waiting for IBKR to say how this order ended"))
        filled.receive(environment, workingOrders: [], finishedOrders: [try Self.ended(stop, filled: 600, outcome: .filled)])
        #expect(!filled.footer.isConfirmEnabled && filled.footer.statusText.contains("Waiting for the new position"), "\(filled.footer.statusText)")
        #expect(filled.previewRequest?.cancelsWorkingOrderIds == [stop.id], "The broker hears its name too, and holds the order back.")
        filled.receive(try Fixture.environment(held: 0), workingOrders: [], finishedOrders: [try Self.ended(stop, filled: 600, outcome: .filled)])
        #expect(filled.footer.statusText.contains("position changed while the sheet was open"))

        var cancelled = try opened()
        cancelled.receive(environment, workingOrders: [], finishedOrders: [try Self.ended(stop, filled: 0, outcome: .cancelled)])
        for warning in cancelled.warnings where warning.mustTick && !warning.isTicked { cancelled.toggleWarning(warning.id) }
        #expect(cancelled.footer.isConfirmEnabled, "\(cancelled.footer.statusText)")
    }

    @Test("A sale under review: the stop beside it fills, and the line that has to be ticked is another one; the 0.6 seconds run again")
    func placedBesideAChangedPosition() throws {
        let stop = try OrderReviewFixture.stop()
        var ticket = try Fixture.ticket(side: .sell, environment: Fixture.environment(held: 600))
        ticket.receive(draft: ticket.draft.editing { $0.sizeMode = .shares; $0.quantity = 600 })
        var review = Fixture.ready(OrderReviewViewModel.order(in: ticket, workingOrders: [stop]))
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        #expect(review.footer.isConfirmEnabled)
        let limit = review.ticket?.draft.limitPrice
        review.receive(try Fixture.environment(held: 0), workingOrders: [])
        let (first, second) = (review.takeMustStartAnew(), review.takeMustStartAnew())
        #expect(first && !second)
        #expect(!review.arming.hasWaitedArmingDelay && review.arming.previewPhase == .asking)
        let short = try #require(review.warnings.first { $0.id == "short" })
        #expect(short.mustTick && !short.isTicked, "\(review.warnings)")
        #expect(review.ticket?.draft.limitPrice == limit)
        review = Fixture.ready(review)
        #expect(!review.footer.isConfirmEnabled)
        for warning in review.warnings where warning.mustTick && !warning.isTicked { review.toggleWarning(warning.id) }
        #expect(review.footer.isConfirmEnabled)
        // The same position once more changes nothing.
        review.receive(try Fixture.environment(held: 0), workingOrders: [])
        let third = review.takeMustStartAnew()
        #expect(!third && review.footer.isConfirmEnabled)
    }

    @Test("A covered call under review: its shares are sold, and it is naked; another contract, a price or an order elsewhere changes nothing")
    func combinationBesideAChangedPosition() throws {
        let start = try OptionsFixture.environment(held: 100)
        var builder = StrategyBuilderViewModel(environment: start, expiryId: "20261211")
        _ = builder.apply(.coveredCall)
        let subject = try #require(builder.reviewSubject)
        var review = Fixture.ready(OrderReviewViewModel.combination(subject, environment: try Fixture.environment(held: 100)))
        for warning in review.warnings where warning.mustTick && !warning.isTicked { review.toggleWarning(warning.id) }
        #expect(review.footer.isConfirmEnabled && review.legs.map(\.sideText) == ["Held", "Sell"])
        let before = review
        let other = try Position(contract: Contract.stock("AMD"), quantity: 40, averagePrice: 100)
        let moved = try Position(contract: Fixture.nvda(), quantity: 100, averagePrice: 170)
        review.receive(try Fixture.environment(held: 100), workingOrders: [], positions: [moved, other])
        let isAskedAnew = review.takeMustStartAnew()
        #expect(!isAskedAnew && review.footer.isConfirmEnabled && review.combo == before.combo, "Nothing is counted again.")
        review.receive(try Fixture.environment(held: 0), workingOrders: [], positions: [other])
        let mustStart = review.takeMustStartAnew()
        #expect(mustStart && review.arming.previewPhase == .asking)
        #expect(review.legs.map(\.sideText) == ["Sell"])
        let naked = try #require(review.warnings.first { $0.text.contains("Naked short call") })
        #expect(naked.mustTick && !naked.isTicked)
        review = Fixture.ready(review)
        #expect(!review.footer.isConfirmEnabled)
        review.receive(try Fixture.environment(held: 0), workingOrders: [], positions: [other])
        let onceMore = review.takeMustStartAnew()
        #expect(!onceMore)
    }

    // MARK: 5

    @Test("Without a price there is no limit, no preview and no Confirm, and the review says why; the first price brings all three")
    func waitsForTheLimit() throws {
        var review = try close(Fixture.environment(quote: nil, held: 600), [])
        #expect(review.previewRequest == nil && review.isWithoutLimit)
        #expect(!review.sentence.contains("0.00") && review.sentence.hasPrefix("Sell 600 NVDA"), "\(review.sentence)")
        review.advanceTime(by: 1)
        #expect(!review.footer.isConfirmEnabled && review.footer.statusText == "No limit yet: waiting for the first bid.")
        #expect(review.preview.askingText == "The preview comes with the limit." )
        let submission = review.confirm()
        #expect(submission == nil)
        review.receive(try Fixture.environment(held: 600), workingOrders: [])
        let startsAnew = review.takeMustStartAnew()
        #expect(startsAnew)
        #expect(review.previewRequest?.limitPrice == 184.10)
        review = Fixture.ready(review)
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        #expect(review.footer.isConfirmEnabled, "\(review.footer.statusText)")
    }

    @Test("Nobody buys: the bid of 0.00 has its own words, and the limit is the lower of the last price and the ask, never the smallest step")
    func nobodyBuys() throws {
        let worthless = Quote(symbol: "NVDA", last: 0.05, bid: 0, ask: 0.10)
        let review = try close(calls(5, quote: worthless), [])
        #expect(review.previewRequest?.limitPrice == 0.05)
        let line = try #require(review.warnings.first { $0.id == "price" })
        #expect(line.mustTick && line.text == "The bid is 0.00: nobody is buying now. The order waits at 0.05 for a buyer.")
        // Before an opening the bid is 0.00 too: a limit of a cent would sell at any price.
        let early = try close(Fixture.environment(quote: Fixture.quote(bid: 0, ask: 186), held: 600), [])
        #expect(early.previewRequest?.limitPrice == 184.12)
        let nothing = try close(calls(5, quote: Quote(symbol: "NVDA", last: 0, bid: 0, ask: nil)), [])
        #expect(nothing.previewRequest == nil && nothing.warnings.contains { $0.text.contains("no other price for the limit") })
    }

    // MARK: 4

    @Test("A stop that filled in part has its own words", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func partOfTheStop(language: SupportedLanguage) throws {
        let stop = try OrderReviewFixture.stop()
        let gone = try Self.ended(stop, filled: 100, outcome: .cancelled).order
        let phrases = TradingPhrases(localizer: Localizer(language: language), now: Fixture.now)
        let text = OrderReviewViewModel.message(for: BrokerError.closeStopped(blocking: gone, reason: nil, cancelled: [gone]), phrases: phrases)
        if language == .english {
            #expect(text == "Not sent: 100 of 600 filled meanwhile, and the rest was cancelled: Sell stop 172.00 \u{00D7} 600 NVDA. The rest of the position no longer has this stop.")
        } else {
            #expect(text.contains("100") && text.contains("600") && !text.contains("Not sent"))
            #expect(phrases.text(BrokerError.positionChanged) != BrokerError.positionChanged)
            #expect(phrases.text(BrokerError.limitMissing) != BrokerError.limitMissing)
        }
    }
}

enum OrderReviewFixture {
    static func stop() throws -> Order {
        try Order(
            id: "order-21", orderId: 21, contract: TradingFixture.nvda(), side: .sell, orderType: "STP", totalQuantity: 600, auxPrice: 172, status: .submitted
        )
    }
}

/// A105 through the store and the simulated market.
@Suite("A105: closing through the store", .timeLimit(.minutes(2)))
@MainActor
struct ClosingThroughTheStoreTests {
    typealias Fixture = TradingStoreFixture

    private func run(_ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void) async throws {
        try await Fixture.run { store, clock in try await body(store, try #require(store.broker as? SimulatedBroker), clock) }
    }

    private func stop(_ store: KeelStore) throws -> Order {
        try #require(store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder && $0.side == .sell })
    }

    @Test("Close… without a price: what was opened while it waited stays, and alone it opens after a second and says what it waits for")
    func somethingElseMeanwhile() async throws {
        try await run { store, broker, clock in
            // A share of which nobody ever hears a price.
            let share = try Contract.stock("ZZZQ")
            await broker.say([.positionsUpdated(
                accountId: try #require(store.shownAccount), positions: store.livePositions + [try Position(contract: share, quantity: 5, averagePrice: 3)]
            )])
            await store.flushBrokerEvents()
            try #require(store.effectivePositions.contains { $0.contract.id == share.id } && store.quote(for: share) == nil)
            func waits(_ closing: Task<Bool, Never>) async -> Bool {
                let ticking = Task {
                    while !Task.isCancelled {
                        clock.advance(seconds: 0.1)
                        try? await Task.sleep(for: .milliseconds(2))
                    }
                }
                defer { ticking.cancel() }
                return await closing.value
            }
            let first = Task { await store.openClosingReview(contractId: share.id) }
            await Fixture.settle { store.trading.contractToClose != nil }
            #expect(store.openedReview() == nil)
            #expect(store.openOrderTicket(symbol: "AAPL", side: .buy))
            let sheet = store.overlays.sheet
            #expect(await !waits(first))
            #expect(store.overlays.sheet == sheet && store.openedReview() == nil && store.activeOrderDraft?.contract.symbol == "AAPL")
            await store.closeOrderWindow()
            #expect(await waits(Task { await store.openClosingReview(contractId: share.id) }))
            #expect(store.openedReview()?.review.footer.statusText == "No limit yet: waiting for the first bid.")
        }
    }

    @Test("The stop fills while a sale of the same shares is reviewed: IBKR is asked anew and the short sale has to be ticked")
    func stopFillsBesideASale() async throws {
        try await run { store, broker, clock in
            let nvda = try Contract.stock("NVDA"), stop = try stop(store)
            #expect(store.openOrderTicket(symbol: "NVDA", side: .sell))
            var ticket = try #require(store.orderTicket())
            ticket.receive(draft: ticket.draft.editing { $0.sizeMode = .shares; $0.quantity = 600 })
            #expect(store.openReview(of: ticket))
            let session = try #require(store.openedReview())
            await Fixture.arm(session, clock)
            #expect(session.review.footer.isConfirmEnabled)
            await broker.setPriceOverride(165, for: nvda)
            for _ in 0..<4 { await broker.stepTick() }
            await store.flushBrokerEvents()
            #expect(!store.liveOpenOrders.contains { $0.id == stop.id } && !store.effectivePositions.contains { $0.contract.id == nvda.id && $0.quantity != 0 })
            #expect(!session.review.footer.isConfirmEnabled)
            await Fixture.arm(session, clock)
            #expect(session.review.warnings.contains { $0.id == "short" && $0.mustTick })
        }
    }

    @Test("The cancel of a stop that had left for a closing order is followed: its end needs action and says that nothing protects the position", arguments: [true, false])
    func cancelIsFollowed(_ isStop: Bool) async throws {
        try await run { store, broker, _ in
            let order = isStop ? try stop(store) : try #require(store.liveOpenOrders.first { !$0.isProtectiveStopOrder && $0.isPlacedByKeel(clientId: 0) && $0.whyHeld == nil })
            await store.followCancels(
                ofFailedClose: .closeStopped(blocking: order, reason: nil, cancelled: []), among: [order], in: order.accountId
            )
            #expect(store.ordersWithOpenCancel.map(\.id) == [order.id])
            try await broker.cancelOrder(id: order.id, in: order.accountId)
            for _ in 0..<3 { await broker.stepTick() }
            await store.flushBrokerEvents()
            let entry = try #require(store.notificationEntries.first { $0.id.hasPrefix("ord-end-\(order.id)-") })
            #expect(entry.activeNeedsAction && entry.item.isUnread, "\(entry.item)")
            #expect(entry.item.body.contains("The closing order was not sent."), "\(entry.item.body)")
            #expect(entry.item.body.contains("The position has no stop.") == isStop, "\(entry.item.body)")
        }
    }

    @Test("A refusal of IBKR's is none of these: nothing is followed")
    func refusedCancel() async throws {
        try await run { store, _, _ in
            let order = try stop(store)
            await store.followCancels(ofFailedClose: .closeStopped(blocking: order, reason: "no", cancelled: []), among: [order], in: order.accountId)
            #expect(store.ordersWithOpenCancel.isEmpty && store.trading.stopsOfFailedClose.isEmpty)
        }
    }

    @Test("The preview of the shares names what the review cancels: the stop, a buy order too, and never a strategy without these shares")
    func previewNamesTheSame() async throws {
        try await run { store, broker, _ in
            let nvda = try Contract.stock("NVDA")
            await broker.addOrder(ofOtherProgram: try ClosingWithOthersTests.spread(id: 77))
            await store.flushBrokerEvents()
            @MainActor func foot() throws -> String {
                let position = try #require(store.effectivePositions.first { $0.contract.id == nvda.id })
                store.setSelection(.position(id: position.id))
                store.openPeek()
                return store.peekPanelViewModel().footer.text
            }
            @MainActor func cancelled() async throws -> Int {
                #expect(await store.openClosingReview(contractId: nvda.id))
                defer { store.cancelReview() }
                return try #require(store.openedReview()?.review.previewRequest).cancelsWorkingOrderIds.count
            }
            let before = store.liveOpenOrders.count { $0.works(on: nvda) }
            #expect(before > 0)
            let first = try foot()
            #expect(first.hasPrefix("Closing cancels") && !first.contains("combo"), "\(first)")
            #expect(try await cancelled() == before)
            _ = try await broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 150))
            await store.flushBrokerEvents()
            #expect(try foot() == "Closing cancels the \(before + 1) orders on NVDA.")
            let chinese = PeekWording(localizer: Localizer(language: .simplifiedChinese), now: store.clock.now)
            for text in ["Closing cancels the \(before + 1) orders on NVDA.", "Closing cancels the strategy Buy limit 1.20 \u{00D7} 5."] {
                let translated = chinese.text(text)
                #expect(!translated.contains("Closing") && !translated.contains("strategy") && !translated.contains("limit"), "\(translated)")
            }
            #expect(try await cancelled() == before + 1)
        }
    }
}
