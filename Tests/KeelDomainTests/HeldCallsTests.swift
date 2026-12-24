import Foundation
import Testing
@testable import KeelDomain

/// A118, point 1: the long calls of an account behind the calls it sells, by IBKR's rules for spreads.
@Suite("A118: long calls behind sold ones")
struct HeldCallsTests {
    private static let (january, february, march) = ("20270115", "20270219", "20270319")

    private func leg(_ strike: Double, _ quantity: Int, _ expiry: String = january) -> StrategyLeg {
        .option(right: .call, strike: strike, quantity: quantity, expiryId: expiry, symbol: "NVDA")
    }

    private func call(_ strike: Double, _ expiry: String = january) throws -> Contract {
        try .option(underlying: "NVDA", expiry: expiry, strike: strike, right: .call)
    }

    /// The calls by strike, day and number, and the shares.
    private func account(_ calls: [(Double, String, Int)], shares: Int = 0, orders: [Order] = []) throws -> HeldCalls? {
        var positions = try calls.map { try Position(contract: call($0.0, $0.1), quantity: Decimal($0.2), averagePrice: 3) }
        if shares != 0 { positions.append(try Position(contract: .stock("NVDA"), quantity: Decimal(shares), averagePrice: 100)) }
        return HeldCalls(of: "NVDA", positions: positions, workingOrders: orders)
    }

    @Test("The same or a lower strike leaves no loss, a higher one the difference, an earlier day covers nothing")
    func strikesAndDays() throws {
        for (strike, day) in [(180.0, Self.january), (190, Self.february)] {
            let cover = try #require(try account([(strike, day, 1)])?.covering([leg(190, -1)]))
            #expect(cover.covered == 1 && cover.soldAnew == 1 && cover.largestLoss == 0)
        }
        let higher = try #require(try account([(200, Self.march, 2)])?.covering([leg(190, -2)]))
        #expect(higher.covered == 2 && higher.largestLoss == 2_000)
        #expect(try account([(180, Self.january, 1)])?.covering([leg(190, -1, Self.february)]) == nil)
        #expect(try account([(180, Self.february, 1)])?.covering([leg(190, -1)])?.covered == 1)
    }

    @Test("It covers no more than its number, and the one without a loss goes first")
    func number() throws {
        let some = try #require(try account([(180, Self.january, 2)])?.covering([leg(190, -5)]))
        #expect(some.covered == 2 && some.soldAnew == 5)
        let both = try #require(try account([(200, Self.january, 1), (185, Self.february, 1)])?.covering([leg(190, -1)]))
        #expect(both.longs.map(\.strike) == [185] && both.largestLoss == 0)
        // The call that lives longest takes the only long one that lives as long.
        let two = try #require(try account([(200, Self.march, 1), (180, Self.january, 1)])?.covering([leg(190, -1), leg(190, -1, Self.march)]))
        #expect(two.covered == 2 && two.largestLoss == 1_000)
    }

    @Test("Shares count first; those behind calls that were sold before are not there twice")
    func shares() throws {
        #expect(try account([(200, Self.january, 1)], shares: 100)?.covering([leg(190, -1)]) == nil)
        let second = try #require(try account([(200, Self.january, 1)], shares: 100)?.covering([leg(190, -2)]))
        #expect(second.covered == 1 && second.largestLoss == 1_000)
        // The long call stands behind the one sold before, the shares behind the new one.
        #expect(try account([(185, Self.january, 1), (195, Self.january, -1)], shares: 100)?.covering([leg(190, -1)]) == nil)
        #expect(try account([(185, Self.january, 1), (195, Self.january, -1)])?.covering([leg(190, -1)]) == nil, "It covers one call, not two.")
    }

    @Test("What an order sells of a long call, or a working order does, covers nothing; a sold call bought back frees its cover")
    func tradedLegs() throws {
        let held = try account([(185, Self.january, 1)])
        #expect(held?.covering([leg(185, -1)]) == nil, "It ends the long call and opens nothing.")
        #expect(held?.covering([leg(185, -1), leg(190, -1)]) == nil)
        #expect(held?.covering([leg(195, 1), leg(190, -1)]) == nil, "A spread of its own legs needs none.")
        let working = try Order(
            id: "w", orderId: 9, contract: call(185), side: .sell, orderType: "LMT", totalQuantity: 1, limitPrice: 5, status: .submitted
        )
        #expect(try account([(185, Self.january, 1)], orders: [working])?.covering([leg(190, -1)]) == nil)
        #expect(try account([(185, Self.january, 1), (195, Self.january, -1)])?.covering([leg(195, 1), leg(190, -1)])?.covered == 1)
    }

    @Test("The target and the stop of one long call sell it once: no sold call comes of them")
    func ordersOfOneGroup() throws {
        func sale(_ id: Int, _ group: String?, parent: Int? = nil, _ type: String = "LMT") throws -> Order {
            try Order(
                id: "\(id)", orderId: id, parentId: parent, contract: call(185), side: .sell, orderType: type, totalQuantity: 1, limitPrice: 5,
                auxPrice: 2, ocaGroup: group, status: .submitted
            )
        }
        let exits = [try sale(7, "g"), try sale(8, "g", "STP")]
        // Counted twice, one call would be sold without cover, and take the shares that stand behind the one sold before.
        let held = [(185.0, Self.january, 1), (195.0, Self.january, -1)]
        #expect(try account(held, shares: 100, orders: exits)?.covering([leg(200, -1)]) == nil)
        #expect(try account([(185, Self.january, 2)], orders: exits)?.covering([leg(190, -2)])?.covered == 1)
        #expect(try account([(185, Self.january, 2)], orders: [sale(7, nil), sale(8, nil)])?.covering([leg(190, -2)]) == nil, "Both can fill.")
        #expect(try account([(185, Self.january, 1)], orders: [sale(6, nil), sale(7, nil, parent: 6)])?.covering([leg(190, -1)]) == nil)
        let positions = [
            try Position(contract: call(185), quantity: 1, averagePrice: 3), try Position(contract: .stock("NVDA"), quantity: 100, averagePrice: 100)
        ]
        #expect(StrategyCalculator.freeShares(of: "NVDA", positions: positions, workingOrders: exits) == 100)
        #expect(SoldCallCover(of: "NVDA", positions: positions, workingOrders: exits) == nil)
    }

    @Test("Without the long call: naked, or on the shares; an exercise brings shares, a call that never needed it is not named")
    func without() throws {
        let spread = try #require(try account([(185, Self.january, 3), (195, Self.january, -2)]))
        let gone = try spread.soldCalls(without: call(185), count: 3)
        #expect(gone.naked.map(\.quantity) == [-2] && gone.onShares.isEmpty)
        #expect(try spread.soldCalls(without: call(185), count: 1).naked.isEmpty, "Two are left for the two.")
        let exercised = try spread.soldCalls(without: call(185), count: 3, sharesBought: 300)
        #expect(exercised.naked.isEmpty && exercised.onShares.map(\.quantity) == [-2])
        let mixed = try #require(try account([(185, Self.january, 2), (195, Self.january, -2)], shares: 100)).soldCalls(without: call(185), count: 2)
        #expect(mixed.naked.map(\.quantity) == [-1] && mixed.onShares.map(\.quantity) == [-1])
        #expect(try account([(185, Self.january, 1), (195, Self.february, -1)])?.soldCalls(without: call(185), count: 1).naked.isEmpty == true)
    }

    @Test("Adjusted contracts, calls of another stock and puts cover nothing")
    func others() throws {
        let put = try Position(contract: .option(underlying: "NVDA", expiry: Self.january, strike: 185, right: .put), quantity: 1, averagePrice: 3)
        let other = try Position(contract: .option(underlying: "AMD", expiry: Self.january, strike: 185, right: .call), quantity: 1, averagePrice: 3)
        #expect(HeldCalls(of: "NVDA", positions: [put, other]) == nil)
    }
}
