// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// A32: the words of an order, and numbers that agree with each other.
@Suite("KeelCore A32: sentences, steps and sums")
struct WordingAndSumsTests {
    typealias Fixture = TradingFixture

    private func words(
        _ draft: OrderDraft, _ wording: OrderWordingChoice, _ language: SupportedLanguage = .english
    ) -> String {
        TradingPhrases(localizer: Localizer(language: language), now: Fixture.now).sentence(
            for: draft, quantity: Decimal(draft.quantity), quote: Fixture.quote(), schedule: .usEquities, now: Fixture.now, wording: wording
        )
    }

    private func draft(_ type: OrderMenuEntryId, side: OrderSide = .buy, _ set: (inout OrderDraft) -> Void = { _ in }) throws -> OrderDraft {
        var draft = OrderDraft(
            contract: try Fixture.nvda(), side: side, orderType: type.entry.apiOrderType, quantity: 100,
            limitPrice: 184.30, stopPrice: 190, triggerPrice: 180, trailing: .amount(2), limitOffset: 0.10, offsetValue: 0.02,
            tif: type.entry.forcedTif ?? .day
        )
        set(&draft)
        return draft
    }

    // MARK: Order wording

    @Test("O10: the short form of every order type", arguments: [
        (OrderMenuEntryId.limit, "LMT 184.30 DAY"), (.market, "MKT DAY"), (.marketToLimit, "MTL DAY"), (.midPrice, "MID DAY"),
        (.stop, "STP 190.00 DAY"), (.stopLimit, "STP LMT 190.00 LMT 184.30 DAY"), (.trailingStop, "TRAIL 2.00 DAY"),
        (.trailingStopLimit, "TRAIL LMT 2.00 OFFSET 0.10 DAY"), (.trailingMarketIfTouched, "TRAIL MIT 2.00 DAY"),
        (.marketIfTouched, "MIT 180.00 DAY"), (.limitIfTouched, "LIT 180.00 LMT 184.30 DAY"), (.marketOnOpen, "MOO"),
        (.limitOnOpen, "LOO 184.30"), (.marketOnClose, "MOC"), (.limitOnClose, "LOC 184.30"), (.relative, "REL +0.02 DAY"),
        (.snapToMidpoint, "SNAP MID \u{2212}0.02 DAY"), (.snapToMarket, "SNAP MKT \u{2212}0.02 DAY")
    ])
    func shortForm(type: OrderMenuEntryId, codes: String) throws {
        #expect(words(try draft(type), .short) == "Buy 100 NVDA \(codes)")
        #expect(words(try draft(type), .short, .simplifiedChinese) == "\u{4E70}\u{5165} 100 NVDA \(codes)")
    }

    @Test("O10: no order type is missing from the short form")
    func everyTypeHasAShortForm() {
        #expect(OrderMenuEntryId.allCases.count == 18)
    }

    @Test("O10: the short form says everything that was set")
    func shortFormSaysAll() throws {
        let full = try draft(.limit, side: .sell) {
            $0.tif = .gtd
            $0.goodTillDate = "Fri, Dec 18"
            $0.tradingHours = .extended
            $0.goodAfterTime = "3:45 PM"
            $0.displaySize = 20
            $0.conditions = [OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 615)]
        }
        #expect(words(full, .short) == "Sell 100 NVDA LMT 184.30 GTD Fri, Dec 18 EXT GAT 3:45 PM DISPLAY 20 IF SPY > 615.00")
        let adaptive = try draft(.limit) {
            $0.algoStrategy = "Adaptive"
            $0.adaptivePriority = .urgent
            $0.cancelCondition = OrderConditionSpec(kind: .price, operator: .below, symbol: "SPY", threshold: 600)
        }
        #expect(words(adaptive, .short) == "Buy 100 NVDA LMT 184.30 DAY ADAPTIVE URGENT CANCEL IF SPY < 600.00")
        let capped = try draft(.relative) { $0.priceCap = 185 }
        #expect(words(capped, .short) == "Buy 100 NVDA REL +0.02 CAP 185.00 DAY")
        let option = OrderDraft(contract: try Fixture.call(), side: .sell, orderType: "LMT", quantity: 2, limitPrice: 5.05)
        #expect(words(option, .short) == "Sell 2 NVDA Dec 11 185 C LMT 5.05 DAY")
        #expect(words(option, .short, .simplifiedChinese) == "\u{5356}\u{51FA} 2 NVDA 12\u{6708}11\u{65E5} 185 \u{770B}\u{6DA8} LMT 5.05 DAY")
    }

    @Test("O10: the long sentence names the time an order waits for and the part that shows, in both languages")
    func longSentence() throws {
        let draft = try draft(.limit) {
            $0.goodAfterTime = "3:45 PM"
            $0.displaySize = 20
        }
        #expect(words(draft, .long) == "Buy 100 NVDA, limit 184.30, day order, regular hours (until 4:00 PM ET), not before 3:45 PM ET, showing only 20")
        #expect(words(draft, .long, .simplifiedChinese).hasSuffix(
            "\u{FF0C}\u{7F8E}\u{4E1C} 3:45 PM \u{8D77}\u{751F}\u{6548}\u{FF0C}\u{4EC5}\u{663E}\u{793A} 20"
        ))
    }

    @Test("O10: order window and review write the wording that Settings names, and say that a time is over")
    func wordingInTheReview() throws {
        for (wording, start) in [(OrderWordingChoice.long, "Buy 100 NVDA, limit 184.30"), (.short, "Buy 100 NVDA LMT 184.30 DAY GAT 10:00 AM")] {
            var environment = try Fixture.environment(settings: KeelSettings(orderWording: wording))
            let draft = try draft(.limit) { $0.goodAfterTime = "10:00 AM" }
            let ticket = OrderTicketViewModel(draft: draft, environment: environment)
            #expect(ticket.footer.sentence.hasPrefix(start))
            let note = "10:00 AM ET has passed today: IBKR works this order at once."
            #expect(ticket.footer.notices.contains { $0.text == note })
            let review = OrderReviewViewModel.order(in: ticket)
            #expect(review.sentence.hasPrefix(start) && review.arming.warnings.contains { $0.text == note && $0.mustTick })

            environment.localizer = Localizer(language: .simplifiedChinese)
            let chinese = OrderReviewViewModel.order(in: OrderTicketViewModel(draft: draft, environment: environment))
            #expect(chinese.arming.warnings.contains { $0.text == "\u{4ECA}\u{5929}\u{7F8E}\u{4E1C} 10:00 AM \u{5DF2}\u{8FC7}\u{FF1A}\u{6B64}\u{8BA2}\u{5355}\u{53D1}\u{9001}\u{540E}\u{7ACB}\u{5373}\u{751F}\u{6548}\u{3002}" })
        }
    }

    @Test("P16: the review of adding to a short option counts the short one, in both languages")
    func addsToShort() throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let environment = try Fixture.environment(Fixture.call(), quote: Fixture.optionQuote(), held: -2, language: language)
            let draft = OrderDraft(contract: try Fixture.call(), side: .sell, orderType: "LMT", quantity: 1, limitPrice: 5.05)
            let review = OrderReviewViewModel.order(in: OrderTicketViewModel(draft: draft, environment: environment))
            let text = try #require(review.arming.warnings.first { $0.id == "short" }?.text)
            #expect(text == (language == .english
                ? "You are short 2 NVDA Dec 11 185 Call already: this adds to it, and IBKR may assign you."
                : "\u{4F60}\u{5DF2}\u{6709} 2 \u{5F20} NVDA 12\u{6708}11\u{65E5} 185 \u{770B}\u{6DA8} \u{7A7A}\u{5934}\u{FF1A}\u{8FD9}\u{4F1A}\u{589E}\u{52A0}\u{7A7A}\u{5934}\u{FF0C}\u{4F60}\u{53EF}\u{80FD}\u{88AB}\u{6307}\u{6D3E}\u{3002}"))
        }
    }

    // MARK: Price steps

    @Test("O9: a price between two steps keeps the order window from the review, with the reason at its field")
    func offStepTicket() throws {
        let environment = try Fixture.environment()
        let ticket = OrderTicketViewModel(draft: try draft(.limit) { $0.limitPrice = 184.005 }, environment: environment)
        #expect(ticket.error(for: .limitPrice) == "The price step is 0.01: enter 184.00 or 184.01.")
        #expect(ticket.footer.reviewDisabledReason?.contains("The price step is 0.01") == true)

        var chinese = environment
        chinese.localizer = Localizer(language: .simplifiedChinese)
        let error = OrderTicketViewModel(draft: ticket.draft, environment: chinese).error(for: .limitPrice)
        #expect(error == "\u{6700}\u{5C0F}\u{53D8}\u{52A8}\u{4EF7}\u{4F4D}\u{4E3A} 0.01\u{FF1A}\u{8BF7}\u{8F93}\u{5165} 184.00 \u{6216} 184.01\u{3002}")
    }

    // MARK: Commission

    @Test("O20: the footer of an option order names the commission that IB's preview brings")
    func commission() throws {
        let environment = try Fixture.environment(Fixture.call(), quote: Fixture.optionQuote())
        let draft = OrderDraft(contract: try Fixture.call(), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 5.05)
        let ticket = OrderTicketViewModel(draft: draft, environment: environment)
        #expect(ticket.footer.cells.first { $0.id == "commission" }?.value == "Est. $1.00 \u{2013} $1.10")
    }

    // MARK: Options

    /// A chain in which some contracts have no quote.
    private func environment(
        without missing: Set<Double>, held: Int = 0, options: [Position] = [], language: SupportedLanguage = .english
    ) throws -> OptionChainEnvironment {
        let full = OptionsFixture.chain()
        let rows = full.chain.rows.map { row in
            guard missing.contains(row.strike) else { return row }
            return OptionChainRow(
                strike: row.strike, call: OptionChainQuote(bid: nil, ask: nil, impliedVolatility: 0.488), put: row.put,
                spot: 184.12, expectedMove: 12.33
            )
        }
        let chain = OptionChainSnapshot(
            chain: OptionChain(
                symbol: "NVDA", expiryId: "20261211", expiryLabel: "Dec 11", dte: 7, spot: 184.12, impliedVolatility: 0.488,
                ivRank: 62, expectedMove: 12.33, strikeStep: 5, rows: rows
            ),
            historicalVolatility: 0.421
        )
        return try OptionsFixture.environment(held: held, options: options, chains: ["20261211": chain], language: language)
    }

    @Test("money-1: a leg without a quote leaves the combination without a price, and Review says which leg it is")
    func unquotedLeg() throws {
        var builder = StrategyBuilderViewModel(environment: try environment(without: [195]), expiryId: "20261211")
        _ = builder.apply(.bullCallSpread)
        #expect(builder.legRows.count == 2)
        #expect(builder.netPrice == nil && builder.reviewSubject == nil)
        #expect(builder.reviewDisabledReason == "No quote for Dec 11 195 Call.")
        #expect(builder.figures.allSatisfy { !$0.value.contains("$") }, "\(builder.figures.map(\.value))")

        // With a quote for every leg everything is there.
        builder.receive(try environment(without: []), expiryId: "20261211")
        #expect(builder.netPrice != nil && builder.reviewSubject != nil)
    }

    @Test("money-1: a price that is typed does not replace the quote that is missing")
    func typedNetWithoutQuote() throws {
        var builder = StrategyBuilderViewModel(environment: try environment(without: [195]), expiryId: "20261211")
        _ = builder.apply(.bullCallSpread)
        builder.typeNet("2.60")
        builder.commitNet()
        #expect(builder.reviewSubject == nil && builder.reviewDisabledReason?.hasPrefix("No quote for") == true)
    }

    @Test("money-1: the chain shows a dash for a price that is not there")
    func dashInTheChain() throws {
        let model = OptionChainViewModel(environment: try environment(without: [195]))
        let row = try #require(model.rows(width: 2_000).compactMap { row -> OptionStrikeRow? in
            if case .strike(let strike) = row, strike.id == 195 { strike } else { nil }
        }.first)
        for column in [OptionChainColumn.bid, .ask] {
            #expect(row.calls.first { $0.id == column }?.text == KeelFormat.emDash)
        }
    }

    private func sellsOneCall(_ environment: OptionChainEnvironment) throws -> StrategyBuilderViewModel {
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: "20261211")
        builder.add(.option(right: .call, strike: 195, quantity: -1, expiryId: "20261211", symbol: "NVDA"), quantity: -1)
        #expect(builder.legRows.contains { $0.sideTitle == "Sell" })
        return builder
    }

    private func isNaked(_ builder: StrategyBuilderViewModel) -> Bool {
        let warned = builder.warnings.contains { $0.hasPrefix("Naked short call") }
        let loss = builder.figures.first { $0.id == .largestLoss }?.value
        #expect(warned == (loss == "Unlimited"), "\(loss ?? "")")
        return warned
    }

    @Test("T17: a sold call is covered by the shares that are free, and by no others")
    func soldCall() throws {
        #expect(!isNaked(try sellsOneCall(try environment(without: [], held: 600))))
        #expect(isNaked(try sellsOneCall(try environment(without: []))))
        #expect(isNaked(try sellsOneCall(try environment(without: [], held: 50))))
        let promised = try Position(contract: OptionsFixture.option(190), quantity: -6, averagePrice: 3)
        #expect(isNaked(try sellsOneCall(try environment(without: [], held: 600, options: [promised]))))
        let half = try Position(contract: OptionsFixture.option(190), quantity: -5, averagePrice: 3)
        #expect(!isNaked(try sellsOneCall(try environment(without: [], held: 600, options: [half]))))
    }

    @Test("money-10: at any time of the last day an option bought at the middle begins at zero", arguments: [(9, 35), (13, 52), (15, 40)])
    func lastDay(hour: Int, minute: Int) throws {
        let now = TradingFixture.eastern(2026, 12, 4, hour, minute)
        let years = Double(960 - hour * 60 - minute) / 1_440 / 365
        let mid = BlackScholes.evaluate(spot: 184.12, strike: 185, timeToExpiryYears: years, volatility: 0.488, right: .call).price
        let row = OptionChainRow(
            strike: 185, call: OptionChainQuote(bid: mid - 0.005, ask: mid + 0.005, impliedVolatility: 0.488),
            put: OptionChainQuote(bid: 1, ask: 1.1), spot: 184.12, expectedMove: 3.1
        )
        let chain = OptionChainSnapshot(
            chain: OptionChain(
                symbol: "NVDA", expiryId: "20261204", expiryLabel: "Dec 4", dte: 0, spot: 184.12, impliedVolatility: 0.488,
                ivRank: 62, expectedMove: 3.1, strikeStep: 5, rows: [row]
            ),
            historicalVolatility: 0.4
        )
        var environment = try OptionsFixture.environment(chains: ["20261204": chain])
        environment.now = now
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: "20261204")
        builder.add(.option(right: .call, strike: 185, quantity: 1, expiryId: "20261204", symbol: "NVDA"), quantity: 1)
        let box = ChartBox(width: 400, height: 200)
        let spotX = try #require(builder.payoff(in: box)).spotX
        builder.point(atX: spotX, in: box)
        let here = try #require(builder.payoff(in: box)?.pointer?.today)
        #expect(abs(here) < 2, "\(here)")
    }

    @Test("A79: the chip of an expiry leaves the year out until it is a year away")
    func expiryWithoutYear() {
        let english = TradingPhrases(localizer: .english, now: Fixture.now)
        #expect(english.expiryDay(TradeDate(year: 2027, month: 1, day: 15), daysLeft: 42) == "Jan 15")
        #expect(english.expiryDay(TradeDate(year: 2028, month: 1, day: 21), daysLeft: 413) == "Jan 21 2028")
        let chinese = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now)
        #expect(!chinese.expiryDay(TradeDate(year: 2027, month: 1, day: 15), daysLeft: 42).contains("2027"))
    }

    @Test("A79: a whole account number in the facts of a notification comes out masked, in both languages")
    func maskedFacts() {
        for language in SupportedLanguage.allCases {
            let engine = EngineText(localizer: Localizer(language: language), now: Fixture.now)
            let value = engine.fact(NotificationFact(label: "Account", value: "DU0000000 \u{00B7} Paper")).value
            #expect(value.hasPrefix("DU\u{2022}\u{2022}\u{2022}0000") && !value.contains("DU0000000"), "\(value)")
        }
    }

    @Test("A79: the time of a lost connection always has its seconds, so that the line over the pages keeps its width")
    func lostTime() {
        #expect(PhraseBook.easternClockLabel(for: TestClock.canonicalNow) == "1:52:00 PM")
        #expect(PhraseBook.easternClockLabel(for: TestClock.canonicalNow.addingTimeInterval(7)) == "1:52:07 PM")
    }
}
