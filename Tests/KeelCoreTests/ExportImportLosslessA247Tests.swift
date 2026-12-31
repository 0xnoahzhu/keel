import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Proves that export and import between two Macs lose nothing across every `PersonKind` and every `PersonSetting.allCases`
/// (including A245 portfolio column empty room, A238 dividends, A61 rate of return, and A247 kept fills across two accounts),
/// in both directions, plus a literal Keel 0.0.7 file and failure-rollback atomicity (`A247` P8, P9).
@Suite("KeelCore A247 P9: exhaustive lossless export and import")
@MainActor
struct ExportImportLosslessA247Tests {
    private typealias Row = StatementWriter.Row

    private static let paper = AccountNumber(written: "DU0000000")
    private static let live = AccountNumber(written: "U0000000")
    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate { TradeDate(year: y, month: m, day: d) }

    @MainActor
    private final class Mac {
        let store: KeelStore
        let folder: URL
        let clock: TestClock

        init(_ name: String, clock: TestClock = TestClock(now: TradeDate(year: 2026, month: 12, day: 31).easternDate(hour: 10, minute: 0))) async throws {
            self.clock = clock
            let broker = OtherMarketBroker(clock: clock, mode: .normal)
            await broker.setExecutions([])
            (store, folder) = try await KeelStore.makeIsolated(broker: broker, clock: clock)
            store.anotherMac.macName = { name }
            try await store.start()
            _ = try await store.settingsStore.setAutoLockTimeout(.never)
            await store.reloadStoresAfterUndoRedo()
        }

        func exportFile() async throws -> URL {
            let url = folder.appendingPathComponent("export-\(UUID().uuidString).keel")
            store.anotherMac.openExport()
            await store.anotherMac.settled()
            #expect(await store.anotherMac.save(to: url))
            return url
        }

        @discardableResult
        func importFile(_ url: URL) async throws -> ImportFromMacViewModel {
            store.anotherMac.open(url)
            await store.anotherMac.settled()
            let vm = store.anotherMac.importViewModel(in: store)
            #expect(vm.problem == nil, "Unexpected import problem: \(vm.problem ?? "")")
            if vm.canImport {
                #expect(await store.anotherMac.confirmImport())
            } else {
                store.anotherMac.cancelImport()
            }
            return vm
        }

        func end() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Populates `mac` with non-default values for EVERY `PersonKind.allCases` and EVERY `PersonSetting.allCases`!
    private static func fillEveryKindAndSetting(in mac: Mac) async throws -> Set<PersonSetting> {
        let store = mac.store
        let baseline = try await store.diskStore.personState().state.data.settings
        var touchedSettings = Set<PersonSetting>()

        // 1. Lists (`PersonKind.lists`, `PersonKind.listSymbols`): user list with order + sorting, scanner list with sorting,
        //    automatic list custom order, custom list order, plus list columns and widths.
        let mineId = try #require(store.watchlists.first { !$0.isAutomatic && $0.scannerCode == nil }?.id)
        _ = try await store.watchlistStore.renameList(id: mineId, to: "Core Desk")
        for sym in ["MSFT", "NVDA", "BRK B"] { _ = try await store.watchlistStore.addSymbol(sym, toListId: mineId) }
        try await store.watchlistStore.setSort(WatchlistSortState(field: .changePercent, ascending: true), forListId: mineId)
        let semis = try await store.watchlistStore.createList(name: "Semis", symbols: ["AMD", "AVGO"])
        let scanner = try await store.watchlistStore.createScannerList(preset: .hotByVolume)
        try await store.watchlistStore.setSort(WatchlistSortState(field: .scannerFigure, ascending: false), forListId: scanner.id)
        _ = try await store.watchlistStore.arrangeSymbols(["NVDA", "AAPL", "MSFT"], inListId: WatchlistSet.automaticAllId)
        var listIds = try await store.watchlistStore.snapshot().lists.map(\.id)
        if let idx = listIds.firstIndex(of: semis.id) {
            listIds.remove(at: idx)
            listIds.insert(semis.id, at: 0)
            _ = try await store.watchlistStore.arrangeLists(listIds)
        }
        _ = try await store.watchlistStore.updateColumnLayout(
            WatchlistColumnLayout(columns: [.symbol, .changePercent, .last, .change], customWidths: [.last: 88, .changePercent: 72])
        )
        touchedSettings.formUnion([.listColumns, .listColumnWidths])

        // 2. Alerts (`PersonKind.alerts`): symbol, option, and account alerts.
        let opt = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 150, right: .call, multiplier: 100, conId: 88_001)
        try await store.addOrReplaceAlertRule(AlertRule(
            id: "al-sym", subject: .symbol(try .stock("NVDA", conId: 4_815_747)),
            condition: .priceAbove(210.5), repeatRule: .onceADay, hours: .allSessions, note: "watch breakout", createdAt: mac.clock.now
        ))
        try await store.addOrReplaceAlertRule(AlertRule(
            id: "al-opt", subject: .option(contract: opt, position: nil),
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(5.25)], priceBasis: .ask),
            hours: .custom([.regular, .after]), note: "opt target", createdAt: mac.clock.now
        ))

        // 3. Lock screen stocks (`PersonKind.lockStocks`) with custom order.
        _ = try await store.lockSymbolList.addSymbol(LockSymbolEntry(LockStock(symbol: "AMD", name: "AMD", primaryExchange: "NASDAQ", conId: 102)))
        _ = try await store.lockSymbolList.addSymbol(LockSymbolEntry(LockStock(symbol: "ORCL", name: "Oracle", primaryExchange: "NYSE", conId: 101)))

        // 4. Every `KeelSettings`-backed `PersonSetting` + `PersonKind.riskPerTrade` (two accounts).
        var s = try await store.settingsStore.current()
        s.theme = .dark
        s.launchPage = .trade
        s.language = .simplifiedChinese
        s.timeZone = .tokyo
        s.timeFormat = .hour24
        s.candleStyle = .allFilled
        s.riseAndFall = .redUp
        s.showMarketStrip = false
        s.showMarketStripMiniChart = true
        s.marketStripSymbols = ["VIX", "SPX"]
        s.defaultTradingHours = .extended
        s.defaultQuantityMode = .dollars
        s.defaultTimeInForce = .gtc
        s.orderWording = .short
        s.attachBracketByDefault = true
        s.defaultBracketStopDistance = "3%"
        s.defaultBracketTargetDistance = "3R"
        s.defaultBracketStopType = .stop
        s.enableMacOSNotifications = false
        s.notificationRetentionDays = 30
        s.hideBalancesInNotifications = false
        for kind in NotificationPreferenceKind.allCases {
            let cur = s.channels(for: kind)
            s.notificationChannels[kind] = NotificationChannelFlags(
                inKeel: kind == .connection ? true : !cur.inKeel,
                macOS: !cur.macOS,
                sound: !cur.sound
            )
        }
        s.alertConfiguration = AlertEngineConfiguration(
            defaultRepeatRule: .everyTime,
            defaultHours: .custom([.pre, .regular]),
            defaultQuietMinutes: 12,
            redactLockedNotifications: false,
            redactBalancesInNotifications: true,
            allowIndexAlerts: true,
            letAlertsThroughFocus: true,
            scanMissedWhileClosed: false,
            coalesceLimitPerMinute: 8
        )
        s.showSidebar = false
        s.showReplayBar = false
        s.showTradeDetails = false
        s.showVolumeProfile = true
        s.showMovingAverages = false
        // A245: column order, custom widths, AND empty room behind the last column (`leavesRoom = true`)!
        s.portfolioColumnLayout = PortfolioColumnLayout(
            visibleColumns: [.symbol, .dilutedCost, .quantity, .averageCost, .last],
            customWidths: [.quantity: 96, .dilutedCost: 112],
            leavesRoom: true
        )
        s.riskPerTradeByAccount = [Self.paper: 350, Self.live: 1_250]
        _ = try await store.settingsStore.take(s.personSettings, risks: s.personRisks)
        await store.reloadStoresAfterUndoRedo()
        touchedSettings.formUnion(s.personSettings.keys)

        // 5. Every `WorkspaceLayoutRecord`-backed `PersonSetting`.
        let layoutValues: [PersonSetting: SettingValue] = [
            .sidebarWidth: .number(312),
            .portfolioView: .text(WorkspaceDisplayMode.gallery.rawValue),
            .tradeView: .text(WorkspaceDisplayMode.gallery.rawValue),
            .pinnedIntervals: .texts(["5m", "15m", "1h", "D"]),
            .movingAverages: .numbers([5, 10, 50]),
            .showsVolume: .flag(false),
            .chartMode: .text(ChartMode.line.rawValue),
            .chartsInterval: .text("30m"),
            .chartsRange: .text(ChartRangeId.fiveDays.rawValue),
            .chartsSyncIntervals: .flag(false),
            .chartsSyncCrosshair: .flag(false),
            .chartsArrangement: .text(GridArrangeMode.byChange.rawValue),
            .chartsIntervalBySymbol: .table(["NVDA": .text("D"), "AAPL": .text("15m")]),
            .chartsRangeBySymbol: .table(["NVDA": .text(ChartRangeId.oneYear.rawValue)]),
            .quickLookHintClosed: .flag(true),
            .chartInterval: .text("30m"),
            .chartRange: .text(ChartRangeId.fiveDays.rawValue),
            .orderChartInterval: .text("D"),
            .orderChartRange: .text(ChartRangeId.oneMonth.rawValue),
            .chainColumns: .texts([OptionChainColumn.bid.rawValue, OptionChainColumn.ask.rawValue, OptionChainColumn.iv.rawValue, OptionChainColumn.delta.rawValue]),
            .tradeDetailHeight: .number(420)
        ]
        _ = try await store.takeLayout(layoutValues)
        touchedSettings.formUnion(layoutValues.keys)

        // Prove every single `PersonSetting.allCases` was changed away from the baseline!
        let afterSettings = try await store.diskStore.personState().state.data.settings
        #expect(touchedSettings == Set(PersonSetting.allCases), "Forgotten settings: \(Set(PersonSetting.allCases).subtracting(touchedSettings))")
        for setting in PersonSetting.allCases {
            #expect(afterSettings[setting] != baseline[setting], "Setting \(setting) still equals default \(String(describing: baseline[setting]))")
        }

        // 6. Statements (`PersonKind.history`): trades, cancelled trades (Ca), rate of return (A61), dividends (A238), two accounts!
        let paperStmt = StatementWriter(
            account: Self.paper.text,
            period: "December 1, 2026 - December 28, 2026",
            generated: "2026-12-29, 06:00:00 EST",
            rows: [
                Row(symbol: "NVDA", time: "2026-12-10, 10:15:00", quantity: "10", price: "100", commission: "-1"),
                Row(symbol: "NVDA", time: "2026-12-11, 10:15:00", quantity: "5", price: "101", commission: "-1"),
                Row(symbol: "NVDA", time: "2026-12-11, 10:15:00", quantity: "-5", price: "101", commission: "1", code: "Ca")
            ],
            stocks: [("NVDA", "4815747")],
            securityIds: ["NVDA": "US0000000001"],
            extraLines: [
                "Time Weighted Rate of Return,Header,Return",
                "Time Weighted Rate of Return,Data,14.75%",
                "Dividends,Header,Currency,Date,Description,Amount",
                "Dividends,Data,USD,2026-12-15,\"NVDA(US0000000001) Cash Dividend\",42.50",
                "Withholding Tax,Header,Currency,Date,Description,Amount",
                "Withholding Tax,Data,USD,2026-12-15,\"NVDA(US0000000001) US Tax\",-6.38"
            ]
        )
        let liveStmt = StatementWriter(
            account: Self.live.text,
            period: "December 1, 2026 - December 28, 2026",
            generated: "2026-12-29, 06:00:00 EST",
            rows: [Row(symbol: "AAPL", time: "2026-12-12, 11:00:00", quantity: "20", price: "210", commission: "-1.5")],
            stocks: [("AAPL", "265598")]
        )
        #expect(await store.tradeHistory.importStatement(paperStmt.data))
        #expect(await store.tradeHistory.importStatement(liveStmt.data))

        // 7. Kept fills (`PersonKind.fills`): covered fill (Dec 10) + uncovered fills (Dec 30 stock + option) across both accounts!
        let dec10 = Self.day(2026, 12, 10), dec30 = Self.day(2026, 12, 30)
        _ = try await store.tradeHistory.database.keepFills([
            KeptFill(
                account: Self.paper, execId: "0000e1a7.00000010.01.01", orderId: 10,
                contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
                time: dec10.easternDate(hour: 10, minute: 15), tradeDate: dec10,
                signedQuantity: 10, price: 100, commission: -1
            ),
            KeptFill(
                account: Self.paper, execId: "0000e1a7.00000030.01.01", orderId: 30,
                contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
                time: dec30.easternDate(hour: 10, minute: 30), tradeDate: dec30,
                signedQuantity: 5, price: 115, commission: -1
            ),
            KeptFill(
                account: Self.live, execId: "0000e1a7.00000031.01.01", orderId: 31,
                contract: RecordedContract(
                    symbol: "AAPL", conId: 77_001,
                    option: .init(expiry: Self.day(2027, 1, 15), strike: 230, right: .call, multiplier: 100)
                ),
                time: dec30.easternDate(hour: 14, minute: 0), tradeDate: dec30,
                signedQuantity: -1, price: Decimal(string: "3.25") ?? 3, commission: Decimal(string: "-0.65"), realizedProfit: Decimal(string: "120.35")
            )
        ])
        await store.tradeHistory.load()
        return touchedSettings
    }

    @Test("Every PersonKind and every PersonSetting travels through save(to:) and real import without loss, in both directions")
    func losslessBothDirections() async throws {
        let mac1 = try await Mac("Studio")
        let mac2 = try await Mac("Air")
        do {
            _ = try await Self.fillEveryKindAndSetting(in: mac1)

        // Export window counts effective trades: paper (1 stmt + 1 uncovered kept, NOT covered Dec 10) + live (1 stmt + 1 uncovered kept) = 4!
        mac1.store.anotherMac.openExport()
        await mac1.store.anotherMac.settled()
        #expect(mac1.store.anotherMac.contents?.trades == 4)
        mac1.store.closeSheet(AnotherMac.exportSheetId)

        let file1 = try await mac1.exportFile()
        let decoded1 = try MacFile.read(Data(contentsOf: file1))
        // Check EVERY `PersonKind.allCases` is populated in the exported file!
        for kind in PersonKind.allCases {
            switch kind {
            case .lists: #expect(decoded1.state.data.lists.contains { $0.name == "Semis" })
            case .listSymbols: #expect(decoded1.state.data.lists.first { $0.name == "Core Desk" }?.symbols == ["MSFT", "NVDA", "BRK B"])
            case .alerts: #expect(decoded1.state.data.alerts.count == 2)
            case .lockStocks: #expect(decoded1.state.data.lockStocks.map(\.symbol) == ["AMD", "ORCL"])
            case .settings: #expect(Set(decoded1.state.data.settings.keys) == Set(PersonSetting.allCases))
            case .riskPerTrade: #expect(decoded1.state.data.riskPerTrade.count == 2)
            case .history: #expect(decoded1.history.things.count == 2)
            case .fills: #expect(decoded1.fills.count == 3)
            }
        }

        // Import into empty Mac 2 through the real import flow.
        let importVM = try await mac2.importFile(file1)
        #expect(importVM.canImport)
        // Trades news counts 4 new (2 paper + 2 live), NOT 5!
        let tradesRow = try #require(importVM.rows.first { $0.id == "trades" })
        #expect(tradesRow.status.contains("4"))

        // Compare thing by thing between Mac 1 and Mac 2!
        let state1 = try await mac1.store.diskStore.personState().state
        let state2 = try await mac2.store.diskStore.personState().state
        #expect(state1.data.lists == state2.data.lists)
        #expect(Set(state1.data.alerts) == Set(state2.data.alerts))
        #expect(state1.data.lockStocks == state2.data.lockStocks)
        #expect(state1.data.riskPerTrade == state2.data.riskPerTrade)
        for setting in PersonSetting.allCases {
            #expect(state1.data.settings[setting] == state2.data.settings[setting], "Mismatch for setting \(setting)")
        }
        // Verify A245 portfolio column empty room + widths + order explicitly on live KeelStore!
        #expect(mac2.store.settings.portfolioColumnLayout.leavesRoom == true)
        #expect(mac2.store.settings.portfolioColumnLayout.visibleColumns == [.symbol, .dilutedCost, .quantity, .averageCost, .last])
        #expect(mac2.store.settings.portfolioColumnLayout.customWidths == [.quantity: 96, .dilutedCost: 112])

        // Verify statements, cancelled trades, rate of return, dividends, and ALL kept fills (including covered ones)!
        #expect(try await mac2.store.tradeHistory.database.trades(account: Self.paper) == mac1.store.tradeHistory.database.trades(account: Self.paper))
        #expect(try await mac2.store.tradeHistory.database.trades(account: Self.live) == mac1.store.tradeHistory.database.trades(account: Self.live))
        #expect(try await mac2.store.tradeHistory.database.returns(account: Self.paper) == mac1.store.tradeHistory.database.returns(account: Self.paper))
        #expect(try await mac2.store.tradeHistory.database.dividends(account: Self.paper) == mac1.store.tradeHistory.database.dividends(account: Self.paper))
        #expect(try await mac2.store.tradeHistory.database.allKeptFills() == mac1.store.tradeHistory.database.allKeptFills())

        // Export from Mac 2 and compare with Mac 1; importing back brings nothing new!
        let file2 = try await mac2.exportFile()
        let decoded2 = try MacFile.read(Data(contentsOf: file2))
        #expect(decoded2.state.data == decoded1.state.data)
        #expect(decoded2.fills == decoded1.fills)
        #expect(Set(decoded2.history.things.map(\.key)) == Set(decoded1.history.things.map(\.key)))
        let backVM = try await mac1.importFile(file2)
        #expect(!backVM.canImport)

        // Reverse direction with changes on BOTH Macs: both converge to the exact same state and kept fills!
        mac1.clock.advance(by: .seconds(60))
        mac2.clock.advance(by: .seconds(120))
        _ = try await mac1.store.settingsStore.setTheme(.light)
        _ = try await mac2.store.settingsStore.setTimeFormat(.hour12)
        // Mac 1 gets a price correction `.02` on Dec 30 NVDA fill; Mac 2 gets a brand-new fill on Dec 31!
        let dec30 = Self.day(2026, 12, 30), dec31 = Self.day(2026, 12, 31)
        _ = try await mac1.store.tradeHistory.database.keepFills([
            KeptFill(
                account: Self.paper, execId: "0000e1a7.00000030.01.02", orderId: 30,
                contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
                time: dec30.easternDate(hour: 10, minute: 30), tradeDate: dec30,
                signedQuantity: 5, price: Decimal(string: "115.50") ?? 115, commission: -1
            )
        ])
        _ = try await mac2.store.tradeHistory.database.keepFills([
            KeptFill(
                account: Self.paper, execId: "0000e1a7.00000035.01.01", orderId: 35,
                contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
                time: dec31.easternDate(hour: 9, minute: 45), tradeDate: dec31,
                signedQuantity: 2, price: 118, commission: Decimal(string: "-0.50")
            )
        ])

        let mac1Out = try await mac1.exportFile()
        let mac2Out = try await mac2.exportFile()
        _ = try await mac2.importFile(mac1Out)
        _ = try await mac1.importFile(mac2Out)

        #expect(try await mac1.store.diskStore.personState().state == mac2.store.diskStore.personState().state)
        #expect(try await mac1.store.tradeHistory.database.allKeptFills() == mac2.store.tradeHistory.database.allKeptFills())
        #expect(try await mac1.store.tradeHistory.database.allKeptFills().count == 4)
        let corrected = try #require(try await mac2.store.tradeHistory.database.keptFills(account: Self.paper).first { $0.orderId == 30 })
        #expect(corrected.execId == "0000e1a7.00000030.01.02" && corrected.price == Decimal(string: "115.50"))
        } catch {
            await mac1.end()
            await mac2.end()
            throw error
        }
        await mac1.end()
        await mac2.end()
    }

    @Test("A literal Keel 0.0.7 file (without fills) imports whole and deletes no existing kept fills on this Mac")
    func literalVersion007FileImportsWhole() async throws {
        // Invented file written exactly in Keel 0.0.7 format (form 1, no `fills` key, with list, alert, lockStock, setting, riskPerTrade, and statement).
        let raw007JSON = #"""
        {"app":"app.nevorix.keel.file","check":"0000000000000000000000000000000000000000000000000000000000000000","content":{"alerts":{"a007":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":{"choices":{},"hours":{"id":"ext"},"id":"a007","indicatorTiming":"close","instrument":{"kind":"stock","minTick":0.01,"symbol":"NVDA"},"isFromChart":false,"isOn":true,"kind":"up","level":195,"note":"from 0.0.7","numbers":{"v":195},"priceBasis":"last","repeatRule":"off","watched":"symbol"}}},"listOrder":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":["all","held","mine","alerts","l-007"]},"lists":{"l-007":{"head":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":{"isAutomatic":false,"isHidden":false,"name":"Legacy Chips"}},"order":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":["NVDA","AVGO"]},"sorting":{"value":null},"symbols":{"AVGO":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":true},"NVDA":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":true}}}},"lockOrder":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":["ORCL"]},"lockStocks":{"ORCL":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":{"isETF":false,"name":"Oracle","primaryExchange":"NYSE","symbol":"ORCL"}}},"riskPerTrade":{"DU0000000":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":{"account":"DU0000000","amount":425}}},"settings":{"theme":{"stamp":{"mac":"0000000000000007","time":1798500000000},"value":"dark"}}},"form":1,"history":{"DU0000000|20261201|20261228|1798542000":{"stamp":{"mac":"0000000000000007","time":1798542000000},"value":{"account":"DU0000000","cancelled":[],"dividends":[],"firstDay":{"day":1,"month":12,"year":2026},"generatedAt":1798542000,"lastDay":{"day":28,"month":12,"year":2026},"rateOfReturn":9.5,"trades":[{"account":"DU0000000","amount":-1000,"codes":["O"],"commission":-1,"contract":{"conId":4815747,"names":["NVDA"],"symbol":"NVDA"},"number":1,"price":100,"signedQuantity":10,"time":1798470900,"tradeDate":{"day":28,"month":12,"year":2026}}]}}},"keel":"0.0.7","mac":{"name":"Old Mac","number":"0000000000000007"},"savedAt":1798542000}
        """#
        let sealed007 = MacFile.sealed(Data(raw007JSON.utf8))
        let parsed007 = try MacFile.read(sealed007)
        #expect(parsed007.leftOut.isEmpty && parsed007.fills.isEmpty)

        let mac = try await Mac("New Mac")
        do {
        let dec30 = Self.day(2026, 12, 30)
        let localFill = KeptFill(
            account: Self.paper, execId: "0000e1a7.00000099.01.01", orderId: 99,
            contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
            time: dec30.easternDate(hour: 10, minute: 30), tradeDate: dec30,
            signedQuantity: 5, price: 115, commission: -1
        )
        _ = try await mac.store.tradeHistory.database.keepFills([localFill])

        let path = mac.folder.appendingPathComponent("from-007.keel")
        try sealed007.write(to: path)
        let vm = try await mac.importFile(path)
        #expect(vm.canImport)
        #expect(mac.store.settings.theme == .dark)
        #expect(mac.store.settings.riskPerTradeByAccount[Self.paper] == 425)
        #expect(mac.store.watchlists.contains { $0.name == "Legacy Chips" && $0.symbols == ["NVDA", "AVGO"] })
        #expect(mac.store.alertEngineState.rules.contains { $0.id == "a007" })
        #expect(try await mac.store.lockSymbolList.load().userSymbols.map(\.symbol) == ["ORCL"])
        #expect(try await mac.store.tradeHistory.database.trades(account: Self.paper).count == 1)
        // Local kept fill was NOT deleted by the 0.0.7 file!
        #expect(try await mac.store.tradeHistory.database.allKeptFills() == [localFill])
        } catch {
            await mac.end()
            throw error
        }
        await mac.end()
    }

    @Test("Undo keeps fills heard after import; disk failure during import or undo rolls back both statements and fills")
    func undoPreservesLaterFillsAndRollsBackOnDiskFailure() async throws {
        let mac1 = try await Mac("Desk")
        let mac2 = try await Mac("Travel")
        do {
        let dec28 = Self.day(2026, 12, 28), dec30 = Self.day(2026, 12, 30), dec31 = Self.day(2026, 12, 31)
        let stmt = StatementWriter(
            account: Self.paper.text, period: "December 1, 2026 - December 28, 2026", generated: "2026-12-29, 06:00:00 EST",
            rows: [Row(symbol: "NVDA", time: "2026-12-28, 10:15:00", quantity: "10", price: "100", commission: "-1")],
            stocks: [("NVDA", "4815747")]
        )
        #expect(await mac1.store.tradeHistory.importStatement(stmt.data))
        let fill1 = KeptFill(
            account: Self.paper, execId: "0000e1a7.00000030.01.01", orderId: 30,
            contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
            time: dec30.easternDate(hour: 10, minute: 30), tradeDate: dec30, signedQuantity: 5, price: 115, commission: -1
        )
        _ = try await mac1.store.tradeHistory.database.keepFills([fill1])
        let exported = try await mac1.exportFile()

        // 1. Disk failure during import (`settings.json` immutable) -> neither statements nor fills are left behind.
        let settingsURL = mac2.store.diskStore.settingsFileURL
        _ = try await mac2.store.settingsStore.setTheme(.auto)
        mac2.store.anotherMac.open(exported)
        await mac2.store.anotherMac.settled()
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: settingsURL.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: settingsURL.path(percentEncoded: false)) }
        let failedImport = await mac2.store.anotherMac.confirmImport()
        #expect(!failedImport)
        #expect(try await mac2.store.tradeHistory.database.recordedStatements().isEmpty)
        #expect(try await mac2.store.tradeHistory.database.allKeptFills().isEmpty)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: settingsURL.path(percentEncoded: false))

        // 2. Import succeeds now; lock `changes.json` during Undo -> BOTH statements and fills roll back to post-import state!
        #expect(await mac2.store.anotherMac.confirmImport())
        #expect(try await mac2.store.tradeHistory.database.recordedStatements().count == 1)
        #expect(try await mac2.store.tradeHistory.database.allKeptFills() == [fill1])

        let changesURL = mac2.store.diskStore.dataDirectory.appendingPathComponent("changes.json")
        let undoId = try #require(mac2.store.undoSnapshot.topUndo?.id)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: changesURL.path(percentEncoded: false))
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: changesURL.path(percentEncoded: false)) }
        let failedUndo = await mac2.store.performUndo(entryId: undoId)
        #expect(!failedUndo)
        // Because `takeBack` rolls back `history.sqlite` when `endTakingOver` fails, statements & fills stayed intact!
        #expect(try await mac2.store.tradeHistory.database.recordedStatements().count == 1)
        #expect(try await mac2.store.tradeHistory.database.allKeptFills() == [fill1])
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: changesURL.path(percentEncoded: false))

        // 3. A fill heard AFTER import stays when Undo succeeds, and Redo brings back the imported statement + fill!
        let laterFill = KeptFill(
            account: Self.paper, execId: "0000e1a7.00000031.01.01", orderId: 31,
            contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
            time: dec31.easternDate(hour: 11, minute: 0), tradeDate: dec31, signedQuantity: 2, price: 120, commission: -1
        )
        _ = try await mac2.store.tradeHistory.database.keepFills([laterFill])
        #expect(await mac2.store.performUndo(entryId: undoId))
        #expect(try await mac2.store.tradeHistory.database.recordedStatements().isEmpty)
        #expect(try await mac2.store.tradeHistory.database.allKeptFills() == [laterFill])

        #expect(await mac2.store.performRedo())
        #expect(try await mac2.store.tradeHistory.database.recordedStatements().count == 1)
        #expect(Set(try await mac2.store.tradeHistory.database.allKeptFills()) == Set([fill1, laterFill]))
        _ = dec28
        } catch {
            await mac1.end()
            await mac2.end()
            throw error
        }
        await mac1.end()
        await mac2.end()
    }
}
