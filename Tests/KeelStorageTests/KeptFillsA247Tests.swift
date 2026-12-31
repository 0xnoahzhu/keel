import Foundation
import KeelDomain
import KeelTestSupport
import Testing
@testable import KeelStorage

/// Kept fills persistence, migration 3 -> 4, shared covered-day rule, and atomic `takeIn`/`putBack` (`A247` P1, P3, P8).
@Suite("KeelStorage A247: kept fills table, migration, and atomic export/import")
struct KeptFillsA247Tests {
    private typealias Row = StatementWriter.Row

    private let clock = TestClock(now: TradeDate(year: 2026, month: 12, day: 31).easternDate(hour: 10, minute: 0))
    private let paper = AccountNumber(written: "DU0000000")
    private let live = AccountNumber(written: "U0000000")

    private func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate { TradeDate(year: y, month: m, day: d) }
    private func dec(_ text: String) -> Decimal { StatementWriter.number(text) }

    private func withStore(_ body: (TradeHistoryStore, DiskStore) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-storage")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await body(TradeHistoryStore(diskStore: disk, clock: clock), disk)
    }

    private func fill(
        account: AccountNumber? = nil,
        execId: String,
        orderId: Int = 101,
        symbol: String = "NVDA",
        conId: Int? = 4_815_747,
        option: RecordedContract.Option? = nil,
        day: TradeDate,
        hour: Int = 10,
        minute: Int = 15,
        signedQuantity: Decimal = 5,
        price: Decimal = 115,
        commission: Decimal? = -1,
        realizedProfit: Decimal? = nil
    ) -> KeptFill {
        KeptFill(
            account: account ?? paper,
            execId: execId,
            orderId: orderId,
            contract: RecordedContract(symbol: symbol, conId: conId, option: option),
            time: day.easternDate(hour: hour, minute: minute),
            tradeDate: day,
            signedQuantity: signedQuantity,
            price: price,
            commission: commission,
            realizedProfit: realizedProfit
        )
    }

    private func statement(
        _ rows: [Row],
        period: String,
        generated: String,
        account: String = "DU0000000"
    ) throws -> ActivityStatement {
        try ActivityStatementReader.read(StatementWriter(
            account: account, period: period, generated: generated, rows: rows,
            stocks: [("NVDA", "4815747"), ("AAPL", "265598")]
        ).data)
    }

    @Test("Round-trip of stock, fractional share and option fills; same fill twice is one row; commission and correction update it")
    func roundTripUpsertAndCorrections() async throws {
        try await withStore { store, _ in
            let dec30 = day(2026, 12, 30)
            let opt = RecordedContract.Option(expiry: day(2027, 1, 15), strike: dec("150.5"), right: .call, multiplier: 100)
            let f1 = fill(
                execId: "0000e1a7.67501234.01.01", orderId: 201, symbol: "NVDA", conId: 4_815_747,
                day: dec30, hour: 10, minute: 15, signedQuantity: dec("5.125"), price: dec("115.1234"), commission: nil, realizedProfit: nil
            )
            let f2 = fill(
                execId: "0000e1a7.67501235.01.01", orderId: 202, symbol: "NVDA", conId: 88_001, option: opt,
                day: dec30, hour: 11, minute: 0, signedQuantity: -2, price: dec("3.45"), commission: dec("-1.32"), realizedProfit: dec("210.68")
            )

            let first = try await store.keepFills([f1, f2])
            #expect(first == (2, 0))
            // Same fills again: one row each, zero changes.
            #expect(try await store.keepFills([f1, f2]) == (0, 0))
            #expect(try await store.accounts() == [paper])

            // Commission arrives a moment later on the same revision -> updates row.
            let f1WithComm = fill(
                execId: "0000e1a7.67501234.01.01", orderId: 201, symbol: "NVDA", conId: 4_815_747,
                day: dec30, hour: 10, minute: 15, signedQuantity: dec("5.125"), price: dec("115.1234"), commission: dec("-1.05"), realizedProfit: nil
            )
            #expect(try await store.keepFills([f1WithComm]) == (0, 1))
            // Re-reading without commission on reconnect does NOT wipe the commission.
            #expect(try await store.keepFills([f1]) == (0, 0))

            // Price correction arrives with next revision `.02` -> updates row.
            let f1Corrected = fill(
                execId: "0000e1a7.67501234.01.02", orderId: 201, symbol: "NVDA", conId: 4_815_747,
                day: dec30, hour: 10, minute: 15, signedQuantity: dec("5.125"), price: dec("115.50"), commission: dec("-1.05"), realizedProfit: nil
            )
            #expect(try await store.keepFills([f1Corrected]) == (0, 1))
            // Stale revision `.01` is ignored.
            #expect(try await store.keepFills([f1WithComm]) == (0, 0))

            // Survives close and reopen with exact decimal values.
            await store.close()
            let reloaded = try await store.keptFills(account: paper)
            #expect(reloaded == [f2, f1Corrected])
        }
    }

    @Test("Covered-day rule matches missingDays; rows stay when covered and return on statement removal; removeEverything clears fills too")
    func coveredDaysStatementRemovalAndAccounts() async throws {
        try await withStore { store, _ in
            let dec28 = day(2026, 12, 28)
            let dec30 = day(2026, 12, 30)
            let f28 = fill(execId: "0000e1a7.00000001.01.01", orderId: 10, day: dec28, signedQuantity: 10, price: 100)
            let f30a = fill(execId: "0000e1a7.00000002.01.01", orderId: 20, day: dec30, hour: 10, signedQuantity: 5, price: 115)
            let f30b = fill(execId: "0000e1a7.00000003.01.01", orderId: 21, day: dec30, hour: 15, signedQuantity: 2, price: 116)
            let liveFill = fill(account: live, execId: "0000e1a7.00000009.01.01", orderId: 99, day: dec30, signedQuantity: 4, price: 200)
            _ = try await store.keepFills([f28, f30a, f30b, liveFill])

            // Statement through Dec 30 generated on Dec 30 14:00 EST: Dec 28 is covered, Dec 30 is NOT complete yet!
            let midDay = try statement(
                [
                    Row(symbol: "NVDA", time: "2026-12-28, 10:15:00", quantity: "10", price: "100", commission: "-1"),
                    Row(symbol: "NVDA", time: "2026-12-30, 10:15:00", quantity: "5", price: "115", commission: "-1")
                ],
                period: "December 28, 2026 - December 30, 2026",
                generated: "2026-12-30, 14:00:00 EST"
            )
            _ = try await store.importStatement(midDay)
            // missingDays calls Dec 30 missing (uncovered), Dec 28 covered — uncoveredKeptFills uses the exact same rule.
            #expect(try await store.missingDays(account: paper) == [dec30...dec30])
            #expect(try await store.uncoveredKeptFills(account: paper) == [f30b, f30a])
            // Effective trade count counts Dec 28 (1) + Dec 30 statement (1, deduped with f30a) + f30b (1) = 3, NOT 4.
            #expect(try await store.effectiveTradeCount(account: paper) == 3)
            // All 3 rows remain in `fill` table.
            #expect(try await store.keptFills(account: paper).count == 3)

            // Full statement generated Dec 31 06:00 EST covers Dec 28..Dec 30 completely.
            let full = try statement(
                [
                    Row(symbol: "NVDA", time: "2026-12-28, 10:15:00", quantity: "10", price: "100", commission: "-1"),
                    Row(symbol: "NVDA", time: "2026-12-30, 10:15:00", quantity: "5", price: "115", commission: "-1"),
                    Row(symbol: "NVDA", time: "2026-12-30, 15:15:00", quantity: "2", price: "116", commission: "-1")
                ],
                period: "December 28, 2026 - December 30, 2026",
                generated: "2026-12-31, 06:00:00 EST"
            )
            _ = try await store.importStatement(full)
            #expect(try await store.missingDays(account: paper).isEmpty)
            #expect(try await store.uncoveredKeptFills(account: paper).isEmpty)
            #expect(try await store.keptFills(account: paper).count == 3) // rows stay in table
            #expect(try await store.effectiveTradeCount(account: paper) == 3)
            // Live account is untouched by paper account's statement.
            #expect(try await store.uncoveredKeptFills(account: live) == [liveFill])

            // Removing the covering statement brings back all 3 kept fills!
            let stmt = try #require(try await store.statements(account: paper).first)
            _ = try await store.removeStatement(id: stmt.id, account: paper)
            #expect(try await store.uncoveredKeptFills(account: paper) == [f30b, f30a, f28])

            // removeEverything removes kept fills of paper only, leaving live intact.
            try await store.removeEverything(account: paper)
            #expect(try await store.keptFills(account: paper).isEmpty)
            #expect(try await store.keptFills(account: live) == [liveFill])
        }
    }

    @Test("Version 3 database (migrations 1 to 3 with statements, rate and dividends) migrates to v4 without losing anything")
    func version3DatabaseMigration() async throws {
        try await withStore { store, disk in
            let v3Migrations = [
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
                "ALTER TABLE statement ADD COLUMN rate TEXT;",
                """
                ALTER TABLE statement ADD COLUMN has_dividends INTEGER NOT NULL DEFAULT 0;
                CREATE TABLE dividend (
                    id INTEGER PRIMARY KEY,
                    statement INTEGER NOT NULL REFERENCES statement(id) ON DELETE CASCADE,
                    account TEXT NOT NULL,
                    number INTEGER,
                    kind TEXT NOT NULL,
                    day INTEGER NOT NULL,
                    symbol TEXT NOT NULL,
                    names TEXT NOT NULL,
                    conid INTEGER,
                    amount TEXT NOT NULL
                ) STRICT;
                CREATE INDEX dividend_day ON dividend(account, day);
                CREATE INDEX dividend_statement ON dividend(statement);
                """
            ]
            let legacy = SQLiteDatabase(url: disk.historyDatabaseURL, migrations: v3Migrations, clock: clock)
            let tradeTime = day(2026, 12, 28).easternDate(hour: 10, minute: 0)
            let generated = day(2026, 12, 29).easternDate(hour: 6, minute: 0)
            try legacy.use { connection in
                try connection.transaction {
                    try connection.run(
                        "INSERT INTO statement (account, first_day, last_day, generated, imported, rate, has_dividends) VALUES (?, ?, ?, ?, ?, ?, 1)",
                        [.text("DU0000000"), .integer(20_261_201), .integer(20_261_228),
                         .integer(Int64(generated.timeIntervalSince1970.rounded())),
                         .integer(Int64(generated.timeIntervalSince1970.rounded())), .text("12.4")]
                    )
                    let sid = connection.lastInsertedId
                    try connection.run(
                        """
                        INSERT INTO line (statement, account, cancels, number, time, trade_date, symbol, names, conid, expiry, strike, right,
                            multiplier, quantity, price, amount, commission, profit, codes)
                        VALUES (?, 'DU0000000', 0, 1, ?, 20261228, 'NVDA', '|NVDA|', 4815747, NULL, NULL, NULL, NULL, '10', '100', '-1000', '-1', NULL, 'O')
                        """,
                        [.integer(Int64(sid)), .integer(Int64(tradeTime.timeIntervalSince1970.rounded()))]
                    )
                    try connection.run(
                        """
                        INSERT INTO dividend (statement, account, number, kind, day, symbol, names, conid, amount)
                        VALUES (?, 'DU0000000', 1, 'dividend', 20261215, 'NVDA', '|NVDA|', 4815747, '25.50')
                        """,
                        [.integer(Int64(sid))]
                    )
                }
            }
            legacy.close()

            // Open with current v4 TradeHistoryStore: every existing record survives and kept fills work immediately.
            #expect(try await store.trades(account: paper).count == 1)
            #expect(try await store.returns(account: paper).map(\.percent) == [dec("12.4")])
            #expect(try await store.dividends(account: paper).map(\.amount) == [dec("25.50")])
            let dec30Fill = fill(execId: "0000e1a7.67501234.01.01", orderId: 300, day: day(2026, 12, 30), signedQuantity: 5, price: 115)
            #expect(try await store.keepFills([dec30Fill]) == (1, 0))
            #expect(try await store.uncoveredKeptFills(account: paper) == [dec30Fill])
        }
    }

    @Test("takeIn and putBack treat statements and fills as one atomic change, preserve post-import fills on undo, and count covered fills once")
    func atomicTakeInAndPutBack() async throws {
        try await withStore { mac1, _ in
            try await withStore { mac2, _ in
                let dec28 = day(2026, 12, 28), dec30 = day(2026, 12, 30), dec31 = day(2026, 12, 31)
                let stmt = try statement(
                    [Row(symbol: "NVDA", time: "2026-12-28, 10:15:00", quantity: "10", price: "100", commission: "-1")],
                    period: "December 1, 2026 - December 28, 2026",
                    generated: "2026-12-29, 06:00:00 EST"
                )
                let coveredFill = fill(execId: "0000e1a7.00000001.01.01", orderId: 10, day: dec28, signedQuantity: 10, price: 100)
                let uncoveredFill = fill(execId: "0000e1a7.00000002.01.01", orderId: 20, day: dec30, signedQuantity: 5, price: 115)
                _ = try await mac1.importStatement(stmt)
                _ = try await mac1.keepFills([coveredFill, uncoveredFill])

                let statements = try await mac1.recordedStatements()
                let fills = try await mac1.allKeptFills()
                #expect(fills.count == 2) // includes covered fill

                // Trial on mac2 reports 2 new trades (Dec 28 statement + Dec 30 uncovered fill, NOT 3!) and writes nothing.
                let trial = try await mac2.takeIn(statements, fills: fills, removing: [], isTrial: true)
                #expect(trial.news == [TradeNews(account: paper, new: 2, alreadyThere: 0, changed: 0, takenOut: 0)])
                #expect(try await mac2.recordedStatements().isEmpty)
                #expect(try await mac2.allKeptFills().isEmpty)

                // Real import brings both statements and fills (including coveredFill).
                let taken = try await mac2.takeIn(statements, fills: fills, removing: [])
                #expect(taken.news == [TradeNews(account: paper, new: 2, alreadyThere: 0, changed: 0, takenOut: 0)])
                #expect(try await mac2.allKeptFills().count == 2)
                #expect(try await mac2.uncoveredKeptFills(account: paper) == [uncoveredFill])

                // Second import brings nothing new.
                let again = try await mac2.takeIn(statements, fills: fills, removing: [], isTrial: true)
                #expect(again.news.allSatisfy { $0.isNothingNew })

                // A fill heard on mac2 AFTER the import must stay when the import is undone!
                let afterImportFill = fill(execId: "0000e1a7.00000099.01.01", orderId: 99, day: dec31, signedQuantity: 3, price: 120)
                _ = try await mac2.keepFills([afterImportFill])

                try await mac2.putBack(taken.before)
                #expect(try await mac2.recordedStatements().isEmpty)
                #expect(try await mac2.allKeptFills() == [afterImportFill])
            }
        }
    }

    @Test("5,000 kept fills across a year persist, load and upsert without slowing down")
    func fiveThousandKeptFillsPerformance() async throws {
        try await withStore { store, _ in
            let jan2 = day(2026, 1, 2)
            let batch = (0..<5_000).map { idx in
                fill(
                    execId: String(format: "0000e1a7.%08x.01.01", idx + 1),
                    orderId: idx + 1,
                    symbol: idx.isMultiple(of: 2) ? "NVDA" : "AAPL",
                    conId: idx.isMultiple(of: 2) ? 4_815_747 : 265_598,
                    day: jan2.addingCalendarDays(idx / 20),
                    hour: 10, minute: (idx % 20) * 2,
                    signedQuantity: idx.isMultiple(of: 2) ? 1 : -1,
                    price: 115
                )
            }
            let writeTime = try await ContinuousClock().measure {
                let outcome = try await store.keepFills(batch)
                #expect(outcome == (5_000, 0))
            }
            let readTime = try await ContinuousClock().measure {
                let loaded = try await store.uncoveredKeptFills(account: paper)
                #expect(loaded.count == 5_000)
            }
            let singleFillTime = try await ContinuousClock().measure {
                let one = fill(execId: "0000e1a7.ffffffff.01.01", orderId: 99_999, day: day(2026, 12, 31), signedQuantity: 5, price: 120)
                let singleOutcome = try await store.keepFills([one])
                #expect(singleOutcome == (1, 0))
            }
            #expect(writeTime < .seconds(3), "Writing 5,000 fills took \(writeTime)")
            #expect(readTime < .seconds(1), "Reading 5,000 fills took \(readTime)")
            #expect(singleFillTime < .milliseconds(250), "Writing 1 fill beside 5,000 took \(singleFillTime)")
        }
    }
}
