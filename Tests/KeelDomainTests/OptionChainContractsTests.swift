import Foundation
import KeelDomain
import Testing

/// Which contract stands in which row, and which volatility the chain goes by (`PLAN.md` A93).
@Suite("A93: the contracts of an option chain")
struct OptionChainContractsTests {
    private static let expiry = "20261218"

    private static func contract(_ strike: Double, _ right: OptionRight, adjusted: Bool = false) throws -> Contract {
        try .option(
            underlying: "NVDA", expiry: expiry, strike: strike, right: right, multiplier: adjusted ? 150 : 100,
            tradingClass: adjusted ? "NVDA1" : "NVDA"
        )
    }

    private static func side(_ volatility: Double?) -> OptionChainQuote {
        OptionChainQuote(bid: 5, ask: 5.2, impliedVolatility: volatility)
    }

    private static func chain(call: Double?, put: Double?, namesContracts: Bool = true) throws -> OptionChain {
        var rows = try [175.0, 180, 185].map { strike in
            OptionChainRow(
                strike: strike, call: side(strike == 180 ? call : 0.6), put: side(strike == 180 ? put : 0.6), spot: 181, expectedMove: 0,
                callContract: namesContracts ? try contract(strike, .call) : nil,
                putContract: namesContracts ? try contract(strike, .put) : nil
            )
        }
        if namesContracts {
            rows.insert(OptionChainRow(
                strike: 180, call: side(2), put: side(nil), spot: 181, expectedMove: 0, isAdjustedNonStandard: true,
                callContract: try contract(180, .call, adjusted: true), place: 180.0.nextUp
            ), at: 2)
        }
        return OptionChain(
            symbol: "NVDA", expiryId: expiry, expiryLabel: "Dec 18", dte: 14, spot: 181, impliedVolatility: 0, ivRank: 0,
            expectedMove: 0, strikeStep: 5, rows: rows
        )
    }

    @Test("A contract finds its row by itself: the adjusted one beside the standard one of the same strike")
    func rows() throws {
        let chain = try Self.chain(call: 0.4, put: 0.5)
        #expect(chain.index(of: try Self.contract(180, .call)) == 1)
        #expect(chain.index(of: try Self.contract(180, .call, adjusted: true)) == 2)
        #expect(chain.index(of: try Self.contract(180, .put, adjusted: true)) == nil, "nobody holds that one")
        #expect(chain.row(at: 180)?.standsBeside == false && chain.row(at: 180.0.nextUp)?.standsBeside == true)
        #expect(chain.quote(strike: 180, right: .call)?.impliedVolatility == 0.4, "a strike means the standard contract")
        #expect(chain.atmIndex == 1)

        let moved = chain.rows[2].replacing(call: Self.side(1.5), spot: 182, expectedMove: 9)
        #expect(moved.place == chain.rows[2].place && moved.callContract == chain.rows[2].callContract && moved.isAdjustedNonStandard)
    }

    @Test("A chain without the names of its contracts has standard ones only")
    func withoutNames() throws {
        let chain = try Self.chain(call: 0.4, put: 0.5, namesContracts: false)
        #expect(chain.index(of: try Self.contract(185, .put)) == 2)
        #expect(chain.index(of: try Self.contract(185, .put, adjusted: true)) == nil)
    }

    @Test("The volatility is that of the call at the money, else of the put, else unknown; never of an adjusted contract or another strike")
    func volatility() throws {
        #expect(try Self.chain(call: 0.4, put: 0.5).volatilityAtTheMoney(price: 181) == 0.4)
        #expect(try Self.chain(call: nil, put: 0.5).volatilityAtTheMoney(price: 181) == 0.5)
        #expect(try Self.chain(call: nil, put: nil).volatilityAtTheMoney(price: 181) == nil)
        #expect(try Self.chain(call: 0.4, put: 0.5).volatilityAtTheMoney(price: 184) == 0.6, "the money moves with the price")
    }
}
