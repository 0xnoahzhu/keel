import Foundation
import Testing
@testable import KeelDomain

/// A holding with a part of a share stands in Keel as IBKR has it (`PLAN.md` A48).
@Suite("KeelDomain A48: parts of a share")
struct FractionsOfAShareTests {
    private let held = Decimal(string: "10.0371")!

    private func nvda() throws -> Contract { try Contract.stock("NVDA") }

    @Test("A quantity is written with up to four decimals and no zeros at the end", arguments: [
        ("10.0371", "10.0371"), ("10.5000", "10.5"), ("0.0371", "0.0371"), ("600", "600"), ("12345.25", "12,345.25"), ("0", "0"),
        ("-2", "\u{2212}2"), ("-10.0371", "\u{2212}10.0371")
    ])
    func writing(_ value: String, _ text: String) {
        #expect(KeelFormat.quantity(Decimal(string: value)) == text)
    }

    @Test("Whole shares and the rest, long and short", arguments: [
        ("10.0371", 10, "0.0371"), ("-10.0371", -10, "0.0371"), ("0.9999", 0, "0.9999"), ("-0.5", 0, "0.5"), ("600", 600, "0"), ("-2", -2, "0")
    ])
    func parts(_ value: String, _ whole: Int, _ rest: String) throws {
        let quantity = try #require(Decimal(string: value))
        #expect(quantity.wholeShares == whole)
        #expect(quantity.shareFraction == Decimal(string: rest))
        #expect(quantity.isWholeShares == (rest == "0"))
        #expect(Double(quantity) == Double(value))
    }

    private static let now = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 0)

    private static let quote = Quote(symbol: "NVDA", last: 200, bid: 199.99, ask: 200.01, previousClose: 190)

    private func position(_ quantity: String) throws -> Position {
        try Position(contract: nvda(), quantity: try #require(Decimal(string: quantity)), averagePrice: 100)
    }

    @Test("Value and profit of a position count the part")
    func sums() throws {
        let row = try #require(PortfolioCalculator.positionRows(
            positions: [try position("10.0371")], quotesBySymbol: ["NVDA": Self.quote], referenceTradeDate: .canonicalMockToday
        ).first)
        #expect(row.quantity == held)
        #expect(abs(try #require(row.marketValue) - 2_007.42) < 0.001)
        #expect(abs(try #require(row.unrealizedPnL) - 1_003.71) < 0.001)
    }

    @Test("Closing takes the ten whole shares and is a full close, five are a part of it")
    func closePlan() throws {
        let position = try position("10.0371")
        let all = PortfolioCalculator.closePlan(for: position, workingOrders: [], quote: Self.quote, now: Self.now)
        #expect(all.closeQuantity == 10 && all.isFullClose && all.closingDraft.quantity == 10)
        #expect(all.warnings.contains { $0.text == "0.0371 shares stay. IBKR sells them only in its own apps." && !$0.mustTick && !$0.isBlocking })
        let part = PortfolioCalculator.closePlan(for: position, closeQuantity: 5, workingOrders: [], quote: Self.quote, now: Self.now)
        #expect(part.closeQuantity == 5 && !part.isFullClose)
        #expect(!part.warnings.contains { $0.text.contains("stay") })
    }

    @Test("What stays is said only where something stays")
    func sentences() throws {
        #expect(OrderDescriber.remainderText(of: held) == "0.0371 shares stay. IBKR sells them only in its own apps.")
        #expect(OrderDescriber.remainderText(of: 600) == nil)
        #expect(OrderDescriber.lessThanOneShareText(held: held, contract: try nvda()) == nil)
        #expect(OrderDescriber.lessThanOneShareText(held: 0, contract: try nvda()) == nil)
    }
}
