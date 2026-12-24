import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// A118, points 1 to 4: what covers a sold call, the orders on the legs of a strategy, and what a sheet says while time passes.
@Suite("A118: cover, legs and time in the review")
struct CoverAndTimeTests {
    typealias Fixture = TradingFixture

    private static func position(_ strike: Double, _ quantity: Int, _ right: OptionRight = .call, _ expiry: String = "20261211") throws -> Position {
        try Position(contract: .option(underlying: "NVDA", expiry: expiry, strike: strike, right: right), quantity: Decimal(quantity), averagePrice: 3)
    }

    private func builder(
        _ legs: [(Double, Int)], held: Int = 0, options: [Position] = [], orders: [Order] = [], language: SupportedLanguage = .english
    ) throws -> StrategyBuilderViewModel {
        var builder = StrategyBuilderViewModel(
            environment: try OptionsFixture.environment(held: held, options: options, orders: orders, language: language), expiryId: "20261211"
        )
        for (strike, quantity) in legs {
            builder.add(.option(right: .call, strike: strike, quantity: 1, expiryId: "20261211", symbol: "NVDA"), quantity: quantity)
        }
        return builder
    }

    private func review(_ builder: StrategyBuilderViewModel, language: SupportedLanguage = .english) throws -> OrderReviewViewModel {
        Fixture.ready(OrderReviewViewModel.combination(try #require(builder.reviewSubject), environment: try Fixture.environment(language: language)))
    }

    private func value(_ id: StrategyFigureId, _ builder: StrategyBuilderViewModel) -> String? { builder.figures.first { $0.id == id }?.value }

    // MARK: 1

    @Test("A call sold beside a held one is not naked: the review names the long call and the largest loss", arguments: SupportedLanguage.allCases)
    func soldBesideALongCall(_ language: SupportedLanguage) throws {
        let naked = try builder([(190, -1)], language: language)
        // Both say that the last week is steep; the other line is about the calls without cover.
        #expect(naked.warnings.count == 2)
        let covered = try builder([(190, -1)], options: [Self.position(200, 1)], language: language)
        #expect(covered.warnings.count == 1 && naked.warnings.contains(covered.warnings[0]), "\(covered.warnings)")
        #expect(value(.largestLoss, covered) != value(.largestLoss, naked) && value(.buyingPower, covered) != value(.buyingPower, naked))
        let line = try #require(try review(covered, language: language).warnings.first { $0.id == "longCalls" })
        #expect(!line.mustTick && line.text.contains("200") && line.text.contains("$1,000"), "\(line.text)")
        if language == .english {
            #expect(line.text.hasPrefix("Covered by long calls that you hold: 1 \u{00D7} NVDA") && value(.largestLoss, covered) != "Unlimited", "\(line.text)")
        } else {
            #expect(!line.text.contains(/[a-z]{3,}/), "\(line.text)")
        }
        // The one that ends earlier is no cover.
        let early = try builder([(190, -1)], options: [Self.position(200, 1, .call, "20261204")], language: language)
        #expect(early.warnings == naked.warnings)
        #expect(try !review(early, language: language).warnings.contains { $0.id == "longCalls" })
    }

    @Test("An order for one contract says it too, for the part that is covered")
    func oneContract() throws {
        let call = try OptionsFixture.option(190)
        var environment = try Fixture.environment(call, quote: Fixture.optionQuote())
        environment.heldCalls = HeldCalls(of: "NVDA", positions: [try Self.position(185, 2)])
        let draft = OrderDraft(contract: call, side: .sell, orderType: "LMT", quantity: 5, limitPrice: 5)
        let review = OrderReviewViewModel.order(in: OrderTicketViewModel(draft: draft, environment: environment))
        let line = try #require(review.warnings.first { $0.id == "longCalls" })
        #expect(line.text.hasPrefix("2 of the 5 calls sold here are covered") && line.text.hasSuffix("nothing more can be lost on them."), "\(line.text)")
    }

    @Test("Exercised or left to lapse: the sold calls that stand without the long one afterwards", arguments: SupportedLanguage.allCases)
    func longCallGoes(_ language: SupportedLanguage) throws {
        func review(_ action: OptionExerciseAction, sold: Int = -2) throws -> OrderReviewViewModel {
            var environment = try Fixture.environment(Fixture.call(170), quote: Quote(symbol: "NVDA", last: 15.60, bid: 15.50, ask: 15.70), held: 2, language: language)
            environment.heldCalls = HeldCalls(of: "NVDA", positions: [try Self.position(170, 2), try Self.position(195, sold)])
            return try OrderReviewViewModel.exercise(action, environment: environment).get()
        }
        let lapse = try review(.lapse)
        let line = try #require(lapse.warnings.first { $0.id == "soldCalls" })
        #expect(line.mustTick && !line.isTicked && line.text.contains("2 \u{00D7} NVDA") && line.text.contains("195"), "\(line.text)")
        let exercise = try review(.exercise)
        #expect(!exercise.warnings.contains { $0.id == "soldCalls" })
        let shares = try #require(exercise.warnings.first { $0.id == "soldCallsOnShares" })
        #expect(!shares.mustTick && shares.text.contains("195"))
        if language == .simplifiedChinese { for text in [line.text, shares.text] { #expect(!text.contains(/[a-z]{3,}/), "\(text)") } }
    }

    // MARK: 2

    @Test("A strategy names the working orders on its legs once both together are more than what is held")
    func workingOnALeg() throws {
        let held = [try Self.position(185, 5), try Self.position(195, -5)]
        func order(_ quantity: Int) throws -> Order {
            try Order(
                id: "w", orderId: 9, contract: OptionsFixture.option(185), side: .sell, orderType: "LMT", totalQuantity: Decimal(quantity), limitPrice: 7,
                status: .submitted
            )
        }
        func lines(_ quantity: Int, _ orders: [Order], _ language: SupportedLanguage = .english) throws -> [OrderReviewWarningRow] {
            try review(builder([(185, -quantity), (195, quantity)], options: held, orders: orders, language: language), language: language)
                .warnings.filter { $0.id.hasPrefix("working-") }
        }
        let line = try #require(try lines(5, [order(2)]).first)
        #expect(line.mustTick && !line.isTicked && line.text.contains("7.00") && line.text.hasSuffix("this sells 2 more than you hold."), "\(line.text)")
        #expect(try lines(5, [order(2)]).count == 1, "The other leg has none.")
        #expect(try lines(3, [order(2)]).isEmpty, "Three and two are the five.")
        #expect(try lines(5, []).isEmpty)
        #expect(try lines(5, [order(2)], .simplifiedChinese).allSatisfy { !$0.text.contains(/[a-z]{3,}/) })
    }

    @Test("A strategy that was closed keeps its name after the fill, when nothing of it is held any more")
    func closedName() throws {
        func order(_ status: IBOrderStatus, _ reference: String?) throws -> Order {
            try Order(
                id: "c", orderId: 5, contract: Fixture.nvda(),
                comboLegs: [
                    ComboOrderLeg(conId: 0, ratio: 1, side: .sell, contract: OptionsFixture.option(185)),
                    ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: OptionsFixture.option(195))
                ],
                side: .sell, orderType: "LMT", totalQuantity: 5, filledQuantity: status == .filled ? 5 : 0, limitPrice: 1.5, orderRef: reference, status: status
            )
        }
        let held = [try Self.position(185, 5), try Self.position(195, -5)]
        let name = try #require(try order(.submitted, OrderReference.closingStrategy).strategyName(beside: held))
        #expect(name == "Bull call spread to close")
        #expect(try order(.filled, OrderReference.closingStrategy).strategyName(beside: []) == name)
        #expect(try order(.filled, nil).strategyName(beside: []) != name)
        // The builder sends the word along only when all legs close.
        #expect(try builder([(185, -5), (195, 5)], options: held).previewSubject?.draft.note == OrderReference.closingStrategy)
        #expect(try builder([(185, -5), (200, 5)], options: held).previewSubject?.draft.note == nil)
    }

    // MARK: 3

    @Test("After a cancel that came too late the sheet does not go on saying that the order works", arguments: SupportedLanguage.allCases)
    func hoursAfterALateCancel(_ language: SupportedLanguage) throws {
        let stop = try OrderReviewFixture.stop()
        var review = Fixture.ready(try OrderReviewViewModel.close(environment: Fixture.environment(held: 600, language: language), workingOrders: [stop]).get())
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        let before = try #require(review.hours)
        #expect(language != .english || before.status.hasPrefix("Working now"), "\(before.status)")
        #expect(review.confirm() != nil)
        review.sendingFailed(BrokerError.closeStopped(blocking: stop, reason: nil, cancelled: []))
        let after = try #require(review.hours)
        #expect(after.status == Localizer(language: language).string("review.hours.notWorking") && after.isWaiting)
        let isSaid = review.replacedOrderEnded(stop.id, text: "Cancelled now.", isLast: true)
        #expect(isSaid && review.hours?.status == after.status)
        // Asked anew, it speaks of the order that can be sent again.
        let isAsked = review.askAgain()
        #expect(isAsked && review.hours?.status == before.status)
    }

    @Test("The note about a closing order that waits names the halt, not a bid at which it cannot fill", arguments: SupportedLanguage.allCases)
    func haltInTheNote(_ language: SupportedLanguage) {
        let localizer = Localizer(language: language)
        var note = SentOrderNote(orderId: "a", sentence: "x", opening: "y", stopsGone: "z")
        note.wait(at: .halted("NVDA"))
        let text = note.text(localizer)
        #expect(text.contains(localizer.string("ticket.haltedWaits").replacingOccurrences(of: "{sym}", with: "NVDA")), "\(text)")
        #expect(!text.contains(localizer.string("review.sent.waits")) && !text.contains("{sym}"))
    }

    // MARK: 4

    @Test("One key for a position: a fund that is named as a stock once and as a fund once is one holding")
    func oneKey() throws {
        let (stock, fund) = (try Contract.stock("SPY"), try Contract.etf("SPY"))
        #expect(stock.id != fund.id && stock.holdingKey == fund.holdingKey)
        let stop = try Order(id: "s", orderId: 3, contract: stock, side: .sell, orderType: "STP", totalQuantity: 100, auxPrice: 500, status: .submitted)
        let review = try OrderReviewViewModel.close(
            environment: Fixture.environment(fund, quote: Quote(symbol: "SPY", last: 600, bid: 599.9, ask: 600.1), held: 100), workingOrders: [stop]
        ).get()
        #expect(review.warnings.contains { $0.id == "cancels" }, "The stop of the same holding goes with the closing order: \(review.warnings)")
    }
}

/// The same through the store of the simulated market.
@Suite("A118: notices of an exercise", .timeLimit(.minutes(2)))
@MainActor
struct LostExerciseNoticeTests {
    @Test("The notice about an exercise whose answer was lost leads to the position that its button names")
    func leadsToThePosition() async throws {
        try await TradingStoreFixture.run { store, _ in
            let held = try #require(store.livePositions.first { $0.contract.kind == .option })
            await store.tellOfExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 1), isLost: true
            )
            let item = try #require(store.notificationEntries.first?.item)
            #expect(NotificationDestination(rawValue: item.destination) == .positions, "\(item)")
            #expect(item.actionLabel == "Show in Positions" && item.needsAction)
            await store.showPosition(namedBy: item)
            #expect(store.navigation.page == .portfolio && store.portfolioState.activeTab == .positions)
            guard case .position(let id) = store.selection else { Issue.record("\(String(describing: store.selection))"); return }
            #expect(store.livePositions.first { $0.id == id }?.contract.id == held.contract.id)
        }
    }
}

/// A118, point 7: the candles of the lock screen beside those of Trade.
@Suite("A118: the newest candle of the lock screen", .timeLimit(.minutes(2)))
@MainActor
struct LockCandleTests {
    @Test("A quarter of an hour that ran through an outage reaches as far as the 5 minute candles of Trade; one whose begin they lack stays")
    func besideTrade() async throws {
        try await TradingStoreFixture.run { store, _ in
            let nvda = try TradingFixture.nvda()
            let key = MarketBarSeriesKey(contract: nvda, interval: .minute5, extendedHours: true, isLive: true)
            store.market.setNeeds([.bars(key, count: 60)], for: "a118")
            await TradingStoreFixture.settle { (store.market.bars(key).value?.count ?? 0) > 12 }
            let parts = try #require(store.market.bars(key).value)
            let quarters = LockCandles.folded(parts)
            let last = try #require(quarters.last)
            func flat(_ bar: Bar) -> Bar {
                Bar(
                    timestamp: bar.timestamp, open: bar.close, high: bar.close, low: bar.close, close: bar.close, volume: 0, interval: .minute15,
                    session: bar.session, tradeDayOffset: bar.tradeDayOffset
                )
            }
            let early = flat(try #require(quarters.first))
            let old = Bar(
                timestamp: early.timestamp.addingTimeInterval(-900), open: 1, high: 1, low: 1, close: 1, volume: 1, interval: .minute15,
                session: early.session, tradeDayOffset: early.tradeDayOffset
            )
            let joined = LockCandles.besideTrade([old] + quarters.suffix(3).map(flat), of: nvda, extendedHours: true, in: store.market)
            #expect(joined.first == old && joined.count == 4)
            #expect(joined.last?.high == last.high && joined.last?.low == last.low && joined.last?.open == last.open, "\(String(describing: joined.last)) \(last)")
            #expect(joined.last?.close == last.close)
        }
    }
}
