import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage

/// IBKR's rate of return comes out of the statement, or there is none (`PLAN.md` `A61`). Every statement is invented.
@Suite("The rate of return in a statement")
struct StatementRateTests {
    private static let year = "January 1, 2025 - December 31, 2025"
    private static let row = StatementWriter.Row(symbol: "NVDA", time: "2025-03-03, 10:15:00", quantity: "10", price: "180.5")

    private static func file(_ lines: [String], period: String = year) -> Data {
        StatementWriter(period: period, generated: "2026-01-05, 06:00:00 EST", rows: [row]).data + Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private static let rate = ["Net Asset Value,Header,Time Weighted Rate of Return", "Net Asset Value,Data,6.2%"]

    @Test("It is read as it stands, and a negative one too")
    func read() throws {
        #expect(try ActivityStatementReader.read(Self.file(Self.rate)).rateOfReturn == Decimal(string: "6.2"))
        #expect(try ActivityStatementReader.read(Self.file([Self.rate[0], "Net Asset Value,Data,-12.345678%"])).rateOfReturn == Decimal(string: "-12.345678"))
    }

    @Test("Without the lines, or with something else in them, there is none, and the trades are read all the same", arguments: [
        [], ["Net Asset Value,Header,Asset Class,Current Total", "Net Asset Value,Data,Cash,1000"],
        ["Net Asset Value,Header,Time Weighted Rate of Return", "Net Asset Value,Data,--"]
    ])
    func none(lines: [String]) throws {
        let statement = try ActivityStatementReader.read(Self.file(lines))
        #expect(statement.rateOfReturn == nil && statement.trades.count == 1)
    }

    @Test("It is kept with its statement, and a card of the year gets it")
    func kept() async throws {
        let clock = TestClock(now: TradeDate(year: 2026, month: 12, day: 4).easternDate(minuteOfDay: 600))
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a61-rate")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TradeHistoryStore(diskStore: try DiskStore(rootDirectory: root, clock: clock), clock: clock)
        _ = try await store.importStatement(ActivityStatementReader.read(Self.file(Self.rate)))
        let returns = try await store.returns(account: "DU0000000")
        #expect(returns.map(\.percent) == [Decimal(string: "6.2")])
        let sale = StatementWriter.Row(symbol: "NVDA", time: "2025-04-03, 10:15:00", quantity: "-10", price: "190", profit: "93", code: "C")
        let trades = try ActivityStatementReader.read(StatementWriter(period: Self.year, rows: [Self.row, sale]).data).trades
        let book = CardBook(trades: trades, returns: returns, today: TradeDate(year: 2026, month: 12, day: 4))
        #expect(try book.facts(.year(2025)).get().percent == Decimal(string: "6.2"))
    }
}
