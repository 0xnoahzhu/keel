import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport

/// What stands still says so in the chain, in the strategy and in its review (`PLAN.md` A98).
@Suite("A98: a strategy, its review and the chain say which prices stand")
struct StandingPricesTests {
    private static let expiry = "20261211"
    /// Four minutes before the now of the fixture.
    private static let since = TradingFixture.now.addingTimeInterval(-240)

    private func environment(standing: [Double] = [], delayed: [Double] = [], reason: QuoteStanding.Reason = .noLine) throws -> OptionChainEnvironment {
        let snapshot = OptionsFixture.chain()
        func leg(_ quote: OptionChainQuote, _ strike: Double) -> OptionChainQuote {
            quote.standing(since: standing.contains(strike) ? Self.since : nil, because: reason).delayed(delayed.contains(strike))
        }
        let chain = snapshot.chain
        let rows = chain.rows.map { row in
            OptionChainRow(
                strike: row.strike, call: leg(row.call, row.strike), put: leg(row.put, row.strike), spot: chain.spot,
                expectedMove: chain.expectedMove, isAdjustedNonStandard: row.isAdjustedNonStandard
            )
        }
        return try OptionsFixture.environment(chains: [Self.expiry: OptionChainSnapshot(
            chain: OptionChain(
                symbol: chain.symbol, expiryId: chain.expiryId, expiryLabel: chain.expiryLabel, dte: chain.dte, spot: chain.spot,
                impliedVolatility: chain.impliedVolatility, ivRank: chain.ivRank, expectedMove: chain.expectedMove,
                strikeStep: chain.strikeStep, rows: rows
            ),
            historicalVolatility: snapshot.historicalVolatility
        )])
    }

    private func spread(_ environment: OptionChainEnvironment) -> StrategyBuilderViewModel {
        StrategyBuilderViewModel(environment: environment, expiryId: Self.expiry, draft: StrategyDraft(legs: [
            .option(right: .call, strike: 185, quantity: 1, expiryId: Self.expiry, symbol: "NVDA"),
            .option(right: .call, strike: 195, quantity: -1, expiryId: Self.expiry, symbol: "NVDA")
        ]))
    }

    @Test("REH-V2: a leg that stands says so at the leg, at the net price and at the figures, and Review waits for its next price")
    func aLegStands() throws {
        var builder = spread(try environment(standing: [195]))
        let time = KeelFormat.timeOfDay(minute: EasternWallTime(date: Self.since).minuteOfDay)
        #expect(builder.legRows.map { $0.standingHelp != nil } == [false, true])
        #expect(builder.legRows.last?.standingHelp?.contains(time) == true)
        #expect(builder.net.mark == "Frozen since \(time) ET")
        #expect(!builder.figures.contains { !$0.isStanding })
        #expect(builder.reviewSubject == nil)
        #expect(builder.reviewDisabledReason == Localizer.english.string("standing.legs"))

        builder.receive(try environment(), expiryId: Self.expiry)
        #expect(builder.net.mark == nil && !builder.figures.contains { $0.isStanding })
        #expect(builder.reviewSubject != nil && builder.reviewDisabledReason == nil)
    }

    @Test("A price that the user typed is his own: Review takes it, and the mark stays")
    func typedPrice() throws {
        var builder = spread(try environment(standing: [195]))
        builder.typeNet("3.10")
        #expect(builder.reviewSubject?.draft.limitPrice == 3.10)
        #expect(builder.net.mark != nil)
    }

    @Test("REH-V15: delayed legs bear the tag, at the leg, at the net price and in the head of the chain")
    func delayedLegs() throws {
        let environment = try environment(delayed: [185])
        let builder = spread(environment)
        #expect(builder.legRows.map(\.isDelayed) == [true, false])
        #expect(builder.net.mark == "Delayed")
        #expect(builder.reviewDisabledReason == nil)
        #expect(OptionChainViewModel(environment: environment).header.notices.map(\.text) == ["Delayed"])
    }

    @Test("REH-V13: without any price there is no line of the price, the chain opens at the last close, and the templates say why")
    func noPriceAtAll() throws {
        let known = try environment()
        let chain = try #require(known.chains[Self.expiry]?.chain)
        var environment = known
        environment.quote = nil
        environment.lastClose = 183
        environment.chains = [Self.expiry: OptionChainSnapshot(chain: OptionChain(
            symbol: "NVDA", expiryId: Self.expiry, expiryLabel: chain.expiryLabel, dte: chain.dte, spot: 0, impliedVolatility: 0,
            ivRank: 0, expectedMove: 0, strikeStep: chain.strikeStep, rows: chain.rows
        ), historicalVolatility: nil)]
        var model = OptionChainViewModel(environment: environment)
        model.chooseExpiry(Self.expiry)
        let shown = model.rows(width: 900)
        #expect(shown.spotIndex == nil)
        #expect(shown.openingIndex.flatMap { shown.strike(at: $0) } == 185)
        #expect(!shown.contains { if case .spot = $0 { true } else { false } })
        #expect(shown.count == chain.rows.count)
        #expect(Set(model.builder.templates.map(\.disabledReason)) == ["IBKR sends no price of NVDA, so Keel cannot choose the strikes."])
        environment.priceRefusal = "No subscription."
        #expect(Set(OptionChainViewModel(environment: environment).builder.templates.map(\.disabledReason)).isSubset(of: ["No subscription."]))
    }

    @Test("REH-V10: the market of a combination is that of its legs together, for a debit and for a credit")
    func combination() throws {
        let low = try Contract.option(underlying: "NVDA", expiry: Self.expiry, strike: 185, right: .call)
        let high = try Contract.option(underlying: "NVDA", expiry: Self.expiry, strike: 195, right: .call)
        func market(_ side: OrderSide, highQuote: Quote) -> ComboMarket {
            ComboMarket(legs: [
                .init(contract: low, side: side, ratio: 1, quote: Quote(symbol: "NVDA", bid: 5.00, ask: 5.20)),
                .init(contract: high, side: side == .buy ? .sell : .buy, ratio: 2, quote: highQuote)
            ])
        }
        let quote = Quote(symbol: "NVDA", bid: 1.00, ask: 1.10)
        for side in [OrderSide.buy, .sell] {
            let market = market(side, highQuote: quote)
            #expect(abs((market.bid ?? 0) - 2.80) < 1e-9 && abs((market.ask ?? 0) - 3.20) < 1e-9 && abs((market.mid ?? 0) - 3.00) < 1e-9)
            #expect(market.standing == nil && !market.isDelayed)
        }
        let old = QuoteStanding(since: Self.since, reason: .farm)
        #expect(market(.buy, highQuote: quote.standing(old)).standing == old)
        #expect(market(.buy, highQuote: Quote(symbol: "NVDA", bid: 1)).mid == nil, "Without an ask there is no market.")
    }

    @Test("The words: with the time, with the day when it is another one, and with a reason in both languages")
    func words() {
        let now = TradingFixture.now
        for language in SupportedLanguage.allCases {
            let localizer = Localizer(language: language)
            for reason in QuoteStanding.Reason.allCases {
                let text = localizer.standingHelp(QuoteStanding(since: Self.since, reason: reason), now: now)
                #expect(!text.contains("standing.") && !text.contains("%"), "\(text)")
                #expect(!localizer.standingHelp(QuoteStanding(since: nil, reason: reason), now: now).contains("standing."))
            }
        }
        let dayBefore = Localizer.english.standingMark(QuoteStanding(since: now.addingTimeInterval(-86_400), reason: .notYet), now: now)
        #expect(dayBefore.contains(", "), "\(dayBefore)")
    }

    @Test("The first words of a new line leave the price of before where it stands")
    func firstWords() {
        let before = Quote(symbol: "NVDA", last: 184, bid: 183.9, ask: 184.1)
        #expect(Quote(symbol: "NVDA", volume: 3).awaitingPrices(true).leavesPrice(of: before))
        #expect(!Quote(symbol: "NVDA", last: 185).awaitingPrices(true).leavesPrice(of: before))
        #expect(!Quote(symbol: "NVDA").leavesPrice(of: before), "IBKR says that there is no bid and no ask any more.")
        #expect(!Quote(symbol: "NVDA").awaitingPrices(true).leavesPrice(of: nil))
    }
}
