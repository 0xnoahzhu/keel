import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// End-to-end `KeelStore` tests for kept fills (`A247` P1–P7): restart, midnight, 8:00 PM roll, commission after midnight,
/// corrections, reconnect, multi-part incomplete statement, short position, settled options, closed-while-traded dash,
/// immediate quit, simulated isolation, two accounts, refusing DB, logs, and performance.
@Suite("KeelCore A247: kept fills in diluted cost, history, preview, cards and logs")
@MainActor
struct KeptFillsA247Tests {
    private typealias Row = StatementWriter.Row

    private static let account = OtherMarketBroker.accountId
    private static let liveAccount = AccountNumber(written: "U0000000")
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static let qrnx = OtherMarketBroker.contract(for: "QRNX")

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate { TradeDate(year: y, month: m, day: d) }

    private static func makeStore(
        root: URL,
        now: Date,
        language: AppLanguageChoice = .english,
        logWriter: LogWriter? = nil,
        executions: [OrderExecution] = [],
        positions: [Position] = []
    ) async throws -> (store: KeelStore, broker: OtherMarketBroker, clock: TestClock) {
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        await broker.setExecutions(executions)
        await broker.setPositions(positions)
        let (store, _) = try await KeelStore.makeIsolated(
            broker: broker,
            clock: clock,
            rootDirectory: root,
            logWriter: logWriter,
            initialSettings: KeelSettings(language: language)
        )
        return (store, broker, clock)
    }

    private static func statementData(
        _ rows: [Row],
        period: String,
        generated: String,
        account: AccountNumber = OtherMarketBroker.accountId,
        stocks: [(symbol: String, conId: String)] = [("ZZTA", "910001"), ("QRNX", "910002")],
        options: [[String]] = []
    ) -> Data {
        StatementWriter(account: account.text, period: period, generated: generated, rows: rows, stocks: stocks, options: options).data
    }

    private static func pos(_ contract: Contract, qty: Decimal, avg: Double, account: AccountNumber = OtherMarketBroker.accountId) throws -> Position {
        try Position(id: contract.id, accountId: account, contract: contract, quantity: qty, averagePrice: avg, marketPrice: avg, unrealizedPnL: 0)
    }

    private static func exec(
        _ id: String,
        orderId: Int = 701,
        clientId: Int = 0,
        account: AccountNumber = OtherMarketBroker.accountId,
        contract: Contract = OtherMarketBroker.contract(for: "ZZTA"),
        side: OrderSide = .buy,
        qty: Decimal,
        price: Double,
        at timestamp: Date,
        commission: Double? = 1.0,
        realizedPnL: Double? = nil
    ) throws -> OrderExecution {
        try OrderExecution(
            execId: id, orderId: orderId, clientId: clientId, accountId: account, contract: contract,
            side: side, quantity: qty, price: price, venue: "NYSE", timestamp: timestamp,
            commission: commission, realizedPnL: realizedPnL
        )
    }

    // MARK: - Brief's Core Example Over Restart (P1, P3, P4, P5, P6, P7)

    @Test("Statement to Dec 28 (10 shares), buy 5 on Dec 30 @ 115.00; on Dec 31 after restart 15 are held -> diluted cost over all 15, History, Peek, Card, timeline marks, and Filled stays today only")
    func coreExampleOverRestart() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-core-restart")
        defer { try? FileManager.default.removeItem(at: root) }
        let dec28 = Self.day(2026, 12, 28)
        let dec30 = Self.day(2026, 12, 30)
        let dec31 = Self.day(2026, 12, 31)

        // Day 1 (Dec 30): statement through Dec 28 with 10 shares @ 100.00 (no commission); buy 5 more @ 115.00 (no commission) + sell 2 QRNX closing trade for card test.
        let log1Root = root.appendingPathComponent("log-run-1")
        try FileManager.default.createDirectory(at: log1Root, withIntermediateDirectories: true)
        let log1 = LogWriter(rootDirectory: log1Root, macClock: TestClock(now: dec30.easternDate(hour: 11, minute: 0)))
        let (store1, broker1, _) = try await Self.makeStore(
            root: root,
            now: dec30.easternDate(hour: 11, minute: 0),
            logWriter: log1,
            positions: [try Self.pos(Self.zzta, qty: 10, avg: 100), try Self.pos(Self.qrnx, qty: 2, avg: 200)]
        )
        try await store1.start()
        let stmt = Self.statementData(
            [
                Row(symbol: "ZZTA", time: "2026-12-28, 10:15:00", quantity: "10", price: "100", commission: "0"),
                Row(symbol: "QRNX", time: "2026-12-28, 10:20:00", quantity: "2", price: "200", commission: "0")
            ],
            period: "December 1, 2026 - December 28, 2026",
            generated: "2026-12-29, 06:00:00 EST"
        )
        #expect(await store1.tradeHistory.importStatement(stmt))

        // Real connection receives fills (including one from another program with clientId != 0).
        let buy5 = try Self.exec(
            "0000e1a7.67501234.01.01", orderId: 0, clientId: 7, contract: Self.zzta, side: .buy, qty: 5, price: 115.00,
            at: dec30.easternDate(hour: 10, minute: 30), commission: 0
        )
        let sell2 = try Self.exec(
            "0000e1a7.67501235.01.01", orderId: 702, contract: Self.qrnx, side: .sell, qty: 2, price: 215.00,
            at: dec30.easternDate(hour: 10, minute: 45), commission: 1.0, realizedPnL: 29.0
        )
        await broker1.emit(.executionRecorded(buy5))
        await broker1.emit(.executionRecorded(sell2))
        await broker1.setPositions([try Self.pos(Self.zzta, qty: 15, avg: 105)])
        await broker1.emit(.positionsUpdated(accountId: Self.account, positions: [try Self.pos(Self.zzta, qty: 15, avg: 105)]))
        await store1.flushBrokerEvents()
        await store1.shutdown()

        // Verify P7 log: `data` `kept-fills` logged counts only, NEVER prices or quantities.
        log1.writeWhatWaits()
        let keptLogs = LogReader(rootDirectory: log1Root).lines(run: log1.run, kind: .data, event: "kept-fills")
        #expect(!keptLogs.isEmpty)
        for entry in keptLogs {
            #expect(entry["new"] != nil && entry["changed"] != nil)
            let fieldKeys = Set(entry.fields.map(\.key))
            #expect(fieldKeys == ["new", "changed"])
            let rendered = entry.fields.map { "\($0.key)=\($0.value.plain ?? "")" }.joined(separator: ",")
            #expect(!rendered.contains("115") && !rendered.contains("215"))
        }

        // Day 2 (Dec 31, after restart): IB Gateway gives NO fills for Dec 31, 15 ZZTA held.
        let log2Root = root.appendingPathComponent("log-run-2")
        try FileManager.default.createDirectory(at: log2Root, withIntermediateDirectories: true)
        let log2 = LogWriter(rootDirectory: log2Root, macClock: TestClock(now: dec31.easternDate(hour: 10, minute: 0)))
        let (store2, _, _) = try await Self.makeStore(
            root: root,
            now: dec31.easternDate(hour: 10, minute: 0),
            logWriter: log2,
            executions: [],
            positions: [try Self.pos(Self.zzta, qty: 15, avg: 105)]
        )
        try await store2.start()
        await store2.tradeHistory.load()

        // Diluted cost over all 15 shares: (10*100 + 5*115) / 15 = 1575 / 15 = 105.00!
        let zztaPos = try #require(store2.effectivePositions.first { $0.contract.symbol == "ZZTA" })
        let costVM = try #require(store2.dilutedCostViewModel(of: zztaPos))
        #expect(costVM.text == "105.00")
        #expect(costVM.headText == "Diluted cost 105.00")
        #expect(costVM.reason == nil)
        #expect(costVM.since == "Since Dec 1, 2026, commissions included")
        // P6: days without a statement are still honestly named as not imported.
        #expect(costVM.note == "Dec 29 \u{2013} Dec 30 are not imported yet.")

        // Portfolio › Filled stays today (Dec 31) only -> empty!
        let portfolio = await store2.portfolioViewModel()
        #expect(portfolio.filledTab.isEmpty)

        // History page shows all 4 trades (2 statement + 2 kept fills from Dec 30), sums, days, and marks on Dec 30.
        let historyVM = store2.tradeHistory.viewModel(localizer: store2.localizer)
        #expect(historyVM.rowCount == 4)
        #expect(historyVM.tiles[0].value == "+29.00")
        #expect(historyVM.tiles[3].value == "4")
        #expect(historyVM.missingText == "Dec 29 \u{2013} Dec 30 are not imported yet.")
        #expect(historyVM.tradeDays.contains(dec28) && historyVM.tradeDays.contains(dec30))

        // Timeline / chart marks on Dec 30 include both kept fills!
        let dec30Events = store2.replayEngine.source?.replayEvents(on: dec30) ?? []
        #expect(dec30Events.filter { $0.kind == .fill }.count == 2)

        // Clicking the Dec 30 kept fill opens its Peek preview (with honest kept-fill source) and its result card!
        let dec30Selection = historyVM.selection(0) // newest is Dec 30 10:45 sell2 QRNX
        guard case .trade(let sell2Id) = dec30Selection else {
            Issue.record("Expected .trade selection for kept fill after restart, got \(dec30Selection)")
            return
        }
        #expect(store2.tradeHistory.isKeptFill(sell2Id))
        store2.setSelection(dec30Selection)
        await store2.navigate(to: .history)
        store2.openPeek()
        let peek = store2.peekPanelViewModel()
        #expect(peek.kind == .fill)
        #expect(peek.footer.text == store2.localizer.string("history.source.keptFill"))
        #expect(peek.footer.text != store2.localizer.string("history.source"))

        // Result card works for the closing kept fill after restart!
        #expect(store2.cards.hasCard(sell2Id))
        store2.cards.open(about: .trade(sell2Id))
        let card = try #require(store2.cards.model())
        #expect(card.page.card.title == "QRNX")

        // Verify P7 `data` `history` log includes `keptFills` count (= 2).
        log2.writeWhatWaits()
        let historyLog = try #require(LogReader(rootDirectory: log2Root).lines(run: log2.run, kind: .data, event: "history").last)
        #expect(historyLog["keptFills"] == .integer(2))

        await store2.shutdown()
    }

    // MARK: - Commission After Midnight, Corrections, Reconnect, 8 PM & Midnight Roll, Offline (P1, P4)

    @Test("Commission after midnight, price correction, reconnect replay, midnight & 8 PM roll, and pre-connection count")
    func midnightCommissionCorrectionReconnectAndOffline() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let dec30 = Self.day(2026, 12, 30)
        let dec31 = Self.day(2026, 12, 31)

        // Start at Dec 30 7:55 PM ET (just before 8:00 PM trade-date roll) with an initial fill from readAccount!
        let eveningFill = try Self.exec(
            "0000e1a7.67501111.01.01", orderId: 11, contract: Self.zzta, side: .buy, qty: 10, price: 100.0,
            at: dec30.easternDate(hour: 19, minute: 50), commission: nil
        )
        let (store, broker, clock) = try await Self.makeStore(
            root: root,
            now: dec30.easternDate(hour: 19, minute: 55),
            executions: [eveningFill],
            positions: [try Self.pos(Self.zzta, qty: 10, avg: 100)]
        )
        try await store.start()
        await store.tradeHistory.finishPendingWrites()
        #expect(try await store.tradeHistory.database.keptFills(account: Self.account).count == 1)

        // Cross 8:00 PM ET (trade date becomes Dec 31): buy 5 more at 8:05 PM without commission yet.
        clock.setWallClock(to: dec30.easternDate(hour: 20, minute: 5))
        let after8pm = try Self.exec(
            "0000e1a7.67502222.01.01", orderId: 12, contract: Self.zzta, side: .buy, qty: 5, price: 115.0,
            at: dec30.easternDate(hour: 20, minute: 5), commission: nil
        )
        await broker.setExecutions([after8pm, eveningFill])
        await broker.emit(.executionRecorded(after8pm))
        await broker.setPositions([try Self.pos(Self.zzta, qty: 15, avg: 105)])
        await broker.emit(.positionsUpdated(accountId: Self.account, positions: [try Self.pos(Self.zzta, qty: 15, avg: 105)]))
        await store.flushBrokerEvents()
        await store.tradeHistory.finishPendingWrites()

        let zztaPos = try #require(store.effectivePositions.first { $0.contract.symbol == "ZZTA" })
        #expect(store.dilutedCostViewModel(of: zztaPos)?.text == "105.00")

        // Cross midnight into Dec 31: `readTodaysLists` drops Dec 30 7:50 PM fill from `liveExecutions`; sum must NOT change!
        clock.setWallClock(to: dec31.easternDate(hour: 0, minute: 1))
        await broker.setExecutions([after8pm])
        await store.readTodaysLists()
        #expect(store.dilutedCostViewModel(of: zztaPos)?.text == "105.00")

        // Commission for the earlier fill arrives AFTER midnight via `executionUpdated` -> updates row and diluted cost!
        let eveningWithComm = try Self.exec(
            "0000e1a7.67501111.01.01", orderId: 11, contract: Self.zzta, side: .buy, qty: 10, price: 100.0,
            at: dec30.easternDate(hour: 19, minute: 50), commission: 15.0
        )
        await broker.emit(.executionUpdated(eveningWithComm))
        await store.flushBrokerEvents()
        await store.tradeHistory.finishPendingWrites()
        // (10*100 + 15 + 5*115) / 15 = 1590 / 15 = 106.00
        #expect(store.dilutedCostViewModel(of: zztaPos)?.text == "106.00")

        // Price correction arrives on `after8pm` with revision `.02` (price 118.00 instead of 115.00) -> updates row!
        let after8pmCorrected = try Self.exec(
            "0000e1a7.67502222.01.02", orderId: 12, contract: Self.zzta, side: .buy, qty: 5, price: 118.0,
            at: dec30.easternDate(hour: 20, minute: 5), commission: 0.0
        )
        await broker.emit(.executionUpdated(after8pmCorrected))
        await store.flushBrokerEvents()
        await store.tradeHistory.finishPendingWrites()
        // (10*100 + 15 + 5*118) / 15 = 1605 / 15 = 107.00
        #expect(store.dilutedCostViewModel(of: zztaPos)?.text == "107.00")

        // Lost connection and reconnect reading the same fill again -> still 2 rows in DB and exact same sum!
        await broker.emit(.connectionChanged(.reconnecting(lostAt: clock.now, attempt: 1)))
        await store.flushBrokerEvents()
        #expect(store.dilutedCostViewModel(of: zztaPos)?.text == "107.00")
        await broker.emit(.connectionChanged(.connected(
            accountId: Self.account, mode: .paper, serverVersion: 228, readOnly: false, farms: []
        )))
        await broker.emit(.executionUpdated(after8pmCorrected))
        await broker.emit(.outageRecovered(BrokerOutageRecoverySummary(
            lostAt: clock.now, restoredAt: clock.now.addingTimeInterval(5), backfilledBarsCount: 0, missedFillsCount: 0, subscriptionsPreservedByGateway: true
        )))
        await store.flushBrokerEvents()
        await store.tradeHistory.finishPendingWrites()
        #expect(try await store.tradeHistory.database.keptFills(account: Self.account).count == 2)
        #expect(store.dilutedCostViewModel(of: zztaPos)?.text == "107.00")
        await store.shutdown()

        // Restart WITHOUT connecting (`open()` only): kept fills of today (Dec 31 tradeDate) AND earlier days count on History!
        let (offlineStore, _, _) = try await Self.makeStore(root: root, now: dec31.easternDate(hour: 9, minute: 0))
        await offlineStore.open()
        await offlineStore.tradeHistory.load()
        let offlineVM = offlineStore.tradeHistory.viewModel(localizer: offlineStore.localizer)
        #expect(offlineStore.isAwaitingFirstConnection)
        #expect(offlineVM.rowCount == 2)
        #expect(offlineVM.tiles[3].value == "2")
        await offlineStore.shutdown()
    }

    // MARK: - Statement Coverage, Incomplete Mid-Day Multi-Part Order, and Removal (P3)

    @Test("Incomplete statement with multi-part order deduplicates once; full statement covers day; removing statement restores kept fills")
    func incompleteStatementAndRemoval() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-stmt-parts")
        defer { try? FileManager.default.removeItem(at: root) }
        let dec30 = Self.day(2026, 12, 30)
        let dec31 = Self.day(2026, 12, 31)

        // Record a 3-part order on Dec 30: parts 1 & 2 at 10:00 (4 + 6 = 10 @ 115), part 3 at 15:00 (5 @ 121).
        let (store1, broker1, _) = try await Self.makeStore(root: root, now: dec30.easternDate(hour: 15, minute: 30))
        try await store1.start()
        for fill in [
            try Self.exec("0000e1a7.00000101.01.01", orderId: 801, qty: 4, price: 115, at: dec30.easternDate(hour: 10, minute: 0, second: 0), commission: 0.4),
            try Self.exec("0000e1a7.00000102.01.01", orderId: 801, qty: 6, price: 115, at: dec30.easternDate(hour: 10, minute: 0, second: 4), commission: 0.6),
            try Self.exec("0000e1a7.00000103.01.01", orderId: 801, qty: 5, price: 121, at: dec30.easternDate(hour: 15, minute: 0, second: 0), commission: 0.5)
        ] {
            await broker1.emit(.executionRecorded(fill))
        }
        await store1.flushBrokerEvents()
        await store1.shutdown()

        // Dec 31 after restart: 15 shares held.
        let (store2, _, _) = try await Self.makeStore(
            root: root,
            now: dec31.easternDate(hour: 10, minute: 0),
            positions: [try Self.pos(Self.zzta, qty: 15, avg: 117)]
        )
        try await store2.start()
        await store2.tradeHistory.load()
        let pos = try #require(store2.effectivePositions.first { $0.contract.symbol == "ZZTA" })

        // Mid-day statement made Dec 30 at 14:00 EST has 1 combined line for parts 1 & 2 (10 @ 115, comm -1.00).
        let midDay = Self.statementData(
            [Row(symbol: "ZZTA", time: "2026-12-30, 10:00:02", quantity: "10", price: "115", commission: "-1")],
            period: "December 1, 2026 - December 30, 2026",
            generated: "2026-12-30, 14:00:00 EST"
        )
        #expect(await store2.tradeHistory.importStatement(midDay))
        // Parts 1 & 2 matched the statement line (10 shares, comm -1.00); part 3 (5 @ 121, comm -0.50) counted once -> 15 shares total!
        // (1150 + 1 + 605 + 0.50) / 15 = 1756.50 / 15 = 117.10
        #expect(store2.dilutedCostViewModel(of: pos)?.text == "117.10")
        #expect(store2.tradeHistory.viewModel(localizer: store2.localizer).rowCount == 2)

        // Full statement made Dec 31 covers Dec 30 completely (with adjusted commissions -> statement has the last word!).
        let full = Self.statementData(
            [
                Row(symbol: "ZZTA", time: "2026-12-30, 10:00:02", quantity: "10", price: "115", commission: "-2"),
                Row(symbol: "ZZTA", time: "2026-12-30, 15:00:00", quantity: "5", price: "121", commission: "-1")
            ],
            period: "December 1, 2026 - December 30, 2026",
            generated: "2026-12-31, 06:00:00 EST"
        )
        #expect(await store2.tradeHistory.importStatement(full))
        // (1150 + 2 + 605 + 1) / 15 = 1758 / 15 = 117.20
        #expect(store2.dilutedCostViewModel(of: pos)?.text == "117.20")
        #expect(store2.tradeHistory.content.keptFills.isEmpty)
        #expect(try await store2.tradeHistory.database.keptFills(account: Self.account).count == 3)

        // Removing the covering statement restores all 3 kept fills -> back to 117.10!
        let stmt = try #require(store2.tradeHistory.content.statements.first)
        await store2.tradeHistory.remove(stmt)
        #expect(store2.dilutedCostViewModel(of: pos)?.text == "117.10")
        #expect(store2.tradeHistory.viewModel(localizer: store2.localizer).rowCount == 3)
        // Paper and live accounts stay completely separate in TradeHistory and DilutedCost.
        let liveFill = KeptFill(
            account: Self.liveAccount, execId: "0000e1a7.99999999.01.01", orderId: 999,
            contract: RecordedContract(symbol: "ZZTA", conId: 910_001),
            time: dec30.easternDate(hour: 12, minute: 0), tradeDate: dec30,
            signedQuantity: 20, price: 80, commission: 0
        )
        _ = try await store2.tradeHistory.database.keepFills([liveFill])
        await store2.tradeHistory.load()
        #expect(store2.dilutedCostViewModel(of: pos)?.text == "117.10")
        #expect(store2.tradeHistory.viewModel(localizer: store2.localizer).rowCount == 3)
        await store2.tradeHistory.look(at: Self.liveAccount)
        #expect(store2.tradeHistory.viewModel(localizer: store2.localizer).rowCount == 1)
        await store2.shutdown()
    }

    @Test("A fill of the evening before that a statement already has counts once beside the live one, with and without another fill after midnight")
    func eveningFillInStatementAndLive() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-evening")
        defer { try? FileManager.default.removeItem(at: root) }
        let dec30 = Self.day(2026, 12, 30), dec31 = Self.day(2026, 12, 31)
        let (store, broker, clock) = try await Self.makeStore(
            root: root, now: dec30.easternDate(hour: 21, minute: 0), positions: [try Self.pos(Self.zzta, qty: 10, avg: 115)]
        )
        try await store.start()
        await broker.emit(.executionRecorded(try Self.exec(
            "0000e1a7.00000201.01.01", orderId: 811, qty: 10, price: 115, at: dec30.easternDate(hour: 21, minute: 0), commission: 1
        )))
        await store.flushBrokerEvents()
        await store.tradeHistory.finishPendingWrites()
        #expect(await store.tradeHistory.importStatement(Self.statementData(
            [Row(symbol: "ZZTA", time: "2026-12-30, 21:00:00", quantity: "10", price: "115", commission: "-2")],
            period: "December 1, 2026 - December 31, 2026", generated: "2026-12-30, 22:00:00 EST"
        )))
        // Until midnight what a statement has of the day counts as IB's fill: (1150 + 1) / 10.
        let ten = try Self.pos(Self.zzta, qty: 10, avg: 115)
        #expect(store.dilutedCostViewModel(of: ten)?.text == "115.10")
        #expect(store.tradeHistory.viewModel(localizer: store.localizer).rowCount == 1)

        // Fifteen minutes past midnight the live fill is still there, its trade date runs: the line of the statement counts, (1150 + 2) / 10.
        clock.advance(seconds: 3 * 3600 + 15 * 60)
        await store.flushBrokerEvents()
        #expect(store.liveExecutions.count == 1)
        await store.tradeHistory.load()
        #expect(store.dilutedCostViewModel(of: ten)?.text == "115.20")

        await broker.emit(.executionRecorded(try Self.exec(
            "0000e1a7.00000202.01.01", orderId: 812, qty: 5, price: 121, at: dec31.easternDate(hour: 0, minute: 10), commission: 1
        )))
        await store.flushBrokerEvents()
        // (1150 + 2 + 605 + 1) / 15.
        #expect(store.dilutedCostViewModel(of: try Self.pos(Self.zzta, qty: 15, avg: 117))?.text == "117.20")
        await store.shutdown()
    }

    // MARK: - Short Position, Option Closed Without Statement, Keel Closed Dash, No-Statement Since (P5, P6)

    @Test("Short position, settled option from kept fills, closed-while-traded dash, and no-statement 'Since' in English and Chinese")
    func shortOptionClosedDashAndNoStatementSince() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-cases")
        defer { try? FileManager.default.removeItem(at: root) }
        let dec30 = Self.day(2026, 12, 30)
        let dec31 = Self.day(2026, 12, 31)
        let call = try Contract.option(underlying: "ZZTA", expiry: "20270115", strike: 120, right: .call, multiplier: 100, conId: 910_999)

        // Dec 30 (NO statements imported!): short 10 ZZTA @ 100, sell 1 call @ 3.00 and buy back 1 call @ 1.00 (settled +$198 after $2 comm).
        let (store1, broker1, _) = try await Self.makeStore(root: root, now: dec30.easternDate(hour: 14, minute: 0))
        try await store1.start()
        for fill in [
            try Self.exec("0000e1a7.00000201.01.01", orderId: 201, contract: Self.zzta, side: .sell, qty: 10, price: 100, at: dec30.easternDate(hour: 10, minute: 0), commission: 0),
            try Self.exec("0000e1a7.00000202.01.01", orderId: 202, contract: call, side: .sell, qty: 1, price: 3.0, at: dec30.easternDate(hour: 11, minute: 0), commission: 1.0),
            try Self.exec("0000e1a7.00000203.01.01", orderId: 203, contract: call, side: .buy, qty: 1, price: 1.0, at: dec30.easternDate(hour: 13, minute: 0), commission: 1.0, realizedPnL: 198.0)
        ] {
            await broker1.emit(.executionRecorded(fill))
        }
        await store1.flushBrokerEvents()
        await store1.shutdown()

        // Dec 31 after restart: short 10 ZZTA (exact match) AND 5 QRNX traded while Keel was closed (no record -> dash!).
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let (store2, _, _) = try await Self.makeStore(
                root: root,
                now: dec31.easternDate(hour: 10, minute: 0),
                language: language,
                positions: [try Self.pos(Self.zzta, qty: -10, avg: 100), try Self.pos(Self.qrnx, qty: 5, avg: 200)]
            )
            try await store2.start()
            await store2.tradeHistory.load()

            let shortPos = try #require(store2.effectivePositions.first { $0.contract.symbol == "ZZTA" })
            let shortVM = try #require(store2.dilutedCostViewModel(of: shortPos))
            #expect(shortVM.text == "100.00")
            // Settled option net +198 on short 10 shares: -(1000 + 198) / (-10) = 119.80!
            let optLine = try #require(shortVM.lines.first { $0.isMore })
            #expect(optLine.value == "119.80")
            // P6: without statements but with kept fills of Dec 30, `since` names Dec 30 (NOT "Since today").
            if language == .english {
                #expect(shortVM.since == "Since Dec 30, 2026, commissions included")
                #expect(shortVM.note == "Earlier trades are not imported.")
            } else {
                #expect(shortVM.since == "2026\u{5E74}12\u{6708}30\u{65E5}\u{8D77}\u{FF0C}\u{542B}\u{4F63}\u{91D1}") // Since Dec 30, 2026, commissions included
            }

            // QRNX traded while Keel was closed -> dash with honest reason, never a guess!
            let missedPos = try #require(store2.effectivePositions.first { $0.contract.symbol == "QRNX" })
            let missedVM = try #require(store2.dilutedCostViewModel(of: missedPos))
            #expect(missedVM.text == KeelFormat.emDash)
            #expect(missedVM.reason != nil)
            await store2.shutdown()
        }
    }

    // MARK: - Immediate Quit, Simulated Isolation, Refusing DB, Performance (P1, P2)

    @Test("Quitting immediately after a fill keeps it; simulated broker and sample day leave the table empty")
    func immediateQuitAndSimulatedIsolation() async throws {
        // 1. Immediate quit right after executionRecorded without awaiting finishPendingWrites explicitly.
        let realRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-quit")
        defer { try? FileManager.default.removeItem(at: realRoot) }
        let dec30 = Self.day(2026, 12, 30)
        let (store, broker, clock) = try await Self.makeStore(root: realRoot, now: dec30.easternDate(hour: 11, minute: 0))
        try await store.start()
        let fill = try Self.exec("0000e1a7.99998888.01.01", orderId: 909, qty: 7, price: 112.50, at: dec30.easternDate(hour: 11, minute: 0), commission: 0.7)
        await broker.emit(.executionRecorded(fill))
        await store.flushBrokerEvents()
        // Quit at once!
        await store.shutdown()

        let checkStore = TradeHistoryStore(diskStore: try DiskStore(rootDirectory: realRoot, clock: clock), clock: clock)
        let saved = try await checkStore.keptFills(account: Self.account)
        #expect(saved.count == 1 && saved.first?.price == Decimal(string: "112.5") && saved.first?.signedQuantity == 7)

        // 2. Simulated broker (including `isLikeGateway: true` and replay!) never writes a single row to the person's `fill` table.
        let simRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-sim")
        defer { try? FileManager.default.removeItem(at: simRoot) }
        let simClock = TestClock()
        let simBroker = SimulatedBroker(clock: simClock)
        let (simStore, _) = try await KeelStore.makeInMemoryTestStore(clock: simClock, broker: simBroker, rootDirectory: simRoot)
        try await simStore.start()
        simBroker.publishForTests([
            .executionRecorded(try OrderExecution(
                execId: "sim-fill-1", orderId: 1, accountId: CanonicalMarket.accountId, contract: try .stock("NVDA"),
                side: .buy, quantity: 10, price: 180, venue: "SMART", timestamp: simClock.now, commission: 1
            ))
        ])
        await simStore.flushBrokerEvents()
        _ = simStore.enterReplay(dayOffset: -1, relativeMinuteET: 700)
        await simStore.shutdown()
        let simCheck = TradeHistoryStore(diskStore: try DiskStore(rootDirectory: simRoot, clock: simClock), clock: simClock)
        #expect(try await simCheck.allKeptFills().isEmpty)
    }

    @Test("Refusing database logs failure and disturbs nothing else; prices never trigger diluted cost calculations")
    func refusingDatabaseAndPricePerformance() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-refuse")
        defer { try? FileManager.default.removeItem(at: root) }
        let dec30 = Self.day(2026, 12, 30)
        let logRoot = root.appendingPathComponent("log-refuse")
        try FileManager.default.createDirectory(at: logRoot, withIntermediateDirectories: true)
        let logWriter = LogWriter(rootDirectory: logRoot, macClock: TestClock(now: dec30.easternDate(hour: 11, minute: 0)))

        // Put a directory at `data/history.sqlite` so SQLite cannot open or write to it.
        let dbURL = root.appendingPathComponent("data/history.sqlite")
        try FileManager.default.createDirectory(at: dbURL, withIntermediateDirectories: true)

        let (store, broker, _) = try await Self.makeStore(
            root: root, now: dec30.easternDate(hour: 11, minute: 0), logWriter: logWriter,
            positions: [try Self.pos(Self.zzta, qty: 10, avg: 100)]
        )
        try await store.start()
        let fill = try Self.exec("0000e1a7.77770001.01.01", orderId: 50, qty: 10, price: 100, at: dec30.easternDate(hour: 11, minute: 0))
        await broker.emit(.executionRecorded(fill))
        await store.flushBrokerEvents()
        await store.tradeHistory.finishPendingWrites()
        // Live executions still work undisturbed!
        #expect(store.liveExecutions.contains { $0.execId == fill.execId })
        logWriter.writeWhatWaits()
        let entries = LogReader(rootDirectory: logRoot).lines(run: logWriter.run)
        #expect(entries.contains { $0.kind == .fault && $0["what"]?.text == "keep fills" })
        await store.shutdown()

        // Price ticks never trigger diluted cost recalculations, even beside 5,000 kept fills!
        let perfRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-perf")
        defer { try? FileManager.default.removeItem(at: perfRoot) }
        let dec31 = Self.day(2026, 12, 31)
        let perfClock = TestClock(now: dec31.easternDate(hour: 10, minute: 0))
        let perfDisk = try DiskStore(rootDirectory: perfRoot, clock: perfClock)
        let historyStore = TradeHistoryStore(diskStore: perfDisk, clock: perfClock)
        let jan2 = Self.day(2026, 1, 2)
        var fills5000: [KeptFill] = [
            KeptFill(
                account: Self.account, execId: "0000e1a7.00000000.01.01", orderId: 1,
                contract: RecordedContract(symbol: "ZZTA", conId: 910_001),
                time: jan2.easternDate(hour: 9, minute: 35), tradeDate: jan2,
                signedQuantity: 10, price: 100, commission: 0
            )
        ]
        for idx in 1..<5_000 {
            let d = jan2.addingCalendarDays(idx / 20)
            fills5000.append(KeptFill(
                account: Self.account, execId: String(format: "0000e1a7.%08x.01.01", idx), orderId: idx + 1,
                contract: RecordedContract(symbol: "QRNX", conId: 910_002),
                time: d.easternDate(hour: 10, minute: (idx % 20) * 2), tradeDate: d,
                signedQuantity: idx.isMultiple(of: 2) ? 1 : -1, price: 200, commission: -1
            ))
        }
        _ = try await historyStore.keepFills(fills5000)
        await historyStore.close()

        let (perfStore, perfBroker, _) = try await Self.makeStore(
            root: perfRoot, now: dec31.easternDate(hour: 10, minute: 0),
            positions: [try Self.pos(Self.zzta, qty: 10, avg: 100)]
        )
        let startElapsed = try await ContinuousClock().measure {
            try await perfStore.start()
            await perfStore.tradeHistory.load()
        }
        #expect(startElapsed < .seconds(3), "Start with 5,000 kept fills took \(startElapsed)")
        let zzta = try #require(perfStore.effectivePositions.first { $0.contract.symbol == "ZZTA" })
        #expect(perfStore.dilutedCostViewModel(of: zzta)?.text == "100.00")
        let beforeCalcs = perfStore.dilutedCostDesk.calculations

        // 20 price updates: calculations must stay exact same!
        for step in 1...20 {
            let updated = try Position(
                id: Self.zzta.id, accountId: Self.account, contract: Self.zzta,
                quantity: 10, averagePrice: 100, marketPrice: 100 + Double(step), unrealizedPnL: Double(step) * 10
            )
            await perfBroker.emit(.positionsUpdated(accountId: Self.account, positions: [updated]))
            await perfStore.flushBrokerEvents()
            _ = perfStore.dilutedCostViewModel(of: updated)
        }
        #expect(perfStore.dilutedCostDesk.calculations == beforeCalcs)
        await perfStore.shutdown()
    }
}
