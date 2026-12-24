import Foundation
import Testing
@testable import KeelDomain

/// A109: what an order says when a part of it, or all of it, ends what is held.
@Suite("A109: legs that end what is held")
struct HeldLegsTests {
    private static let spot = 184.0

    private static func leg(_ quantity: Int, _ strike: Double, _ right: OptionRight = .call, _ price: Double, days: Double = 20, held: Bool = false) -> StrategyLeg {
        StrategyLeg(
            kind: .option, symbol: "NVDA", right: right, strike: strike, expiryId: days == 20 ? "20270115" : "20270219", dte: days, quantity: quantity,
            price: price, impliedVolatility: 0.4, isHeld: held
        )
    }

    /// A call.
    private static func leg(_ quantity: Int, _ strike: Double, _ price: Double, days: Double = 20, held: Bool = false) -> StrategyLeg {
        leg(quantity, strike, .call, price, days: days, held: held)
    }

    private static func shares(_ quantity: Int, held: Bool = false) -> StrategyLeg { .stock(quantity: quantity, price: spot, isHeld: held, symbol: "NVDA") }

    private static func evaluate(_ legs: [StrategyLeg]) -> StrategySummary {
        StrategyCalculator.evaluate(legs: legs, spot: spot, iv: 0.4, dte: 20.0, currentMinuteET: 600)
    }

    private static func curve(_ legs: [StrategyLeg]) -> [Double] {
        StrategyCalculator.payoff(legs: legs, spot: spot, iv: 0.4, dte: 20, currentMinuteET: 600).flatMap { [$0.atExpiry, $0.today ?? 0] }
    }

    /// Each is what is held and the order that ends all of it.
    static let whole: [(String, [StrategyLeg])] = [
        ("a long call sold", [leg(5, 185, 5, held: true), leg(-5, 185, 5)]),
        ("a short call bought back", [leg(-5, 185, 5, held: true), leg(5, 185, 5)]),
        ("a short put bought back", [leg(-2, 180, .put, 4, held: true), leg(2, 180, .put, 4)]),
        ("a call spread", [leg(5, 185, 5, held: true), leg(-5, 190, 3, held: true), leg(-5, 185, 5), leg(5, 190, 3)]),
        ("a put spread sold for a credit", [leg(-3, 185, .put, 6, held: true), leg(3, 180, .put, 4, held: true), leg(3, 185, .put, 6), leg(-3, 180, .put, 4)]),
        ("a covered call with its shares", [shares(100, held: true), leg(-1, 190, 3, held: true), shares(-100), leg(1, 190, 3)]),
        ("short shares with their call", [shares(-100, held: true), leg(1, 190, 3, held: true), shares(100), leg(-1, 190, 3)])
    ]

    @Test("An order that ends all that is held leaves nothing: no gain and no loss, a flat curve, no buying power, no warning", arguments: whole)
    func nothingIsLeft(_ what: String, _ legs: [StrategyLeg]) {
        let summary = Self.evaluate(legs)
        #expect(legs.onlyCloseWhatIsHeld)
        #expect(!summary.unlimitedLoss && !summary.unlimitedProfit && summary.maxProfit == 0 && summary.maxLoss == 0, "\(what)")
        #expect(summary.buyingPower == 0 && summary.warnings.isEmpty && summary.breakevens.isEmpty, "\(what): \(summary.warnings)")
        #expect(abs(summary.delta) < 0.001 && abs(summary.theta) < 0.01 && abs(summary.vega) < 0.01)
        #expect(Self.curve(legs).allSatisfy { abs($0) < 0.01 })
        #expect(StrategyCalculator.sharesNeededToCover(legs, dte: 20) == 0)
    }

    @Test("One contract more than is held opens something: the rest is judged as what it is")
    func moreThanIsHeld() {
        let bought = [Self.leg(-3, 185, 5, held: true), Self.leg(5, 185, 5)]
        #expect(!bought.onlyCloseWhatIsHeld && bought.quantityClosed(by: bought[1]) == 3)
        let long = Self.evaluate(bought)
        // Two new calls at 5.00: that is what they cost and what they can lose.
        #expect(long.unlimitedProfit && long.maxLoss == -1_000 && long.buyingPower == 1_000)
        let sold = [Self.leg(3, 185, 5, held: true), Self.leg(-5, 185, 5)]
        let short = Self.evaluate(sold)
        #expect(short.unlimitedLoss && short.warnings.contains(StrategySummary.unlimitedLossWarning))
        #expect(StrategyCalculator.sharesNeededToCover(sold, dte: 20) == 200)
    }

    @Test("Bought back beside a new leg: the new one alone has a gain and a loss, also when it lives longer", arguments: [20.0, 55.0])
    func besideNewLegs(_ days: Double) {
        // The short 180 put is rolled down: a new 170 put is sold at 2.00.
        let roll = [Self.leg(-2, 180, .put, 4, held: true), Self.leg(2, 180, .put, 4), Self.leg(-2, 170, .put, 2, days: days)]
        let rolled = Self.evaluate(roll), alone = Self.evaluate([Self.leg(-2, 170, .put, 2, days: days)])
        #expect(!roll.onlyCloseWhatIsHeld)
        #expect(rolled.maxProfit == alone.maxProfit && rolled.maxLoss == alone.maxLoss && rolled.breakevens == alone.breakevens)
        #expect(rolled.probabilityOfProfit == alone.probabilityOfProfit && rolled.maxProfit == 400, "\(rolled)")
        #expect(rolled.buyingPower == alone.buyingPower)
        // What is paid is that of the whole order.
        #expect(rolled.net == 400 && alone.net == -400)
        // A call bought back beside a new one that is sold leaves the new one naked: what is bought back covers nothing else.
        let calls = Self.evaluate([Self.leg(-2, 185, 5, held: true), Self.leg(2, 185, 5), Self.leg(-2, 195, 2, days: days)])
        #expect(calls.unlimitedLoss && calls.warnings.contains(StrategySummary.unlimitedLossWarning))
    }

    @Test("Shares that are sold with the option carry nothing: a put bought for them costs what it costs")
    func sharesThatGo() {
        let summary = Self.evaluate([Self.shares(100, held: true), Self.shares(-100), Self.leg(1, 180, .put, 4)])
        #expect(summary.maxLoss == -400 && summary.buyingPower == 400)
        // A hundred stay under a call sold: 200 held, 100 of them sold.
        let covered = Self.evaluate([Self.shares(200, held: true), Self.shares(-100), Self.leg(-1, 190, 3)])
        #expect(!covered.unlimitedLoss && !covered.warnings.contains(StrategySummary.unlimitedLossWarning))
    }

    // MARK: - Names

    private static func contract(_ strike: Double, _ right: OptionRight = .call) throws -> Contract {
        try Contract.option(underlying: "NVDA", expiry: "20270115", strike: strike, right: right)
    }

    private static func order(_ quantity: Int, filled: Int = 0, status: IBOrderStatus = .submitted, _ legs: [(Double, OrderSide)]) throws -> Order {
        try Order(
            id: "1", orderId: 1, contract: Contract.stock("NVDA"),
            comboLegs: legs.map { try ComboOrderLeg(conId: 0, ratio: 1, side: $0.1, contract: contract($0.0)) },
            side: .sell, orderType: "LMT", totalQuantity: Decimal(quantity), filledQuantity: Decimal(filled), limitPrice: 1.5, status: status
        )
    }

    private static func positions(_ held: [(Double, Int)]) throws -> [Position] {
        try held.map { try Position(contract: contract($0.0), quantity: Decimal($0.1), averagePrice: 3) }
    }

    @Test("The row of an order that ends a held spread names that spread; more than is held, or nothing held, is an opening order")
    func names() throws {
        let order = try Self.order(5, [(185, .sell), (190, .buy)])
        #expect(try order.strategyName(beside: Self.positions([(185, 5), (190, -5)])) == "Bull call spread to close")
        #expect(try order.strategyName(beside: Self.positions([(185, 4), (190, -5)])) == nil)
        #expect(try order.strategyName(beside: Self.positions([(185, 5)])) == nil)
        #expect(order.strategyName(beside: []) == nil)
        // What has filled is out of the position already.
        #expect(try Self.order(5, filled: 3, [(185, .sell), (190, .buy)]).strategyName(beside: Self.positions([(185, 2), (190, -2)])) == "Bull call spread to close")
        #expect(try Self.order(5, status: .cancelled, [(185, .sell), (190, .buy)]).strategyName(beside: Self.positions([(185, 5), (190, -5)])) == "Bull call spread to close")
        // The legs of a bull call spread that end a held bear call spread, which has no name of its own.
        let reverse = try Self.order(5, [(185, .buy), (190, .sell)])
        #expect(reverse.strategyName == "Bull call spread")
        #expect(try reverse.strategyName(beside: Self.positions([(185, -5), (190, 5)])) == "combination to close")
        #expect(ClosingStrategyName.strategy(in: "combination to close") == "" && ClosingStrategyName.strategy(in: "Iron condor") == nil)
    }

    // MARK: - What Stands Behind a Sold Call

    private static func trade(_ quantity: Int, _ strike: Double?) -> StrategyLeg {
        guard let strike else { return .stock(quantity: quantity, price: nil, symbol: "NVDA") }
        return .option(right: .call, strike: strike, quantity: quantity, expiryId: "20270115", symbol: "NVDA")
    }

    @Test("Sold calls that lose the long call or the shares behind them are counted, and those that are bought back with it are not")
    func soldCalls() throws {
        let shares = try Position(contract: Contract.stock("NVDA"), quantity: 200, averagePrice: 100)
        let held = try Self.positions([(185, 5), (190, -5)]) + [shares]
        let cover = try #require(SoldCallCover(of: "NVDA", positions: held, beside: [Self.contract(185)]))
        #expect(cover.callsLeftNaked(after: [Self.trade(-5, 185)]) == 3, "Two of them have the shares.")
        #expect(cover.callsLeftNaked(after: [Self.trade(-2, 185)]) == 0)
        #expect(cover.callsLeftNaked(after: [Self.trade(-3, 185)]) == 1)
        #expect(cover.callsLeftNaked(after: [Self.trade(-5, 185), Self.trade(5, 190)]) == 0)
        #expect(cover.callsLeftNaked(after: [Self.trade(-5, 185), Self.trade(2, 190)]) == 1)
        #expect(cover.callsLeftNaked(after: [Self.trade(-200, nil)]) == 0, "The long calls stand behind all five.")
        #expect(cover.callsLeftNaked(after: [Self.trade(-7, 185)]) == 3, "More than is held is another warning.")
        #expect(cover.callsLeftNaked(after: [Self.trade(-1, 200)]) == 0, "A new call that is sold is not one of those.")
        #expect(SoldCallCover(of: "NVDA", positions: [shares]) == nil)
    }

    @Test("A closing order takes the place of an order that works on the same call: what that one sells is not counted twice")
    func workingOrders() throws {
        let held = try Self.positions([(185, 5), (190, -5)])
        let working = try Order(
            id: "2", orderId: 2, contract: Self.contract(185), side: .sell, orderType: "LMT", totalQuantity: 5, limitPrice: 9, status: .submitted
        )
        let cover = try #require(SoldCallCover(of: "NVDA", positions: held, workingOrders: [working], beside: [Self.contract(185)]))
        #expect(cover.callsLeftNaked(after: [Self.trade(-5, 185)]) == 5)
        // Any other sale stands beside it: two of the five are for sale already, and with two more only one is left for three sold calls.
        let part = try Order(
            id: "3", orderId: 3, contract: Self.contract(185), side: .sell, orderType: "LMT", totalQuantity: 2, limitPrice: 9, status: .submitted
        )
        let three = try #require(SoldCallCover(of: "NVDA", positions: Self.positions([(185, 5), (190, -3)]), workingOrders: [part], beside: [Self.contract(185)]))
        #expect(three.callsLeftNaked(after: [Self.trade(-2, 185)]) == 0 && three.callsLeftNaked(after: [Self.trade(-2, 185)], besideOthers: true) == 2)
        #expect(three.callsLeftNaked(after: [Self.trade(-5, 185)], besideOthers: true) == 3)
        // The same positions in another order are the same cover: the line does not lose its tick.
        #expect(SoldCallCover(of: "NVDA", positions: held.reversed(), workingOrders: [working], beside: [try Self.contract(185)]) == cover)
    }

    // MARK: - Risk $

    @Test("Risk $ without a stop has no number of shares, no loss at the stop and no Review, whatever price the switched off stop had", arguments: [true, false])
    func riskNeedsItsStop(_ isOn: Bool) throws {
        let draft = OrderDraft(
            contract: try Contract.stock("NVDA"), side: .buy, orderType: "LMT", sizeMode: .riskDollars, quantity: 100, riskDollars: 300,
            limitPrice: 184, hasBracket: isOn, bracketStopPrice: 183.90, tif: .day, tradingHours: .regular
        )
        let account = try AccountFigures(
            accountId: "DU0000000", netLiquidation: 1_000_000, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0, excessLiquidity: 1_000_000,
            buyingPower: 4_000_000, initialMargin: 0, maintenanceMargin: 0, cash: 1_000_000, stockMarketValue: 0, optionMarketValue: 0,
            equityWithLoan: 1_000_000, availableFunds: 1_000_000, leverage: 0, dayTradesRemaining: 3
        )
        let metrics = TicketCalculator.evaluate(draft, quote: Quote(symbol: "NVDA", last: 184, bid: 183.99, ask: 184.01), account: account, now: Date(timeIntervalSince1970: 1_797_000_000))
        #expect(metrics.shares == (isOn ? 3_000 : 0) && metrics.riskDollars == (isOn ? 300 : nil))
        #expect(metrics.problems.contains(TicketCalculator.riskSizingNeedsStopMessage) == !isOn)
    }
}
