import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

@Suite("KeelStorage T26 — OrderLedger Known Trade Dates and PastAccount Integration")
struct OrderLedgerKnownDatesTests {

    @Test("OrderLedger remembers complete trade dates from Gateway and statement periods while keeping unanswered zero-fill days unknown")
    func orderLedgerKnownTradeDatesFromGatewayAndStatement() async throws {
        let rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t26-ledger")
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let diskStore = try DiskStore(rootDirectory: rootURL)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU7000000")

        let may6 = TradeDate(year: 2024, month: 5, day: 6) // Unanswered Monday (unknown!)
        let may7 = TradeDate(year: 2024, month: 5, day: 7) // Covered by statement (1 fill)
        let may8 = TradeDate(year: 2024, month: 5, day: 8) // Covered by statement (0 fills!)
        let may9 = TradeDate(year: 2024, month: 5, day: 9) // Local partial `.recordedByKeel` only before statement -> NOT complete on its own!
        let may10 = TradeDate(year: 2024, month: 5, day: 10) // Today: answered completely by Gateway (0 fills!)

        let zzta = try Contract.stock("ZZTA", conId: 9_100_001, name: "Zeta Industrial Corp", primaryExchange: "NYSE")

        // 1. A partial local recording (`confirmedLiveFromIB: false`, no `coveredTradeDates`) must NOT mark `may9` as completely known.
        let localFill = try OrderExecution(
            id: "local-1",
            execId: "0001.local.01",
            orderId: 801,
            accountId: "DU7000000",
            contract: zzta,
            side: .buy,
            quantity: 50,
            price: 49.00,
            venue: "NYSE",
            timestamp: may9.easternDate(hour: 14, minute: 10),
            session: SessionKind.regular.rawValue,
            commission: 0.50,
            source: .recordedByKeel
        )
        _ = try await ledger.recordExecution(localFill, confirmedLiveFromIB: false)
        #expect(await (try ledger.isTradeDateKnown(may9, currentTradeDate: may10)) == false)
        #expect(await (try ledger.isTradeDateKnown(may6, currentTradeDate: may10)) == false)

        // 2. Gateway answers completely for today (`may10`), even with 0 fills on `may10`.
        _ = try await ledger.recordGatewayExecutions(
            [],
            coveredTradeDates: [may10],
            answeredAt: may10.easternDate(hour: 9, minute: 45)
        )
        #expect(await (try ledger.isTradeDateKnown(may10, currentTradeDate: may10)) == true)

        // 3. Import a Flex XML statement covering `20240507..20240509` that has a fill on May 7, ZERO fills on May 8, and upgrades May 9.
        let flexXML = """
        <FlexQueryResponse queryName="Trades" type="AF">
          <FlexStatements count="1">
            <FlexStatement accountId="DU7000000" fromDate="20240507" toDate="20240509">
              <Trades>
                <Trade accountId="DU7000000" symbol="ZZTA" assetCategory="STK" currency="USD" buySell="BUY" quantity="50" tradePrice="47.00" ibCommission="-0.50" ibExecID="0001.stmt.may7" dateTime="20240507;103000" exchange="NYSE" />
                <Trade accountId="DU7000000" symbol="ZZTA" assetCategory="STK" currency="USD" buySell="BUY" quantity="50" tradePrice="49.00" ibCommission="-0.50" ibExecID="0001.local.01" dateTime="20240509;141000" exchange="NYSE" />
              </Trades>
            </FlexStatement>
          </FlexStatements>
        </FlexQueryResponse>
        """
        let importResult = try await StatementImporter.importStatement(flexXML, into: ledger)
        #expect(importResult.parseResult.completeTradeDates == [may7, may8, may9])
        #expect(await (try ledger.isTradeDateKnown(may7, currentTradeDate: may10)) == true)
        #expect(await (try ledger.isTradeDateKnown(may8, currentTradeDate: may10)) == true) // Zero fills, yet inside statement period -> KNOWN!
        #expect(await (try ledger.isTradeDateKnown(may9, currentTradeDate: may10)) == true)
        #expect(await (try ledger.isTradeDateKnown(may6, currentTradeDate: may10)) == false) // Before statement period -> UNKNOWN!

        // 4. Reload a fresh `OrderLedger` after `Reset Keel` (`resetConfigurationAndCaches`): `data/ledger/` and `known-dates.json` survive.
        try await diskStore.resetConfigurationAndCaches()
        let reloadedLedger = try OrderLedger(diskStore: diskStore, accountId: "DU7000000")
        let persistedKnown = try await reloadedLedger.knownTradeDates(currentTradeDate: may10)
        #expect(persistedKnown.contains(may7))
        #expect(persistedKnown.contains(may8))
        #expect(persistedKnown.contains(may9))
        #expect(persistedKnown.contains(may10))
        #expect(!persistedKnown.contains(may6))

        // 5. Connect `reloadedLedger` to `PastAccount`: May 8 (0 fills, known) reconstructs 50 ZZTA, while May 6 (0 fills, unknown) is `.unknownTradeDate(may6)`, NOT empty!
        let now = may10.easternDate(hour: 15, minute: 0)
        let positionsNow = [
            try Position(
                id: "ZZTA",
                accountId: "DU7000000",
                contract: zzta,
                quantity: 100,
                averagePrice: 48.01,
                marketPrice: 52.00,
                previousClose: 50.00,
                dayPnL: 200.00,
                unrealizedPnL: 399.00
            )
        ]
        let accountNow = try AccountFigures(
            accountId: "DU7000000",
            netLiquidation: 15_200.00,
            dayPnL: 200.00,
            unrealizedPnL: 399.00,
            realizedPnL: 0.00,
            excessLiquidity: 12_000.00,
            buyingPower: 48_000.00,
            initialMargin: 3_200.00,
            maintenanceMargin: 2_600.00,
            cash: 10_000.00,
            stockMarketValue: 5_200.00,
            optionMarketValue: 0.00,
            equityWithLoan: 15_200.00,
            availableFunds: 12_000.00,
            leverage: 0.34,
            dayTradesRemaining: 3
        )
        let allFills = try await reloadedLedger.allExecutions(currentTradeDate: may10)
        let past = PastAccount(
            accountNow: accountNow,
            positionsNow: positionsNow,
            executions: allFills,
            knownTradeDates: persistedKnown,
            now: now
        )

        let prices: [TradeDate: Double] = [
            TradeDate(year: 2024, month: 5, day: 3): 46.00,
            may6: 46.50,
            may7: 48.00,
            may8: 49.50,
            may9: 50.00,
            may10: 52.00
        ]
        let lookup: (Contract, Date) -> Double? = { _, instant in
            prices[TradeDate(easternCalendarDateOf: instant)]
        }

        // May 8 had 0 fills in the ledger, but was covered by the Flex statement -> KNOWN (holding 50 ZZTA bought on May 7!).
        let may8Positions = try #require(past.positionsAt(may8.easternDate(hour: 16, minute: 0), priceAt: lookup))
        #expect(may8Positions.count == 1)
        #expect(may8Positions[0].quantity == 50)
        #expect(may8Positions[0].averagePrice == 47.01) // 50 x 47.00 + 0.50

        // May 6 had 0 fills in the ledger and was NOT covered by Gateway or statement -> UNKNOWN (`nil`), NOT empty `[]`!
        #expect(past.evaluate(at: may6.easternDate(hour: 16, minute: 0), priceAt: lookup) == .unknownTradeDate(may6))
        #expect(past.positionsAt(may6.easternDate(hour: 16, minute: 0), priceAt: lookup) == nil)
        #expect(past.accountAt(may6.easternDate(hour: 16, minute: 0), priceAt: lookup) == nil)
    }

    // MARK: - What Counts as a Complete Answer

    private func makeLedger(_ root: URL) throws -> OrderLedger {
        try OrderLedger(diskStore: DiskStore(rootDirectory: root), accountId: "DU7000000")
    }

    private func flex(_ statements: String) -> String {
        "<FlexQueryResponse queryName=\"Trades\" type=\"AF\"><FlexStatements>\(statements)</FlexStatements></FlexQueryResponse>"
    }

    private func trade(_ id: String, _ dateTime: String, quantity: String = "50", account: String = "DU7000000", notes: String = "") -> String {
        "<Trade accountId=\"\(account)\" symbol=\"ZZTA\" assetCategory=\"STK\" currency=\"USD\" buySell=\"BUY\" quantity=\"\(quantity)\" "
            + "tradePrice=\"47.00\" ibExecID=\"\(id)\" dateTime=\"\(dateTime)\" exchange=\"NYSE\" notes=\"\(notes)\" />"
    }

    @Test("An answer for the running day holds only while that day runs; asked again after its end the day is known for good")
    func runningDayIsNotCompleteAfterwards() async throws {
        let rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t26-running")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let thu = TradeDate(year: 2024, month: 5, day: 9)
        let fri = TradeDate(year: 2024, month: 5, day: 10)
        let mon = TradeDate(year: 2024, month: 5, day: 13)
        let ledger = try makeLedger(rootURL)

        _ = try await ledger.recordGatewayExecutions(
            [], coveredTradeDates: [thu, fri, mon], answeredAt: fri.easternDate(hour: 10, minute: 0)
        )
        #expect(try await ledger.knownTradeDates(currentTradeDate: fri) == [thu, fri])
        // Keel was closed at noon: what was filled on Friday afternoon is not known on Monday.
        #expect(try await ledger.knownTradeDates(currentTradeDate: mon) == [thu])
        #expect(try await makeLedger(rootURL).knownTradeDates(currentTradeDate: fri) == [thu, fri])
        #expect(try await makeLedger(rootURL).knownTradeDates(currentTradeDate: mon) == [thu])

        // Friday 8:05 PM belongs to Monday's trade date: Friday is over.
        _ = try await ledger.recordGatewayExecutions(
            [], coveredTradeDates: [fri, mon], answeredAt: fri.easternDate(hour: 20, minute: 5)
        )
        #expect(try await makeLedger(rootURL).knownTradeDates(currentTradeDate: mon) == [thu, fri, mon])
    }

    @Test("A statement answers only for its own account, its own periods and the days that were over when it was written")
    func statementCoverageLimits() async throws {
        let rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t26-coverage")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let ledger = try makeLedger(rootURL)
        func may(_ day: Int) -> TradeDate { TradeDate(year: 2024, month: 5, day: day) }

        // Two periods with a hole between them, a period of another account, and one without a section of trades.
        let first = try await StatementImporter.importStatement(flex(
            "<FlexStatement accountId=\"DU7000000\" fromDate=\"20240501\" toDate=\"20240502\"><Trades/></FlexStatement>"
                + "<FlexStatement accountId=\"DU7000000\" fromDate=\"20240507\" toDate=\"20240510\" whenGenerated=\"20240510;150000\"><Trades>"
                + trade("a.1", "20240507;103000") + trade("a.2", "20240510;110000") + "</Trades></FlexStatement>"
                + "<FlexStatement accountId=\"DU7000001\" fromDate=\"20240520\" toDate=\"20240521\"><Trades>"
                + trade("b.1", "20240520;103000", account: "DU7000001") + "</Trades></FlexStatement>"
                + "<FlexStatement accountId=\"DU7000000\" fromDate=\"20240523\" toDate=\"20240524\"><OpenPositions/></FlexStatement>"
        ), into: ledger)
        #expect(first.mergeReport.importedCount == 2)
        #expect(try await ledger.knownTradeDates(currentTradeDate: may(28)) == [may(1), may(2), may(7), may(8), may(9)])

        // A fill at 8:30 PM on the last day of the period belongs to the next trade date, which the period does not hold;
        // a fractional and a cancelled fill leave their days incomplete.
        _ = try await StatementImporter.importStatement(flex(
            "<FlexStatement accountId=\"DU7000000\" fromDate=\"20240513\" toDate=\"20240516\"><Trades>"
                + trade("c.1", "20240514;103000", quantity: "0.5") + trade("c.2", "20240515;103000", notes: "Ca")
                + trade("c.3", "20240516;203000") + "</Trades></FlexStatement>"
        ), into: ledger)
        #expect(try await ledger.knownTradeDates(currentTradeDate: may(28)) == [may(1), may(2), may(7), may(8), may(9), may(13), may(16)])
    }

    @Test("CSV statements: the day of writing in the envelope is not a covered day, and an activity statement states its period in words")
    func csvStatementPeriods() throws {
        func dec(_ day: Int) -> TradeDate { TradeDate(year: 2025, month: 12, day: day) }
        let header = "\"ClientAccountID\",\"Symbol\",\"AssetClass\",\"CurrencyPrimary\",\"Buy/Sell\",\"Quantity\",\"TradePrice\",\"DateTime\",\"IBExecID\""
        let row = "\"DU7000000\",\"ZZTA\",\"STK\",\"USD\",\"BUY\",\"10\",\"47.00\",\"20251202;103000\",\"d.1\""
        let flexCSV = "\"BOF\",\"DU7000000\",\"Trades\",\"1\",\"20251201\",\"20251203\",\"20251205\",\"101500\"\n\(header)\n\(row)\n\"EOF\"\n"
        let parsed = try StatementImporter.parse(flexCSV, defaultAccountId: "DU7000000", filterAccountId: "DU7000000")
        #expect(parsed.executions.count == 1)
        #expect(parsed.completeTradeDates == [dec(1), dec(2), dec(3)])
        #expect(parsed.coveredPeriods.first?.generatedAt == dec(5).easternDate(hour: 10, minute: 15))

        let activity = """
        Statement,Header,Field Name,Field Value
        Statement,Data,Period,"December 1, 2025 - December 3, 2025"
        Statement,Data,WhenGenerated,"2025-12-03, 15:00:00 EST"
        Account Information,Data,Account,DU7000000
        Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,Comm/Fee,Realized P/L,Code
        Trades,Data,Order,Stocks,USD,ZZTA,"2025-12-02, 10:30:00",10,47.00,-1,0,O
        """
        let activityParsed = try StatementImporter.parse(activity, defaultAccountId: "DU7000000", filterAccountId: "DU7000000")
        #expect(activityParsed.completeTradeDates == [dec(1), dec(2)])
    }

    @Test("The ledger says which days came from a statement, and its revision goes up with every change")
    func statementDatesAndRevision() async throws {
        let rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a17-ledger")
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let diskStore = try DiskStore(rootDirectory: rootURL)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU7000000")
        let monday = TradeDate(year: 2024, month: 5, day: 6)
        let tuesday = TradeDate(year: 2024, month: 5, day: 7)

        let start = ledger.revision
        _ = try await ledger.mergeStatementExecutions([], coveredTradeDates: [monday])
        let afterStatement = ledger.revision
        #expect(afterStatement > start)
        _ = try await ledger.recordGatewayExecutions(
            [], coveredTradeDates: [tuesday], answeredAt: tuesday.easternDate(minuteOfDay: TradeDate.rollMinuteET, second: 1)
        )
        #expect(ledger.revision > afterStatement)
        #expect(try await ledger.statementTradeDates() == [monday])
        #expect(try await ledger.knownTradeDates(currentTradeDate: tuesday.addingCalendarDays(1)) == [monday, tuesday])

        // After a new start too.
        let again = try OrderLedger(diskStore: diskStore, accountId: "DU7000000")
        #expect(try await again.statementTradeDates() == [monday])
        #expect(try await again.knownTradeDates(currentTradeDate: tuesday.addingCalendarDays(1)) == [monday, tuesday])
    }
}
