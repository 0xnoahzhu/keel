import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

private typealias Support = WorkspaceTestSupport

@Suite("G08: lists that stay true, and small things")
@MainActor
struct ListsStayTrueTests {
    // MARK: - 1. One ranking

    private func order(_ typed: String, _ pairs: [(String, String)], keepsUnmatched: Bool = true) -> [String] {
        SymbolRanking.ranked(pairs, typed: typed, keepsUnmatched: keepsUnmatched, symbol: \.0, name: \.1).map(\.0)
    }

    @Test("the exact symbol, the beginning of a symbol, of the name, of a word of the name, and then anywhere in it")
    func ranking() {
        let market = [
            ("TSM", "Taiwan Semiconductor"), ("AMD", "Advanced Micro Devices"), ("MU", "Micron Technology"), ("MSFT", "Microsoft Corp"),
            ("MICC", "Magnum Ice Cream"), ("MIC", "Some Holding"), ("XYZ", "Only IBKR knows why")
        ]
        #expect(order("mic", market) == ["MIC", "MICC", "MU", "MSFT", "AMD", "TSM", "XYZ"])
        #expect(order("mic", market, keepsUnmatched: false).last == "TSM")
        // Two letters are not looked for inside a name.
        #expect(order("mi", market, keepsUnmatched: false) == ["MICC", "MIC", "MU", "MSFT", "AMD"])
        #expect(order("  ", market).isEmpty)
        #expect(order("brk.b", [("BRK A", "Berkshire"), ("BRK B", "Berkshire")]).first == "BRK B")
    }

    @Test("a row that was pointed at keeps its place when more is found, and the typed symbol is still among the rows")
    func pointedRowStays() {
        let row = ReturnInField.PointedRow(symbol: "B", place: 1)
        #expect(ReturnInField.firstRows(["C", "D", "E", "B", "T"], 4, typed: "t", pointedAt: row, symbol: \.self) == ["C", "B", "D", "T"])
        #expect(ReturnInField.firstRows(["C", "D"], 4, typed: "t", pointedAt: row, symbol: \.self) == ["C", "D"])
        #expect(ReturnInField.firstRows(["B"], 4, typed: "t", pointedAt: .init(symbol: "B", place: 3), symbol: \.self) == ["B"])
    }

    @Test("the add field of a list ranks what IBKR adds with the rest, and leaves the row that was pointed at where it is")
    func addField() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await Support.withStore(clock: clock, broker: broker) { store in
            await broker.answerSearches(.takes(.seconds(1)))
            #expect(await store.openWatchlistAddSymbolField())
            store.updateWatchlistAddQuery("mic")
            let before = store.searchWatchlistCandidates(query: "mic").map(\.symbol)
            #expect(before.first == "MSFT", "\(before)")
            #expect(!before.contains("MU"))
            let place = try #require(before.lastIndex(of: before.last ?? ""))
            store.pointInAddField(at: before[place], place: place)

            for _ in 0..<200 where !store.symbolSearchReading("mic").isReady {
                clock.advance(seconds: 0.1)
                try await Task.sleep(for: .milliseconds(2))
            }
            #expect(store.symbolSearchReading("mic").isReady)
            let after = store.searchWatchlistCandidates(query: "mic").map(\.symbol)
            #expect(after.contains("MU"))
            #expect(after.firstIndex(of: before[place]) == place, "\(before) \(after)")

            // Without a pointed row the order is that of the ranking alone.
            store.updateWatchlistAddQuery("mic")
            let ranked = store.searchWatchlistCandidates(query: "mic")
            #expect(ranked.map(\.symbol) == SymbolRanking.ranked(
                ranked, typed: "mic", keepsUnmatched: true, symbol: \.symbol, name: \.name
            ).map(\.symbol))
            if let micron = ranked.firstIndex(where: { $0.symbol == "MU" }), let taiwan = ranked.firstIndex(where: { $0.symbol == "TSM" }) {
                #expect(micron < taiwan)
            }
        }
    }

    // MARK: - 2. Scanner lists, 4. trades

    private func withHub(_ work: @MainActor (TestClock, OtherMarketBroker, MarketHub) async throws -> Void) async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-lists")
        defer { try? FileManager.default.removeItem(at: root) }
        try await broker.connect()
        let hub = MarketHub(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root))
        await hub.start()
        try await work(clock, broker, hub)
        await hub.stop()
    }

    /// Lets `seconds` go by and gives the tasks that wait for them their turn.
    private func pass(_ seconds: Double, _ clock: TestClock, _ hub: MarketHub) async {
        clock.advance(seconds: seconds)
        for _ in 0..<20 { await Task.yield() }
        await hub.settled()
        for _ in 0..<20 { await Task.yield() }
        await hub.settled()
    }

    private func scans(_ broker: OtherMarketBroker) async -> Int { await broker.counts().runScanner }

    @Test("a ranking in sight is asked for once a minute; an empty or refused answer keeps the last one")
    func scanAgain() async throws {
        try await withHub { clock, broker, hub in
            await broker.setScanRanking(["ZZTA", "QRNX"])
            hub.setNeeds([.scan("MOST_ACTIVE")], for: .watchlist)
            await hub.settled()
            @MainActor func ranks() -> [String]? { hub.scan("MOST_ACTIVE").value?.map(\.symbol) }
            #expect(ranks() == ["ZZTA", "QRNX"])

            await broker.setScanRanking(["QRNX", "ZZTA"])
            await pass(59, clock, hub)
            #expect(await scans(broker) == 1)
            await pass(1.5, clock, hub)
            #expect(await scans(broker) == 2)
            #expect(ranks() == ["QRNX", "ZZTA"])

            await broker.setScanRanking([])
            await pass(60, clock, hub)
            #expect(await scans(broker) == 3)
            #expect(ranks() == ["QRNX", "ZZTA"])

            await broker.setRefusal(.gatewayError(code: 162, message: "no"), for: .runScanner)
            await pass(60, clock, hub)
            #expect(await scans(broker) == 4)
            #expect(ranks() == ["QRNX", "ZZTA"])
            await broker.setRefusal(nil, for: .runScanner)

            // A list that has gone is not asked for.
            hub.release(.watchlist)
            await pass(4, clock, hub)
            await pass(120, clock, hub)
            #expect(await scans(broker) == 4)
        }
    }

    @Test("two windows with two rankings: each once a minute, none while nobody sees them or without a connection")
    func scansOfTwoWindows() async throws {
        try await withHub { clock, broker, hub in
            hub.isScanInSight = { _ in true }
            hub.setNeeds([.scan("MOST_ACTIVE")], for: .watchlist)
            hub.setNeeds([.scan("MOST_ACTIVE"), .scan("TOP_PERC_GAIN")], for: MarketSurface("charts.window.a"))
            await hub.settled()
            #expect(await scans(broker) == 2)
            await pass(61, clock, hub)
            await pass(0, clock, hub)
            #expect(await scans(broker) == 4)

            hub.isScanInSight = { _ in false }
            hub.repeatScans()
            await pass(300, clock, hub)
            #expect(await scans(broker) == 4)

            hub.isScanInSight = { _ in true }
            hub.repeatScans()
            await pass(0, clock, hub)
            await pass(0, clock, hub)
            #expect(await scans(broker) == 6)

            await broker.setConnectionUp(false)
            await hub.settled()
            await pass(300, clock, hub)
            #expect(await scans(broker) == 6)
        }
    }

    @Test("the trades of a stock that was left stay for 15 seconds; coming back after 5 seconds asks nothing, after 20 once more")
    func tapeWithOneStream() async throws {
        try await withHub { clock, broker, hub in
            let stock = OtherMarketBroker.contract(for: "ZZTA")
            @MainActor func asked() async -> Int { await broker.counts().subscribeTimeAndSales }
            hub.setNeeds([.trades(stock)], for: .tradeBook)
            await hub.settled()
            await pass(60, clock, hub)
            hub.release(.tradeBook)
            await pass(5, clock, hub)
            #expect(await broker.activeTimeAndSalesContractIds() == [stock.id])
            hub.setNeeds([.trades(stock)], for: .tradeBook)
            await hub.settled()
            #expect(await asked() == 1)
            #expect(!hub.isWaitingToAskForTrades(stock))

            hub.release(.tradeBook)
            await pass(20, clock, hub)
            #expect(await broker.activeTimeAndSalesContractIds().isEmpty)
            hub.setNeeds([.trades(stock)], for: .tradeBook)
            await hub.settled()
            #expect(await asked() == 2)
            #expect(!hub.isWaitingToAskForTrades(stock))
        }
    }

    @Test("with three streams the place goes at once, and the same stock is asked for again only 15 seconds after the last time")
    func tapeWithThreeStreams() async throws {
        try await withHub { clock, broker, hub in
            let stocks = OtherMarketBroker.seeds.map(\.contract).filter { $0.kind != .index }.prefix(6)
            try #require(stocks.count == 6)
            for (index, stock) in stocks.prefix(2).enumerated() { hub.setNeeds([.trades(stock)], for: MarketSurface("t\(index)")) }
            let (left, other) = (stocks[4], stocks[5])
            hub.setNeeds([.trades(left)], for: .tradeBook)
            await hub.settled()
            #expect(await broker.activeTimeAndSalesContractIds().count == 3)

            hub.setNeeds([.trades(other)], for: .tradeBook)
            await hub.settled()
            #expect(await !broker.activeTimeAndSalesContractIds().contains(left.id))

            await pass(5, clock, hub)
            hub.setNeeds([.trades(left)], for: .tradeBook)
            await hub.settled()
            #expect(hub.isWaitingToAskForTrades(left))
            #expect(await !broker.activeTimeAndSalesContractIds().contains(left.id))
            await pass(9, clock, hub)
            #expect(hub.isWaitingToAskForTrades(left))
            await pass(1.5, clock, hub)
            #expect(!hub.isWaitingToAskForTrades(left))
            #expect(await broker.activeTimeAndSalesContractIds().contains(left.id))
            #expect(await broker.activeTimeAndSalesContractIds().count == 3)

            // After 20 seconds there is nothing to wait for.
            hub.setNeeds([.trades(other)], for: .tradeBook)
            await pass(20, clock, hub)
            hub.setNeeds([.trades(left)], for: .tradeBook)
            await hub.settled()
            #expect(!hub.isWaitingToAskForTrades(left))
            #expect(await broker.activeTimeAndSalesContractIds().contains(left.id))
        }
    }

    @Test("bars that are asked for anew before the first question has left do not take the running series from an alert")
    func barsOfAnAlert() async throws {
        try await withHub { _, broker, hub in
            let stock = OtherMarketBroker.contract(for: "ZZTA")
            // An alert reads the same series.
            _ = try await broker.barAnswer(
                contract: stock, interval: .minute5, query: BarQuery(durationTradingDays: 10), extendedHours: true, keepUpToDate: true
            )
            hub.setNeeds([.bars(stock, interval: .minute5, extendedHours: true, live: true, count: 20)], for: .alertWindow)
            hub.setNeeds([.bars(stock, interval: .minute5, extendedHours: true, live: true, count: 90)], for: .alertWindow)
            await hub.settled()
            let counts = await broker.counts()
            // Every question of the hub but the last one has been given back, and nothing else: the alert keeps its own.
            #expect(counts.bars - 1 - counts.stopLiveBars == 1, "\(counts.bars) asked, \(counts.stopLiveBars) stopped")
        }
    }

    // MARK: - 3. Room for the symbol

    @Test("beside a scroll bar the air in the columns of figures goes to the symbol, a width of the user stays")
    func roomForTheSymbol() {
        let layout = WatchlistColumnLayout().resolved(forContainerWidth: WatchlistColumnLayout.defaultSidebarWidth)
        let needed: [WatchlistColumnId: Int] = [.last: 56, .change: 48, .changePercent: 54]
        #expect(layout.giving(symbol: 76, within: 272, needed: needed, fixed: []) == layout, "there is room")
        let given = layout.giving(symbol: 76, within: 255, needed: needed, fixed: [])
        #expect(given.visibleColumns == layout.visibleColumns)
        #expect(given.symbolWidth == 76)
        for (column, need) in needed { #expect((given.widthsByColumn[column] ?? 0) >= need) }
        let fixed = layout.giving(symbol: 76, within: 255, needed: needed, fixed: [.last])
        #expect(fixed.widthsByColumn[.last] == layout.widthsByColumn[.last])
    }

    // MARK: - 6, 7, 8

    @Test("Keyboard Shortcuts names the pointer, Space in a replay, Option-Up and Option-Down, and Option-Command-T of the toolbar")
    func shortcuts() async throws {
        try await Support.withStore { store in
            let rows = CommandRouter.shortcutCheatSheet(from: store.menus()).flatMap(\.rows)
            for keys in ["Double-click", "Right-click", "Drag", "\u{2325}\u{2191} \u{2325}\u{2193}"] {
                #expect(rows.contains { $0.keys == keys }, "\(keys)")
            }
            #expect(rows.contains { $0.keys == "Space" && $0.actionDescription == "Play or pause the replay" })
            #expect(rows.contains { $0.keys == "\u{2325}\u{2318}T" && $0.actionDescription == "Hide Toolbar" })
        }
    }

    @Test("Let alerts through Focus is dimmed while macOS does not take Time Sensitive notices of Keel, and keeps its value")
    func focus() async throws {
        for can in [false, true] {
            let notifier = SilentUserNotifier()
            notifier.setCanBeTimeSensitive(can)
            try await Support.withStore(effects: .silent(notifier: notifier)) { store in
                #expect(store.canAlertsPassFocus == can)
                let model = SettingsViewModel(store: store)
                store.openSettings(pane: .notifications)
                let rows = model.sections.flatMap { section -> [SettingsRow] in
                    if case .rows(let rows) = section.content { rows } else { [] }
                }
                let row = try #require(rows.first { $0.id == "alerts.focus" })
                guard case .toggle(let toggle) = row.control else { Issue.record("no switch"); return }
                #expect((toggle.offReason == nil) == can)
                #expect((toggle.change != nil) == can, "without a change the switch is dimmed")
                #expect(toggle.isOn == store.settings.alertConfiguration.letAlertsThroughFocus)
                #expect(row.help?.contains("signed") == !can)
            }
        }
    }

    // MARK: - 9. The PIN

    @Test("the note that asks for a PIN goes as soon as one is set, and a wrong current PIN is told apart from other mistakes")
    func pinNote() async throws {
        try await Support.withStore(initialPIN: nil) { store in
            #expect(await !store.lockWorkspace())
            #expect(store.shownNote(for: .settings)?.text.contains("Set a 6-character PIN") == true)
            try await store.changeLockPIN(current: "", new: "123456", confirmation: "123456")
            #expect(store.shownNote(for: .settings) == nil)

            let model = SettingsViewModel(store: store)
            model.beginPINChange()
            #expect(await !model.submitPIN(current: "999999", new: "abcdef", confirmation: "abcdef"))
            #expect(model.pinForm?.isCurrentPINWrong == true)
            #expect(await !model.submitPIN(current: "123456", new: "abcdef", confirmation: "abcdeg"))
            #expect(model.pinForm?.isCurrentPINWrong == false)
        }
    }

    // MARK: - 12. The main window

    @Test("a command that shows something in the main window opens it again when it was closed, any other command does not")
    func commandsOpenTheMainWindow() async throws {
        for (command, opens) in [
            (CommandId.trade, true), (.buy, true), (.search, true), (.cancelAll, true), (.manageLists, true), (.alert, true),
            (.settings, false), (.shortcuts, false), (.themeDark, false), (.lock, false)
        ] {
            try await Support.withStore { store in
                var opened = 0
                store.openMainWindowIfClosed = { opened += 1 }
                #expect(await store.dispatchCommand(command))
                #expect(opened == (opens ? 1 : 0), "\(command)")
            }
        }
        // A dimmed command opens nothing.
        try await Support.withStore { store in
            var opened = 0
            store.openMainWindowIfClosed = { opened += 1 }
            #expect(await !store.dispatchCommand(.today))
            #expect(opened == 0)
        }
    }

    // MARK: - 13. Lists and their charts windows

    @Test("a list that is deleted takes its charts window along, Undo brings both back, Redo takes both away again", arguments: [false, true])
    func listAndItsWindow(fromCharts: Bool) async throws {
        try await Support.withStore { store in
            @MainActor func windows() -> [String] { store.chartsGridState.poppedOutWindows.map(\.setId) }
            #expect(await store.popOutChartsSet(id: "semis"))
            store.moveChartsPopOutWindow(setId: "semis", x: 40, y: 50)
            let window = try #require(store.chartsGridState.poppedOutWindows.first)
            if fromCharts {
                #expect(await store.requestDeleteChartsSet(id: "semis"))
            } else {
                #expect(await store.requestDeleteWatchlist(id: "semis"))
            }
            #expect(windows() == ["semis"], "nothing goes before the answer")
            await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
            #expect(!store.watchlists.contains { $0.id == "semis" })
            #expect(windows().isEmpty)

            #expect(await store.performUndo())
            #expect(store.watchlists.contains { $0.id == "semis" })
            #expect(store.chartsGridState.poppedOutWindows == [window])
            #expect(await store.performRedo())
            #expect(windows().isEmpty)
        }
    }

    @Test("a set that no longer exists opens no window at the start")
    func noWindowWithoutItsSet() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        #expect(await store.popOutChartsSet(id: "semis"))
        #expect(await store.popOutChartsSet(id: "etfs"))
        await store.saveWorkspaceLayout()
        let disk = store.diskStore
        let layout = try Data(contentsOf: disk.layoutFileURL)
        #expect(await store.requestDeleteWatchlist(id: "semis"))
        await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 1)
        await store.shutdown()
        // The layout as the earlier version left it: with the window of a list that has gone.
        try layout.write(to: disk.layoutFileURL)

        let (next, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await next.start()
        #expect(next.chartsGridState.poppedOutWindows.map(\.setId) == ["etfs"])
        await next.shutdown()
    }

    // MARK: - 14. The history file

    @Test("a damaged history says that the trades have to be imported again, and the copy has the date of today")
    func damagedHistory() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.tellAboutKeptFiles(also: [
            KeptFileNotice(fileName: "history.sqlite", finding: .damaged(copyPath: "data/history.sqlite.damaged-1")),
            KeptFileNotice(fileName: "alerts.json", finding: .damaged(copyPath: "config/alerts.json.damaged-1"))
        ])
        await store.refreshNotificationsAndUndoState()
        let item = try #require(store.notificationEntries.map(\.item).first { $0.id.hasPrefix("kept-files") })
        let lines = item.body.components(separatedBy: "\n")
        #expect(lines.count == 2)
        #expect(lines.first { $0.contains("alerts.json") }?.contains("What could be read is in use") == true)
        let history = try #require(lines.first { $0.contains("history.sqlite") })
        #expect(history.contains("not shown") && history.contains("import your statements again"))
        #expect(!history.contains("in use"))
        #expect(item.facts.count == 2)
        let chinese = EngineText(localizer: Localizer(language: .simplifiedChinese), now: item.timestamp).body(of: item)
        #expect(!chinese.contains("Damaged"))
        await store.shutdown()

        // The clock of the disk stands on another day than this Mac.
        let disk = try DiskStore(rootDirectory: root, clock: TestClock(now: Date(timeIntervalSince1970: 0)))
        try Data("{ \"rules\" : 3 }".utf8).write(to: disk.layoutFileURL)
        _ = try await disk.readKept([String: [Int]].self, at: disk.layoutFileURL, defaults: [:])
        guard case .damaged(let copy)? = await disk.takeKeptFileNotices().first?.finding else { Issue.record("nothing was put aside"); return }
        #expect(copy.contains(".damaged-\(Calendar(identifier: .gregorian).component(.year, from: Date()))-"), "\(copy)")
    }
}
