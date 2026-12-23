import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport

/// A32: prices on the contract's steps, what covers a sold call, and the time an option has left.
@Suite("KeelDomain A32: steps and sums")
struct StepsAndSumsTests {
    private static let now = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 52)

    private func nvda() throws -> Contract { try Contract.stock("NVDA") }
    private func put() throws -> Contract {
        try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
    }
    private func call(_ strike: Double, _ quantity: Int, _ price: Double?, dte: Double, expiry: String? = nil) -> StrategyLeg {
        .option(right: .call, strike: strike, quantity: quantity, price: price, dte: dte, expiryId: expiry)
    }

    // MARK: Prices

    @Test("O9: a price between two steps is refused with the two prices beside it")
    func offStep() throws {
        let stock = try nvda()
        #expect(OrderPriceGrid.offStepReason(184.005, contract: stock) == "The price step is 0.01: enter 184.00 or 184.01.")
        #expect(OrderPriceGrid.offStepReason(0.004, contract: stock) == "The price step is 0.01: enter at least 0.01.")
        #expect(OrderPriceGrid.offStepReason(8.89, contract: try put()) == "The price step is 0.05: enter 8.85 or 8.90.")
        for fitting in [0.01, 184.00, 184.29, 0.1 + 0.2, 999_999.99, 9_999_999_999, 9_999_999_998.97] {
            #expect(OrderPriceGrid.offStepReason(fitting, contract: stock) == nil, "\(fitting)")
        }
        #expect(OrderPriceGrid.offStepReason(2.93, contract: try put()) == nil)
        #expect(OrderPriceGrid.offStepReason(9.05, contract: try put()) == nil)
    }

    @Test("O9: a price of ten digits keeps its cents")
    func largePrices() throws {
        let stock = try nvda()
        for price in [9_999_999_999.0, 9_999_999_998.97, 1_234_567_890.12, 100_000_000_000] {
            #expect(OrderPriceGrid.snap(price, contract: stock) == price)
            #expect(OrderPriceGrid.snapUp(price, contract: stock) == price)
            #expect(OrderPriceGrid.snapDown(price, contract: stock) == price)
        }
        #expect(OrderPriceGrid.step(9_999_999_999, direction: 1, contract: stock) == 9_999_999_999.01)
        #expect(OrderPriceGrid.step(9_999_999_999, direction: -1, contract: stock) == 9_999_999_998.99)
        let typed = try OrderPriceGrid.parsePriceInput("9999999999", quote: nil, contract: stock).get()
        #expect(typed == ParsedPriceInput(value: 9_999_999_999))
    }

    @Test("O9: every price of an order is checked, whichever field it stands in")
    func everyField() throws {
        func problems(_ type: OrderMenuEntryId, _ set: (inout OrderDraft) -> Void) throws -> [String] {
            var draft = OrderDraft(
                contract: try nvda(), side: .buy, orderType: type.entry.apiOrderType, quantity: 10,
                limitPrice: 184, stopPrice: 190, triggerPrice: 180, trailing: .amount(2), limitOffset: 0.10, offsetValue: 0.01
            )
            set(&draft)
            let quote = Quote(symbol: "NVDA", last: 184, bid: 183.99, ask: 184.01)
            return TicketCalculator.levels(for: draft, quote: quote).fieldProblems.filter { $0.text.hasPrefix("The price step") }.map(\.field)
        }
        #expect(try problems(.limit) { $0.limitPrice = 184.005 } == ["limitPrice"])
        #expect(try problems(.stop) { $0.stopPrice = 190.005 } == ["stopPrice"])
        #expect(try problems(.marketIfTouched) { $0.triggerPrice = 180.005 } == ["triggerPrice"])
        #expect(try problems(.trailingStop) { $0.trailing = .amount(2.005) } == ["trailing"])
        #expect(try problems(.trailingStop) { $0.initialStop = 186.005 } == ["initialStop"])
        #expect(try problems(.trailingStop) { $0.trailing = .percent(1.333) } == [])
        #expect(try problems(.trailingStopLimit) { $0.limitOffset = 0.105 } == ["limitOffset"])
        #expect(try problems(.relative) { $0.offsetValue = 0.015 } == ["offset"])
        #expect(try problems(.midPrice) { $0.priceCap = 185.005 } == ["priceCap"])

        let account = try AccountFigures(
            accountId: "DU0000000", netLiquidation: 250_000, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0, excessLiquidity: 150_000,
            buyingPower: 400_000, initialMargin: 0, maintenanceMargin: 0, cash: 50_000, stockMarketValue: 0, optionMarketValue: 0,
            equityWithLoan: 250_000, availableFunds: 100_000, leverage: 1, dayTradesRemaining: 3
        )
        let bracket = OrderDraft(
            contract: try nvda(), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184,
            hasBracket: true, bracketStopPrice: 180.005, bracketTargetPrice: 190.005
        )
        let metrics = TicketCalculator.evaluate(bracket, quote: nil, account: account, position: nil, now: Self.now)
        #expect(metrics.fieldProblems.map { $0.field } == ["bracketStop", "bracketTarget"] && !metrics.isValid)
    }

    @Test("P15: a draft that Keel fills in takes the steps of its contract")
    func proposals() throws {
        let draft = OrderDraft(contract: try put(), side: .sell, orderType: "LMT", quantity: 1, limitPrice: 8.89, stopPrice: 9.04)
        #expect(draft.onPriceSteps().limitPrice == 8.90 && draft.onPriceSteps().stopPrice == 9.05)
    }

    // MARK: Sentences

    @Test("O10: a time that is over is named, and only then")
    func goodAfterIsOver() {
        #expect(OrderDescriber.isOver(goodAfterTime: "10:00 AM", at: Self.now))
        #expect(OrderDescriber.isOver(goodAfterTime: "1:52 PM", at: Self.now))
        #expect(!OrderDescriber.isOver(goodAfterTime: "3:45 PM", at: Self.now))
        // At nine in the evening the trade date is the next day's: its morning is still to come.
        let evening = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 21, minute: 0)
        #expect(!OrderDescriber.isOver(goodAfterTime: "10:00 AM", at: evening))
        #expect(OrderDescriber.isOver(goodAfterTime: "8:30 PM", at: evening))
    }

    @Test("O10: the sentence of the domain names the time and the part that shows")
    func domainSentence() throws {
        let draft = OrderDraft(
            contract: try nvda(), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184, goodAfterTime: "3:45 PM", displaySize: 20
        )
        let sentence = OrderDescriber.sentence(draft, context: OrderDescriptionContext(now: Self.now))
        #expect(sentence.hasSuffix(", not before 3:45 PM ET, showing only 20"))
    }

    @Test("P16: selling more of a short position says how many are sold short already")
    func addsToShort() throws {
        func warning(_ contract: Contract, held: Int) throws -> String? {
            let draft = OrderDraft(contract: contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 9)
            let position = held == 0 ? nil : try Position(contract: contract, quantity: Decimal(held), averagePrice: 9)
            return OrderDescriber.warnings(draft, quoteAtReview: nil, position: position).first { $0.id == "short" }?.text
        }
        #expect(try warning(put(), held: -2) == "You are short 2 TSLA Dec 18 340 Put already: this adds to it, and IBKR may assign you.")
        #expect(try warning(nvda(), held: -200) == "You are short 200 NVDA already: this adds to the short position.")
        #expect(try warning(put(), held: 0) == "You hold no TSLA Dec 18 340 Put: this opens a short option position, and IBKR may assign you.")
    }

    // MARK: Commission

    @Test("O20: one commission for the contracts of an option order, all legs together")
    func commission() {
        #expect(TicketCalculator.optionCommission(contracts: 1) == (1.00, 1.10))
        #expect(TicketCalculator.optionCommission(contracts: 4) == (2.60, 4.40))
        #expect(TicketCalculator.optionCommission(contracts: 0) == (0, 0))
    }

    // MARK: Options

    @Test("money-1: a quote without bid or ask has no price; a bid of 0.00 is one")
    func missingQuotes() {
        let none = OptionChainQuote(bid: nil, ask: nil)
        #expect(none.bid == nil && none.ask == nil && none.mid == nil)
        let noQuote = OptionChainQuote(bid: -1, ask: -1)
        #expect(noQuote.bid == nil && noQuote.ask == nil && noQuote.mid == nil)
        let onlyBid = OptionChainQuote(bid: 1.20, ask: nil)
        #expect(onlyBid.bid == 1.20 && onlyBid.ask == nil && onlyBid.mid == nil)
        let worthless = OptionChainQuote(bid: 0, ask: 0.05)
        #expect(worthless.bid == 0 && worthless.ask == 0.05 && worthless.mid != nil)
    }

    @Test("money-2: a long call that expires first does not cover the sold one")
    func coverOutlives() {
        let bought = call(100, 1, 1.44, dte: 5, expiry: "20261209"), sold = call(100, -1, 4.45, dte: 45, expiry: "20270118")
        let naked = StrategyCalculator.evaluate(legs: [bought, sold], spot: 100, iv: 0.30, dte: 5)
        #expect(naked.unlimitedLoss && naked.warnings.contains { $0.hasPrefix("Naked short call") })
        #expect(naked.buyingPower >= 2_000)
        #expect(StrategyCalculator.sharesNeededToCover([bought, sold], dte: 5) == 100)

        // The other way round it is a calendar: the long call lives on.
        let calendar = [call(100, -1, 1.44, dte: 5, expiry: "20261209"), call(100, 1, 4.45, dte: 45, expiry: "20270118")]
        let covered = StrategyCalculator.evaluate(legs: calendar, spot: 100, iv: 0.30, dte: 5)
        #expect(!covered.unlimitedLoss && !covered.warnings.contains { $0.hasPrefix("Naked short call") })
        #expect(StrategyCalculator.sharesNeededToCover(calendar, dte: 5) == 0)
    }

    @Test("T17: shares that already stand behind a sold call cover no second one")
    func freeShares() throws {
        let stock = try Position(contract: try nvda(), quantity: 600, averagePrice: 176)
        let sold = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 195, right: .call)
        let short = try Position(contract: sold, quantity: -4, averagePrice: 2)
        #expect(StrategyCalculator.freeShares(of: "NVDA", positions: [stock]) == 600)
        #expect(StrategyCalculator.freeShares(of: "NVDA", positions: [stock, short]) == 200)
        let working = try Order(
            orderId: 9, accountId: "DU0000000", contract: sold, side: .sell, orderType: "LMT", totalQuantity: 1, limitPrice: 3
        )
        #expect(StrategyCalculator.freeShares(of: "NVDA", positions: [stock, short], workingOrders: [working]) == 100)
        #expect(StrategyCalculator.freeShares(of: "AAPL", positions: [stock]) == 0)
    }

    @Test("T23: the curve touches the strikes, so its lowest point is the largest loss")
    func curveMeetsTheStrikes() throws {
        let straddle: [StrategyLeg] = [
            .option(right: .call, strike: 185, quantity: 1, price: 4.90, dte: 7),
            .option(right: .put, strike: 185, quantity: 1, price: 4.96, dte: 7)
        ]
        let summary = StrategyCalculator.evaluate(legs: straddle, spot: 184.35, iv: 0.48, dte: 7)
        let curve = StrategyCalculator.payoff(legs: straddle, spot: 184.35, iv: 0.48, dte: 7)
        let lowest = try #require(curve.map(\.atExpiry).min())
        let loss = try #require(summary.maxLoss)
        #expect(abs(lowest + 986) < 0.01 && abs(abs(loss) - 986) < 0.01)
        #expect(curve.count == 80 && zip(curve, curve.dropFirst()).allSatisfy { $0.price < $1.price })
    }

    @Test("money-10: an option bought at the middle is worth what was paid, at every minute of its last day", arguments: [575, 832, 955])
    func lastDay(minute: Int) throws {
        let years = Double(960 - minute) / 1_440 / 365
        let price = BlackScholes.evaluate(spot: 680, strike: 680, timeToExpiryYears: years, volatility: 0.20, right: .call).price
        let leg = StrategyLeg.option(right: .call, strike: 680, quantity: 1, price: price, impliedVolatility: 0.20, dte: 0, expiryId: "20261204")
        let curve = StrategyCalculator.payoff(
            legs: [leg], spot: 680, iv: 0.20, dte: 0, currentMinuteET: minute, lowPrice: 660, highPrice: 700, sampleCount: 41
        )
        let here = try #require(curve.first { abs($0.price - 680) < 1e-9 }?.today)
        #expect(abs(here) < 1, "\(here)")
    }

    @Test("money-10: a half day ends at one o'clock")
    func halfDay() throws {
        let years = Double(780 - 720) / 1_440 / 365
        let price = BlackScholes.evaluate(spot: 680, strike: 680, timeToExpiryYears: years, volatility: 0.20, right: .call).price
        let leg = StrategyLeg.option(right: .call, strike: 680, quantity: 1, price: price, impliedVolatility: 0.20, dte: 0, expiryId: "20261224")
        let curve = StrategyCalculator.payoff(
            legs: [leg], spot: 680, iv: 0.20, dte: 0, currentMinuteET: 720, lowPrice: 660, highPrice: 700, sampleCount: 41
        )
        #expect(abs(try #require(curve.first { abs($0.price - 680) < 1e-9 }?.today)) < 1)
    }

    @Test("P12: the level of an order counts in the scale of a small chart, not in its line")
    func levelIsNoTrade() throws {
        let line = ChartGeometry.spark(values: [184, 185, 184.5], width: 200, height: 60, baseline: 184, level: 172)
        #expect(line.points.count == 3)
        let level = try #require(line.levelY)
        #expect(level > line.lastY && level <= 60)
        #expect(ChartGeometry.spark(values: [184, 185], width: 200, height: 60).levelY == nil)
    }
}
