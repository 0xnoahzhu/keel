import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain

/// `Place Again…` of a strategy opened the order window of its stock, with the price, the book and the position of the shares.
@Suite("A combination that is placed again becomes a strategy for the builder")
struct StrategyAgainTests {
    private typealias Fixture = TradingFixture

    private static func leg(_ side: OrderSide, _ ratio: Int = 1, _ contract: Contract?) throws -> ComboOrderLeg {
        try ComboOrderLeg(conId: 0, ratio: ratio, side: side, contract: contract)
    }

    private static func call(_ strike: Double, tradingClass: String? = nil) throws -> Contract {
        try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: .call, tradingClass: tradingClass)
    }

    private static func order(
        _ legs: [ComboOrderLeg], side: OrderSide = .sell, quantity: Int = 1, filled: Int = 0, limit: Double? = 1.2, tif: TimeInForce = .day
    ) throws -> Order {
        try Order(
            id: "order-31", orderId: 31, permId: 900_031, clientId: 0, contract: Fixture.nvda(), comboLegs: legs, side: side,
            orderType: limit == nil ? "MKT" : "LMT", totalQuantity: Decimal(quantity), filledQuantity: Decimal(filled), limitPrice: limit, tif: tif,
            status: .cancelled
        )
    }

    @Test("Every leg with its own side, as many as were left, with the price, its side and the time in force")
    func draftOfOrder() throws {
        let legs = [try Self.leg(.sell, 1, Self.call(200)), try Self.leg(.buy, 2, Self.call(210)), try Self.leg(.buy, 100, Fixture.nvda())]
        let again = try #require(StrategyAgain(try Self.order(legs, quantity: 5, filled: 2, tif: .gtc)))
        #expect(again.symbol == "NVDA" && again.option?.option?.strike == 200)
        #expect(again.draft.legs.map(\.quantity) == [-3, 6, 300])
        #expect(again.draft.legs.map(\.strike) == [200, 210, nil])
        #expect(again.draft.legs.map(\.expiryId) == ["20261211", "20261211", nil])
        #expect(again.draft.netText == "1.20" && again.draft.tif == .gtc)
    }

    @Test("A price above zero brings money in when it is sold, one below zero when it is bought", arguments: [
        (OrderSide.sell, 1.2, true), (.buy, 1.2, false), (.buy, -1.2, true), (.sell, -1.2, false)
    ])
    func sideOfPrice(_ side: OrderSide, _ limit: Double, _ isCredit: Bool) throws {
        let legs = [try Self.leg(.sell, 1, Self.call(200)), try Self.leg(.buy, 1, Self.call(210))]
        let draft = try #require(StrategyAgain(try Self.order(legs, side: side, limit: limit))).draft
        #expect(draft.isNetCredit == isCredit && draft.netText == "1.20")
    }

    @Test("Without a limit the builder follows the middle of the market")
    func withoutLimit() throws {
        let legs = [try Self.leg(.sell, 1, Self.call(200)), try Self.leg(.buy, 1, Self.call(210))]
        let draft = try #require(StrategyAgain(try Self.order(legs, limit: nil))).draft
        #expect(draft.netText.isEmpty && draft.isNetCredit == nil)
    }

    @Test("A leg that IBKR has not named and an adjusted contract cannot be put together again; a single order is no combination")
    func unknownLegs() throws {
        let known = try Self.leg(.buy, 1, Self.call(210))
        for other in [try Self.leg(.sell, 1, nil), try Self.leg(.sell, 1, Self.call(200, tradingClass: "NVDA1"))] {
            let order = try Self.order([known, other])
            #expect(StrategyAgain(order) == nil && order.isUnknownCombination)
        }
        #expect(try !Self.order([known, Self.leg(.sell, 1, Self.call(200))]).isUnknownCombination)
        let single = try Self.order([])
        #expect(StrategyAgain(single) == nil && !single.isUnknownCombination)
    }
}
