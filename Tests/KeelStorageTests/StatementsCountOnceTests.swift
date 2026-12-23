import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

@Suite("KeelStorage A36 — a statement counts every trade once and loses no line")
struct StatementsCountOnceTests {
    private let account = "DU7000000"
    private let day = TradeDate(year: 2026, month: 12, day: 2)
    private let today = TradeDate(year: 2026, month: 12, day: 7)

    private func withLedger(_ body: (OrderLedger) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-statements")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(try OrderLedger(diskStore: try DiskStore(rootDirectory: root), accountId: account))
    }

    private func part(
        _ number: Int, _ quantity: Int, at price: Double, second: Int, order: Int = 0, commission: Double? = 0.35, symbol: String = "AMD"
    ) throws -> OrderExecution {
        try OrderExecution(
            id: "0001.\(number).01", execId: "0001.\(number).01", orderId: order, accountId: account,
            contract: try Contract.stock(symbol), side: .buy, quantity: quantity, price: price, venue: "NASDAQ",
            timestamp: day.easternDate(minuteOfDay: 615, second: second), commission: commission, source: .ibGateway
        )
    }

    private func activity(_ rows: String...) -> String {
        """
        Account Information,Data,Account,\(account)
        Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,Comm/Fee,Realized P/L,Code

        """ + rows.map { "Trades,Data,Order,Stocks,USD,\($0)" }.joined(separator: "\n")
    }

    private func shares(_ ledger: OrderLedger) async throws -> Int {
        try await ledger.allExecutions(currentTradeDate: today).reduce(0) { $0 + $1.quantity }
    }

    // MARK: Parts of an order

    @Test("The row of an order and the parts it was filled in are one trade")
    func orderRowAndItsParts() async throws {
        try await withLedger { ledger in
            _ = try await ledger.recordExecutions(
                [try part(1, 100, at: 141.50, second: 0), try part(2, 100, at: 141.51, second: 4, commission: nil), try part(3, 100, at: 141.52, second: 9)],
                confirmedLiveFromIB: true
            )
            let result = try await StatementImporter.importStatement(
                activity("AMD,\"2026-12-02, 10:15:09\",300,141.51,-1.05,0,O"), into: ledger
            )
            #expect(result.importedCount == 0)
            #expect(result.deduplicatedCount == 1)
            #expect(try await shares(ledger) == 300)
            // The parts stay as they are; the missing commission is what is left of the row's.
            let fills = try await ledger.allExecutions(currentTradeDate: today)
            #expect(fills.map(\.price).sorted() == [141.50, 141.51, 141.52])
            #expect(fills.compactMap(\.commission).count == 3)
            #expect(abs(fills.compactMap(\.commission).reduce(0, +) - 1.05) < 1e-9)

            _ = try await StatementImporter.importStatement(activity("AMD,\"2026-12-02, 10:15:09\",300,141.51,-1.05,0,O"), into: ledger)
            #expect(try await shares(ledger) == 300)
        }
    }

    @Test("Two orders of one stock that filled at the same time are told apart")
    func interleavedOrders() async throws {
        try await withLedger { ledger in
            _ = try await ledger.recordExecutions([
                try part(1, 100, at: 141.50, second: 0, order: 7), try part(2, 50, at: 141.60, second: 1, order: 8),
                try part(3, 200, at: 141.50, second: 2, order: 7), try part(4, 70, at: 141.60, second: 3, order: 8)
            ])
            let result = try await StatementImporter.importStatement(activity(
                "AMD,\"2026-12-02, 10:15:02\",300,141.50,-1.05,0,O", "AMD,\"2026-12-02, 10:15:03\",120,141.60,-1,0,O"
            ), into: ledger)
            #expect(result.importedCount == 0)
            #expect(try await shares(ledger) == 420)
        }
    }

    @Test("What IB Gateway reports after the statement replaces the row of the statement")
    func partsAfterTheRow() async throws {
        try await withLedger { ledger in
            _ = try await StatementImporter.importStatement(
                activity("AMD,\"2026-12-02, 10:15:09\",300,141.51,-1.05,0,O", "MSFT,\"2026-12-02, 10:15:00\",50,410.25,-1,0,O"), into: ledger
            )
            #expect(try await shares(ledger) == 350)
            let stored = try await ledger.recordExecutions([
                try part(1, 100, at: 141.50, second: 0), try part(2, 100, at: 141.51, second: 4), try part(3, 100, at: 141.52, second: 9),
                try part(4, 50, at: 410.25, second: 0, symbol: "MSFT")
            ], confirmedLiveFromIB: true)
            #expect(stored.count == 4)
            #expect(try await shares(ledger) == 350)
            #expect(try await ledger.allExecutions(currentTradeDate: today).count == 4)
        }
    }

    @Test("A row whose parts Keel has only in part is not added to them: it is left out, and its day is not known")
    func partsWithAHole() async throws {
        try await withLedger { ledger in
            _ = try await ledger.recordExecutions([try part(1, 100, at: 141.50, second: 0), try part(2, 100, at: 141.51, second: 4)])
            let result = try await StatementImporter.importStatement(
                "Statement,Data,Period,\"December 1, 2026 - December 3, 2026\"\n"
                    + activity("AMD,\"2026-12-02, 10:15:09\",300,141.51,-1.05,0,O", "MSFT,\"2026-12-02, 11:00:00\",50,410.25,-1,0,O"),
                into: ledger
            )
            #expect(result.importedCount == 1)
            #expect(result.mergeReport.leftOutCount == 1)
            #expect(try await shares(ledger) == 250)
            #expect(try await !ledger.isTradeDateKnown(day, currentTradeDate: today))
            #expect(try await ledger.isTradeDateKnown(day.addingCalendarDays(-1), currentTradeDate: today))
        }
    }

    // MARK: Line ends

    private let flexCSV = """
    "ClientAccountID","Symbol","AssetClass","CurrencyPrimary","Buy/Sell","Quantity","TradePrice","DateTime","IBExecID"
    "DU7000000","AMD","STK","USD","BUY","10","47.00","20261202;103000","d.1"
    "DU7000000","MSFT","STK","USD","SELL","20","410.00","20261202;113000","d.2"
    """

    @Test("A statement with the line ends of Windows or of an old Mac has the same fills", arguments: ["\r\n", "\r"])
    func lineEnds(_ lineEnd: String) throws {
        let expected = try StatementImporter.parse(flexCSV, defaultAccountId: account)
        #expect(expected.executions.count == 2)
        let parsed = try StatementImporter.parse(flexCSV.replacingOccurrences(of: "\n", with: lineEnd), defaultAccountId: account)
        #expect(parsed.executions == expected.executions)

        let statement = activity("AMD,\"2026-12-02, 10:15:09\",300,141.51,-1.05,0,O")
        let activityParsed = try StatementImporter.parse(statement.replacingOccurrences(of: "\n", with: lineEnd), defaultAccountId: account)
        #expect(activityParsed.executions.count == 1)
    }

    // MARK: Options that ended

    @Test("An option that expired, was assigned or exercised is left out with a line of its own, and the other trades come in")
    func optionThatExpired() throws {
        func trade(_ rest: String) -> String {
            "<Trade accountId=\"\(account)\" currency=\"USD\" exchange=\"\" \(rest) />"
        }
        let xml = """
        <FlexQueryResponse><FlexStatements count="1"><FlexStatement accountId="\(account)" fromDate="20261201" toDate="20261204"><Trades>
        \(trade("symbol=\"AMD\" assetCategory=\"STK\" buySell=\"BUY\" quantity=\"10\" tradePrice=\"141.5\" ibExecID=\"e.1\" dateTime=\"20261202;103000\""))
        \(trade("symbol=\"TSLA  261204P00340000\" assetCategory=\"OPT\" buySell=\"BUY\" quantity=\"2\" tradePrice=\"0\" notes=\"Ep\" dateTime=\"20261204;162000\""))
        </Trades></FlexStatement></FlexStatements></FlexQueryResponse>
        """
        let parsed = try StatementImporter.parse(xml, defaultAccountId: account)
        #expect(parsed.executions.count == 1)
        #expect(parsed.skippedRows.map(\.isOptionThatEnded) == [true])
        #expect(parsed.incompleteTradeDates == [TradeDate(year: 2026, month: 12, day: 4)])
        // A price that is missing or cannot be read is still an error.
        #expect(throws: StorageError.self) {
            _ = try StatementImporter.parse(xml.replacingOccurrences(of: "tradePrice=\"0\"", with: "tradePrice=\"\""), defaultAccountId: account)
        }
    }
}
