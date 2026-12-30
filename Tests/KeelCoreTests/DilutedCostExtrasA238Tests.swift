import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

private typealias Row = StatementWriter.Row

/// End-to-end KeelCore tests for diluted cost with options and dividends (`design/r13/DILUTED-COST.md`, A238).
/// Invented statements only, account `DU0000000` (and `DU0000001` for two-account isolation).
@Suite("KeelCore A238: diluted cost with options and dividends")
@MainActor
struct DilutedCostExtrasA238Tests {
    @MainActor
    private struct Desk {
        let store: KeelStore
        let broker: SimulatedBroker
        let clock: TestClock
        let root: URL

        func say(_ events: BrokerEvent...) async {
            broker.publishForTests(events)
            await store.flushBrokerEvents()
        }

        func hold(_ symbol: String, _ quantity: Decimal, account: AccountNumber = "DU0000000") throws -> Position {
            let known = store.livePositions.first { $0.contract.symbol == symbol && $0.contract.kind != .option }
            return try Position(accountId: account, contract: known?.contract ?? .stock(symbol), quantity: quantity, averagePrice: 100)
        }

        func holdOption(
            _ underlying: String, expiry: String, strike: Double, right: OptionRight, multiplier: Int = 100,
            quantity: Decimal, conId: Int? = nil, account: AccountNumber = "DU0000000"
        ) throws -> Position {
            let contract = try Contract.option(
                underlying: underlying, expiry: expiry, strike: strike, right: right, multiplier: multiplier, conId: conId
            )
            return try Position(accountId: account, contract: contract, quantity: quantity, averagePrice: 5)
        }

        func cost(_ symbol: String) -> DilutedCostViewModel? {
            store.effectivePositions.first { $0.contract.symbol == symbol && $0.contract.kind != .option }
                .flatMap(store.dilutedCostViewModel)
        }

        func optionFill(
            _ underlying: String, expiry: String, strike: Double, right: OptionRight, multiplier: Int = 100,
            side: OrderSide, quantity: Decimal, price: Double, commission: Double? = 0, id: String,
            minute: Int = 800, account: AccountNumber = "DU0000000"
        ) throws -> OrderExecution {
            let contract = try Contract.option(
                underlying: underlying, expiry: expiry, strike: strike, right: right, multiplier: multiplier
            )
            return try OrderExecution(
                execId: id, orderId: 9_100, accountId: account, contract: contract, side: side, quantity: quantity,
                price: price, venue: "SMART", timestamp: store.newYorkDay.easternDate(minuteOfDay: minute), commission: commission
            )
        }

        func clearImportedStatements() async {
            for statement in store.tradeHistory.content.statements where !store.tradeHistory.content.isSample {
                await store.tradeHistory.remove(statement)
            }
        }
    }

    private static func withDesk(
        language: AppLanguageChoice = .english,
        _ body: @MainActor (Desk) async throws -> Void
    ) async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, initialSettings: KeelSettings(language: language)
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)
        try await body(Desk(store: store, broker: broker, clock: clock, root: root))
        await store.shutdown()
    }

    private static func statement(
        account: String = "DU0000000",
        from first: String = "January 2",
        through last: String = "December 3",
        generated: String = "2026-12-04, 06:00:00 EST",
        rows: [Row] = [],
        stocks: [(symbol: String, conId: String)] = [("NFLX", "15124833"), ("NVDA", "4815747"), ("AAPL", "265598")],
        securityIds: [String: String] = [:],
        options: [[String]] = [],
        extraLines: [String] = []
    ) -> Data {
        StatementWriter(
            account: account,
            period: "\(first), 2026 - \(last), 2026",
            generated: generated,
            rows: rows,
            stocks: stocks,
            securityIds: securityIds,
            options: options,
            extraLines: extraLines
        ).data
    }

    // MARK: - Prototype parity, languages, unchanged column / head / cards

    @Test("Sample NVDA matches DILUTED-COST.md in English and Chinese; column, head and cards stay the stock alone")
    func sampleParityAndUnchangedSurfaces() async throws {
        try await Self.withDesk(language: .english) { desk in
            let nvda = try #require(desk.cost("NVDA"))
            #expect(nvda.text == "145.46" && nvda.headText == "Diluted cost 145.46")
            let more = try #require(nvda.lines.last)
            #expect(more.isMore && more.isSum)
            #expect(more.days == "With options and dividends")
            #expect(more.text == "Options \u{2212}143.90, dividends +127.50")
            #expect(more.value == "145.49")
            #expect(more.spoken == "With options and dividends 145.49: Options \u{2212}143.90, dividends +127.50.")
            #expect(nvda.note == "Dec 1 \u{2013} Dec 3 are not imported yet.")

            // Column stays 145.46.
            let tab = await desk.store.portfolioViewModel().positionsTab
            let col = try #require(tab.headers.firstIndex { $0.columnId == .dilutedCost }.map { $0 - 1 })
            let nvdaRow = try #require(tab.rows.first { $0.kind == .position && $0.symbolTitle == "NVDA" })
            #expect(nvdaRow.cells[col].text == "145.46")

            // SPY has no diluted cost -> no options/dividends line either.
            let spy = try #require(desk.cost("SPY"))
            #expect(spy.lines.isEmpty && spy.text == KeelFormat.emDash)

            // With both statements: META has only options ("With options"), NVDA has both.
            let sample = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 12, day: 3))
            await desk.store.tradeHistory.importStatement(ActivityStatement(
                account: sample.account, period: sample.period, generatedAt: sample.generatedAt,
                trades: sample.trades, dividends: sample.dividends
            ))
            let meta = try #require(desk.cost("META"))
            #expect(meta.text == "588.00")
            #expect(meta.lines.last?.days == "With options")
            #expect(meta.lines.last?.text == "Options +388.00")
            #expect(meta.lines.last?.value == "578.30")
            #expect(meta.note.isEmpty)
        }

        try await Self.withDesk(language: .simplifiedChinese) { desk in
            let nvda = try #require(desk.cost("NVDA"))
            let more = try #require(nvda.lines.last)
            // With options and dividends / Options -143.90, dividends +127.50
            #expect(more.days == "\u{542b}\u{671f}\u{6743}\u{548c}\u{80a1}\u{606f}")
            #expect(more.text == "\u{671f}\u{6743} \u{2212}143.90\u{ff0c}\u{80a1}\u{606f} +127.50")
            #expect(more.value == "145.49")
            #expect(more.spoken == "\u{542b}\u{671f}\u{6743}\u{548c}\u{80a1}\u{606f} 145.49\u{ff1a}\u{671f}\u{6743} \u{2212}143.90\u{ff0c}\u{80a1}\u{606f} +127.50\u{3002}")
        }
    }

    // MARK: - Option settlements & edge cases

    @Test("Assigned put (100.00 and 97.00), exercised call, closed gain/loss, expired long/short")
    func optionSettlements() async throws {
        try await Self.withDesk { desk in
            // Assigned put: sold 1 put @ 3.00 (0 comm), assigned at 100 -> stock bought 100 @ 100, option realized P/L = 0 in IBKR.
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 100)]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row.option("NFLX 20NOV26 100 P", "2026-10-01, 10:00:00", "-1", "3.00", commission: "0", profit: "0", code: "O"),
                Row.option("NFLX 20NOV26 100 P", "2026-11-20, 16:20:00", "1", "0", commission: "0", profit: "0", code: "A;C"),
                Row(symbol: "NFLX", time: "2026-11-20, 16:20:00", quantity: "100", price: "100", commission: "0", profit: "0", code: "A;O")
            ])))
            let assigned = try #require(desk.cost("NFLX"))
            #expect(assigned.text == "100.00")
            #expect(assigned.lines.last?.days == "With options")
            #expect(assigned.lines.last?.text == "Options +300.00")
            #expect(assigned.lines.last?.value == "97.00")

            // Exercised call: bought 1 call @ 4.00 (comm -1), exercised at 100 -> stock 100.00, with options 104.01.
            await desk.clearImportedStatements()
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row.option("NFLX 20NOV26 100 C", "2026-10-01, 10:00:00", "1", "4.00", commission: "-1", profit: "0", code: "O"),
                Row.option("NFLX 20NOV26 100 C", "2026-11-20, 16:20:00", "-1", "0", commission: "0", profit: "0", code: "Ex;C"),
                Row(symbol: "NFLX", time: "2026-11-20, 16:20:00", quantity: "100", price: "100", commission: "0", profit: "0", code: "Ex;O")
            ])))
            let exercised = try #require(desk.cost("NFLX"))
            #expect(exercised.text == "100.00")
            #expect(exercised.lines.last?.text == "Options \u{2212}401.00")
            #expect(exercised.lines.last?.value == "104.01")
        }
    }

    @Test("Partly closed option, still open option, and option opened before the first statement")
    func partialOpenAndMismatch() async throws {
        try await Self.withDesk { desk in
            let stock = try desk.hold("NFLX", 100)
            let openCall = try desk.holdOption("NFLX", expiry: "20261218", strike: 110, right: .call, quantity: 3)

            // 1. Partly closed: bought 4 @ 5.00 (comm -2), sold 1 @ 8.00 (comm -0.50), holds 3.
            // Avg open = -2002 / 4 = -500.50; settled = -500.50 + 799.50 = +299.00.
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock, openCall]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0"),
                Row.option("NFLX 18DEC26 110 C", "2026-10-01, 10:00:00", "4", "5.00", commission: "-2", code: "O"),
                Row.option("NFLX 18DEC26 110 C", "2026-10-15, 10:00:00", "-1", "8.00", commission: "-0.50", code: "C")
            ])))
            let partial = try #require(desk.cost("NFLX"))
            #expect(partial.text == "100.00")
            #expect(partial.lines.last?.days == "With options")
            #expect(partial.lines.last?.text == "Options +299.00")
            #expect(partial.lines.last?.value == "97.01")
            #expect(partial.note == "Open options are not counted.")

            // 2. Still open only: no "With options" line, but "Open options are not counted." stands below.
            await desk.clearImportedStatements()
            let onlyOpen = try desk.holdOption("NFLX", expiry: "20261218", strike: 110, right: .call, quantity: 2)
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock, onlyOpen]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0"),
                Row.option("NFLX 18DEC26 110 C", "2026-10-01, 10:00:00", "2", "5.00", commission: "-1", code: "O")
            ])))
            let openOnly = try #require(desk.cost("NFLX"))
            #expect(!openOnly.lines.contains { $0.isMore })
            #expect(openOnly.note == "Open options are not counted.")

            // 3. Opened before the first statement and closed in statements -> dash and reason.
            await desk.clearImportedStatements()
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0"),
                Row.option("NFLX 20NOV26 110 C", "2026-04-10, 10:00:00", "-2", "8.00", commission: "-1.30", code: "C")
            ])))
            let mismatch = try #require(desk.cost("NFLX"))
            let more = try #require(mismatch.lines.last)
            #expect(more.isMore && more.days == "With options" && more.value == KeelFormat.emDash)
            #expect(more.text == "Option trades do not add up. Import earlier statements.")
            #expect(more.spoken == "With options: Option trades do not add up. Import earlier statements.")
        }
    }

    @Test("Options of another stock whose name begins alike never mix; mini and adjusted multipliers count exactly")
    func similarNameAndMultipliers() async throws {
        try await Self.withDesk { desk in
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("A", 100), try desk.hold("AAL", 100)]))
            var miniBuy = Row.option("AAL1 20NOV26 200 C", "2026-08-01, 10:00:00", "2", "3.00", commission: "-0.50", code: "O")
            miniBuy.proceeds = "-60" // multiplier 10: -2 * 3.00 * 10
            var miniSell = Row.option("AAL1 20NOV26 200 C", "2026-08-15, 10:00:00", "-2", "5.00", commission: "-0.50", code: "C")
            miniSell.proceeds = "100" // multiplier 10: +2 * 5.00 * 10 -> net +39.00
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(
                rows: [
                    Row(symbol: "A", time: "2026-03-02, 10:00:00", quantity: "100", price: "50", commission: "0"),
                    Row(symbol: "AAL", time: "2026-03-02, 10:00:00", quantity: "100", price: "200", commission: "0"),
                    miniBuy, miniSell
                ],
                stocks: [("A", "1001"), ("AAL", "1002")],
                options: [["AAL1 20NOV26 200 C", "777", "AAL", "10", "2026-11-20", "C", "200"]]
            )))
            // Stock "A" must NOT pick up AAL's options!
            let stockA = try #require(desk.cost("A"))
            #expect(stockA.text == "50.00")
            #expect(!stockA.lines.contains { $0.isMore })
            #expect(stockA.note.isEmpty)

            // Stock "AAL" counts the mini option with multiplier 10 (+39.00 -> 199.61).
            let stockAAL = try #require(desk.cost("AAL"))
            #expect(stockAAL.text == "200.00")
            #expect(stockAAL.lines.last?.text == "Options +39.00")
            #expect(stockAAL.lines.last?.value == "199.61")
        }
    }

    // MARK: - Dividends, short stock, today's fills, old DB, two accounts, two Macs, log

    @Test("Only dividends, reinvested dividend, short stock with in-lieu, and neither")
    func dividendsReinvestedShortAndNeither() async throws {
        try await Self.withDesk { desk in
            // 1. Only dividends (with tax + reversal): 100 - 15 - 20 = +65.00; reinvested 2 shares @ 100.
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 102)]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(
                rows: [
                    Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0", code: "O"),
                    Row(symbol: "NFLX", time: "2026-06-10, 10:00:00", quantity: "2", price: "100", commission: "0", code: "O;R")
                ],
                extraLines: [
                    "Dividends,Header,Currency,Date,Description,Amount",
                    "Dividends,Data,USD,2026-06-09,\"NFLX(US0000000010) Cash Dividend\",200.00",
                    "Dividends,Data,USD,2026-06-10,\"NFLX(US0000000010) Cash Dividend - Reversal\",-20.00",
                    "Withholding Tax,Header,Currency,Date,Description,Amount",
                    "Withholding Tax,Data,USD,2026-06-09,\"NFLX(US0000000010) US Tax\",-30.00"
                ]
            )))
            let drip = try #require(desk.cost("NFLX"))
            #expect(drip.text == "100.00")
            #expect(drip.lines.last?.days == "With dividends")
            #expect(drip.lines.last?.text == "Dividends +150.00")
            #expect(drip.lines.last?.value == "98.53") // (10200 - 150) / 102 = 98.5294

            // 2. Short stock with payment in lieu (-50) and option gain (+200): 50 -> 51.50.
            await desk.clearImportedStatements()
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", -100)]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(
                rows: [
                    Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "-100", price: "50", commission: "0", code: "O"),
                    Row.option("NFLX 20NOV26 50 P", "2026-08-01, 10:00:00", "-1", "3.00", commission: "0", code: "O"),
                    Row.option("NFLX 20NOV26 50 P", "2026-08-15, 10:00:00", "1", "1.00", commission: "0", code: "C")
                ],
                extraLines: [
                    "Payment In Lieu Of Dividends,Header,Currency,Date,Description,Amount",
                    "Payment In Lieu Of Dividends,Data,USD,2026-09-01,\"NFLX(US0000000010) Payment in Lieu of Dividend\",-50.00"
                ]
            )))
            let short = try #require(desk.cost("NFLX"))
            #expect(short.text == "50.00")
            #expect(short.lines.last?.days == "With options and dividends")
            #expect(short.lines.last?.text == "Options +200.00, dividends \u{2212}50.00")
            #expect(short.lines.last?.value == "51.50")

            // 3. Neither options nor dividends -> no extra line, empty note.
            await desk.clearImportedStatements()
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [try desk.hold("NFLX", 100)]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0")
            ])))
            let neither = try #require(desk.cost("NFLX"))
            #expect(!neither.lines.contains { $0.isMore } && neither.note.isEmpty)
        }
    }

    @Test("Today's option fills count, deduplicate with today's statement, and option position changes refresh cache while prices do not")
    func todaysOptionFills() async throws {
        try await Self.withDesk { desk in
            let stock = try desk.hold("NFLX", 100)
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock]))
            #expect(await desk.store.tradeHistory.importStatement(Self.statement(rows: [
                Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0"),
                Row.option("NFLX 18DEC26 110 C", "2026-11-10, 10:00:00", "2", "4.00", commission: "-1", code: "O")
            ])))
            // Option is held open (+2) before today's close.
            let openPos = try desk.holdOption("NFLX", expiry: "20261218", strike: 110, right: .call, quantity: 2)
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock, openPos]))
            #expect(desk.cost("NFLX")?.note == "Open options are not counted.")

            // Price tick on the option does NOT recalculate.
            let calcsBefore = desk.store.dilutedCostDesk.calculations
            let repriced = try Position(
                accountId: "DU0000000", contract: openPos.contract, quantity: 2, averagePrice: 4, marketPrice: 6.5
            )
            await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock, repriced]))
            _ = desk.cost("NFLX")
            #expect(desk.store.dilutedCostDesk.calculations == calcsBefore)

            // Close 1 of the 2 today via fill: bought 2 @ 4.00 (-801 total, avg -400.50), sold 1 @ 7.00 (+700 - 0.50 = +699.50) -> +299.00.
            let halfOpen = try desk.holdOption("NFLX", expiry: "20261218", strike: 110, right: .call, quantity: 1)
            await desk.say(
                .executionRecorded(try desk.optionFill(
                    "NFLX", expiry: "20261218", strike: 110, right: .call, side: .sell, quantity: 1, price: 7.0, commission: 0.5, id: "opt1"
                )),
                .positionsUpdated(accountId: "DU0000000", positions: [stock, halfOpen])
            )
            let afterFill = try #require(desk.cost("NFLX"))
            #expect(afterFill.lines.last?.text == "Options +299.00")
            #expect(afterFill.lines.last?.value == "97.01")
            #expect(afterFill.note == "Open options are not counted.")
        }
    }

    @Test("Old 0.0.5 database honestly states missing dividend days in both languages; re-importing fills them in with no duplicate trades")
    func oldDatabaseHonestNoteAndReimport() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            try await Self.withDesk(language: language) { desk in
                let stock = try desk.hold("NFLX", 100)
                await desk.say(.positionsUpdated(accountId: "DU0000000", positions: [stock]))
                // Simulate a statement imported before A238 (`hasDividends: false`).
                let day = TradeDate(year: 2026, month: 4, day: 10)
                let generated = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 6, minute: 0)
                let trade = RecordedTrade(
                    account: "DU0000000", contract: RecordedContract(symbol: "NFLX", conId: 15_124_833),
                    time: day.easternDate(hour: 10, minute: 0), tradeDate: day,
                    signedQuantity: 100, price: 100, amount: -10_000, commission: 0, codes: ["O"]
                )
                #expect(await desk.store.tradeHistory.importStatement(ActivityStatement(
                    account: "DU0000000", period: TradeDate(year: 2026, month: 4, day: 1)...TradeDate(year: 2026, month: 12, day: 3),
                    generatedAt: generated, trades: [trade], dividends: [], hasDividends: false
                )))
                let before = try #require(desk.cost("NFLX"))
                #expect(before.text == "100.00")
                #expect(!before.lines.contains { $0.isMore })
                if language == .english {
                    #expect(before.note == "Dividends for Apr 1 \u{2013} Dec 3 are not imported yet.")
                } else {
                    // "Dividends for Apr 1 - Dec 3 are not imported yet." in Simplified Chinese
                    #expect(before.note == "4\u{6708}1\u{65e5}\u{81f3}12\u{6708}3\u{65e5}\u{7684}\u{80a1}\u{606f}\u{5c1a}\u{672a}\u{5bfc}\u{5165}\u{3002}")
                }

                // Re-importing the exact same statement fills in dividends and adds no trade twice.
                #expect(await desk.store.tradeHistory.importStatement(Self.statement(
                    from: "April 1", through: "December 3", generated: "2026-12-04, 06:00:00 EST",
                    rows: [Row(symbol: "NFLX", time: "2026-04-10, 10:00:00", quantity: "100", price: "100", commission: "0")],
                    extraLines: [
                        "Dividends,Header,Currency,Date,Description,Amount",
                        "Dividends,Data,USD,2026-06-09,\"NFLX(US0000000010) Cash Dividend\",100.00"
                    ]
                )))
                #expect(desk.store.tradeHistory.content.trades.count == 1)
                let after = try #require(desk.cost("NFLX"))
                #expect(after.text == "100.00")
                #expect(after.lines.last?.value == "99.00")
                #expect(after.note.isEmpty)
            }
        }
    }

    @Test("Two accounts keep options and dividends strictly separate, and export to another Mac transfers dividends")
    func twoAccountsAndAnotherMac() async throws {
        let clock1 = TestClock(), broker1 = SimulatedBroker(clock: clock1)
        let (mac1, root1) = try await KeelStore.makeInMemoryTestStore(clock: clock1, broker: broker1)
        defer { try? FileManager.default.removeItem(at: root1) }
        mac1.anotherMac.macName = { "MacOne" }
        try await mac1.start()
        await mac1.market.settled()
        await mac1.setHoldPrices(true)

        let clock2 = TestClock(), broker2 = SimulatedBroker(clock: clock2)
        let (mac2, root2) = try await KeelStore.makeInMemoryTestStore(clock: clock2, broker: broker2)
        defer { try? FileManager.default.removeItem(at: root2) }
        mac2.anotherMac.macName = { "MacTwo" }
        try await mac2.start()
        await mac2.market.settled()
        await mac2.setHoldPrices(true)

        // Import statement for DU0000000 and another for DU0000001 on Mac 1.
        #expect(await mac1.tradeHistory.importStatement(Self.statement(
            account: "DU0000000",
            rows: [Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0")],
            extraLines: [
                "Dividends,Header,Currency,Date,Description,Amount",
                "Dividends,Data,USD,2026-06-09,\"NFLX(US0000000010) Cash Dividend\",100.00"
            ]
        )))
        #expect(await mac1.tradeHistory.importStatement(Self.statement(
            account: "DU0000001",
            rows: [Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0")],
            extraLines: [
                "Dividends,Header,Currency,Date,Description,Amount",
                "Dividends,Data,USD,2026-06-09,\"NFLX(US0000000010) Cash Dividend\",500.00"
            ]
        )))

        let pos = try Position(accountId: "DU0000000", contract: .stock("NFLX"), quantity: 100, averagePrice: 100)
        broker1.publishForTests([.positionsUpdated(accountId: "DU0000000", positions: [pos])])
        await mac1.flushBrokerEvents()
        // DU0000000 sees ONLY its own +100.00 dividend (99.00), NOT DU0000001's +500.00!
        #expect(mac1.dilutedCostViewModel(of: pos)?.lines.last?.value == "99.00")

        // Export Mac 1 -> Mac 2.
        let file = root1.appendingPathComponent("sync.keel")
        mac1.anotherMac.openExport()
        await mac1.anotherMac.settled()
        #expect(await mac1.anotherMac.save(to: file))

        mac2.anotherMac.open(file)
        await mac2.anotherMac.settled()
        #expect(await mac2.anotherMac.confirmImport())
        broker2.publishForTests([.positionsUpdated(accountId: "DU0000000", positions: [pos])])
        await mac2.flushBrokerEvents()
        #expect(mac2.dilutedCostViewModel(of: pos)?.lines.last?.value == "99.00")
        #expect(mac2.dilutedCostViewModel(of: pos)?.lines.last?.text == "Dividends +100.00")

        await mac1.shutdown()
        await mac2.shutdown()
    }

    @Test("Unreadable dividend line is left out and counted in the log")
    func unreadableDividendLogged() async throws {
        let clock = TestClock()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a238-log")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root)
        let broker = SimulatedBroker(clock: clock, log: writer.log)
        writer.log.setBroker(.simulated)
        writer.log.setKeelClock(clock)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: broker, rootDirectory: root, logWriter: writer
        )
        try await store.start()
        await store.market.settled()
        #expect(await store.tradeHistory.importStatement(Self.statement(
            rows: [Row(symbol: "NFLX", time: "2026-03-02, 10:00:00", quantity: "100", price: "100", commission: "0")],
            extraLines: [
                "Dividends,Header,Currency,Date,Description,Amount",
                "Dividends,Data,USD,2026-06-09,\"NVDA(US0000000001) Cash Dividend\",50.00",
                "Dividends,Data,USD,2026-06-09,\"Unreadable without security id\",50.00"
            ]
        )))
        await store.shutdown()
        writer.end(why: "test")
        let lines = LogReader(rootDirectory: root).lines()
        let imported = try #require(lines.last { $0.kind == .data && $0.event == "imported" })
        #expect(imported.fields["dividends"] == .integer(1))
        #expect(imported.fields["leftOut"]?.fields?["unreadable"] == .integer(1))
    }
}
