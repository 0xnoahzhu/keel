import Foundation
import KeelDomain
import KeelTestSupport
import Testing
@testable import KeelStorage

/// Reading, storing, deduplicating, migrating and exchanging statement dividends (`A238`). Invented statements only.
@Suite("KeelStorage A238: statement dividends and old databases")
struct DividendStatementA238Tests {
    private typealias Row = StatementWriter.Row

    private let clock = TestClock(now: TradeDate(year: 2026, month: 12, day: 23).easternDate(hour: 12, minute: 0))
    private let account: AccountNumber = "DU0000000"

    private func dec(_ text: String) -> Decimal { StatementWriter.number(text) }

    private func withStore(_ body: (TradeHistoryStore, DiskStore) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a238-dividends")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await body(TradeHistoryStore(diskStore: disk, clock: clock), disk)
    }

    // MARK: - ActivityStatementReader

    @Test("Reads Dividends, Withholding Tax and Payment In Lieu Of Dividends, skipping Totals and Accruals")
    func readAllThreeSections() throws {
        let writer = StatementWriter(
            rows: [Row(symbol: "NVDA", time: "2026-07-07, 10:15:00", quantity: "100", price: "150")],
            stocks: [("NVDA", "4815747"), ("AAPL", "265598"), ("BRK B", "72063691")],
            securityIds: ["NVDA": "US0000000001", "AAPL": "US0000000002", "BRK B": "US0000000003"],
            extraLines: [
                "Dividends,Header,Currency,Date,Description,Amount",
                "Dividends,Data,USD,2026-06-09,\"NVDA(US0000000001) Cash Dividend USD 0.50 per Share (Ordinary Dividend)\",50.00",
                "Dividends,Data,USD,2026-06-09,\"NVDA(US0000000001) Cash Dividend USD 0.50 per Share (Special Dividend)\",50.00",
                "Dividends,Data,USD,2026-06-15,\"BRK B (US0000000003) Cash Dividend USD 1.00 per Share\",10.00",
                "Dividends,Data,USD,2026-06-20,\"NVDA(US0000000001) Cash Dividend USD 0.50 per Share - Reversal\",-50.00",
                "Dividends,Data,Total,,,60.00",
                "Dividends,Data,Total in USD,,,60.00",
                "Dividends,Total,,USD,,60.00",
                "Withholding Tax,Header,Date,Currency,Amount,Description",
                "Withholding Tax,Data,2026-06-09,USD,-7.50,\"NVDA(US0000000001) Cash Dividend USD 0.50 per Share - US Tax\"",
                "Withholding Tax,Data,Total in USD,,,-7.50",
                "Payments in Lieu of Dividends,Header,Currency,Pay Date,Description,Amount",
                "Payments in Lieu of Dividends,Data,USD,2026-07-01,\"AAPL(US0000000002) Payment in Lieu of Dividend\",-25.00",
                "Payments in Lieu of Dividends,Data,Total,,,-25.00",
                "Change in Dividend Accruals,Header,Currency,Date,Description,Amount",
                "Change in Dividend Accruals,Data,USD,2026-08-01,\"NVDA(US0000000001) Accrued Dividend\",999.00"
            ]
        )
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.hasDividends)
        #expect(statement.leftOut.isEmpty, "Totals and dividend accruals are passed over cleanly: \(statement.leftOut)")
        try #require(statement.dividends.count == 6)

        // Two equal payments of one day in one statement stay two with numbers 1 and 2.
        #expect(statement.dividends[0].kind == .dividend && statement.dividends[0].amount == 50 && statement.dividends[0].number == 1)
        #expect(statement.dividends[1].kind == .dividend && statement.dividends[1].amount == 50 && statement.dividends[1].number == 2)
        #expect(statement.dividends[0].contract.conId == 4_815_747)
        #expect(statement.dividends[2].contract.symbol == "BRK B" && statement.dividends[2].contract.conId == 72_063_691)
        #expect(statement.dividends[3].amount == -50)
        #expect(statement.dividends[4].kind == .withholdingTax && statement.dividends[4].amount == dec("-7.50"))
        #expect(statement.dividends[5].kind == .paymentInLieu && statement.dividends[5].amount == -25)
    }

    @Test("Prefers Security ID in Financial Instrument Information for a renamed stock, and does not confuse a reused ticker")
    func renamedStockBySecurityId() throws {
        let writer = StatementWriter(
            rows: [Row(symbol: "NEW", time: "2026-09-01, 10:00:00", quantity: "100", price: "50")],
            stocks: [("NEW", "99"), ("OLD", "100")],
            securityIds: ["NEW": "US0000000099", "OLD": "US0000000100"],
            extraLines: [
                "Dividends,Header,Currency,Date,Description,Amount",
                // Paid while named OLD, but its Security ID belongs to NEW (conId 99), NOT the reused ticker OLD (conId 100).
                "Dividends,Data,USD,2026-03-10,\"OLD(US0000000099) Cash Dividend USD 0.25 per Share\",25.00",
                // Another stock that was renamed with no reused ticker: symbol OLD still kept in aliases for older statements.
                "Dividends,Data,USD,2026-04-10,\"PRE(US0000000099) Cash Dividend USD 0.30 per Share\",30.00"
            ]
        )
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.leftOut.isEmpty)
        try #require(statement.dividends.count == 2)
        #expect(statement.dividends[0].contract.symbol == "NEW")
        #expect(statement.dividends[0].contract.conId == 99)
        #expect(!statement.dividends[0].contract.names.contains("OLD"))
        #expect(statement.dividends[1].contract.symbol == "NEW")
        #expect(statement.dividends[1].contract.conId == 99)
        #expect(statement.dividends[1].contract.names.contains("PRE"))
    }

    @Test("Non-USD and unreadable dividend lines are left out by line number, never guessed")
    func unreadableAndOtherCurrencyDividends() throws {
        let writer = StatementWriter(
            rows: [Row(symbol: "NVDA", time: "2026-07-07, 10:15:00", quantity: "10", price: "100")],
            extraLines: [
                "Dividends,Header,Currency,Date,Description,Amount",
                "Dividends,Data,USD,2026-07-07,\"NVDA(US0000000001) Cash Dividend USD 0.25 per Share\",25.00",
                "Dividends,Data,CAD,2026-07-07,\"SHOP(CA0000000001) Cash Dividend CAD 0.25 per Share\",25.00",
                "Dividends,Data,USD,2026-07-07,\"Cash Dividend USD 0.25 per Share (Ordinary Dividend)\",25.00",
                "Dividends,Data,USD,not-a-date,\"NVDA(US0000000001) Cash Dividend USD 0.25 per Share\",25.00",
                "Dividends,Data,USD,2026-07-07,\"NVDA(US0000000001) Cash Dividend USD 0.25 per Share\",not-a-number",
                "Dividends,Data,USD,2026-07-07,\"NVDA Cash Dividend USD 0.25 per Share\",25.00"
            ]
        )
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.dividends.count == 1)
        #expect(statement.leftOut == [
            LeftOutLine(line: writer.lineNumber(of: "SHOP(CA0000000001)"), reason: .otherCurrency("CAD")),
            LeftOutLine(line: writer.lineNumber(of: "Cash Dividend USD 0.25 per Share (Ordinary Dividend)"), reason: .unreadable),
            LeftOutLine(line: writer.lineNumber(of: "not-a-date"), reason: .unreadable),
            LeftOutLine(line: writer.lineNumber(of: "not-a-number"), reason: .unreadable),
            LeftOutLine(line: writer.lineNumber(of: "NVDA Cash Dividend"), reason: .unreadable)
        ])
    }

    @Test("Tolerates Chinese section and column names for dividends")
    func chineseDividends() throws {
        // Chinese names (public descriptions): Dividends, Withholding Tax, Payment In Lieu Of Dividends.
        let divSection = "\u{80a1}\u{606f}" // Dividends
        let taxSection = "\u{9884}\u{6263}\u{7a0e}" // Withholding Tax
        let lieuSection = "\u{4ee3}\u{66ff}\u{80a1}\u{606f}\u{652f}\u{4ed8}" // Payment In Lieu Of Dividends
        let currency = "\u{8d27}\u{5e01}" // Currency
        let date = "\u{65e5}\u{671f}" // Date
        let desc = "\u{63cf}\u{8ff0}" // Description
        let amount = "\u{91d1}\u{989d}" // Amount
        let total = "\u{5408}\u{8ba1}" // Total
        let writer = StatementWriter(
            language: .chinese,
            period: "\u{4e00}\u{6708} 1, 2026 - \u{5341}\u{4e8c}\u{6708} 22, 2026",
            rows: [Row(symbol: "NVDA", time: "2026-07-07, 10:15:00", quantity: "10", price: "100")],
            extraLines: [
                "\(divSection),Header,\(currency),\(date),\(desc),\(amount)",
                "\(divSection),Data,USD,2026-07-07,\"NVDA\u{ff08}US0000000001\u{ff09} Cash Dividend\",40.00",
                "\(divSection),Data,\(total),,,40.00",
                "\(taxSection),Header,\(currency),\(date),\(desc),\(amount)",
                "\(taxSection),Data,USD,2026-07-07,\"NVDA(US0000000001) US Tax\",-6.00",
                "\(lieuSection),Header,\(currency),\(date),\(desc),\(amount)",
                "\(lieuSection),Data,USD,2026-07-08,\"NVDA(US0000000001) Payment in Lieu\",10.00"
            ]
        )
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.leftOut.isEmpty)
        #expect(statement.dividends.map(\.kind) == [.dividend, .withholdingTax, .paymentInLieu])
        #expect(statement.dividends.map(\.amount) == [40, -6, 10])
    }

    // MARK: - TradeHistoryStore

    @Test("Overlapping statements count each payment once; two equal payments of one day stay two; same file twice adds nothing", arguments: [false, true])
    func overlapAndSameFileTwice(isReversed: Bool) async throws {
        try await withStore { store, _ in
            let first = try ActivityStatementReader.read(StatementWriter(
                period: "January 1, 2026 - June 30, 2026",
                generated: "2026-07-01, 01:00:00 EDT",
                rows: [Row(symbol: "NVDA", time: "2026-03-10, 10:00:00", quantity: "100", price: "100")],
                extraLines: [
                    "Dividends,Header,Currency,Date,Description,Amount",
                    "Dividends,Data,USD,2026-03-15,\"NVDA(US0000000001) Cash Dividend\",25.00",
                    "Dividends,Data,USD,2026-05-15,\"NVDA(US0000000001) Cash Dividend (Ordinary)\",30.00",
                    "Dividends,Data,USD,2026-05-15,\"NVDA(US0000000001) Cash Dividend (Special)\",30.00"
                ]
            ).data)
            let second = try ActivityStatementReader.read(StatementWriter(
                period: "April 1, 2026 - September 30, 2026",
                generated: "2026-10-01, 01:00:00 EDT",
                rows: [Row(symbol: "NVDA", time: "2026-08-10, 10:00:00", quantity: "50", price: "110")],
                extraLines: [
                    "Dividends,Header,Currency,Date,Description,Amount",
                    "Dividends,Data,USD,2026-05-15,\"NVDA(US0000000001) Cash Dividend (Ordinary)\",30.00",
                    "Dividends,Data,USD,2026-05-15,\"NVDA(US0000000001) Cash Dividend (Special)\",30.00",
                    "Dividends,Data,USD,2026-08-15,\"NVDA(US0000000001) Cash Dividend\",40.00"
                ]
            ).data)
            let order = isReversed ? [second, first] : [first, second]
            _ = try await store.importStatement(order[0])
            _ = try await store.importStatement(order[1])
            // Import the same file again: nothing doubled.
            let repeatSummary = try await store.importStatement(order[0])
            #expect(repeatSummary.new == 0 && repeatSummary.alreadyThere == 1)

            let dividends = try await store.dividends(account: account)
            #expect(dividends.count == 4)
            #expect(dividends.map(\.amount).reduce(0, +) == 125) // 25 + 30 + 30 + 40
            #expect(try await store.missingDividendDays(account: account).isEmpty)

            // Survives close and reopen.
            await store.close()
            #expect(try await store.dividends(account: account) == dividends)
        }
    }

    @Test("Two accounts never mix dividends")
    func twoAccounts() async throws {
        try await withStore { store, _ in
            func file(account: String, amount: String) throws -> ActivityStatement {
                try ActivityStatementReader.read(StatementWriter(
                    account: account,
                    rows: [Row(symbol: "NVDA", time: "2026-03-10, 10:00:00", quantity: "100", price: "100")],
                    extraLines: [
                        "Dividends,Header,Currency,Date,Description,Amount",
                        "Dividends,Data,USD,2026-06-09,\"NVDA(US0000000001) Cash Dividend\",\(amount)"
                    ]
                ).data)
            }
            _ = try await store.importStatement(try file(account: "DU0000000", amount: "50.00"))
            _ = try await store.importStatement(try file(account: "DU0000001", amount: "120.00"))
            #expect(try await store.dividends(account: "DU0000000").map(\.amount) == [50])
            #expect(try await store.dividends(account: "DU0000001").map(\.amount) == [120])
            try await store.removeEverything(account: "DU0000001")
            #expect(try await store.dividends(account: "DU0000001").isEmpty)
            #expect(try await store.dividends(account: "DU0000000").map(\.amount) == [50])
        }
    }

    @Test("Old 0.0.5 (version 2) database opens without loss, marks missing dividend days, and re-importing fills them in with zero duplicate trades")
    func oldDatabaseMigrationAndReimport() async throws {
        try await withStore { store, disk in
            // Build a version-2 database exactly as Keel 0.0.5 wrote it (without `has_dividends` or `dividend`).
            let v2Migrations = [
                """
                CREATE TABLE statement (
                    id INTEGER PRIMARY KEY,
                    account TEXT NOT NULL,
                    first_day INTEGER NOT NULL,
                    last_day INTEGER NOT NULL,
                    generated INTEGER,
                    imported INTEGER NOT NULL,
                    covered_by INTEGER REFERENCES statement(id) ON DELETE CASCADE
                ) STRICT;
                CREATE INDEX statement_account ON statement(account);
                CREATE INDEX statement_covered ON statement(covered_by);
                CREATE TABLE line (
                    id INTEGER PRIMARY KEY,
                    statement INTEGER NOT NULL REFERENCES statement(id) ON DELETE CASCADE,
                    account TEXT NOT NULL,
                    cancels INTEGER NOT NULL,
                    number INTEGER,
                    time INTEGER NOT NULL,
                    trade_date INTEGER NOT NULL,
                    symbol TEXT NOT NULL,
                    names TEXT NOT NULL,
                    conid INTEGER,
                    expiry INTEGER,
                    strike TEXT,
                    right TEXT,
                    multiplier INTEGER,
                    quantity TEXT NOT NULL,
                    price TEXT NOT NULL,
                    amount TEXT NOT NULL,
                    commission TEXT NOT NULL,
                    profit TEXT,
                    codes TEXT NOT NULL
                ) STRICT;
                CREATE INDEX line_time ON line(account, time);
                CREATE INDEX line_statement ON line(statement);
                """,
                "ALTER TABLE statement ADD COLUMN rate TEXT;"
            ]
            let legacy = SQLiteDatabase(url: disk.historyDatabaseURL, migrations: v2Migrations, clock: clock)
            let tradeTime = TradeDate(year: 2026, month: 4, day: 10).easternDate(hour: 10, minute: 0)
            let generated = TradeDate(year: 2026, month: 12, day: 1).easternDate(hour: 6, minute: 0)
            try legacy.use { connection in
                try connection.transaction {
                    try connection.run(
                        "INSERT INTO statement (account, first_day, last_day, generated, imported, rate) VALUES (?, ?, ?, ?, ?, ?)",
                        [.text("DU0000000"), .integer(20_260_401), .integer(20_261_130),
                         .integer(Int64(generated.timeIntervalSince1970.rounded())),
                         .integer(Int64(generated.timeIntervalSince1970.rounded())), .text("8.5")]
                    )
                    let sid = connection.lastInsertedId
                    try connection.run(
                        """
                        INSERT INTO line (statement, account, cancels, number, time, trade_date, symbol, names, conid, expiry, strike, right,
                            multiplier, quantity, price, amount, commission, profit, codes)
                        VALUES (?, ?, 0, 1, ?, 20260410, 'NVDA', '|NVDA|', 4815747, NULL, NULL, NULL, NULL, '100', '100', '-10000', '-1', NULL, 'O')
                        """,
                        [.integer(Int64(sid)), .text("DU0000000"), .integer(Int64(tradeTime.timeIntervalSince1970.rounded()))]
                    )
                }
            }
            legacy.close()

            // Opening with the new store migrates v2 -> v3 without losing the trade, rate, or statement.
            #expect(try await store.trades(account: account).count == 1)
            #expect(try await store.returns(account: account).map(\.percent) == [dec("8.5")])
            #expect(try await store.dividends(account: account).isEmpty)
            #expect(try await store.missingDividendDays(account: account) == [
                TradeDate(year: 2026, month: 4, day: 1)...TradeDate(year: 2026, month: 11, day: 30)
            ])

            // Re-importing the exact same statement fills in the dividends and adds NO trade twice.
            let sameFile = try ActivityStatementReader.read(StatementWriter(
                period: "April 1, 2026 - November 30, 2026",
                generated: "2026-12-01, 06:00:00 EST",
                rows: [Row(symbol: "NVDA", time: "2026-04-10, 10:00:00", quantity: "100", price: "100", commission: "-1")],
                extraLines: [
                    "Dividends,Header,Currency,Date,Description,Amount",
                    "Dividends,Data,USD,2026-06-09,\"NVDA(US0000000001) Cash Dividend\",85.00"
                ]
            ).data)
            let summary = try await store.importStatement(sameFile)
            #expect(summary.new == 0 && summary.alreadyThere == 1)
            #expect(try await store.trades(account: account).count == 1)
            #expect(try await store.dividends(account: account).map(\.amount) == [85])
            #expect(try await store.missingDividendDays(account: account).isEmpty)
        }
    }

    @Test("Export to another Mac and back carries dividends and upgrades an old Mac's statement")
    func twoMacsHistoryStoreRoundTrip() async throws {
        try await withStore { mac1, _ in
            try await withStore { mac2, _ in
                let statement = try ActivityStatementReader.read(StatementWriter(
                    period: "April 1, 2026 - November 30, 2026",
                    generated: "2026-12-01, 06:00:00 EST",
                    rows: [Row(symbol: "NVDA", time: "2026-04-10, 10:00:00", quantity: "100", price: "100", commission: "-1")],
                    extraLines: [
                        "Dividends,Header,Currency,Date,Description,Amount",
                        "Dividends,Data,USD,2026-06-09,\"NVDA(US0000000001) Cash Dividend\",85.00",
                        "Withholding Tax,Header,Currency,Date,Description,Amount",
                        "Withholding Tax,Data,USD,2026-06-09,\"NVDA(US0000000001) US Tax\",-12.75"
                    ]
                ).data)
                _ = try await mac1.importStatement(statement)

                // Mac 2 already had the same statement imported before A238 (no dividends).
                _ = try await mac2.importStatement(ActivityStatement(
                    account: statement.account, period: statement.period, generatedAt: statement.generatedAt,
                    trades: statement.trades, dividends: [], hasDividends: false
                ))
                #expect(try await mac2.dividends(account: account).isEmpty)
                #expect(!((try await mac2.missingDividendDays(account: account)).isEmpty))

                // Export Mac 1 -> Mac 2 via MacFile bytes.
                let exported = try await mac1.recordedStatements()
                var table = StampedTable<RecordedStatement>()
                let macId = MacNumber(0xAB)
                for item in exported { table.put(item, at: clock.now, on: macId) }
                let bytes = try MacFile(keelVersion: "0.0.6", macName: "Mac1", mac: macId, savedAt: clock.now, state: PersonState(untouched: PersonData()), history: table).encoded()
                let read = try MacFile.read(bytes)

                let (_, before) = try await mac2.takeIn(read.history.things, removing: [])
                #expect(try await mac2.trades(account: account).count == 1)
                #expect(try await mac2.dividends(account: account).map(\.amount).reduce(0, +) == dec("72.25"))
                #expect(try await mac2.missingDividendDays(account: account).isEmpty)

                // Export Mac 2 -> Mac 1 (round-trip back) adds no duplicates.
                let back = try await mac2.recordedStatements()
                _ = try await mac1.takeIn(back, removing: [])
                #expect(try await mac1.dividends(account: account).count == 2)

                // Undo on Mac 2 restores the pre-import state cleanly.
                try await mac2.putBack(before)
                #expect(try await mac2.dividends(account: account).isEmpty)
                #expect(!((try await mac2.missingDividendDays(account: account)).isEmpty))
            }
        }
    }
}
