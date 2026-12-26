// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Synchronization
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// Wraps `SimulatedBroker` to count every exercise instruction and quote subscription that reaches the broker.
private final class CountingExerciseBroker: LoggingBroker, @unchecked Sendable {
    let base: any KeelBroker
    let sim: SimulatedBroker
    let log: KeelLog = .silent
    let clock: any KeelClock

    private let state = Mutex<(exercises: [OptionExerciseRequest], quoteSubscriptions: Int)>(([], 0))

    init(sim: SimulatedBroker, clock: any KeelClock) {
        self.base = sim
        self.sim = sim
        self.clock = clock
    }

    var exercises: [OptionExerciseRequest] { state.withLock(\.exercises) }
    var quoteSubscriptions: Int { state.withLock(\.quoteSubscriptions) }

    func exerciseOption(_ request: OptionExerciseRequest) async throws {
        state.withLock { $0.exercises.append(request) }
        try await base.exerciseOption(request)
    }

    func subscribeQuotes(_ contracts: [Contract]) async {
        state.withLock { $0.quoteSubscriptions += 1 }
        await base.subscribeQuotes(contracts)
    }
}

/// A180: exercise review without a stock price, with an old price, when prices come or go, and at Confirm.
@Suite("A180: exercise review without a price and with an old price", .timeLimit(.minutes(2)))
@MainActor
struct ExerciseWithoutPriceA180Tests {
    private typealias Fixture = TradingFixture

    // Exact Chinese texts required by A180:
    // "Keel has no price of %@ now, so it cannot say whether exercising costs more than trading the shares in the market."
    private static let zhNoStockExerciseTemplate =
        "Keel \u{73B0}\u{5728}\u{6CA1}\u{6709} %@ \u{7684}\u{4EF7}\u{683C}\u{FF0C}\u{8BF4}\u{4E0D}\u{51FA}\u{884C}\u{6743}\u{4F1A}\u{4E0D}\u{4F1A}\u{6BD4}\u{5728}\u{5E02}\u{573A}\u{4E0A}\u{4E70}\u{5356}\u{66F4}\u{4E8F}\u{3002}"
    // "Keel has no price of %@ now, so it cannot say whether letting the option lapse gives money away."
    private static let zhNoStockLapseTemplate =
        "Keel \u{73B0}\u{5728}\u{6CA1}\u{6709} %@ \u{7684}\u{4EF7}\u{683C}\u{FF0C}\u{8BF4}\u{4E0D}\u{51FA}\u{653E}\u{5F03}\u{884C}\u{6743}\u{4F1A}\u{4E0D}\u{4F1A}\u{767D}\u{767D}\u{4E22}\u{6389}\u{4EF7}\u{503C}\u{3002}"
    // "current price" (must never appear for an old or delayed price)
    private static let zhCurrentPrice = "\u{73B0}\u{4EF7}"
    // "delayed"
    private static let zhDelayed = "\u{5EF6}\u{65F6}"
    // "does not know"
    private static let zhDoesNotKnow = "\u{4E0D}\u{77E5}\u{9053}"
    // "Tuesday"
    private static let zhTuesday = "\u{661F}\u{671F}\u{4E8C}"
    // "Friday"
    private static let zhFriday = "\u{661F}\u{671F}\u{4E94}"
    // "ET"
    private static let zhET = "\u{7F8E}\u{4E1C}"
    // "not steady"
    private static let zhUnsteady = "\u{4E0D}\u{7A33}\u{5B9A}"

    private func expectedNoPriceText(symbol: String, action: OptionExerciseAction, language: SupportedLanguage) -> String {
        switch (action, language) {
        case (.exercise, .english):
            "Keel has no price of \(symbol) now, so it cannot say whether exercising costs more than trading the shares in the market."
        case (.lapse, .english):
            "Keel has no price of \(symbol) now, so it cannot say whether letting the option lapse gives money away."
        case (.exercise, .simplifiedChinese):
            String(format: Self.zhNoStockExerciseTemplate, symbol)
        case (.lapse, .simplifiedChinese):
            String(format: Self.zhNoStockLapseTemplate, symbol)
        }
    }

    private func option(
        symbol: String = "NVDA", strike: Double, right: OptionRight
    ) throws -> Contract {
        try Contract.option(underlying: symbol, expiry: "20261211", strike: strike, right: right)
    }

    private func environment(
        symbol: String = "NVDA",
        strike: Double = 185,
        right: OptionRight = .call,
        held: Int = 3,
        optionQuote: Quote? = nil,
        stockQuote: Quote? = nil,
        now: Date = Fixture.now,
        live: Bool = false,
        language: SupportedLanguage = .english,
        gate: TradeActionGate = .allowed,
        frozenSince: String? = nil
    ) throws -> OrderTicketEnvironment {
        let stock = try Contract.stock(symbol)
        let opt = try option(symbol: symbol, strike: strike, right: right)
        let account = try Fixture.account(
            id: live ? "U0000000" : "DU0000000",
            mode: live ? .live : .paper
        )
        var quotes: [String: Quote] = [:]
        if let stockQuote { quotes[stock.id] = stockQuote }
        var env = OrderTicketEnvironment(
            contract: opt,
            quote: optionQuote,
            position: try Position(accountId: account.accountId, contract: opt, quantity: Decimal(held), averagePrice: 5.0),
            account: account,
            gate: gate,
            now: now,
            frozenSince: frozenSince,
            conditionContracts: [stock],
            conditionQuotes: quotes,
            localizer: Localizer(language: language)
        )
        if right == .put {
            env.sharesBesideExercise = SharesBesideExercise(held: Decimal(held * 100))
        }
        return env
    }

    private func noPriceWarning(in review: OrderReviewViewModel) -> OrderReviewWarningRow? {
        review.warnings.first { $0.id != "exerciseLoss" && $0.id != "exerciseSale" && $0.id != "live" && $0.id != "exerciseMoney" && $0.id != "exerciseSent" && $0.id != "exerciseOnSale" && $0.id != "exerciseShort" && $0.id != "exerciseWorking" && $0.id != "exerciseCalls" }
    }

    private func runStore(
        refreshInterval: Duration = .zero,
        language: SupportedLanguage = .english,
        live: Bool = false,
        _ body: (KeelStore, SimulatedBroker, CountingExerciseBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let sim = SimulatedBroker(clock: clock, log: .silent)
        let counting = CountingExerciseBroker(sim: sim, clock: clock)
        let (store, root) = try await KeelStore.makeIsolated(
            broker: counting,
            simulationControl: nil,
            clock: clock,
            initialSettings: KeelSettings(language: language.appLanguageChoice),
            refreshInterval: refreshInterval,
            gateway: .likeGateway
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        if live {
            await sim.signIn(to: [CanonicalMarket.liveAccountId])
            await store.flushBrokerEvents()
            await store.settleAccount()
            await store.flushBrokerEvents()
        }
        do {
            try await body(store, sim, counting, clock)
        } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    private func holdOption(
        _ contract: Contract, quantity: Int = 3, in store: KeelStore, _ sim: SimulatedBroker
    ) async throws -> Position {
        let account = try #require(store.shownAccount)
        if let stock = store.equityOrIndexContract(forSymbol: contract.symbol),
           contract.option?.right == .put {
            let heldShares = store.effectivePositions.first { $0.contract.id == stock.id }?.quantity ?? 0
            let needed = Decimal(quantity * 100) - heldShares
            if needed > 0 {
                _ = try await sim.placeOrder(BrokerOrderRequest(
                    accountId: account, contract: stock, side: .buy, orderType: "MKT", quantity: needed.wholeShares
                ))
            }
        }
        _ = try await sim.placeOrder(BrokerOrderRequest(
            accountId: account, contract: contract, side: .buy, orderType: "MKT", quantity: quantity
        ))
        for _ in 0..<3 { await sim.stepTick() }
        await store.flushBrokerEvents()
        for _ in 0..<40 { await Task.yield() }
        return try #require(store.effectivePositions.first { $0.contract.id == contract.id && $0.quantity >= Decimal(quantity) })
    }

    private func advanceArming(_ session: OrderReviewSession, _ clock: TestClock) async {
        session.noteDrawn(version: session.contentVersion, isVisible: true)
        await clock.waitForSleeper(dueIn: ReviewArmingState.requiredArmingDuration)
        clock.advance(by: ReviewArmingState.requiredArmingDuration)
        await TradingStoreFixture.settle { session.review.arming.hasWaitedArmingDelay }
    }

    // MARK: 1. No price

    @Test("No stock price produces a must-tick line of its own for Exercise and Do Not Exercise, call and put, paper and live, in both languages")
    func noPriceMatrix() throws {
        for action in [OptionExerciseAction.exercise, .lapse] {
            for right in [OptionRight.call, .put] {
                for live in [false, true] {
                    for language in SupportedLanguage.allCases {
                        let env = try environment(
                            symbol: "NVDA", strike: 185, right: right, held: 2,
                            optionQuote: Fixture.optionQuote(), stockQuote: nil,
                            live: live, language: language
                        )
                        var review = try OrderReviewViewModel.exercise(action, quantity: 1, environment: env).get()
                        let line = try #require(
                            noPriceWarning(in: review),
                            "\(action) \(right) live=\(live) \(language): warnings=\(review.warnings)"
                        )
                        #expect(line.mustTick && !line.isTicked)
                        #expect(line.id != "exerciseLoss" && line.id != "exerciseSale")
                        #expect(line.text == expectedNoPriceText(symbol: "NVDA", action: action, language: language))
                        #expect(!review.warnings.contains { $0.id == "exerciseLoss" })

                        // soldInsteadWarning must not repeat "no price of NVDA" or ask for a second tick beside it.
                        if let sale = review.warnings.first(where: { $0.id == "exerciseSale" }) {
                            #expect(!sale.text.contains("no price of NVDA"), "\(sale.text)")
                            #expect(!sale.mustTick, "\(action) \(right): sale must not require a duplicate tick beside no-price line")
                        }

                        if language == .simplifiedChinese {
                            #expect(EnglishLeftovers.words(in: line.text).isEmpty, "\(line.text)")
                        }

                        // Wait 0.6s: still blocked because the no-price line (and live line on live) is unticked.
                        review.advanceTime(by: 0.6)
                        let beforeTick = review.confirm()
                        #expect(!review.footer.isConfirmEnabled && beforeTick == nil)

                        if live {
                            let liveLine = try #require(review.warnings.first { $0.id == "live" })
                            #expect(liveLine.mustTick && !liveLine.isTicked)
                            // Ticking only no-price is not enough on live.
                            review.toggleWarning(line.id)
                            let onlyNoPrice = review.confirm()
                            #expect(!review.footer.isConfirmEnabled && onlyNoPrice == nil)
                            // Ticking only live is not enough either.
                            review.toggleWarning(line.id)
                            review.toggleWarning(liveLine.id)
                            let onlyLive = review.confirm()
                            #expect(!review.footer.isConfirmEnabled && onlyLive == nil)
                            // Ticking both arms Confirm.
                            review.toggleWarning(line.id)
                        } else {
                            review.toggleWarning(line.id)
                        }
                        #expect(review.footer.isConfirmEnabled)
                        let submission = review.confirm()
                        #expect(submission != nil)
                        let secondSubmission = review.confirm()
                        #expect(secondSubmission == nil, "Confirm sends at most once.")
                    }
                }
            }
        }
    }

    @Test("Zero, negative, and non-finite stock prices (both on stock quote and option greeks) count as no price")
    func invalidPricesAreNoPrice() throws {
        let badValues: [Double] = [0, -0.01, -184.12, .nan, .infinity, -.infinity]
        for bad in badValues {
            let envStockBad = try environment(
                optionQuote: Quote(symbol: "NVDA", last: 4.95, bid: 4.90, ask: 5.10, greeks: OptionGreeks(underlyingPrice: bad)),
                stockQuote: Quote(symbol: "NVDA", last: bad)
            )
            let review = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: envStockBad).get()
            let line = try #require(noPriceWarning(in: review), "bad=\(bad): \(review.warnings)")
            #expect(line.mustTick && line.text.contains("no price of NVDA"))
        }

        // Invalid stock quote falls back to valid option greeks.underlyingPrice if available.
        let envFallback = try environment(
            strike: 185, right: .call,
            optionQuote: Quote(symbol: "NVDA", last: 4.95, bid: 4.90, ask: 5.10, greeks: OptionGreeks(underlyingPrice: 180.0)),
            stockQuote: Quote(symbol: "NVDA", last: 0)
        )
        let fallbackReview = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: envFallback).get()
        #expect(noPriceWarning(in: fallbackReview) == nil)
        let loss = try #require(fallbackReview.warnings.first { $0.id == "exerciseLoss" })
        #expect(loss.text.contains("180.00") && loss.text.contains("$500.00"))
    }

    @Test("No-price line persists when contracts change or when opened during a lost connection")
    func noPriceOnNewContractsAndDisconnected() throws {
        // Another number of contracts
        let env = try environment(held: 5, optionQuote: Fixture.optionQuote(), stockQuote: nil)
        var review = try OrderReviewViewModel.exercise(.exercise, quantity: 5, environment: env).get()
        #expect(noPriceWarning(in: review)?.mustTick == true)
        let typed = review.typeContracts("2")
        #expect(typed)
        let afterType = try #require(noPriceWarning(in: review))
        #expect(afterType.mustTick && !afterType.isTicked && !review.footer.isConfirmEnabled)
        let stepped = review.stepContracts(1, isLarge: false)
        #expect(stepped)
        #expect(noPriceWarning(in: review)?.mustTick == true)

        // Opened during a lost connection
        let offlineEnv = try environment(
            optionQuote: nil, stockQuote: nil, gate: Fixture.disconnected, frozenSince: "1:40 PM ET"
        )
        let offline = try OrderReviewViewModel.exercise(.lapse, quantity: 1, environment: offlineEnv).get()
        let offlineLine = try #require(noPriceWarning(in: offline))
        #expect(offlineLine.mustTick && offlineLine.text == expectedNoPriceText(symbol: "NVDA", action: .lapse, language: .english))
    }

    // MARK: 2. Old prices (frozen, delayed, last session, time unknown, and option greeks)

    @Test("Old prices name the real moment when known, say delayed for delayed, say unknown when unknown, and never say 'is at'", arguments: SupportedLanguage.allCases)
    func oldAndDelayedStockPrices(_ language: SupportedLanguage) throws {
        let fridayClose = Fixture.eastern(2026, 12, 4, 16, 0)
        let saturdayMorning = Fixture.eastern(2026, 12, 5, 11, 0)
        let earlierToday = Fixture.eastern(2026, 12, 4, 13, 40)

        func checkOld(
            stockQuote: Quote, now: Date = Fixture.now, action: OptionExerciseAction = .exercise,
            strike: Double = 240, right: OptionRight = .call, frozenSince: String? = nil
        ) throws -> String {
            let env = try environment(
                symbol: "AAPL", strike: strike, right: right, held: 1,
                optionQuote: nil, stockQuote: stockQuote, now: now, language: language, frozenSince: frozenSince
            )
            let review = try OrderReviewViewModel.exercise(action, quantity: 1, environment: env).get()
            let line = try #require(review.warnings.first { $0.id == "exerciseLoss" }, "\(review.warnings)")
            #expect(line.mustTick && !line.isTicked)
            #expect(noPriceWarning(in: review) == nil)
            if language == .english {
                #expect(!line.text.contains("is at"), "Old price must never say 'is at': \(line.text)")
            } else {
                #expect(!line.text.contains(Self.zhCurrentPrice), "Old price must never use current-price wording: \(line.text)")
                #expect(EnglishLeftovers.words(in: line.text).isEmpty, "\(line.text)")
            }
            return line.text
        }

        // 1) Last session ended (Saturday looking at Friday 4:00 PM ET trade)
        let weekend = try checkOld(
            stockQuote: Quote(symbol: "AAPL", last: 231.40, feedKind: .live, lastTradeTimestamp: fridayClose),
            now: saturdayMorning
        )
        if language == .english {
            #expect(weekend.hasPrefix("AAPL was at 231.40 on Friday at 4:00 PM ET: exercising pays"), "\(weekend)")
        } else {
            #expect(weekend.contains("AAPL") && weekend.contains("231.40") && weekend.contains(Self.zhFriday) && weekend.contains("4:00 PM"), "\(weekend)")
        }

        // 2) Frozen with standstill time (same day, lastTradeTimestamp nil)
        var standing = Quote(symbol: "AAPL", last: 231.40, feedKind: .frozen)
        standing.standstill = QuoteStanding(since: earlierToday, reason: .connection)
        let standingText = try checkOld(stockQuote: standing)
        #expect(standingText.contains("231.40") && standingText.contains("1:40 PM"), "\(standingText)")
        if language == .english {
            #expect(standingText.contains("AAPL was at 231.40 at 1:40 PM ET:"), "\(standingText)")
        } else {
            #expect(standingText.contains(Self.zhET), "\(standingText)")
        }

        // 3) Frozen with unknown time (no lastTradeTimestamp, no standstill) -> invents no time
        let frozenUnknown = try checkOld(stockQuote: Quote(symbol: "AAPL", last: 231.40, feedKind: .frozen))
        #expect(!frozenUnknown.contains("1:52 PM") && !frozenUnknown.contains("4:00 PM"), "Must invent no time: \(frozenUnknown)")
        if language == .english {
            #expect(frozenUnknown.contains("older price") && frozenUnknown.contains("does not know"), "\(frozenUnknown)")
        } else {
            #expect(frozenUnknown.contains(Self.zhDoesNotKnow), "\(frozenUnknown)")
        }

        // 4) Last session ended with unknown time -> invents no time
        let weekendUnknown = try checkOld(
            stockQuote: Quote(symbol: "AAPL", last: 231.40, feedKind: .live, lastTradeTimestamp: nil),
            now: saturdayMorning
        )
        #expect(!weekendUnknown.contains("11:00 AM") && !weekendUnknown.contains("4:00 PM"), "Must invent no time: \(weekendUnknown)")
        if language == .english {
            #expect(weekendUnknown.contains("does not know"), "\(weekendUnknown)")
        } else {
            #expect(weekendUnknown.contains(Self.zhDoesNotKnow), "\(weekendUnknown)")
        }

        // 5) Delayed with known time
        let delayedKnown = try checkOld(
            stockQuote: Quote(symbol: "AAPL", last: 231.40, feedKind: .delayed, lastTradeTimestamp: earlierToday),
            action: .lapse, strike: 220, right: .call
        )
        #expect(delayedKnown.contains("231.40") && delayedKnown.contains("1:40 PM"), "\(delayedKnown)")
        if language == .english {
            #expect(delayedKnown.lowercased().contains("delayed"), "\(delayedKnown)")
        } else {
            #expect(delayedKnown.contains(Self.zhDelayed), "\(delayedKnown)")
        }

        // 6) Delayed with unknown time (even if standstill has a later receipt time, never invent a trade time for delayed!)
        var delayedNoTime = Quote(symbol: "AAPL", last: 231.40, feedKind: .delayedFrozen, lastTradeTimestamp: nil)
        delayedNoTime.standstill = QuoteStanding(since: earlierToday, reason: .connection)
        let delayedUnknown = try checkOld(stockQuote: delayedNoTime, action: .exercise, strike: 220, right: .put)
        #expect(!delayedUnknown.contains("1:40 PM") && !delayedUnknown.contains("1:52 PM"), "Must not invent delayed time: \(delayedUnknown)")
        if language == .english {
            #expect(delayedUnknown.lowercased().contains("delayed") && delayedUnknown.contains("does not know"), "\(delayedUnknown)")
        } else {
            #expect(delayedUnknown.contains(Self.zhDelayed) && delayedUnknown.contains(Self.zhDoesNotKnow), "\(delayedUnknown)")
        }

        // 7) Regular session trade viewed in after-hours -> session has ended
        let regularTrade = Fixture.eastern(2026, 12, 4, 15, 55)
        let afterHours = Fixture.eastern(2026, 12, 4, 17, 30)
        let endedRegular = try checkOld(
            stockQuote: Quote(symbol: "AAPL", last: 231.40, feedKind: .live, lastTradeTimestamp: regularTrade),
            now: afterHours
        )
        #expect(endedRegular.contains("3:55 PM"), "\(endedRegular)")
    }

    @Test("Price from option greeks.underlyingPrice never uses the option's lastTradeTimestamp", arguments: SupportedLanguage.allCases)
    func optionGreeksUnderlyingFreshness(_ language: SupportedLanguage) throws {
        let threeDaysAgo = Fixture.eastern(2026, 12, 1, 11, 2) // Tuesday 11:02 AM ET
        let earlierToday = Fixture.eastern(2026, 12, 4, 13, 40) // Friday 1:40 PM ET
        let afterHours = Fixture.eastern(2026, 12, 4, 17, 30) // Friday 5:30 PM ET (options closed)

        func checkNoOptionTradeTime(_ text: String) {
            #expect(!text.contains("11:02 AM"), "Option trade time must never appear: \(text)")
            #expect(!text.contains("Tuesday") && !text.contains(Self.zhTuesday), "Option trade day must never appear: \(text)")
            if language == .simplifiedChinese {
                #expect(EnglishLeftovers.words(in: text).isEmpty, "\(text)")
            }
        }

        // 1) Option traded three days ago, live feed, no standstill, option session open -> "is at" (live of now!)
        let liveOldOptionTrade = Quote(
            symbol: "AAPL", last: 1.50, bid: 1.40, ask: 1.60,
            greeks: OptionGreeks(underlyingPrice: 231.40),
            feedKind: .live, lastTradeTimestamp: threeDaysAgo
        )
        let liveEnv = try environment(
            symbol: "AAPL", strike: 240, right: .call, held: 1,
            optionQuote: liveOldOptionTrade, stockQuote: nil, now: Fixture.now, language: language
        )
        let liveReview = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: liveEnv).get()
        let liveLine = try #require(liveReview.warnings.first { $0.id == "exerciseLoss" })
        checkNoOptionTradeTime(liveLine.text)
        if language == .english {
            #expect(liveLine.text.hasPrefix("AAPL is at 231.40:"), "\(liveLine.text)")
        } else {
            #expect(liveLine.text.hasPrefix("AAPL \(Self.zhCurrentPrice) 231.40\u{FF1A}"), "\(liveLine.text)")
        }

        // 2) Same option after option close (5:30 PM ET), no standstill -> older price, time unknown
        let closedEnv = try environment(
            symbol: "AAPL", strike: 240, right: .call, held: 1,
            optionQuote: liveOldOptionTrade, stockQuote: nil, now: afterHours, language: language
        )
        let closedReview = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: closedEnv).get()
        let closedLine = try #require(closedReview.warnings.first { $0.id == "exerciseLoss" })
        checkNoOptionTradeTime(closedLine.text)
        if language == .english {
            #expect(!closedLine.text.contains("is at") && closedLine.text.contains("older price") && closedLine.text.contains("does not know"), "\(closedLine.text)")
        } else {
            #expect(!closedLine.text.contains(Self.zhCurrentPrice) && closedLine.text.contains(Self.zhDoesNotKnow), "\(closedLine.text)")
        }

        // 3) Frozen option with old trade and no standstill -> older price, time unknown
        let frozenOption = Quote(
            symbol: "AAPL", last: 1.50, bid: 1.40, ask: 1.60,
            greeks: OptionGreeks(underlyingPrice: 231.40),
            feedKind: .frozen, lastTradeTimestamp: threeDaysAgo
        )
        let frozenEnv = try environment(
            symbol: "AAPL", strike: 240, right: .call, held: 1,
            optionQuote: frozenOption, stockQuote: nil, now: Fixture.now, language: language
        )
        let frozenReview = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: frozenEnv).get()
        let frozenLine = try #require(frozenReview.warnings.first { $0.id == "exerciseLoss" })
        checkNoOptionTradeTime(frozenLine.text)
        if language == .english {
            #expect(!frozenLine.text.contains("is at") && frozenLine.text.contains("older price") && frozenLine.text.contains("does not know"), "\(frozenLine.text)")
        } else {
            #expect(!frozenLine.text.contains(Self.zhCurrentPrice) && frozenLine.text.contains(Self.zhDoesNotKnow), "\(frozenLine.text)")
        }

        // 4) Standing option quote with known standstill.since (1:40 PM ET) and old trade (Tuesday 11:02 AM) -> names standstill.since only
        var standingOption = Quote(
            symbol: "AAPL", last: 1.50, bid: 1.40, ask: 1.60,
            greeks: OptionGreeks(underlyingPrice: 231.40),
            feedKind: .frozen, lastTradeTimestamp: threeDaysAgo
        )
        standingOption.standstill = QuoteStanding(since: earlierToday, reason: .connection)
        let standingEnv = try environment(
            symbol: "AAPL", strike: 240, right: .call, held: 1,
            optionQuote: standingOption, stockQuote: nil, now: Fixture.now, language: language
        )
        let standingReview = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: standingEnv).get()
        let standingLine = try #require(standingReview.warnings.first { $0.id == "exerciseLoss" })
        checkNoOptionTradeTime(standingLine.text)
        #expect(standingLine.text.contains("1:40 PM"), "\(standingLine.text)")
        if language == .english {
            #expect(!standingLine.text.contains("is at") && standingLine.text.contains("AAPL was at 231.40 at 1:40 PM ET:"), "\(standingLine.text)")
        } else {
            #expect(!standingLine.text.contains(Self.zhCurrentPrice) && standingLine.text.contains(Self.zhET), "\(standingLine.text)")
        }

        // 5) Delayed option with old trade (and even with standstill.since) -> delayed, time unknown
        var delayedOption = Quote(
            symbol: "AAPL", last: 1.50, bid: 1.40, ask: 1.60,
            greeks: OptionGreeks(underlyingPrice: 231.40),
            feedKind: .delayed, lastTradeTimestamp: threeDaysAgo
        )
        delayedOption.standstill = QuoteStanding(since: earlierToday, reason: .connection)
        let delayedEnv = try environment(
            symbol: "AAPL", strike: 240, right: .call, held: 1,
            optionQuote: delayedOption, stockQuote: nil, now: Fixture.now, language: language
        )
        let delayedReview = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: delayedEnv).get()
        let delayedLine = try #require(delayedReview.warnings.first { $0.id == "exerciseLoss" })
        checkNoOptionTradeTime(delayedLine.text)
        #expect(!delayedLine.text.contains("1:40 PM"), "Delayed option underlying must not name standstill receipt time: \(delayedLine.text)")
        if language == .english {
            #expect(!delayedLine.text.contains("is at") && delayedLine.text.lowercased().contains("delayed") && delayedLine.text.contains("does not know"), "\(delayedLine.text)")
        } else {
            #expect(!delayedLine.text.contains(Self.zhCurrentPrice) && delayedLine.text.contains(Self.zhDelayed) && delayedLine.text.contains(Self.zhDoesNotKnow), "\(delayedLine.text)")
        }
    }

    // MARK: 3. When the price comes, goes, turns old <-> live, moves normally, or flickers

    @Test("Price arrives (with loss and without loss), goes again, turns old <-> live, moves normally, and flickers")
    func priceTransitionsAndFlickering() throws {
        let nvda = try Fixture.nvda()
        let thursdayClose = Fixture.eastern(2026, 12, 3, 16, 0)

        // A) Price arrives with a loss: old tick on no-price never counts for exerciseLoss; 0.6s restarts.
        var env = try environment(strike: 185, right: .call, held: 1, optionQuote: nil, stockQuote: nil)
        var review = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: env).get()
        let noPrice = try #require(noPriceWarning(in: review))
        review.toggleWarning(noPrice.id)
        review.advanceTime(by: 0.6)
        #expect(review.footer.isConfirmEnabled)

        env.conditionQuotes[nvda.id] = Quote(symbol: "NVDA", last: 180.0, feedKind: .live, lastTradeTimestamp: Fixture.now)
        review.receive(env, workingOrders: [])
        #expect(noPriceWarning(in: review) == nil)
        let loss = try #require(review.warnings.first { $0.id == "exerciseLoss" })
        #expect(loss.mustTick && !loss.isTicked, "Tick on no-price must never count for exerciseLoss.")
        #expect(!review.arming.hasWaitedArmingDelay && !review.footer.isConfirmEnabled)
        review.toggleWarning(loss.id)
        #expect(!review.footer.isConfirmEnabled, "Must still wait 0.6s after price arrives.")
        review.advanceTime(by: 0.6)
        #expect(review.footer.isConfirmEnabled)

        // B) Ordinary movement of live price: amounts update, tick stays, no new 0.6s waiting.
        env.conditionQuotes[nvda.id] = Quote(symbol: "NVDA", last: 179.0, feedKind: .live, lastTradeTimestamp: Fixture.now)
        review.receive(env, workingOrders: [])
        let moved = try #require(review.warnings.first { $0.id == "exerciseLoss" })
        #expect(moved.isTicked && moved.text.contains("$600.00") && review.footer.isConfirmEnabled)

        // C) Live turns into old price: says something else -> unticked AND 0.6s restarts.
        env.conditionQuotes[nvda.id] = Quote(symbol: "NVDA", last: 179.0, feedKind: .frozen, lastTradeTimestamp: thursdayClose)
        review.receive(env, workingOrders: [])
        let turnedOld = try #require(review.warnings.first { $0.id == "exerciseLoss" })
        #expect(!turnedOld.isTicked && !turnedOld.text.contains("is at") && !review.arming.hasWaitedArmingDelay)
        review.toggleWarning(turnedOld.id)
        review.advanceTime(by: 0.6)
        #expect(review.footer.isConfirmEnabled)

        // D) Old turns back into live price: unticked AND 0.6s restarts.
        env.conditionQuotes[nvda.id] = Quote(symbol: "NVDA", last: 179.0, feedKind: .live, lastTradeTimestamp: Fixture.now)
        review.receive(env, workingOrders: [])
        let turnedLive = try #require(review.warnings.first { $0.id == "exerciseLoss" })
        #expect(!turnedLive.isTicked && turnedLive.text.hasPrefix("NVDA is at 179.00:") && !review.arming.hasWaitedArmingDelay)
        review.toggleWarning(turnedLive.id)
        review.advanceTime(by: 0.6)
        #expect(review.footer.isConfirmEnabled)

        // E) Price goes away again: ordinary line goes, no-price comes unticked (earlier tick does not return), 0.6s restarts.
        env.conditionQuotes.removeValue(forKey: nvda.id)
        review.receive(env, workingOrders: [])
        #expect(!review.warnings.contains { $0.id == "exerciseLoss" })
        let noPriceAgain = try #require(noPriceWarning(in: review))
        #expect(noPriceAgain.mustTick && !noPriceAgain.isTicked, "Earlier tick on no-price must not come back.")
        #expect(!review.arming.hasWaitedArmingDelay && !review.footer.isConfirmEnabled)
        review.toggleWarning(noPriceAgain.id)
        review.advanceTime(by: 0.6)
        #expect(review.footer.isConfirmEnabled)

        // F) Price arrives with NO loss (ITM call: NVDA at 200 vs strike 185): Confirm STILL waits 0.6s again!
        env.conditionQuotes[nvda.id] = Quote(symbol: "NVDA", last: 200.0, feedKind: .live, lastTradeTimestamp: Fixture.now)
        review.receive(env, workingOrders: [])
        #expect(noPriceWarning(in: review) == nil && !review.warnings.contains { $0.id == "exerciseLoss" })
        #expect(!review.arming.hasWaitedArmingDelay && !review.footer.isConfirmEnabled, "Confirm must wait 0.6s again even when no new line comes.")
        review.advanceTime(by: 0.3)
        #expect(!review.footer.isConfirmEnabled)
        review.advanceTime(by: 0.3)
        #expect(review.footer.isConfirmEnabled)

        // G) Flickering price: rapid regime flips before 0.6s completes show an explicit unsteady-price reason in both languages.
        for language in SupportedLanguage.allCases {
            var flickerEnv = try environment(strike: 170, right: .call, held: 1, optionQuote: nil, stockQuote: nil, language: language)
            var flicker = try OrderReviewViewModel.exercise(.exercise, quantity: 1, environment: flickerEnv).get()
            flicker.advanceTime(by: 0.6)
            // First flip: missing -> live (starts 0.6s wait)
            flickerEnv.conditionQuotes[nvda.id] = Quote(symbol: "NVDA", last: 200.0, feedKind: .live, lastTradeTimestamp: Fixture.now)
            flicker.receive(flickerEnv, workingOrders: [])
            flicker.advanceTime(by: 0.2)
            // Second flip before 0.6s finishes: live -> missing -> now unsteady!
            flickerEnv.conditionQuotes.removeValue(forKey: nvda.id)
            flicker.receive(flickerEnv, workingOrders: [])
            #expect(!flicker.footer.isConfirmEnabled)
            if language == .english {
                #expect(flicker.footer.statusText.contains("NVDA") && flicker.footer.statusText.contains("not steady"), "\(flicker.footer.statusText)")
            } else {
                #expect(flicker.footer.statusText.contains("NVDA") && flicker.footer.statusText.contains(Self.zhUnsteady), "\(flicker.footer.statusText)")
                #expect(EnglishLeftovers.words(in: flicker.footer.statusText).isEmpty, "\(flicker.footer.statusText)")
            }
            // Once settled for 0.6s and ticked, unsteady reason clears and Confirm arms.
            flicker.advanceTime(by: 0.6)
            if let warn = noPriceWarning(in: flicker) { flicker.toggleWarning(warn.id) }
            #expect(flicker.footer.isConfirmEnabled && flicker.footer.statusText.isEmpty)
        }
    }

    // MARK: 4. Store confirmReview(), race at Confirm, broker counts, and no extra IB requests

    @Test("Store counts 0 exercises until ticked and waited, 1 afterwards, never 2 — for Exercise & Lapse, call & put, paper & live")
    func brokerCountsAcrossModesAndActions() async throws {
        for live in [false, true] {
            for action in [OptionExerciseAction.exercise, .lapse] {
                for right in [OptionRight.call, .put] {
                    try await runStore(live: live) { store, sim, counting, clock in
                        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
                        let opt = try option(symbol: "NVDA", strike: right == .call ? 185 : 175, right: right)
                        let held = try await holdOption(opt, quantity: 2, in: store, sim)

                        // Clear stock price and option greeks underlyingPrice.
                        await sim.say([
                            .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: nil)),
                            .quoteUpdated(contractId: held.contract.id, quote: Quote(symbol: "NVDA", last: nil))
                        ])
                        await store.flushBrokerEvents()

                        let subsBefore = counting.quoteSubscriptions
                        #expect(await store.openExerciseReview(held.contract, action: action, quantity: 1) == nil)
                        let session = try #require(store.openedReview())
                        #expect(counting.quoteSubscriptions == subsBefore, "No extra quote subscription request to IB.")

                        let noPrice = try #require(noPriceWarning(in: session.review))
                        #expect(noPrice.mustTick && !noPrice.isTicked)

                        // Confirm before waiting and before ticking: 0 reaches broker.
                        await store.confirmReview(shown: session.shownIdentity)
                        #expect(counting.exercises.isEmpty)

                        // Wait 0.6s without ticking: still 0.
                        await advanceArming(session, clock)
                        await store.confirmReview(shown: session.shownIdentity)
                        #expect(counting.exercises.isEmpty)

                        // Tick any unrelated position/working-order warning (e.g. NVDA's canonical sell stop on a put exercise)
                        // first so only the no-price line (and live line on live) remains to gate Confirm.
                        for other in session.review.warnings where other.mustTick && !other.isTicked && other.id != noPrice.id && other.id != "live" {
                            session.toggleWarning(other.id)
                        }
                        await store.confirmReview(shown: session.shownIdentity)
                        #expect(counting.exercises.isEmpty)

                        // On live, ticking only one of the two lines still sends 0.
                        if live {
                            let liveWarn = try #require(session.review.warnings.first { $0.id == "live" })
                            session.toggleWarning(noPrice.id)
                            await store.confirmReview(shown: session.shownIdentity)
                            #expect(counting.exercises.isEmpty)
                            session.toggleWarning(liveWarn.id)
                        } else {
                            session.toggleWarning(noPrice.id)
                        }

                        // Now armed: sends exactly 1.
                        #expect(session.review.footer.isConfirmEnabled, "status=\(session.review.footer.statusText) warnings=\(session.review.warnings)")
                        await store.confirmReview(shown: session.shownIdentity)
                        #expect(counting.exercises.count == 1)
                        let sent = try #require(counting.exercises.first)
                        #expect(sent.action == action && sent.contract.id == held.contract.id)

                        // Calling confirmReview again sends nothing more.
                        await store.confirmReview(shown: session.shownIdentity)
                        #expect(counting.exercises.count == 1)
                    }
                }
            }
        }
    }

    @Test("Price arriving or leaving in the exact moment of Confirm stops the send and shows the new state")
    func priceChangesAtConfirmMoment() async throws {
        // Use a non-zero refreshInterval so quote updates land in store before coalesced refreshReview() runs.
        try await runStore(refreshInterval: .milliseconds(200)) { store, sim, counting, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let call = try option(symbol: "NVDA", strike: 185, right: .call)
            let held = try await holdOption(call, quantity: 2, in: store, sim)

            await sim.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: nil)),
                .quoteUpdated(contractId: held.contract.id, quote: Quote(symbol: "NVDA", last: nil))
            ])
            await store.flushBrokerEvents()
            clock.advance(by: .milliseconds(250))
            for _ in 0..<20 { await Task.yield() }

            #expect(await store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
            let session = try #require(store.openedReview())
            let noPrice = try #require(noPriceWarning(in: session.review))
            session.toggleWarning(noPrice.id)
            await advanceArming(session, clock)
            #expect(session.review.footer.isConfirmEnabled)

            // 1) Stock price arrives in the exact moment of Confirm (before coalesced refresh fires):
            //    OTM price -> exerciseLoss appears unticked, 0.6s restarts, NOTHING sent!
            await sim.say([.quoteUpdated(
                contractId: nvda.id,
                quote: Quote(symbol: "NVDA", last: 180.0, feedKind: .live, lastTradeTimestamp: clock.now)
            )])
            await store.flushBrokerEvents()
            // Do NOT advance clock 200ms: confirmReview() itself must pull live state first!
            await store.confirmReview(shown: session.shownIdentity)
            #expect(counting.exercises.isEmpty, "Price arriving at Confirm must block the send.")
            #expect(store.openedReview() === session)
            let loss = try #require(session.review.warnings.first { $0.id == "exerciseLoss" })
            #expect(loss.mustTick && !loss.isTicked && !session.review.footer.isConfirmEnabled)

            // Tick exerciseLoss and wait 0.6s -> now armed.
            session.toggleWarning(loss.id)
            await advanceArming(session, clock)
            #expect(session.review.footer.isConfirmEnabled)

            // 2) Price goes away in the exact moment of Confirm: no-price returns unticked, NOTHING sent!
            await sim.say([.quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: nil))])
            await store.flushBrokerEvents()
            await store.confirmReview(shown: session.shownIdentity)
            #expect(counting.exercises.isEmpty, "Price disappearing at Confirm must block the send.")
            let noPrice2 = try #require(noPriceWarning(in: session.review))
            #expect(noPrice2.mustTick && !noPrice2.isTicked && !session.review.footer.isConfirmEnabled)

            // Tick no-price and wait 0.6s -> now armed.
            session.toggleWarning(noPrice2.id)
            await advanceArming(session, clock)
            #expect(session.review.footer.isConfirmEnabled)

            // 3) Price arrives ITM (no loss line!) in the exact moment of Confirm: 0.6s restarts, NOTHING sent!
            await sim.say([.quoteUpdated(
                contractId: nvda.id,
                quote: Quote(symbol: "NVDA", last: 195.0, feedKind: .live, lastTradeTimestamp: clock.now)
            )])
            await store.flushBrokerEvents()
            await store.confirmReview(shown: session.shownIdentity)
            #expect(counting.exercises.isEmpty, "Even when no new loss line comes, arriving price must restart 0.6s and block immediate send.")
            #expect(noPriceWarning(in: session.review) == nil && !session.review.footer.isConfirmEnabled)

            // Wait 0.6s -> now confirms and sends exactly once!
            await advanceArming(session, clock)
            #expect(session.review.footer.isConfirmEnabled)
            await store.confirmReview(shown: session.shownIdentity)
            #expect(counting.exercises.count == 1)
        }
    }

    @Test("A frozen quote arriving from the broker with no lastTradeTimestamp never invents clock.now as its time")
    func arrivedFrozenWithoutTimestampInventsNoTime() async throws {
        try await runStore { store, sim, _, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let call = try option(symbol: "NVDA", strike: 200, right: .call)
            let held = try await holdOption(call, quantity: 1, in: store, sim)

            await sim.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: 184.50, feedKind: .frozen, lastTradeTimestamp: nil)),
                .quoteUpdated(contractId: held.contract.id, quote: Quote(symbol: "NVDA", last: nil))
            ])
            await store.flushBrokerEvents()
            clock.advance(seconds: 60)

            #expect(await store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
            let session = try #require(store.openedReview())
            let line = try #require(session.review.warnings.first { $0.id == "exerciseLoss" })
            #expect(!line.text.contains("is at") && line.text.contains("does not know"), "\(line.text)")
            #expect(!line.text.contains("1:52 PM") && !line.text.contains("1:53 PM"), "Must not invent arrival time: \(line.text)")
        }
    }

    @Test("A frozen option arriving from the broker with an old lastTradeTimestamp never hands that trade time into standstill or exerciseLoss", arguments: SupportedLanguage.allCases)
    func arrivedFrozenOptionNeverLeaksOptionTradeTime(_ language: SupportedLanguage) async throws {
        try await runStore(language: language) { store, sim, _, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let call = try option(symbol: "NVDA", strike: 200, right: .call)
            let held = try await holdOption(call, quantity: 1, in: store, sim)
            let threeDaysAgo = Fixture.eastern(2026, 12, 1, 11, 2) // Tuesday 11:02 AM ET

            await sim.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: nil)),
                .quoteUpdated(contractId: held.contract.id, quote: Quote(
                    symbol: "NVDA", last: 1.50, bid: 1.40, ask: 1.60,
                    greeks: OptionGreeks(underlyingPrice: 180.0),
                    feedKind: .frozen, lastTradeTimestamp: threeDaysAgo
                ))
            ])
            await store.flushBrokerEvents()
            clock.advance(seconds: 60)

            let markedOption = try #require(store.quote(for: held.contract))
            #expect(markedOption.standstill?.since == nil, "standing(contractId:) must not copy option lastTradeTimestamp: \(String(describing: markedOption.standstill))")

            #expect(await store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
            let session = try #require(store.openedReview())
            let line = try #require(session.review.warnings.first { $0.id == "exerciseLoss" })
            #expect(!line.text.contains("11:02 AM") && !line.text.contains("Tuesday") && !line.text.contains(Self.zhTuesday), "\(line.text)")
            #expect(!line.text.contains("1:52 PM") && !line.text.contains("1:53 PM"), "\(line.text)")
            if language == .english {
                #expect(!line.text.contains("is at") && line.text.contains("does not know"), "\(line.text)")
            } else {
                #expect(!line.text.contains(Self.zhCurrentPrice) && line.text.contains(Self.zhDoesNotKnow), "\(line.text)")
                #expect(EnglishLeftovers.words(in: line.text).isEmpty, "\(line.text)")
            }
        }
    }

    @Test("An exercise already on its way is never asked again and never sent twice")
    func inFlightExerciseNeverSentTwice() async throws {
        try await runStore { store, sim, counting, clock in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let call = try option(symbol: "NVDA", strike: 170, right: .call)
            let held = try await holdOption(call, quantity: 2, in: store, sim)

            await sim.say([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: nil)),
                .quoteUpdated(contractId: held.contract.id, quote: Quote(symbol: "NVDA", last: nil))
            ])
            await store.flushBrokerEvents()
            #expect(await store.openExerciseReview(held.contract, action: .exercise, quantity: 1) == nil)
            let session = try #require(store.openedReview())
            let noPrice = try #require(noPriceWarning(in: session.review))
            session.toggleWarning(noPrice.id)
            await advanceArming(session, clock)

            await sim.meetNextOrder(with: .late)
            let first = Task { @MainActor in await store.confirmReview(shown: session.shownIdentity) }
            await TradingStoreFixture.settle { session.review.arming.isSending && counting.exercises.count == 1 }
            #expect(session.review.arming.isSending && counting.exercises.count == 1)

            // Even if a quote arrives while in flight, a second confirmReview does nothing.
            await sim.say([.quoteUpdated(
                contractId: nvda.id,
                quote: Quote(symbol: "NVDA", last: 165.0, feedKind: .live, lastTradeTimestamp: clock.now)
            )])
            await store.flushBrokerEvents()
            await store.confirmReview(shown: session.shownIdentity)
            #expect(counting.exercises.count == 1, "In-flight exercise must never be sent twice.")

            await sim.answerLateOrder()
            await first.value
            #expect(counting.exercises.count == 1)
        }
    }
}
