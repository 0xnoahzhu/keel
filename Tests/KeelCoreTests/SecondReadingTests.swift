import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelCore

/// A83: the review, the strategies and the file of the alerts after the second reading (`READ-2.md`).
@Suite("KeelCore A83: reviews and strategies")
struct SecondReadingTests {
    typealias Fixture = TradingFixture

    // MARK: The size IBKR suggests (OUT2-X2, OUT2-X3)

    private func tooLarge() throws -> OrderReviewViewModel {
        var ticket = try Fixture.ticket()
        ticket.type("500", in: .size)
        _ = ticket.commit(.size)
        var review = OrderReviewViewModel.order(in: ticket)
        review.receive(preview: Fixture.preview(suggestedSize: 120, rejectReason: "Margin exceeded"))
        review.advanceTime(by: 0.6)
        return review
    }

    @Test("A refusal that names a size offers it beside IBKR's words, and taking it asks for a new preview")
    func suggestedWithTheRefusal() throws {
        var review = try tooLarge()
        #expect(review.preview.refusalText?.contains("Margin exceeded") == true && !review.footer.isConfirmEnabled)
        #expect(review.preview.suggestionText?.contains("120") == true && review.preview.cannotSendText == nil)
        let isTaken = review.useSuggestedSize()
        #expect(isTaken)
        #expect(review.previewRequest?.quantity == 120 && review.preview.askingText != nil && !review.footer.isConfirmEnabled)
        review = Fixture.ready(review)
        for id in review.warnings.filter(\.mustTick).map(\.id) { review.toggleWarning(id) }
        #expect(review.footer.isConfirmEnabled)
    }

    @Test("While the order is on its way the suggested size cannot be taken")
    func suggestedWhileSending() throws {
        var ticket = try Fixture.ticket()
        ticket.type("500", in: .size)
        _ = ticket.commit(.size)
        var review = OrderReviewViewModel.order(in: ticket)
        review.receive(preview: Fixture.preview(suggestedSize: 120))
        review.advanceTime(by: 0.6)
        for id in review.warnings.filter(\.mustTick).map(\.id) { review.toggleWarning(id) }
        #expect(review.preview.isSuggestionEnabled)
        let sent = review.confirm()
        #expect(sent != nil && !review.preview.isSuggestionEnabled)
        let isTaken = review.useSuggestedSize()
        #expect(!isTaken && review.arming.isSending && review.reviewedDraft?.quantity == 500)
    }

    @Test("The preview of a change asks for what is still to be filled; the change itself names the whole order (JOIN2-X2)")
    func previewOfTheRest() throws {
        var ticket = try OrderTicketViewModel(
            modifying: Fixture.workingOrder(quantity: 1_000, filled: 600), environment: Fixture.environment(held: 1_000)
        )
        ticket.type("170", in: .stopPrice)
        _ = ticket.commit(.stopPrice)
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(review.previewRequest?.quantity == 400 && review.reviewedDraft?.quantity == 1_000)
        #expect(review.sentence.contains("1,000"), "\(review.sentence)")
        ticket.type("900", in: .size)
        _ = ticket.commit(.size)
        #expect(OrderReviewViewModel.order(in: ticket).previewRequest?.quantity == 300)
    }

    // MARK: The preview of a closing order (ORD2-2)

    @Test("A refused preview of a closing order that cancels its stop is a line to tick; without a stop it stays a refusal", arguments: [true, false], [true, false])
    func closePreview(_ hasStop: Bool, _ isError: Bool) throws {
        let stop = try Fixture.workingOrder()
        var review = try OrderReviewViewModel.close(
            environment: Fixture.environment(held: 600), workingOrders: hasStop ? [stop] : [], clientId: 0
        ).get()
        if isError {
            review.receive(previewFailure: BrokerError.orderRejected(code: 201, reason: "It would sell more than is held"))
        } else {
            review.receive(preview: Fixture.preview(rejectReason: "It would sell more than is held"))
        }
        review.advanceTime(by: 0.6)
        #expect(!review.footer.isConfirmEnabled)
        #expect((review.preview.refusalText == nil) == hasStop)
        let line = review.warnings.first { $0.id == OrderReviewViewModel.previewWarningId }
        #expect((line != nil) == hasStop)
        if let line { #expect(line.mustTick && line.text.contains("172.00") && line.text.contains("It would sell more than is held"), "\(line.text)") }
        for id in review.warnings.filter(\.mustTick).map(\.id) { review.toggleWarning(id) }
        #expect(review.footer.isConfirmEnabled == hasStop)
    }

    // MARK: Strategies

    private static let expiry = "20261211"

    private func builder(
        _ legs: [(right: OptionRight, strike: Double, quantity: Int, multiplier: Int)], environment: OptionChainEnvironment? = nil,
        steps: Double? = nil
    ) throws -> StrategyBuilderViewModel {
        var environment = try environment ?? OptionsFixture.environment()
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: Self.expiry)
        for leg in legs {
            builder.add(
                .option(right: leg.right, strike: leg.strike, quantity: leg.quantity, expiryId: Self.expiry, symbol: "NVDA", multiplier: leg.multiplier),
                quantity: leg.quantity
            )
        }
        if let steps, let contract = builder.singleLegContract {
            environment.priceRules[contract.id] = try PriceIncrementRule(ruleId: 1, bands: [PriceIncrementBand(lowEdge: 0, increment: steps)])
            builder.receive(environment, expiryId: Self.expiry)
        }
        return builder
    }

    /// The chain with other prices for the calls at 185 and 190.
    private func environment(low: Double, high: Double) throws -> OptionChainEnvironment {
        let chain = OptionsFixture.chain()
        let rows = chain.chain.rows.map { row -> OptionChainRow in
            guard let price = [185: low, 190: high][row.strike] else { return row }
            let quote = OptionsFixture.quote(price, strike: row.strike, right: .call)
            // The feed names the middle, and it may lie between two cents.
            let call = OptionChainQuote(
                bid: quote.bid, ask: quote.ask, mid: price, last: quote.last, mark: price, impliedVolatility: quote.impliedVolatility,
                delta: quote.delta, gamma: quote.gamma, theta: quote.theta, vega: quote.vega, openInterest: quote.openInterest, volume: quote.volume
            )
            return OptionChainRow(
                strike: row.strike, call: call, put: row.put,
                spot: 184.12, expectedMove: 12.33, isAdjustedNonStandard: false
            )
        }
        let changed = OptionChainSnapshot(
            chain: OptionChain(
                symbol: "NVDA", expiryId: Self.expiry, expiryLabel: "Dec 11", dte: 7, spot: 184.12, impliedVolatility: 0.488, ivRank: 62,
                expectedMove: 12.33, strikeStep: 5, rows: rows
            ),
            historicalVolatility: 0.421
        )
        return try OptionsFixture.environment(chains: [Self.expiry: changed])
    }

    @Test("A typed net price keeps the side it was typed for when the market turns, and the review says that it turned (ORD2-3)")
    func sideOfTheNetPrice() throws {
        var builder = try builder([(.call, 185, 1, 100), (.call, 190, -1, 100)], environment: environment(low: 3.01, high: 3.00))
        #expect(!builder.isCredit)
        builder.typeNet("0.05")
        builder.receive(try environment(low: 3.00, high: 3.01), expiryId: Self.expiry)
        #expect(!builder.isCredit && builder.net.label == "Net debit")
        let subject = try #require(builder.reviewSubject)
        #expect(subject.draft.side == .buy && subject.draft.limitPrice == 0.05 && subject.isMarketOnOtherSide)
        let review = try OrderReviewViewModel.combination(subject, environment: Fixture.environment())
        #expect(review.warnings.contains { $0.id == "net" && $0.mustTick && $0.text.contains("turned") })
        builder.typeNet("")
        #expect(builder.isCredit && builder.reviewSubject?.draft.side == .sell)
        // Another start of the page keeps the side with the draft.
        builder.typeNet("0.05")
        let kept = try JSONDecoder().decode(StrategyDraft.self, from: JSONEncoder().encode(builder.draft))
        #expect(kept.isNetCredit == true)
    }

    @Test("A side that is worth something with the other sign has no price: no button, no word, no sum; the middle stays (NUM2-3)", arguments: [true, false])
    func sideWithoutPrice(_ isBought: Bool) throws {
        let sign = isBought ? 1 : -1
        var builder = try builder([(.call, 185, sign, 100), (.call, 190, -sign, 100)], environment: environment(low: 2.05, high: 2.00))
        let dash = KeelFormat.emDash
        #expect(builder.net.buttons.map(\.priceText) == [dash, "0.05", "0.25"])
        #expect(builder.net.buttons.map { $0.disabledReason == nil } == [false, true, true])
        #expect(builder.isCredit == !isBought && builder.netPrice == 0.05)
        builder.pick(.bid)
        #expect(builder.draft.netText.isEmpty && builder.netPrice == 0.05, "Nothing is taken.")
        for text in ["bid", "bid+0.05"] {
            builder.typeNet(text)
            builder.commitNet()
            #expect(builder.draft.netText == text && builder.netPrice == nil && builder.reviewSubject == nil)
            #expect(builder.net.problem == "No price at Bid right now. Type one, or mid.")
        }
        builder.typeNet("mid+0.05")
        #expect(builder.netPrice == 0.1 && builder.isCredit == !isBought)
        builder.pick(.ask)
        #expect(builder.netPrice == 0.25 && builder.reviewSubject?.draft.side == (isBought ? .buy : .sell))
    }

    @Test("A word in the field takes the side of the market with its price; a number keeps its own (ORD2-3)")
    func wordFollowsTheMarket() throws {
        var builder = try builder([(.call, 185, 1, 100), (.call, 190, -1, 100)], environment: environment(low: 3.05, high: 3.00))
        builder.typeNet("0.05")
        builder.receive(try environment(low: 3.00, high: 3.10), expiryId: Self.expiry)
        #expect(!builder.isCredit)
        builder.typeNet("mid+0.05")
        #expect(builder.isCredit && builder.netPrice == 0.15)
        builder.commitNet()
        builder.receive(try environment(low: 3.05, high: 3.00), expiryId: Self.expiry)
        #expect(builder.isCredit && builder.reviewSubject?.isMarketOnOtherSide == true)
    }

    @Test("A sum typed as net price follows the steps of the contract, in the field and in the order (ORD2-4)", arguments: [(0.01, "3.10+0.02", 3.12), (0.05, "1.15+0.02", 1.15)])
    func sumOnTheGrid(_ steps: Double, _ text: String, _ price: Double) throws {
        var builder = try builder([(.call, 190, 1, 100)], steps: steps)
        builder.typeNet(text)
        #expect(builder.reviewSubject?.draft.limitPrice == price, "Before the field is left.")
        builder.commitNet()
        #expect(builder.net.fieldText == String(format: "%.2f", price) && builder.reviewSubject?.draft.limitPrice == price)
    }

    @Test("The sale of a call that the account holds is no naked call; of more than it holds, it is (ORD2-5)")
    func heldCall() throws {
        let call = try OptionsFixture.option(185)
        let position = try Position(contract: call, quantity: 1, averagePrice: 4)
        for (held, sold, isNaked) in [(1, 1, false), (1, 2, true), (0, 1, true)] {
            let environment = try OptionsFixture.environment(options: held > 0 ? [position] : [])
            let builder = try builder([(.call, 185, -sold, 100)], environment: environment)
            let subject = try #require(builder.reviewSubject, "\(held) \(sold) \(builder.reviewDisabledReason ?? "") \(builder.netPrice ?? 0)")
            #expect(subject.draft.side == .sell && subject.draft.quantity == sold)
            let review = try OrderReviewViewModel.combination(subject, environment: Fixture.environment(call, quote: Fixture.optionQuote(), held: held, averagePrice: 4))
            let text = "\(held) held, \(sold) sold: \(review.warnings.map(\.text))"
            #expect(review.warnings.contains { $0.text.contains("Naked short call") && $0.mustTick } == isNaked, "\(text)")
            #expect((review.comboFigures.first { $0.id == "loss" }?.value == "Unlimited") == isNaked, "\(text)")
            #expect((builder.figures.first { $0.id == .largestLoss }?.value == "Unlimited") == isNaked, "\(text)")
            #expect(builder.warnings.contains { $0.contains("Naked short call") } == isNaked, "\(text)")
        }
        // Another working order sells it already.
        let selling = try Fixture.workingOrder(type: "LMT", quantity: 1, aux: nil, limit: 6, contract: call)
        let busy = try builder([(.call, 185, -1, 100)], environment: OptionsFixture.environment(options: [position], orders: [selling]))
        #expect(busy.warnings.contains { $0.contains("Naked short call") })
    }

    @Test("One contract is priced by its own quote whatever its multiplier is, and so are contracts of one common size (ORD2-X1)", arguments: [10, 100, 150])
    func multiplier(_ size: Int) throws {
        let single = try builder([(.call, 185, 1, size)])
        #expect(single.netPrice == 5 && single.net.buttons.map(\.priceText) == ["4.90", "5.00", "5.10"])
        let subject = try #require(single.reviewSubject)
        #expect(subject.draft.limitPrice == 5 && subject.summary.net == Double(5 * size) && subject.marketPrice == 5)
        #expect(subject.draft.contract.option?.multiplier == size)
        let spread = try builder([(.call, 185, 2, size), (.call, 195, -2, size)])
        #expect(spread.netPrice == 3.5 && spread.reviewSubject?.draft.quantity == 2 && spread.reviewSubject?.summary.net == Double(7 * size))
    }

    @Test("The amount in the review is the price of the order times its size, also where the middle lies between two cents", arguments: [1, -1, 3, -3])
    func amountOfTheOrder(_ quantity: Int) throws {
        for typed in ["", "4.80"] {
            var builder = try builder([(.call, 185, quantity, 100)], environment: environment(low: 4.705, high: 3.00))
            builder.typeNet(typed)
            let subject = try #require(builder.reviewSubject)
            let price = try #require(subject.draft.limitPrice)
            #expect(abs(abs(subject.summary.net) - price * 100 * Double(abs(quantity))) < 0.001, "\(subject.summary.net) at \(price)")
        }
    }

    @Test("Contracts of different sizes have no net price, and the reason is said (ORD2-X1)")
    func mixedSizes() throws {
        var builder = try builder([(.call, 185, 1, 150), (.call, 195, -1, 100)])
        #expect(builder.netPrice == nil && builder.reviewSubject == nil)
        #expect(builder.net.problem == "No net price: the contracts differ in size." && builder.reviewDisabledReason == builder.net.problem)
        builder.typeNet("3.50")
        #expect(builder.reviewSubject == nil)
        var shares = try self.builder([(.call, 185, -1, 150)])
        shares.addShares(.buy)
        #expect(shares.netPrice == nil)
    }

    @Test("A refused preview of a strategy is asked once; other legs, another account or a new connection ask again (OUT2-2)")
    func refusedPreview() throws {
        var environment = try OptionsFixture.environment()
        var builder = try builder([(.call, 185, 1, 100), (.call, 195, -1, 100)], environment: environment)
        let subject = try #require(builder.previewSubject)
        builder.receive(previewFailure: CancellationError(), for: subject, in: "DU0000000")
        #expect(builder.previewSubject != nil, "Nobody refused anything.")
        let refusal = BrokerError.orderRejected(code: 201, reason: "No permission for this strategy")
        builder.receive(previewFailure: refusal, for: subject, in: "DU0000000")
        for _ in 0..<20 { builder.receive(environment, expiryId: Self.expiry) }
        #expect(builder.previewSubject == nil && builder.marginText.contains("No permission for this strategy"))
        #expect(builder.reviewSubject != nil, "The review asks for itself.")

        var more = builder
        _ = more.increase(more.legRows[0].id)
        #expect(more.previewSubject != nil && !more.marginText.contains("No permission"))

        var other = builder
        environment.account = try Fixture.account(id: "DU7654321")
        other.receive(environment, expiryId: Self.expiry)
        #expect(other.previewSubject != nil)

        environment.account = try Fixture.account()
        environment.frozenSince = Fixture.now
        builder.receive(environment, expiryId: Self.expiry)
        environment.frozenSince = nil
        builder.receive(environment, expiryId: Self.expiry)
        #expect(builder.previewSubject != nil)
    }
}

/// The same through the store.
@Suite("KeelCore A83: one order at a time", .serialized)
@MainActor
struct OneOrderAtATimeTests {
    typealias Fixture = TradingStoreFixture

    private func sending(_ store: KeelStore, _ clock: TestClock) async throws -> (OrderReviewSession, Task<Void, Never>) {
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
        var ticket = try #require(store.orderTicket())
        ticket.type("170", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true && store.openReview(of: ticket))
        let session = try #require(store.openedReview())
        await Fixture.arm(session, clock)
        try await #require(store.broker as? SimulatedBroker).meetNextOrder(with: .late)
        let sending = Task { await store.confirmReview(shown: store.openedReview()?.shownIdentity) }
        await Fixture.settle { session.review.arming.isSending && store.trading.onTheirWay.count == 1 }
        return (session, sending)
    }

    private func answer(_ store: KeelStore, _ sending: Task<Void, Never>) async throws {
        let broker = try #require(store.broker as? SimulatedBroker)
        for _ in 0..<2_000 where !store.trading.onTheirWay.isEmpty {
            await broker.answerLateOrder()
            await Task.yield()
        }
        await sending.value
    }

    @Test("Nothing takes the review away while its order is on its way, and nothing opens another one")
    func reviewStays() async throws {
        try await Fixture.run { store, clock in
            let count = store.liveOpenOrders.count
            let (session, sending) = try await sending(store, clock)
            let sheet = store.overlays.sheet
            #expect(await store.handleEscape() == .cancelledOrderReview)
            store.cancelReview()
            store.useSuggestedSizeInReview()
            store.closeOrderWindowParkingDraft()
            store.openSheet("alertwin")
            store.closeSheet("orderWindow")
            #expect(!store.enterReplay(dayOffset: -1) && !store.replayEngine.isReplaying)
            store.toggleReplayPlayback()
            #expect(!store.replayEngine.isReplaying && !store.replayEngine.isPlaying)
            #expect(!store.openOrderTicket(symbol: "AAPL", side: .buy) && !store.openOrderReview())
            #expect(await !store.openClosingReview(contractId: "stock:NVDA"))
            #expect(await !store.openClosingReview(contractId: try Contract.stock("NVDA").id))
            #expect(store.openedReview() === session && session.review.arming.isSending && store.overlays.sheet == sheet)
            try await answer(store, sending)
            #expect(store.openedReview() == nil && store.overlays.sheet == nil && store.activeOrderDraft == nil)
            #expect(store.liveOpenOrders.count == count + 1)
        }
    }

    @Test("The second lock: a review of the same contract cannot be opened or confirmed while an order of it has no answer, whatever became of the sheet")
    func secondLock() async throws {
        try await Fixture.run { store, clock in
            let count = store.liveOpenOrders.count
            let (_, sending) = try await sending(store, clock)
            // Whatever may take the sheet away one day: here the review goes without its session being told.
            store.abortActiveReviewForShutdown()
            store.closeOrderWindowParkingDraft()
            let isOpen = await store.openClosingReview(contractId: "stock:AMD")
            #expect(isOpen || store.overlays.confirmationAlert == nil, "Another contract does not wait.")
            store.cancelReview()
            #expect(await !store.openClosingReview(contractId: "stock:NVDA"))
            #expect(store.overlays.confirmationAlert?.message.contains("on its way to IBKR") == true)
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 0)

            // One that was opened all the same does not get past Confirm before the answer is there.
            let waiting = store.trading.onTheirWay
            store.trading.onTheirWay = [:]
            #expect(await store.openClosingReview(contractId: "stock:NVDA"))
            store.trading.onTheirWay = waiting
            let second = try #require(store.openedReview())
            await Fixture.arm(second, clock)
            await store.confirmReview(shown: store.openedReview()?.shownIdentity)
            #expect(!second.review.arming.isSending && second.outcome == nil)
            #expect(second.review.footer.statusText.contains("on its way to IBKR"), "\(second.review.footer.statusText)")
            try await answer(store, sending)
            #expect(store.liveOpenOrders.count == count + 1)
            store.tradingDidChange()
            #expect(!second.review.footer.statusText.contains("on its way to IBKR"))
        }
    }
}

/// `data/alerts-watched.json` before the first connection (DISK2-1, DISK2-2).
@Suite("KeelCore A83: until when alerts were watched", .serialized)
@MainActor
struct WatchedUntilTests {
    private static let start = OtherMarketBroker.referenceNow

    private static func rule() throws -> AlertRule {
        try AlertRule(
            id: "a", subject: .symbol(OtherMarketBroker.contract(for: "ZZTA")),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(500)]), hours: .allSessions,
            createdAt: start.addingTimeInterval(-90_000)
        )
    }

    private func open(_ body: (KeelStore, OtherMarketBroker, TestClock, Data) async throws -> Void) async throws {
        let clock = TestClock(now: Self.start)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a83-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        try await disk.noteMarketsAreApart()
        let broker = OtherMarketBroker(clock: clock, mode: .silent)
        let store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
        struct Watched: Encodable { let date: Date; let accounts: [AccountNumber: Date] }
        let yesterday = Self.start.addingTimeInterval(-86_400)
        try await disk.writeJSON(Watched(date: yesterday, accounts: ["DU7654321": yesterday]), to: store.watchedFileURL)
        try await body(store, broker, clock, try Data(contentsOf: store.watchedFileURL))
        await store.shutdown()
    }

    @Test("Before the file has been read nothing is written over it: not when the Mac sleeps, not by the clock, not by a reset", arguments: ["sleep", "clock", "reset", "quit"])
    func unreadFile(_ what: String) async throws {
        try await open { store, _, clock, before in
            // The alerts come from the disk before the connection is there, and the file is read only with it.
            let rule = try Self.rule()
            store.changeAlertEngine { $0.rules = [rule] }
            clock.advance(by: .seconds(3_600))
            switch what {
            case "sleep":
                await store.macWillSleep()
                store.macDidWake()
            case "clock": await store.saveWatchedUntil()
            case "reset": await store.restartAlertWatch()
            default: await store.stopAlertWatch()
            }
            #expect(try Data(contentsOf: store.watchedFileURL) == before)
            await store.resumeAlertWatch()
            #expect(store.alertWatch.gap?.start == Self.start.addingTimeInterval(-86_400))
            #expect(store.alertWatch.accountsLeft["DU7654321"] != nil)
            store.alertWatch.gap = nil
            await store.saveWatchedUntil()
            #expect(try Data(contentsOf: store.watchedFileURL) != before, "From then on it is written again.")
        }
    }
}

/// A closing order that failed after its stop was gone, and an account that is left (JOIN2-X1).
@Suite("KeelCore A83: a failed closing order and another account", .serialized)
@MainActor
struct FailedCloseTests {
    typealias Fixture = TradingStoreFixture
    private static let both = [CanonicalMarket.accountId, CanonicalMarket.liveAccountId]

    private func failedClose(_ store: KeelStore, _ clock: TestClock) async throws -> Order {
        let stop = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
        #expect(await store.openClosingReview(contractId: "stock:NVDA"))
        let session = try #require(store.openedReview())
        await Fixture.arm(session, clock)
        try await #require(store.broker as? SimulatedBroker).meetNextOrder(with: .refused(code: 201, reason: "Margin exceeded"))
        await store.confirmReview(shown: store.openedReview()?.shownIdentity)
        await store.flushBrokerEvents()
        #expect(session.review.preview.refusalText?.contains("Margin exceeded") == true)
        return stop
    }

    private func notices(_ store: KeelStore) -> [NotificationItem] {
        store.notificationEntries.map(\.item).filter { $0.order?.cancelledBefore.isEmpty == false }
    }

    @Test("The account that is left is told which orders are gone, once; a review that was closed by the person said it already", arguments: [true, false])
    func accountLeft(_ isOpen: Bool) async throws {
        try await Fixture.run(login: Self.both) { store, clock in
            let stop = try await failedClose(store, clock)
            #expect(notices(store).isEmpty)
            if !isOpen { store.cancelReview() }
            await store.changeAccount(to: CanonicalMarket.liveAccountId)
            await store.flushBrokerEvents()
            #expect(notices(store).isEmpty && store.trading.failedClose == nil)
            await store.changeAccount(to: CanonicalMarket.accountId)
            await store.flushBrokerEvents()
            #expect(notices(store).count == (isOpen ? 1 : 0))
            guard isOpen else { return }
            let notice = try #require(notices(store).first)
            #expect(notice.needsAction && notice.symbol == "NVDA" && notice.title.hasPrefix("Order rejected"), "\(notice.title)")
            #expect(notice.body.contains("IBKR: Margin exceeded."), "\(notice.body)")
            #expect(notice.body.contains("Cancelled before that, and no longer working: ") && notice.body.contains("172.00 \u{00D7} \(stop.totalQuantity) NVDA"))
        }
    }

    @Test("Each way a closing order can fail is told in both languages, with the orders that are gone")
    func ways() async throws {
        try await Fixture.run(login: Self.both) { store, _ in
            let stop = try #require(store.liveOpenOrders.first { $0.orderType == "STP" && $0.contract.symbol == "NVDA" })
            let order = OrderTicketViewModel.draft(for: stop)
            let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: store.clock.now)
            for (error, words) in [
                (BrokerError.closeRefused(code: 201, reason: "Margin exceeded", cancelled: [stop]), "IBKR: Margin exceeded."),
                (.closeNotSent(why: .notConnected, cancelled: [stop]), "Not connected"),
                (.closeNotSent(why: .anotherAccount(CanonicalMarket.accountId), cancelled: [stop]), "The order did not reach IBKR. Nothing was placed."),
                (.closeStopped(blocking: stop, reason: nil, cancelled: [stop]), "Not sent: IBKR did not confirm in time"),
                (.closeStopped(blocking: stop, reason: BrokerError.notConnected.description, cancelled: [stop]), "did not confirm in time"),
                (.closeStopped(blocking: stop, reason: "Order is being replaced", cancelled: [stop]), "could not be cancelled")
            ] {
                let known = Set(store.notificationEntries.map(\.id))
                await store.tell(FailedClose(order: order, error: error), in: CanonicalMarket.accountId)
                let item = try #require(store.notificationEntries.first { !known.contains($0.id) }?.item)
                #expect(item.body.contains(words) && item.body.contains("no longer working"), "\(item.body)")
                // Only what IBKR refused is a refusal; all of them are as red.
                let isRefused = if case .closeRefused = error { true } else { false }
                #expect(item.kind == (isRefused ? .reject : .order) && item.sign == .reject && item.needsAction)
                let shown = chinese.body(of: item)
                for english in ["Not ", "Cancelled", "another account", "could not", "working", "confirm"] {
                    #expect(!shown.contains(english), "\(shown)")
                }
            }
        }
    }
}
