import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport

@Suite("KeelDomain A36 — the trade date of a fill comes from its time")
struct FillsOfTheDayTests {
    private let today = TradeDate(year: 2026, month: 12, day: 22)

    private func fill(_ contract: Contract, _ side: OrderSide, _ quantity: Int, at price: Double, realized: Double? = nil) throws -> OrderExecution {
        try OrderExecution(
            id: "\(contract.symbol)-\(side.rawValue)", execId: "0001.\(contract.symbol).01", orderId: 7, accountId: "DU0000000",
            contract: contract, side: side, quantity: Decimal(quantity), price: price, venue: "NASDAQ",
            timestamp: today.easternDate(hour: 10, minute: 15),
            // What the broker gives a fill of today: no day away from the day it arrived on.
            tradeDayOffset: 0, commission: 1, realizedPnL: realized
        )
    }

    @Test("Realized today has the profit of today's fill on any day, not only on the sample day")
    func realizedToday() throws {
        let tesla = try Contract.stock("TSLA")
        let rows = PortfolioCalculator.positionRows(
            positions: [try Position(id: "TSLA", contract: tesla, quantity: 100, averagePrice: 300, marketPrice: 320)],
            quotesBySymbol: ["TSLA": Quote(symbol: "TSLA", last: 320, previousClose: 318)],
            todaysFills: [try fill(tesla, .sell, 100, at: 313.45, realized: 1_345.34)],
            referenceTradeDate: today
        )
        #expect(rows.first?.realizedTodayPnL == 1_345.34)
    }

    @Test("Shares bought today count from the price they were bought at")
    func dayPnLOfSharesBoughtToday() throws {
        let contract = try Contract.stock("AMD")
        let rows = PortfolioCalculator.positionRows(
            positions: [try Position(id: "AMD", contract: contract, quantity: 100, averagePrice: 50, marketPrice: 51)],
            quotesBySymbol: ["AMD": Quote(symbol: "AMD", last: 51, previousClose: 48)],
            todaysFills: [try fill(contract, .buy, 100, at: 50)],
            referenceTradeDate: today
        )
        #expect(rows.first?.dayPnL == 100)
    }
}
