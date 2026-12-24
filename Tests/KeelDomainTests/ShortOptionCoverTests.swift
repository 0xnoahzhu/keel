import Foundation
import KeelDomain
import Testing

/// Keel's estimate of the margin of a short option (`PLAN.md` A93, `REH-P5`).
@Suite("A93: the margin of a covered short option")
struct ShortOptionCoverTests {
    private static func option(_ right: OptionRight, _ strike: Double, _ quantity: Int, expiry: String = "20270115") throws -> Position {
        try Position(
            accountId: "DU0000000", contract: .option(underlying: "SPY", expiry: expiry, strike: strike, right: right),
            quantity: Decimal(quantity), averagePrice: 5
        )
    }

    private static func shares(_ quantity: Int) throws -> Position {
        try Position(accountId: "DU0000000", contract: .stock("SPY"), quantity: Decimal(quantity), averagePrice: 600)
    }

    /// The estimates of the options, in the order of `positions`, with the shares at 613.81.
    private static func margins(_ positions: [Position]) -> [Double?] {
        let rows = PortfolioCalculator.positionRows(positions: positions, quotesBySymbol: ["SPY": Quote(symbol: "SPY", last: 613.81)])
        return positions.filter { $0.contract.kind == .option }.map { position in
            rows.first { $0.id == position.id }?.estimatedMaintenanceMargin
        }
    }

    private static let naked = 613.81 * 0.2 * 100

    @Test("A short call that stands alone needs a fifth of the shares")
    func alone() throws {
        #expect(Self.margins([try Self.option(.call, 630, -5)]) == [(Self.naked * 5 * 100).rounded() / 100])
    }

    @Test("The case of the rehearsal: 630 C -5 with 620 C 5 and 200 shares needs nothing")
    func rehearsal() throws {
        #expect(Self.margins([try Self.option(.call, 630, -5), try Self.option(.call, 620, 5), try Self.shares(200)]) == [0, 0])
    }

    @Test("A credit spread needs its width, a debit spread nothing")
    func spreads() throws {
        #expect(Self.margins([try Self.option(.call, 620, -2), try Self.option(.call, 630, 2)]) == [2_000, 0])
        #expect(Self.margins([try Self.option(.put, 600, -1), try Self.option(.put, 590, 1)]) == [1_000, 0])
        #expect(Self.margins([try Self.option(.put, 590, -1), try Self.option(.put, 600, 1)]) == [0, 0])
        // A long call far away saves nothing against the naked one.
        #expect(Self.margins([try Self.option(.call, 620, -1), try Self.option(.call, 900, 1)]) == [(Self.naked * 100).rounded() / 100, 0])
    }

    @Test("Shares cover calls that are sold, sold shares cover puts, and only as many as there are")
    func sharesCover() throws {
        #expect(Self.margins([try Self.option(.call, 630, -2), try Self.shares(200)]) == [0])
        #expect(Self.margins([try Self.option(.put, 600, -1), try Self.shares(-100)]) == [0])
        #expect(Self.margins([try Self.option(.put, 600, -1), try Self.shares(100)]) == [(Self.naked * 100).rounded() / 100])
        #expect(Self.margins([try Self.option(.call, 630, -3), try Self.shares(250)]) == [(Self.naked * 100).rounded() / 100])
    }

    @Test("A long option that ends before the short one does not cover it; one that ends later does")
    func calendars() throws {
        let sold = try Self.option(.call, 630, -1)
        #expect(Self.margins([sold, try Self.option(.call, 630, 1, expiry: "20270108")]) == [(Self.naked * 100).rounded() / 100, 0])
        #expect(Self.margins([sold, try Self.option(.call, 630, 1, expiry: "20270219")]) == [0, 0])
    }

    @Test("One long option covers one short one only")
    func once() throws {
        let margins = Self.margins([
            try Self.option(.call, 620, -1), try Self.option(.call, 630, -1), try Self.option(.call, 615, 1)
        ])
        #expect(margins == [0, (Self.naked * 100).rounded() / 100, 0])
    }

    @Test("Keel cannot tell: a call and a put both sold without cover, and an adjusted contract, have a dash")
    func unclear() throws {
        #expect(Self.margins([try Self.option(.call, 630, -1), try Self.option(.put, 600, -1)]) == [nil, nil])
        let adjusted = try Position(
            accountId: "DU0000000",
            contract: .option(underlying: "SPY", expiry: "20270115", strike: 630, right: .call, multiplier: 150, tradingClass: "SPY1"),
            quantity: -1, averagePrice: 5
        )
        #expect(Self.margins([adjusted, try Self.shares(500)]) == [nil])
    }
}
