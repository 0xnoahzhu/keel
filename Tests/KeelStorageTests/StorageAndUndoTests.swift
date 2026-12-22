import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

@Suite("KeelStorage T07 — Watchlists, Settings, Ledgers, Statement Import, and Undo Storage")
struct StorageAndUndoTests {

    // MARK: - Helpers

    private func makeIsolatedDiskStore(function: String = #function) throws -> (DiskStore, URL) {
        let sanitized = function.filter { $0.isLetter || $0.isNumber }
        let rootURL = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t07-\(sanitized)")
        let store = try DiskStore(rootDirectory: rootURL)
        return (store, rootURL)
    }

    private func cleanupTempRoot(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private func easternDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int = 0
    ) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TradeDate.easternTimeZone
        var comps = DateComponents()
        comps.timeZone = TradeDate.easternTimeZone
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return try #require(calendar.date(from: comps))
    }

    // MARK: - 1. Shared Watchlist / Charts Sets, Scanner Lists, Columns & Multi-Step Undo/Redo

    @Test("Shared Watchlist/Charts sets add, rename, reorder, delete, scanner lists, columns, and multi-step Undo/Redo")
    func sharedWatchlistsScannersColumnsAndUndoRedo() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let undoStack = UndoStack()
        let watchlistStore = WatchlistStore(diskStore: diskStore, undoStack: undoStack, firstLists: WatchlistSet.sevenTestLists)

        // 1. Canonical defaults load cleanly (one list at a time, no collapsed state, `All` unions user lists + held).
        let initial = try await watchlistStore.load()
        #expect(initial.selectedListId == "mine")
        #expect(initial.lists.map(\.id) == ["all", "held", "mine", "macro", "semis", "etfs", "alerts"])
        #expect(WatchlistColumnId.last.defaultWidth == 60)
        #expect(WatchlistColumnId.change.defaultWidth == 50)
        #expect(WatchlistColumnId.changePercent.defaultWidth == 54)
        #expect(WatchlistColumnId.changePercent.minWidth == 48)
        #expect(WatchlistColumnId.symbol.minWidth == 72)

        // Automatic lists resolve live held positions & active alerts dynamically, and `All` appends held symbols not in user lists.
        let dynamicResolved = try await watchlistStore.lists(
            heldSymbols: ["NVDA", "TSLA", "COST"],
            activeAlertSymbols: ["AAPL", "brk.b"]
        )
        let allSet = try #require(dynamicResolved.first { $0.id == "all" })
        let heldSet = try #require(dynamicResolved.first { $0.id == "held" })
        let alertsSet = try #require(dynamicResolved.first { $0.id == "alerts" })
        #expect(allSet.symbols.last == "COST")
        #expect(heldSet.symbols == ["NVDA", "TSLA", "COST"])
        #expect(alertsSet.symbols == ["AAPL", "BRK B"])

        // Automatic lists can be put in order too (`customSymbolOrder`), with new members joining at the end (`ANSWERS.md`).
        let reorderedHeld = try await watchlistStore.reorderSymbol(
            "COST",
            inListId: "held",
            toIndex: 0,
            heldSymbols: ["NVDA", "TSLA", "COST"]
        )
        #expect(reorderedHeld)
        let heldWithNewMember = try await watchlistStore.lists(
            heldSymbols: ["NVDA", "TSLA", "COST", "ORCL"]
        )
        #expect(heldWithNewMember.first(where: { $0.id == "held" })?.symbols == ["COST", "NVDA", "TSLA", "ORCL"])
        _ = try await undoStack.undo()
        #expect(try await watchlistStore.lists(heldSymbols: ["NVDA", "TSLA", "COST"]).first(where: { $0.id == "held" })?.symbols == ["NVDA", "TSLA", "COST"])

        // Automatic lists cannot be renamed, deleted, or have symbols manually removed (verbatim `watchlist.js` words).
        await #expect(throws: StorageError.self) {
            _ = try await watchlistStore.renameList(id: "all", to: "Everything")
        }
        await #expect(throws: StorageError.self) {
            _ = try await watchlistStore.deleteList(id: "held")
        }
        await #expect(throws: StorageError.self) {
            _ = try await watchlistStore.removeSymbol("NVDA", fromListId: "all")
        }
        let autoWarnNote = await undoStack.note(for: .lists)
        #expect(autoWarnNote?.kind == .warning)
        #expect(autoWarnNote?.text == "All holds every symbol of your lists. Choose a list to add to. Its symbols cannot be removed.")

        // 2. Create user list (with auto-numbering for duplicate names) + add normalized symbol + Charts 16-symbol cap.
        let created1 = try await watchlistStore.createList(name: "New List", symbols: ["NVDA"])
        #expect(created1.name == "New List")
        #expect(try await watchlistStore.snapshot().selectedListId == created1.id)
        #expect(await undoStack.note(for: .lists)?.text == "List \u{201C}New List\u{201D} created.")

        let created2 = try await watchlistStore.createList(name: "New List")
        #expect(created2.name == "New List 2")

        let withBrk = try await watchlistStore.addSymbol("brk.b", toListId: created1.id)
        #expect(withBrk.symbols == ["NVDA", "BRK B"])
        #expect(await undoStack.note(for: .lists)?.text == "Added BRK B to New List.")

        // Charts 16-symbol cap enforced when adding from Charts (`enforceChartsGridLimit: true`).
        let fourteenMore = ["AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "AVGO", "TSM", "GOOGL", "SPY", "QQQ", "IWM", "LLY", "WMT"]
        for sym in fourteenMore {
            _ = try await watchlistStore.addSymbol(sym, toListId: created1.id, enforceChartsGridLimit: true)
        }
        #expect(try await watchlistStore.snapshot().lists.first(where: { $0.id == created1.id })?.symbols.count == 16)
        await #expect(throws: StorageError.self) {
            _ = try await watchlistStore.addSymbol("COST", toListId: created1.id, enforceChartsGridLimit: true)
        }

        // 3. Rename, reorder (`Manage Lists` drag / `⌥↑`), move symbol, and delete list.
        let renamed = try await watchlistStore.renameList(id: created2.id, to: "Breakouts")
        #expect(renamed.name == "Breakouts")
        // Rename has no noteText, so per `FEATURE-SPEC.md` §9.6 / `core.js` it clears the prior `.lists` inline note!
        #expect(await undoStack.note(for: .lists) == nil)

        let countBeforeMove = try await watchlistStore.snapshot().lists.count
        let movedOk = try await watchlistStore.reorderList(id: created2.id, toIndex: 2)
        #expect(movedOk)
        #expect(try await watchlistStore.snapshot().lists.count == countBeforeMove)
        #expect(try await watchlistStore.snapshot().lists[2].id == created2.id)

        try await watchlistStore.moveSymbol("BRK B", fromListId: created1.id, toListId: created2.id)
        #expect(try await watchlistStore.snapshot().lists.first(where: { $0.id == created2.id })?.symbols == ["BRK B"])
        #expect(try await watchlistStore.snapshot().lists.first(where: { $0.id == created1.id })?.symbols.contains("BRK B") == false)

        // 4. IB Scanner list lifecycle (verbatim `watchlist.js` words and rank drag refusal).
        let scannerList = try await watchlistStore.createScannerList(
            preset: .topPercentGainers,
            symbols: ["NVDA", "AMD"]
        )
        #expect(scannerList.isScanner)
        #expect(scannerList.manageListsTitle == "Top % gainers (IB scanner)")
        await #expect(throws: StorageError.self) {
            _ = try await watchlistStore.removeSymbol("NVDA", fromListId: scannerList.id)
        }
        #expect(await undoStack.note(for: .lists)?.text == "IB\u{2019}s scanner fills Top % gainers. Its symbols cannot be removed.")
        let scannerReorder = try await watchlistStore.reorderSymbol("AMD", inListId: scannerList.id, toIndex: 0)
        #expect(!scannerReorder)
        #expect(await undoStack.note(for: .lists)?.text == "IB\u{2019}s scanner ranks Top % gainers: its order cannot be changed.")

        let undoCountBeforeRefresh = await undoStack.snapshot().undoEntries.count
        try await watchlistStore.refreshScannerSymbols(scannerCode: "TOP_PERC_GAIN", symbols: ["AVGO", "TSM", "NVDA"])
        #expect(await undoStack.snapshot().undoEntries.count == undoCountBeforeRefresh)
        #expect(try await watchlistStore.snapshot().lists.first(where: { $0.id == scannerList.id })?.symbols == ["AVGO", "TSM", "NVDA"])

        // 5. Delete `"Breakouts"` while selected -> selection falls back to `"mine"`.
        _ = try await watchlistStore.selectList(id: created2.id)
        let deleted = try await watchlistStore.deleteList(id: created2.id)
        #expect(deleted.name == "Breakouts")
        #expect(try await watchlistStore.snapshot().selectedListId == "mine")
        #expect(await undoStack.note(for: .lists)?.text == "List \u{201C}Breakouts\u{201D} deleted.")

        // 6. Watchlist column bounds (`Symbol` pinned first, bounded widths, `< 248 pt` omission) and `.columns` note isolation.
        var colLayout = WatchlistColumnLayout()
        colLayout = colLayout.movingColumn(.symbol, to: 3)
        #expect(colLayout.columns.first == .symbol)
        #expect(colLayout.resolved(forContainerWidth: 240, activeSortField: .myOrder).omittedColumn == .change)
        #expect(colLayout.resolved(forContainerWidth: 240, activeSortField: .change).omittedColumn == .changePercent)
        #expect(colLayout.resolved(forContainerWidth: 240, activeSortField: .scannerFigure).omittedColumn == .changePercent)
        colLayout = colLayout.movingColumn(.changePercent, to: 1).settingWidth(300, for: .last).settingWidth(10, for: .change)
        #expect(colLayout.columns == [.symbol, .changePercent, .last, .change])
        #expect(colLayout.width(for: .last) == 132)
        #expect(colLayout.width(for: .change) == 44)
        _ = try await watchlistStore.updateColumnLayout(colLayout, noteText: "Moved Chg %.")
        // `.columns` note coexists independently alongside `.lists` note!
        #expect(await undoStack.note(for: .columns)?.text == "Moved Chg %.")
        #expect(await undoStack.note(for: .lists)?.text == "List \u{201C}Breakouts\u{201D} deleted.")

        // 3-click sort cycle (`ANSWERS.md`: numbers sort from largest first, `Symbol` from `A`).
        let s0 = WatchlistSortState()
        let s1 = s0.next(toggling: .changePercent)
        let s2 = s1.next(toggling: .changePercent)
        let s3 = s2.next(toggling: .changePercent)
        #expect(s1 == WatchlistSortState(field: .changePercent, ascending: false))
        #expect(s2 == WatchlistSortState(field: .changePercent, ascending: true))
        #expect(s3 == WatchlistSortState(field: .myOrder, ascending: true))
        let sym1 = s0.next(toggling: .symbol)
        let sym2 = sym1.next(toggling: .symbol)
        #expect(sym1 == WatchlistSortState(field: .symbol, ascending: true))
        #expect(sym2 == WatchlistSortState(field: .symbol, ascending: false))

        // 7. Multi-step `⌘Z` (`undo()`) and `⇧⌘Z` (`redo()`) with disk verification!
        // Step back 1: undo column change.
        let u1 = try await undoStack.undo()
        #expect(u1?.label == "Column Change")
        #expect(await undoStack.note(for: .columns) == nil)
        #expect(try await watchlistStore.snapshot().columnLayout.isDefault)
        // `.lists` note is STILL alive because only `.columns` was undone!
        #expect(await undoStack.note(for: .lists)?.text == "List \u{201C}Breakouts\u{201D} deleted.")

        // Dismissing the `.lists` inline note banner does NOT drop the operation from `⌘Z`!
        await undoStack.dismissNote(in: .lists)
        #expect(await undoStack.note(for: .lists) == nil)

        // Step back 2: `⌘Z` restores deleted `"Breakouts"` at exact index 2 and restores selection!
        let u2 = try await undoStack.undo()
        #expect(u2?.label == "Delete List")
        let afterRestoreSnap = try await watchlistStore.snapshot()
        #expect(afterRestoreSnap.lists[2].name == "Breakouts")
        #expect(afterRestoreSnap.lists[2].symbols == ["BRK B"])
        #expect(afterRestoreSnap.selectedListId == created2.id)

        // Step forward (`⇧⌘Z`): re-deletes `"Breakouts"` and re-applies column layout!
        let r2 = try await undoStack.redo()
        #expect(r2?.label == "Delete List")
        #expect(try await watchlistStore.snapshot().lists.contains(where: { $0.id == created2.id }) == false)
        #expect(await undoStack.note(for: .lists)?.text == "List \u{201C}Breakouts\u{201D} deleted.")

        let r1 = try await undoStack.redo()
        #expect(r1?.label == "Column Change")
        #expect(try await watchlistStore.snapshot().columnLayout.columns == [.symbol, .changePercent, .last, .change])

        // Reload fresh WatchlistStore from DiskStore to verify atomic persistence.
        let reloadedWatchlists = WatchlistStore(diskStore: diskStore)
        let persistedSnap = try await reloadedWatchlists.load()
        #expect(persistedSnap.columnLayout.columns == [.symbol, .changePercent, .last, .change])
        #expect(persistedSnap.lists.contains(where: { $0.id == created1.id }))
        #expect(persistedSnap.lists.contains(where: { $0.id == scannerList.id }))

        // 8. Older-form `watchlists.json` containing legacy `collapsedListIds` and lacking `customSymbolOrder` loads cleanly (`ANSWERS.md`).
        let (legacyDisk, legacyRoot) = try makeIsolatedDiskStore(function: "legacyWatchlistsJSON")
        defer { cleanupTempRoot(legacyRoot) }
        let legacyJSON = """
        {
          "schemaVersion": 1,
          "lists": [
            {"id": "all", "name": "All", "symbols": ["NVDA", "AAPL"], "isAutomatic": true, "isHidden": false},
            {"id": "mine", "name": "Mine", "symbols": ["NVDA", "MSFT"], "isAutomatic": false, "isHidden": false}
          ],
          "selectedListId": "mine",
          "collapsedListIds": ["all", "held"],
          "sortByListId": {"mine": {"field": "pct", "ascending": false}},
          "columnLayout": {"columns": ["sym", "last", "chg", "pct"], "customWidths": {"last": 64}},
          "nextListSequence": 3
        }
        """
        try FileManager.default.createDirectory(
            at: legacyDisk.watchlistsFileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(legacyJSON.utf8).write(to: legacyDisk.watchlistsFileURL)
        let legacyLoaded = try await WatchlistStore(diskStore: legacyDisk).load()
        #expect(legacyLoaded.selectedListId == "mine")
        #expect(legacyLoaded.lists.map(\.id) == ["all", "mine"])
        #expect(legacyLoaded.sortState(forListId: "mine") == WatchlistSortState(field: .changePercent, ascending: false))
        #expect(legacyLoaded.columnLayout.width(for: .last) == 64)
        #expect(legacyLoaded.nextListSequence == 3)
    }

    // MARK: - 2. Six-Pane SettingsStore, 7 Languages + RTL, Launch Page, & Market Strip Reorder

    @Test("Six-pane SettingsStore defaults to Portfolio, supports 7 languages + Arabic RTL, and reorders Market Strip with Undo/Redo")
    func settingsSixPanesLanguagesAndMarketStripUndo() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let undoStack = UndoStack()
        let settingsStore = SettingsStore(diskStore: diskStore, undoStack: undoStack)
        let watchlistStore = WatchlistStore(diskStore: diskStore, undoStack: undoStack)

        // All 6 panes + legacy aliases resolve cleanly.
        #expect(SettingsPane.allCases.count == 6)
        #expect(SettingsPane(resolving: "data") == .dataBudget)
        #expect(SettingsPane(resolving: "advanced") == .connection)

        // Launch page defaults to Portfolio (`FEATURE-SPEC.md` §2, §8).
        let defaults = try await settingsStore.load()
        #expect(defaults.launchPage == .portfolio)
        #expect(defaults.resolvedLaunchPage == .portfolio)
        #expect(defaults.marketStripSymbols == ["SPX", "NDX", "RUT", "VIX"])
        #expect(defaults.showMarketStrip)
        #expect(!defaults.showMarketStripMiniChart)
        #expect(defaults.reviewBeforeSendingAlwaysOn)
        #expect(defaults.confirmArmingDelaySeconds == 0.6)

        // `ANSWERS.md` Q2 alert engine rules live as settings, not hardcoded constants.
        #expect(defaults.alertConfiguration.defaultRepeatRule == .onlyOnce)
        #expect(defaults.alertConfiguration.defaultHours == .preMarketToAfterHours)
        #expect(defaults.alertConfiguration.defaultQuietMinutes == 5)
        #expect(defaults.alertConfiguration.redactLockedNotifications)
        #expect(!defaults.alertConfiguration.allowIndexAlerts)

        // Both languages round-trip.
        #expect(AppLanguageChoice.supportedBundleLanguages == [.english, .simplifiedChinese])
        for lang in AppLanguageChoice.supportedBundleLanguages {
            _ = try await settingsStore.setLanguage(lang)
            #expect(try await settingsStore.current().language == lang)
        }

        // Mockup `"zh"` alias decodes cleanly to `.simplifiedChinese`.
        let zhAliasData = Data(#""zh""#.utf8)
        let decodedZh = try JSONDecoder().decode(AppLanguageChoice.self, from: zhAliasData)
        #expect(decodedZh == .simplifiedChinese)

        // A language Keel no longer has follows macOS instead of making the settings unreadable.
        for removed in ["hi", "es", "fr", "ar", "bn"] {
            let data = Data("\"\(removed)\"".utf8)
            #expect(try JSONDecoder().decode(AppLanguageChoice.self, from: data) == .system)
        }

        // Trading hours defaults allow Regular and Extended, rejecting Early and Early + Day (`HOURS-SPEC.md` §2).
        _ = try await settingsStore.setDefaultTradingHours(.extended)
        #expect(try await settingsStore.current().defaultTradingHours == .extended)
        await #expect(throws: StorageError.self) {
            _ = try await settingsStore.setDefaultTradingHours(.early)
        }
        await #expect(throws: StorageError.self) {
            _ = try await settingsStore.setDefaultTradingHours(.earlyDay)
        }

        // Connection-lost notification in Keel is permanently locked on.
        await #expect(throws: StorageError.self) {
            _ = try await settingsStore.setNotificationChannels(
                NotificationChannelFlags(inKeel: false, macOS: false, sound: false),
                for: .connection
            )
        }

        // Data Budget level bands (`<70%` normal, `70..89%` warning, `>=90%` critical).
        #expect(DataBudgetTelemetry.band(used: 69, limit: 100) == .normal)
        #expect(DataBudgetTelemetry.band(used: 70, limit: 100) == .warning)
        #expect(DataBudgetTelemetry.band(used: 95, limit: 100) == .critical)

        // Market Strip add, `⌘←`/`⌘→` move, drag-reorder, 8-symbol cap, and out-of-order per-area inline note Undo!
        _ = try await settingsStore.addMarketStripSymbol("SPY")
        _ = try await settingsStore.addMarketStripSymbol("QQQ")
        _ = try await settingsStore.addMarketStripSymbol("IWM")
        _ = try await settingsStore.addMarketStripSymbol("brk.b")
        #expect(try await settingsStore.current().marketStripSymbols == ["SPX", "NDX", "RUT", "VIX", "SPY", "QQQ", "IWM", "BRK B"])

        // 9th symbol and duplicates are rejected with verbatim reasons.
        await #expect(throws: StorageError.self) {
            _ = try await settingsStore.addMarketStripSymbol("NVDA")
        }
        _ = try await settingsStore.removeMarketStripSymbol("BRK B")
        await #expect(throws: StorageError.self) {
            _ = try await settingsStore.addMarketStripSymbol("SPX")
        }

        // Drag-reorder VIX (`index 3`) to the front (`index 0`) and `⌘→` move SPX right (`+1`).
        _ = try await settingsStore.reorderMarketStripSymbol(fromIndex: 3, toIndex: 0)
        #expect(try await settingsStore.current().marketStripSymbols.prefix(4) == ["VIX", "SPX", "NDX", "RUT"])
        _ = try await settingsStore.moveMarketStripSymbol("SPX", by: 1)
        #expect(try await settingsStore.current().marketStripSymbols.prefix(4) == ["VIX", "NDX", "SPX", "RUT"])
        #expect(await undoStack.note(for: .settings)?.text == "Market strip symbols: VIX NDX SPX RUT SPY QQQ IWM.")

        // Perform a `.lists` action afterwards, then click `[Undo]` specifically on the `.settings` inline note!
        _ = try await watchlistStore.addSymbol("COST", toListId: "mine")
        #expect(await undoStack.note(for: .lists)?.text == "Added COST to Mine.")
        #expect(await undoStack.note(for: .settings)?.text == "Market strip symbols: VIX NDX SPX RUT SPY QQQ IWM.")

        let undoneSettingsEntry = try await undoStack.undoNote(in: .settings)
        #expect(undoneSettingsEntry?.label == "Setting Change")
        #expect(await undoStack.note(for: .settings) == nil)
        // Market strip reverted one step while `COST` in `Mine` (`.lists`) remained untouched!
        #expect(try await settingsStore.current().marketStripSymbols.prefix(4) == ["VIX", "SPX", "NDX", "RUT"])
        #expect(try await watchlistStore.snapshot().lists.first(where: { $0.id == "mine" })?.symbols.contains("COST") == true)

        // `⇧⌘Z` redoes the Market Strip move and persists to disk.
        _ = try await undoStack.redo()
        let reloadedSettings = try await SettingsStore(diskStore: diskStore).load()
        #expect(reloadedSettings.marketStripSymbols.prefix(4) == ["VIX", "NDX", "SPX", "RUT"])
        #expect(reloadedSettings.language == .simplifiedChinese)
    }

    // MARK: - 3. 90-Day Notification Pruning While Preserving OrderLedger Fills

    @Test("90-day notification pruning removes >90d notifications while preserving OrderLedger fills and supporting Needs Action + Undo")
    func ninetyDayNotificationPruningPreservesFills() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let now = try easternDate(year: 2026, month: 12, day: 4, hour: 13, minute: 52)
        let clock = TestClock(now: now)
        let undoStack = UndoStack()
        let notificationStore = NotificationStore(diskStore: diskStore, undoStack: undoStack, retentionDays: 90)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")

        let aapl = try Contract.stock("AAPL", primaryExchange: "NASDAQ")
        let nvda = try Contract.stock("NVDA", primaryExchange: "NASDAQ")

        // Record an older fill (120 days ago) and a today fill in OrderLedger.
        let day120Ago = clock.now.addingTimeInterval(-120.0 * 86_400.0)
        let oldFill = try OrderExecution(
            execId: "exec-old-120d",
            orderId: 101,
            accountId: "DU0000000",
            contract: aapl,
            side: .buy,
            quantity: 100,
            price: 205.50,
            venue: "NASDAQ",
            timestamp: day120Ago,
            commission: 1.00,
            source: .ibStatement
        )
        let todayFill = try OrderExecution(
            execId: "exec-today-1",
            orderId: 102,
            accountId: "DU0000000",
            contract: nvda,
            side: .buy,
            quantity: 100,
            price: 181.20,
            venue: "NASDAQ",
            timestamp: clock.now.addingTimeInterval(-3_600),
            commission: 0.50,
            source: .ibGateway
        )
        _ = try await ledger.recordExecutions([oldFill, todayFill], confirmedLiveFromIB: true)

        // Seed notifications at 120d, 91d, exact 90d boundary, yesterday, and today (Needs Action reject + fill).
        let expired120 = NotificationItem(
            id: "n-120d",
            timestamp: day120Ago,
            kind: .fill,
            symbol: "AAPL",
            title: "Bought 100 AAPL @ 205.50",
            body: "Filled 120 days ago."
        )
        let expired91 = NotificationItem(
            id: "n-91d",
            timestamp: clock.now.addingTimeInterval(-91.0 * 86_400.0),
            kind: .priceAlert,
            symbol: "NVDA",
            title: "NVDA crossed 150.00",
            body: "91 days ago."
        )
        let boundary90 = NotificationItem(
            id: "n-90d",
            timestamp: clock.now.addingTimeInterval(-90.0 * 86_400.0),
            kind: .connection,
            title: "IB Gateway nightly restart",
            body: "Exactly 90 days ago.",
            isUnread: false
        )
        let yesterdayFillNotif = NotificationItem(
            id: "n-yest",
            timestamp: clock.now.addingTimeInterval(-86_400.0),
            kind: .fill,
            symbol: "AAPL",
            title: "Sold 50 AAPL @ 222.80",
            body: "Realized +412.60.",
            isUnread: false
        )
        let urgentReject = NotificationItem(
            id: "n-reject",
            timestamp: clock.now.addingTimeInterval(-600),
            kind: .reject,
            symbol: "AAPL",
            title: "Order rejected · Sell 50 AAPL stop 220.00",
            body: "IBKR: the stop price is above the last price.",
            facts: [NotificationFact(label: "Last price then", value: "218.40")],
            needsAction: true,
            isUnread: true
        )

        try await notificationStore.appendAll(
            [expired120, expired91, boundary90, yesterdayFillNotif, urgentReject],
            asOf: clock.now
        )

        let retainedIds = try await notificationStore.allItems().map(\.id)
        #expect(retainedIds == ["n-reject", "n-yest", "n-90d"])

        // Advance TestClock by 2 days -> `n-90d` expires and is pruned, while BOTH OrderLedger fills stay 100% intact!
        clock.advance(by: .seconds(2 * 86_400))
        let prunedCount = try await notificationStore.pruneExpired(asOf: clock.now)
        #expect(prunedCount == 1)
        #expect(try await notificationStore.allItems().map(\.id) == ["n-reject", "n-yest"])

        // Dismissing `n-yest` fill notification also preserves OrderLedger's fills, and supports `⌘Z` Undo!
        _ = try await notificationStore.dismiss(id: "n-yest")
        #expect(try await notificationStore.allItems().map(\.id) == ["n-reject"])
        let preservedLedgerFills = try await ledger.allExecutions(currentTradeDate: .canonicalMockToday)
        #expect(preservedLedgerFills.map(\.execId).sorted() == ["exec-old-120d", "exec-today-1"])

        _ = try await undoStack.undo()
        #expect(try await notificationStore.allItems().map(\.id) == ["n-reject", "n-yest"])

        // Urgent badge, Needs Action -> "I've Handled It" + Undo, and locked-screen redaction.
        let badgeBefore = try await notificationStore.badgeSummary(isConnectionUp: true)
        #expect(badgeBefore.unreadCount == 1)
        #expect(badgeBefore.needsActionCount == 1)
        #expect(badgeBefore.isUrgent)

        let lockedItems = try await notificationStore.allItems(isLocked: true)
        #expect(lockedItems.allSatisfy { $0.symbol == nil && $0.facts.isEmpty && !$0.title.contains("220.00") })

        _ = try await notificationStore.setHandled(id: "n-reject", isHandled: true)
        let needsActionGroups = try await notificationStore.pageGroups(category: .needsAction, relativeTo: clock.now)
        #expect(needsActionGroups.isEmpty)
        let badgeAfterHandled = try await notificationStore.badgeSummary(isConnectionUp: true)
        #expect(!badgeAfterHandled.isUrgent)
        #expect(badgeAfterHandled.unreadCount == 0)

        // Undo `"Mark as Handled"` puts `n-reject` right back into `Needs Action`!
        _ = try await undoStack.undo()
        #expect(try await notificationStore.pageGroups(category: .needsAction, relativeTo: clock.now).first?.entries.first?.id == "n-reject")
    }

    // MARK: - 4. Trade-Date Roll (Wed 8:14 PM -> Thu) and Honest DataSourceTags

    @Test("Wednesday 8:14 PM ET fill groups under Thursday trade date with Today (from IBKR) / Recorded by Keel / IB statement tags")
    func wednesdayEveningFillRollsToThursdayWithHonestSourceTags() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let thursday = TradeDate(year: 2026, month: 12, day: 3)
        let friday = TradeDate(year: 2026, month: 12, day: 4)
        let tuesday = TradeDate(year: 2026, month: 12, day: 1)

        let msft = try Contract.stock("MSFT", primaryExchange: "NASDAQ")
        let nvda = try Contract.stock("NVDA", primaryExchange: "NASDAQ")
        let qqq = try Contract.etf("QQQ", primaryExchange: "ARCA")

        // 1. Wednesday Dec 2, 2026 at 8:14 PM ET (`20:14` Early session on `IBEOS`) belongs to Thursday Dec 3 trade date!
        let wed814pm = try easternDate(year: 2026, month: 12, day: 2, hour: 20, minute: 14)
        let thu215pm = try easternDate(year: 2026, month: 12, day: 3, hour: 14, minute: 15)
        let tue1102am = try easternDate(year: 2026, month: 12, day: 1, hour: 11, minute: 2)
        let fri941am = try easternDate(year: 2026, month: 12, day: 4, hour: 9, minute: 41)

        let thursdaySessionLedger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        let wedNightFill = try OrderExecution(
            execId: "exec-wed-814pm",
            orderId: 201,
            accountId: "DU0000000",
            contract: msft,
            side: .buy,
            quantity: 50,
            price: 450.41,
            venue: "IBEOS",
            timestamp: wed814pm,
            commission: 1.00,
            source: .ibGateway
        )
        let thuAfternoonFill = try OrderExecution(
            execId: "exec-thu-215pm",
            orderId: 202,
            accountId: "DU0000000",
            contract: msft,
            side: .sell,
            quantity: 50,
            price: 448.20,
            venue: "NASDAQ",
            timestamp: thu215pm,
            commission: 1.00,
            realizedPnL: 904.00,
            source: .ibGateway
        )
        _ = try await thursdaySessionLedger.recordExecutions([wedNightFill, thuAfternoonFill], confirmedLiveFromIB: true)

        // On Thursday (`currentTradeDate == Thu Dec 3`), both Wednesday 8:14 PM and Thursday 2:15 PM group under Thursday with `"Today (from IBKR)"`!
        let thuGroups = try await thursdaySessionLedger.fillGroups(range: .today, currentTradeDate: thursday)
        #expect(thuGroups.count == 1)
        let thuGroup = try #require(thuGroups.first)
        #expect(thuGroup.tradeDate == thursday)
        #expect(thuGroup.pillLabel == "Today (from IBKR)")
        #expect(thuGroup.source == .ibGateway)
        #expect(thuGroup.rows.count == 2)
        #expect(thuGroup.totalCommission == 2.00)
        #expect(thuGroup.totalRealizedPnL == 904.00)

        let wedRow = try #require(thuGroup.rows.first { $0.execution.execId == "exec-wed-814pm" })
        #expect(wedRow.isPriorEveningFill)
        #expect(wedRow.session == .early)
        #expect(wedRow.displayTimeLabel == "Wed 8:14 PM")
        #expect(wedRow.priorEveningExplanation?.contains("belongs to the trade date Thu, Dec 3: a trade date starts at 8:00 PM the evening before") == true)

        // 2. Next day (`Friday Dec 4`): open a fresh OrderLedger instance simulating app relaunch on Friday!
        let fridaySessionLedger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        try await fridaySessionLedger.load()

        // Add Friday's live IB fill + Friday's live IB cancellation + Tuesday's imported IB statement fill.
        let friLiveFill = try OrderExecution(
            execId: "exec-fri-941am",
            orderId: 203,
            accountId: "DU0000000",
            contract: nvda,
            side: .buy,
            quantity: 100,
            price: 181.20,
            venue: "NASDAQ",
            timestamp: fri941am,
            commission: 0.50,
            source: .ibGateway
        )
        _ = try await fridaySessionLedger.recordExecution(friLiveFill, confirmedLiveFromIB: true)

        let tueStatementFill = try OrderExecution(
            execId: "exec-tue-stmt",
            orderId: 204,
            accountId: "DU0000000",
            contract: qqq,
            side: .buy,
            quantity: 100,
            price: 498.00,
            venue: "ARCA",
            timestamp: tue1102am,
            commission: 1.00,
            source: .ibStatement
        )
        _ = try await fridaySessionLedger.mergeStatementExecutions([tueStatementFill])

        // Verify all 3 honest source pills side by side on Friday!
        let weekGroups = try await fridaySessionLedger.fillGroups(range: .sevenDays, currentTradeDate: friday)
        #expect(weekGroups.map(\.tradeDate) == [friday, thursday, tuesday])
        #expect(weekGroups[0].pillLabel == "Today (from IBKR)")
        #expect(weekGroups[0].source == .ibGateway)
        #expect(weekGroups[1].pillLabel == "Recorded by Keel")
        #expect(weekGroups[1].source == .recordedByKeel)
        #expect(weekGroups[2].pillLabel == "IB statement")
        #expect(weekGroups[2].source == .ibStatement)

        // Range filters (`Today` = 1 day, `2 days` = Fri + Thu), plus T23 verbatim cancelled-orders sentence.
        #expect(try await fridaySessionLedger.fillGroups(range: .today, currentTradeDate: friday).map(\.tradeDate) == [friday])
        #expect(try await fridaySessionLedger.fillGroups(range: .twoDays, currentTradeDate: friday).map(\.tradeDate) == [friday, thursday])
        #expect(OrderLedger.cancelledOrdersSentence == "Cancelled orders come from IBKR and cover today only.")
    }

    // MARK: - 5. IB Flex XML & CSV Statement Import and Deduplication

    @Test("IB Flex XML and Flex/Activity CSV statement import parses stocks/ETFs/options, skips out-of-scope rows, and deduplicates cleanly")
    func flexXMLAndCSVImportAndDeduplication() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let friday = TradeDate(year: 2026, month: 12, day: 4)
        let thursday = TradeDate(year: 2026, month: 12, day: 3)
        let wednesday = TradeDate(year: 2026, month: 12, day: 2)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")

        // Pre-seed a locally recorded fill from Wednesday 8:14 PM ET (Thursday trade date) without commission yet.
        let msft = try Contract.stock("MSFT", primaryExchange: "NASDAQ")
        let localRecorded = try OrderExecution(
            execId: "0000e1a7.67501111.01.01",
            orderId: 501,
            accountId: "DU0000000",
            contract: msft,
            side: .buy,
            quantity: 50,
            price: 450.41,
            venue: "SMART",
            timestamp: try easternDate(year: 2026, month: 12, day: 2, hour: 20, minute: 14),
            commission: nil,
            source: .recordedByKeel
        )
        _ = try await ledger.recordExecution(localRecorded)
        #expect(try await ledger.shouldShowStatementSetupHint(range: .sevenDays, currentTradeDate: friday))

        // 1. Import IB Flex Query XML containing:
        //    - An ORDER rollup summary row (must be skipped)
        //    - An out-of-scope EUR forex row & ES future row (must be skipped and recorded)
        //    - The matching Wednesday 8:14 PM ET MSFT fill (`0000e1a7.67501111.01`, upgrading Thursday to `IB statement` and filling commission `1.00`)
        //    - A `BRK.B` stock fill normalized to `BRK B`
        //    - An ETF fill (`SPY`, `subCategory="ETF"`)
        //    - A listed US equity option fill using OCC 21-char symbol (`TSLA  261218P00340000`)
        let flexXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <FlexQueryResponse queryName="KeelTrades" type="AF">
          <FlexStatements count="1">
            <FlexStatement accountId="DU0000000" fromDate="20261201" toDate="20261203">
              <Trades>
                <Trade accountId="DU0000000" assetCategory="STK" symbol="MSFT" levelOfDetail="ORDER" buySell="BUY" quantity="50" tradePrice="450.41" dateTime="20261202;201400" />
                <Trade accountId="DU0000000" assetCategory="CASH" currency="EUR" symbol="EUR.USD" levelOfDetail="EXECUTION" buySell="BUY" quantity="1000" tradePrice="1.05" dateTime="20261202;101500" />
                <Trade accountId="DU0000000" assetCategory="FUT" currency="USD" symbol="ESZ6" levelOfDetail="EXECUTION" buySell="BUY" quantity="1" tradePrice="6050.00" dateTime="20261202;101600" />
                <Trade accountId="DU0000000" assetCategory="STK" currency="USD" symbol="MSFT" listingExchange="NASDAQ" exchange="IBEOS" levelOfDetail="EXECUTION" ibExecID="0000e1a7.67501111.01" ibOrderID="501" buySell="BUY" quantity="50" tradePrice="450.41" ibCommission="-1.00" fifoPnlRealized="0" openCloseIndicator="O" dateTime="20261202;201400" />
                <Trade accountId="DU0000000" assetCategory="STK" subCategory="COMMON" currency="USD" symbol="BRK.B" listingExchange="NYSE" exchange="NYSE" levelOfDetail="EXECUTION" ibExecID="0000e1a7.67502222.01" ibOrderID="502" buySell="BUY" quantity="10" tradePrice="462.50" ibCommission="-0.85" fifoPnlRealized="0" openCloseIndicator="O" dateTime="20261202;113000" />
                <Trade accountId="DU0000000" assetCategory="STK" subCategory="ETF" currency="USD" symbol="SPY" listingExchange="ARCA" exchange="ARCA" levelOfDetail="EXECUTION" ibExecID="0000e1a7.67503333.01" ibOrderID="503" buySell="SELL" quantity="-100" tradePrice="602.10" ibCommission="-1.20" fifoPnlRealized="315.40" openCloseIndicator="C" notes="L" dateTime="20261202;155800" />
                <Trade accountId="DU0000000" assetCategory="OPT" currency="USD" symbol="TSLA  261218P00340000" exchange="CBOE" levelOfDetail="EXECUTION" ibExecID="0000e1a7.67504444.01" ibOrderID="504" buySell="SELL" quantity="-2" tradePrice="9.80" ibCommission="-1.30" fifoPnlRealized="0" openCloseIndicator="O" dateTime="20261202;140500" />
              </Trades>
            </FlexStatement>
          </FlexStatements>
        </FlexQueryResponse>
        """

        let xmlImport1 = try await StatementImporter.importStatement(flexXML, into: ledger)
        #expect(xmlImport1.parseResult.format == .flexXML)
        #expect(xmlImport1.parseResult.skippedSummaryRowCount == 1)
        #expect(xmlImport1.parseResult.skippedRows.count == 2)
        #expect(xmlImport1.importedCount == 3)
        #expect(xmlImport1.deduplicatedCount == 1)
        #expect(xmlImport1.upgradedFromLocalRecordCount == 1)
        #expect(xmlImport1.coveredTradeDates == [wednesday, thursday])
        #expect(try await ledger.shouldShowStatementSetupHint(range: .sevenDays, currentTradeDate: friday) == false)

        // Re-importing the exact same Flex XML produces 0 new rows and 4 deduplicated matches!
        let xmlImport2 = try await StatementImporter.importStatement(flexXML, into: ledger)
        #expect(xmlImport2.importedCount == 0)
        #expect(xmlImport2.deduplicatedCount == 4)

        // 2. Import an overlapping IB Activity Statement CSV (which lacks `IBExecID` columns!) containing:
        //    - The same Wednesday 8:14 PM MSFT fill & Wednesday TSLA option fill (must deduplicate 1-to-1!)
        //    - One brand-new Thursday AMD closing fill (must import!)
        //    - A `SubTotal` row and `Dividends` section (must be skipped!)
        let activityCSV = """
        Statement,Header,Field Name,Field Value
        Statement,Data,Account,DU0000000
        Dividends,Header,Currency,Date,Description,Amount
        Dividends,Data,USD,2026-12-02,AAPL Cash Dividend,24.00
        Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,C. Price,Proceeds,Comm/Fee,Basis,Realized P/L,MTM P/L,Code
        Trades,Data,Order,Stocks,USD,MSFT,"2026-12-02, 20:14:00",50,450.41,448.20,-22520.50,-1.00,22521.50,0,-110.50,O
        Trades,Data,Order,Equity and Index Options,USD,TSLA 18DEC26 340 P,"2026-12-02, 14:05:00",-2,9.80,8.95,1960.00,-1.30,-1958.70,0,170.00,O
        Trades,Data,Order,Stocks,USD,AMD,"2026-12-03, 10:20:00",-100,141.50,140.00,14150.00,-1.05,-13640.00,508.95,150.00,C
        Trades,Data,SubTotal,Stocks,USD,,,,,,-8370.50,-2.05,-8881.50,508.95,39.50,
        """

        let csvImport1 = try await StatementImporter.importStatement(activityCSV, into: ledger)
        #expect(csvImport1.parseResult.format == .csv)
        #expect(csvImport1.parseResult.skippedSummaryRowCount == 1)
        #expect(csvImport1.importedCount == 1)
        #expect(csvImport1.deduplicatedCount == 2)

        // Re-importing the same Activity CSV again imports 0 rows and deduplicates all 3!
        let csvImport2 = try await StatementImporter.importStatement(activityCSV, into: ledger)
        #expect(csvImport2.importedCount == 0)
        #expect(csvImport2.deduplicatedCount == 3)

        // Verify final grouped ledger contents, contracts, commissions, liquidation flag, and `"IB statement"` provenance!
        let allGroups = try await ledger.fillGroups(range: .sevenDays, currentTradeDate: friday)
        #expect(allGroups.map(\.tradeDate) == [thursday, wednesday])
        #expect(allGroups[0].pillLabel == "IB statement")
        #expect(allGroups[0].rows.count == 2) // MSFT (Wed 8:14 PM -> Thu) + AMD (Thu 10:20 AM)
        #expect(allGroups[0].totalCommission == 2.05)
        #expect(allGroups[0].totalRealizedPnL == 508.95)

        let upgradedMsft = try #require(allGroups[0].rows.first { $0.execution.contract.symbol == "MSFT" })
        #expect(upgradedMsft.execution.commission == 1.00)
        #expect(upgradedMsft.execution.venue == "IBEOS")
        #expect(upgradedMsft.execution.source == .ibStatement)

        #expect(allGroups[1].pillLabel == "IB statement")
        #expect(allGroups[1].rows.count == 3) // BRK B, SPY (ETF + liquidation), TSLA Dec 18 340 P
        let spyExec = try #require(allGroups[1].fills.first { $0.contract.symbol == "SPY" })
        #expect(spyExec.contract.kind == .etf)
        #expect(spyExec.isLiquidation)
        #expect(spyExec.realizedPnL == 315.40)

        let brkExec = try #require(allGroups[1].fills.first { $0.contract.symbol == "BRK B" })
        #expect(brkExec.contract.symbol == "BRK B")

        let tslaOptExec = try #require(allGroups[1].fills.first { $0.contract.kind == .option })
        #expect(tslaOptExec.contract.displayLabel == "TSLA Dec 18 340 P")

        // Strict out-of-scope policy throws when encountering `FUT` / `EUR`.
        await #expect(throws: StorageError.self) {
            _ = try await StatementImporter.importStatement(
                flexXML,
                into: ledger,
                outOfScopePolicy: .rejectStrict
            )
        }
    }

    // MARK: - 6. Atomic Temp-Dir Writes, Caches, Reset Keel Split, and Zero `~/Library` Access

    @Test("Atomic temp-dir writes leave zero temp files, isolate away from ~/Library, cache contracts/option bars, and honor Reset Keel split")
    func atomicTempWritesCachesAndResetKeelSplit() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        // Rule 15: Verify root is strictly inside temporary storage and never touches Application Support / Library.
        let rootPath = rootURL.path(percentEncoded: false)
        let tempBase = FileManager.default.temporaryDirectory.standardizedFileURL.path(percentEncoded: false)
        #expect(rootPath.hasPrefix(tempBase))
        #expect(!rootPath.contains("Application Support"))

        // Refuses reads/writes to any path outside `rootDirectory`.
        let siblingOutsideURL = rootURL.deletingLastPathComponent().appendingPathComponent("outside-escape.json")
        await #expect(throws: StorageError.pathOutsideRoot(siblingOutsideURL.standardizedFileURL.path(percentEncoded: false))) {
            try await diskStore.writeJSON(["nope": "nope"], to: siblingOutsideURL)
        }

        // Populate every storage surface across `data/`, `config/`, `caches/`, and `logs/`.
        let settingsStore = SettingsStore(diskStore: diskStore)
        _ = try await settingsStore.setTheme(.dark)

        let watchlistStore = WatchlistStore(diskStore: diskStore)
        _ = try await watchlistStore.createList(name: "Semiconductor Focus", symbols: ["NVDA", "AVGO"])

        let notificationStore = NotificationStore(diskStore: diskStore)
        let refNow = try easternDate(year: 2026, month: 12, day: 4, hour: 13, minute: 52)
        _ = try await notificationStore.append(
            NotificationItem(id: "n-keep", timestamp: refNow, kind: .priceAlert, symbol: "NVDA", title: "NVDA 185", body: "Hit"),
            asOf: refNow
        )

        let nvda = try Contract.stock("NVDA", conId: 481_574, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
        let tslaPut = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put, conId: 912_345)

        // Alerts (`data/alerts.json`)
        let alertCondition = AlertCondition(kind: .risesAbove, parameters: [.value: .number(190.0)])
        let alertRule = try AlertRule(
            id: "al-1",
            subject: .symbol(nvda),
            condition: alertCondition,
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            note: "Breakout level",
            createdAt: refNow
        )
        try await diskStore.saveAlerts([alertRule])

        // OrderLedger (`data/ledger/DU0000000/fills.jsonl`)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        _ = try await ledger.recordExecution(
            try OrderExecution(
                execId: "exec-keep-1",
                orderId: 601,
                accountId: "DU0000000",
                contract: nvda,
                side: .buy,
                quantity: 25,
                price: 184.00,
                venue: "NASDAQ",
                timestamp: refNow
            )
        )

        // Held-option bar cache (`data/ledger/held-option-bars/`) merges timestamps and rejects stock contracts.
        let t1 = refNow.addingTimeInterval(-600)
        let t2 = refNow.addingTimeInterval(-300)
        let bar1 = Bar(timestamp: t1, open: 9.4, high: 9.6, low: 9.3, close: 9.5, volume: 12, interval: .minute5)
        let bar1Updated = Bar(timestamp: t1, open: 9.4, high: 9.7, low: 9.3, close: 9.65, volume: 18, interval: .minute5)
        let bar2 = Bar(timestamp: t2, open: 9.65, high: 9.8, low: 9.5, close: 9.75, volume: 22, interval: .minute5)

        _ = try await diskStore.recordHeldOptionBars(contract: tslaPut, interval: .minute5, bars: [bar2, bar1], at: refNow)
        let mergedSeries = try await diskStore.recordHeldOptionBars(
            contract: tslaPut,
            interval: .minute5,
            bars: [bar1Updated],
            at: refNow
        )
        #expect(mergedSeries.bars.count == 2)
        #expect(mergedSeries.bars[0].timestamp == t1)
        #expect(mergedSeries.bars[0].close == 9.65)
        #expect(mergedSeries.bars[1].timestamp == t2)

        await #expect(throws: StorageError.expectedOptionContract("NVDA")) {
            _ = try await diskStore.recordHeldOptionBars(contract: nvda, interval: .minute5, bars: [bar1], at: refNow)
        }

        // Resettable caches (`caches/`) and logs (`logs/`).
        try await diskStore.cacheContract(nvda, timeZoneId: "US/Eastern", at: refNow)
        let rule26 = try PriceIncrementRule(
            ruleId: 26,
            bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)]
        )
        try await diskStore.cacheMarketRule(rule26, at: refNow)
        try await diskStore.cacheLockBars(symbol: "NVDA", bars: [bar1, bar2], at: refNow)
        try await diskStore.appendLogLine("Session started for DU•••••••", at: refNow)

        #expect(try await diskStore.cachedContract(conId: 481_574)?.contract.symbol == "NVDA")
        #expect(try await diskStore.cachedMarketRule(ruleId: 26)?.increment(forPrice: 184.0) == 0.01)
        #expect(try await diskStore.cachedLockBars(symbol: "nvda")?.bars.count == 2)
        #expect(try await diskStore.readLog().contains("Session started"))

        // Verify zero leftover `.tmp` files anywhere under `rootURL`.
        let enumerator = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: nil)
        var leftoverTemps: [String] = []
        while let fileURL = enumerator?.nextObject() as? URL {
            if fileURL.pathExtension == "tmp" {
                leftoverTemps.append(fileURL.lastPathComponent)
            }
        }
        #expect(leftoverTemps.isEmpty)

        // Execute `Reset Keel` storage wipe (`LOCK-SPEC.md` §5): wipes `config/`, `caches/`, `logs/` while preserving `data/`!
        try await diskStore.resetConfigurationAndCaches()

        #expect(try await diskStore.cachedContract(conId: 481_574) == nil)
        #expect(try await diskStore.cachedMarketRule(ruleId: 26) == nil)
        #expect(try await diskStore.cachedLockBars(symbol: "NVDA") == nil)
        #expect(try await diskStore.readLog().isEmpty)
        #expect(try await SettingsStore(diskStore: diskStore).load().theme == .auto)

        // Every `data/` store survived `Reset Keel` unscathed!
        #expect(try await WatchlistStore(diskStore: diskStore).load().lists.contains { $0.name == "Semiconductor Focus" })
        #expect(try await NotificationStore(diskStore: diskStore).load().map(\.id) == ["n-keep"])
        #expect(try await diskStore.loadAlerts()?.map(\.id) == ["al-1"])
        let survivingLedger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        #expect(try await survivingLedger.allExecutions(currentTradeDate: .canonicalMockToday).map(\.execId) == ["exec-keep-1"])
        #expect(try await diskStore.heldOptionBars(contract: tslaPut, interval: .minute5)?.bars.count == 2)
    }

    // MARK: - 7. Flat Flex CSV, Child-Tag XML, Twin Partial Fills, Sunday 6:30 PM Roll, & Undo Depth Cap

    @Test("Flat Flex CSV, child-element XML, twin partial fills, Sunday 6:30 PM ET roll, and UndoStack 50-entry cap hold")
    func flatFlexCSVTwinPartialsSundayRollAndUndoCap() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let monday = TradeDate(year: 2026, month: 12, day: 7)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")

        // 1. Flat Flex Query CSV written to a file inside temp root:
        //    - Two same-second partial fills on Sunday Dec 6, 2026 at 6:30 PM ET (`18:30:00`, Early session rolling to Monday Dec 7)
        //      carrying DISTINCT real `IBExecID`s (`exec-part-a` and `exec-part-b` -> BOTH must import!)
        let flatFlexCSV = """
        "ClientAccountID","AssetClass","SubCategory","CurrencyPrimary","Symbol","DateTime","Quantity","TradePrice","IBCommission","FifoPnlRealized","Buy/Sell","Exchange","IBExecID","IBOrderID"
        "DU0000000","STK","COMMON","USD","NVDA","20261206;183000","150","185.10","-0.75","0","BUY","IBEOS","exec-part-a","801"
        "DU0000000","STK","COMMON","USD","NVDA","20261206;183000","350","185.10","-1.25","0","BUY","IBEOS","exec-part-b","801"
        """
        let csvFileURL = rootURL.appendingPathComponent("flex-flat.csv")
        try flatFlexCSV.write(to: csvFileURL, atomically: true, encoding: .utf8)

        let flatResult = try await StatementImporter.importStatementFile(at: csvFileURL, into: ledger)
        #expect(flatResult.importedCount == 2)
        #expect(flatResult.deduplicatedCount == 0)
        #expect(flatResult.coveredTradeDates == [monday])

        // 2. Child-element Flex XML with explicit option tags (`<underlyingSymbol>`, `<expiry>`, `<strike>`, `<putCall>`).
        let childTagXML = """
        <FlexQueryResponse>
          <FlexStatements>
            <FlexStatement accountId="DU0000000">
              <TradeConfirms>
                <TradeConfirm>
                  <accountId>DU0000000</accountId>
                  <assetCategory>OPT</assetCategory>
                  <currency>USD</currency>
                  <underlyingSymbol>NVDA</underlyingSymbol>
                  <expiry>2026-12-18</expiry>
                  <strike>190</strike>
                  <putCall>C</putCall>
                  <multiplier>100</multiplier>
                  <buySell>BUY</buySell>
                  <quantity>3</quantity>
                  <tradePrice>4.25</tradePrice>
                  <commission>-1.95</commission>
                  <exchange>CBOE</exchange>
                  <tradeDate>20261207</tradeDate>
                  <tradeTime>093512</tradeTime>
                  <execID>exec-opt-child-1</execID>
                </TradeConfirm>
              </TradeConfirms>
            </FlexStatement>
          </FlexStatements>
        </FlexQueryResponse>
        """
        let childResult = try await StatementImporter.importStatement(childTagXML, into: ledger)
        #expect(childResult.importedCount == 1)

        let monGroups = try await ledger.fillGroups(range: .today, currentTradeDate: monday)
        #expect(monGroups.count == 1)
        #expect(monGroups[0].tradeDate == monday)
        #expect(monGroups[0].rows.count == 3)
        #expect(monGroups[0].pillLabel == "IB statement")
        let sunRow = try #require(monGroups[0].rows.first { $0.execution.execId == "exec-part-a" })
        #expect(sunRow.isPriorEveningFill)
        #expect(sunRow.displayTimeLabel == "Sun 6:30 PM")
        #expect(sunRow.priorEveningExplanation?.contains("6:00 PM on Sunday") == true)

        // 3. UndoStack 50-entry cap eviction and menu titles.
        let cappedUndo = UndoStack(maxDepth: 50)
        for step in 1...55 {
            _ = await cappedUndo.recordSync(
                label: "Step \(step)",
                area: .settings,
                noteText: "Did step \(step).",
                undo: {},
                redo: {}
            )
        }
        let snap = await cappedUndo.snapshot()
        #expect(snap.undoEntries.count == 50)
        #expect(snap.undoEntries.first?.label == "Step 6")
        #expect(snap.topUndo?.label == "Step 55")
        #expect(snap.undoMenuTitle == "Undo Step 55")
        #expect(snap.redoMenuTitle == "Redo")

        _ = try await cappedUndo.undo()
        let afterOneUndo = await cappedUndo.snapshot()
        #expect(afterOneUndo.undoMenuTitle == "Undo Step 54")
        #expect(afterOneUndo.redoMenuTitle == "Redo Step 55")
    }

    // MARK: - 8. Statement Import Multi-Account Isolation, BRK B OCC Options, Decimal Money, & BOM/Date Formats

    @Test("StatementImporter isolates multi-account XML/CSV blocks, parses BRK B OCC & 3-token options, skips CLOSED_LOT/busts, and sums sub-cent Decimal fees")
    func statementImportMultiAccountOptionsMoneyAndDateFormats() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let wednesday = TradeDate(year: 2026, month: 12, day: 2)
        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")

        // 1. UTF-8 BOM-prefixed multi-account Flex XML:
        //    - First `<FlexStatement accountId="DU0000001">` contains a child `<Trade>` WITHOUT `accountId` -> must stay scoped to `DU0000001` and be skipped!
        //    - Second `<FlexStatement accountId="DU0000000">` contains:
        //      * `CLOSED_LOT` and `WASH_SALE` detail rows -> skipped in `skippedSummaryRowCount`
        //      * `BUY (Ca.)` busted trade reversal & `ibCommissionCurrency="CAD"` row -> skipped in `skippedRows`
        //      * `BRK B 261218C00450000` 21-char OCC option -> underlying `"BRK B"` (not `"BRKB"`!)
        //      * 10 partial stock fills each paying `-0.354` sub-cent TAF/SEC fee -> `totalCommission == 3.54` (no premature 2-dp truncation)
        //      * Two closing fills with `184.005` and `1.005` realized P&L -> half-up `184.01 + 1.01 = 185.02`
        var partialRowsXML = ""
        for idx in 1...10 {
            let pnl = (idx == 1) ? "184.005" : (idx == 2) ? "1.005" : "0"
            let oc = (idx <= 2) ? "C" : "O"
            partialRowsXML += """
            <Trade assetCategory="STK" currency="USD" ibCommissionCurrency="USD" symbol="NVDA" exchange="NASDAQ" levelOfDetail="EXECUTION" ibExecID="exec-subcent-\(idx)" ibOrderID="910" buySell="SELL" quantity="-10" tradePrice="185.00" ibCommission="-0.354" fifoPnlRealized="\(pnl)" openCloseIndicator="\(oc)" dateTime="12/02/2026;10:15:0\(idx % 10)" />
            """
        }

        let bomMultiAccountXML = "\u{FEFF}" + """
        <?xml version="1.0" encoding="UTF-8"?>
        <FlexQueryResponse queryName="MultiAcct" type="AF">
          <FlexStatements count="2">
            <FlexStatement accountId="DU0000001" fromDate="20261202" toDate="20261202">
              <Trades>
                <Trade assetCategory="STK" currency="USD" symbol="AAPL" exchange="NASDAQ" levelOfDetail="EXECUTION" ibExecID="foreign-acct-1" buySell="BUY" quantity="99" tradePrice="220.00" ibCommission="-1.00" dateTime="20261202;100000" />
              </Trades>
            </FlexStatement>
            <FlexStatement accountId="DU0000000" fromDate="20261202" toDate="20261202">
              <Trades>
                <Trade assetCategory="STK" currency="USD" symbol="NVDA" levelOfDetail="CLOSED_LOT" buySell="SELL" quantity="-10" tradePrice="185.00" dateTime="20261202;101501" />
                <Trade assetCategory="STK" currency="USD" symbol="NVDA" levelOfDetail="WASH_SALE" buySell="SELL" quantity="-10" tradePrice="185.00" dateTime="20261202;101501" />
                <Trade assetCategory="STK" currency="USD" symbol="MSFT" levelOfDetail="EXECUTION" ibExecID="bust-1" buySell="BUY (Ca.)" quantity="-25" tradePrice="450.00" dateTime="20261202;102000" />
                <Trade assetCategory="STK" currency="USD" ibCommissionCurrency="CAD" symbol="MSFT" levelOfDetail="EXECUTION" ibExecID="cad-comm-1" buySell="BUY" quantity="25" tradePrice="450.00" ibCommission="-1.25" dateTime="20261202;102100" />
                <Trade assetCategory="OPT" currency="USD" symbol="BRK B 261218C00450000" exchange="CBOE" levelOfDetail="EXECUTION" ibExecID="brkb-opt-1" buySell="BUY" quantity="1" tradePrice="12.40" ibCommission="0" openCloseIndicator="O" dateTime="02-Dec-26;11:05:00" />
                \(partialRowsXML)
              </Trades>
            </FlexStatement>
          </FlexStatements>
        </FlexQueryResponse>
        """

        let xmlRes = try await StatementImporter.importStatement(bomMultiAccountXML, into: ledger)
        #expect(xmlRes.parseResult.format == .flexXML)
        #expect(xmlRes.parseResult.skippedSummaryRowCount == 2) // CLOSED_LOT + WASH_SALE
        #expect(xmlRes.parseResult.skippedRows.count == 3) // DU0000001 + BUY (Ca.) + CAD commission
        #expect(xmlRes.importedCount == 11) // 1 BRK B option + 10 NVDA partial fills

        // 2. BOM-prefixed multi-account `BOA`/`EOA` CSV + 3-token Activity option description (`"TSLA Dec 18 2026 340 Put"`):
        let bomMultiAccountCSV = "\u{FEFF}" + """
        "BOF","DU0000001","20261202","20261202"
        "BOA","DU0000001"
        "Symbol","AssetClass","CurrencyPrimary","DateTime","Quantity","TradePrice","IBCommission","Buy/Sell","IBExecID"
        "AMZN","STK","USD","20261202;120000","40","215.00","-1.00","BUY","foreign-csv-1"
        "EOA"
        "BOA","DU0000000"
        "Symbol","AssetClass","CurrencyPrimary","DateTime","Quantity","TradePrice","IBCommission","Buy/Sell","IBExecID"
        "TSLA Dec 18 2026 340 Put","OPT","USD","12/02/2026;14:05:00","-2","9.80","0","SELL","tsla-3tok-1"
        "EOA"
        "EOF"
        """
        let csvRes = try await StatementImporter.importStatement(bomMultiAccountCSV, into: ledger)
        #expect(csvRes.parseResult.format == .csv)
        #expect(csvRes.parseResult.skippedRows.count == 1) // DU0000001 AMZN skipped
        #expect(csvRes.importedCount == 1)

        let wedGroups = try await ledger.fillGroups(range: .today, currentTradeDate: wednesday)
        let wedGroup = try #require(wedGroups.first)
        #expect(wedGroup.rows.count == 12)
        #expect(wedGroup.totalCommission == 3.54)
        #expect(wedGroup.totalRealizedPnL == 185.02)

        let brkOpt = try #require(wedGroup.fills.first { $0.execId == "brkb-opt-1" })
        #expect(brkOpt.contract.symbol == "BRK B")
        #expect(brkOpt.contract.displayLabel == "BRK B Dec 18 450 C")

        let tslaOpt = try #require(wedGroup.fills.first { $0.execId == "tsla-3tok-1" })
        #expect(tslaOpt.contract.displayLabel == "TSLA Dec 18 340 P")

        // 3. Overflow quantity (`1e30`) and contradictory `BUY` negative quantity fail cleanly without trapping.
        let overflowCSV = """
        Symbol,Quantity,TradePrice,Buy/Sell,DateTime
        NVDA,1e30,185.00,BUY,20261202;100000
        """
        #expect(throws: StorageError.self) {
            _ = try StatementImporter.parse(overflowCSV)
        }
        let negativeBuyCSV = """
        Symbol,Quantity,TradePrice,Buy/Sell,DateTime
        NVDA,-50,185.00,BUY,20261202;100000
        """
        #expect(throws: StorageError.self) {
            _ = try StatementImporter.parse(negativeBuyCSV)
        }
    }

    // MARK: - 9. Price Revisions (`.02`), DST Fall-Back/Spring-Forward, Half-Days, Replay Bounds, & Cancel Deduplication

    @Test("OrderLedger updates .02 price revisions in place, handles DST/half-day/4:15 PM ETF option sessions, gates future days, and deduplicates cancellations by permId")
    func ledgerPriceRevisionsTradingHoursEdgeCasesAndCancellations() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let ledger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        let nvda = try Contract.stock("NVDA", primaryExchange: "NASDAQ")
        let aapl = try Contract.stock("AAPL", primaryExchange: "NASDAQ")
        let thursday = TradeDate(year: 2026, month: 12, day: 3)
        let friday = TradeDate(year: 2026, month: 12, day: 4)

        // 1. `.01.01` pending price revision updated in place by `.01.02` correction (never duplicated).
        let thuMorning = try easternDate(year: 2026, month: 12, day: 3, hour: 10, minute: 15)
        let initialExec = try OrderExecution(
            execId: "0000e1a7.67509999.01.01",
            orderId: 701,
            accountId: "DU0000000",
            contract: nvda,
            side: .buy,
            quantity: 100,
            price: 184.10,
            venue: "NASDAQ",
            timestamp: thuMorning,
            commission: 0.50,
            pendingPriceRevision: true,
            source: .ibGateway
        )
        let revisedExec = try OrderExecution(
            execId: "0000e1a7.67509999.01.02",
            orderId: 701,
            accountId: "DU0000000",
            contract: nvda,
            side: .buy,
            quantity: 100,
            price: 183.95,
            venue: "NASDAQ",
            timestamp: thuMorning,
            commission: 0.50,
            pendingPriceRevision: false,
            source: .ibGateway
        )
        _ = try await ledger.recordExecutions([initialExec, revisedExec], confirmedLiveFromIB: true)
        let thuGroupsAfterRevision = try await ledger.fillGroups(range: .today, currentTradeDate: thursday)
        #expect(thuGroupsAfterRevision.count == 1)
        #expect(thuGroupsAfterRevision[0].rows.count == 1)
        #expect(thuGroupsAfterRevision[0].rows[0].execution.price == 183.95)
        #expect(thuGroupsAfterRevision[0].rows[0].execution.execId == "0000e1a7.67509999.01.02")
        #expect(!thuGroupsAfterRevision[0].rows[0].execution.pendingPriceRevision)

        // 2. Mixed provenance honesty & future trade-date exclusion (`daysBack < 0` on Replay).
        let unconfirmedThuExec = try OrderExecution(
            execId: "exec-thu-local-only",
            orderId: 702,
            accountId: "DU0000000",
            contract: aapl,
            side: .buy,
            quantity: 20,
            price: 221.00,
            venue: "ARCA",
            timestamp: thuMorning.addingTimeInterval(60),
            source: .recordedByKeel
        )
        let friAfternoon = try easternDate(year: 2026, month: 12, day: 4, hour: 13, minute: 30)
        let friExec = try OrderExecution(
            execId: "exec-fri-future",
            orderId: 703,
            accountId: "DU0000000",
            contract: nvda,
            side: .sell,
            quantity: 50,
            price: 185.00,
            venue: "NASDAQ",
            timestamp: friAfternoon,
            source: .ibGateway
        )
        _ = try await ledger.recordExecutions([unconfirmedThuExec, friExec], confirmedLiveFromIB: true)

        // Viewing Thursday (`currentTradeDate: thursday`) excludes Friday (`daysBack < 0`) and marks mixed Thursday `"Recorded by Keel"`.
        let replayThuFills = try await ledger.fillGroups(range: .today, currentTradeDate: thursday)
        #expect(replayThuFills.map(\.tradeDate) == [thursday])
        #expect(replayThuFills[0].pillLabel == "Recorded by Keel")
        #expect(try await ledger.fillGroups(range: .twoDays, currentTradeDate: friday).map(\.tradeDate) == [friday, thursday])

        // 3. DST fall-back (`2026-11-01 01:30 EDT` vs `01:30 EST` + `18:15 EST` Early roll) & spring-forward (`2026-03-08 18:15 EDT`).
        let dstCSV = """
        Symbol,Quantity,TradePrice,Buy/Sell,DateTime
        NVDA,10,175.00,BUY,2026-11-01 01:30:00 EDT
        NVDA,10,175.00,BUY,2026-11-01 01:30:00 EST
        NVDA,25,176.00,BUY,2026-11-01 18:15:00 EST
        AAPL,15,210.00,BUY,2026-03-08 18:15:00 EDT
        """
        let parsedDST = try StatementImporter.parse(dstCSV)
        #expect(parsedDST.executions.count == 4)
        let edtTs = parsedDST.executions[0].timestamp
        let estTs = parsedDST.executions[1].timestamp
        #expect(estTs.timeIntervalSince(edtTs) == 3_600.0)
        #expect(parsedDST.executions[0].execId != parsedDST.executions[1].execId)
        #expect(OrderLedger.tradeDate(for: nvda, at: parsedDST.executions[2].timestamp) == TradeDate(year: 2026, month: 11, day: 2))
        #expect(OrderLedger.tradeDate(for: aapl, at: parsedDST.executions[3].timestamp) == TradeDate(year: 2026, month: 3, day: 9))

        // 4. Christmas Eve half-day (`2026-12-24`: 1:00 PM regular close, 5:00 PM after-hours close, 8:00 PM roll to Monday Dec 28)
        //    and `4:15 PM` ETF option regular-session fill (`HOURS-SPEC.md` §1).
        let dec24 = TradeDate(year: 2026, month: 12, day: 24)
        let dec28 = TradeDate(year: 2026, month: 12, day: 28)
        let halfDay1255 = try easternDate(year: 2026, month: 12, day: 24, hour: 12, minute: 55)
        let halfDay1630 = try easternDate(year: 2026, month: 12, day: 24, hour: 16, minute: 30)
        let halfDay1715 = try easternDate(year: 2026, month: 12, day: 24, hour: 17, minute: 15)
        let halfDay2015 = try easternDate(year: 2026, month: 12, day: 24, hour: 20, minute: 15)
        #expect(OrderLedger.session(for: nvda, at: halfDay1255) == .regular)
        #expect(OrderLedger.session(for: nvda, at: halfDay1630) == .after)
        #expect(OrderLedger.session(for: nvda, at: halfDay1715) == .closed)
        #expect(OrderLedger.tradeDate(for: nvda, at: halfDay1630) == dec24)
        #expect(OrderLedger.tradeDate(for: nvda, at: halfDay2015) == dec28)

        let spyOptSpec = try OptionSpec(expiry: "20261218", strike: 610, right: .call)
        let spyOption415 = try Contract(
            symbol: "SPY",
            kind: .option,
            option: spyOptSpec,
            tradingHours: "20261204:0930-20261204:1615",
            liquidHours: "20261204:0930-20261204:1615"
        )
        let fri1608 = try easternDate(year: 2026, month: 12, day: 4, hour: 16, minute: 8)
        #expect(OrderLedger.session(for: spyOption415, at: fri1608) == .regular)

        // 5. T23: A legacy `cancelled.jsonl` already on disk is ignored (never parsed, touched, or deleted) across `OrderLedger.load()` and writes.
        let ledgerDir = try diskStore.fillsLedgerFileURL(forAccountId: "DU0000000").deletingLastPathComponent()
        try FileManager.default.createDirectory(at: ledgerDir, withIntermediateDirectories: true)
        let legacyCancelledURL = ledgerDir.appendingPathComponent("cancelled.jsonl", isDirectory: false)
        let legacyBytes = Data("{\"legacy\":\"cancelled-record\"}\nnot-even-json\n".utf8)
        try legacyBytes.write(to: legacyCancelledURL, options: .atomic)

        let reloadedLedger = try OrderLedger(diskStore: diskStore, accountId: "DU0000000")
        try await reloadedLedger.load()
        #expect(try await reloadedLedger.allExecutions(currentTradeDate: friday).count == 3)

        let extraExec = try OrderExecution(
            execId: "exec-after-legacy-cancel-file",
            orderId: 799,
            accountId: "DU0000000",
            contract: nvda,
            side: .buy,
            quantity: 5,
            price: 184.10,
            venue: "NASDAQ",
            timestamp: friAfternoon.addingTimeInterval(30),
            source: .ibGateway
        )
        _ = try await reloadedLedger.recordExecution(extraExec, confirmedLiveFromIB: true)
        #expect(FileManager.default.fileExists(atPath: legacyCancelledURL.path(percentEncoded: false)))
        #expect(try Data(contentsOf: legacyCancelledURL) == legacyBytes)
        #expect(OrderLedger.cancelledOrdersSentence == "Cancelled orders come from IBKR and cover today only.")
    }

    // MARK: - 10. DiskStore Contract Symbol Lookup, Symlink Containment, Adjusted Option Bars, & Lock Bars Scope

    @Test("DiskStore cachedContract(symbol:) excludes option collisions, blocks symlinks outside root, separates adjusted option bars, and rejects index lock bars")
    func diskStoreContractSymbolLookupSymlinksAdjustedOptionsAndLockBars() async throws {
        let outerRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t07-containment")
        defer { cleanupTempRoot(outerRoot) }

        let storeRoot = outerRoot.appendingPathComponent("store", isDirectory: true)
        let outsideSibling = outerRoot.appendingPathComponent("sibling", isDirectory: true)
        try FileManager.default.createDirectory(at: storeRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideSibling, withIntermediateDirectories: true)

        let diskStore = try DiskStore(rootDirectory: storeRoot)
        let refNow = try easternDate(year: 2026, month: 12, day: 4, hour: 13, minute: 52)

        // 1. `cachedContract(symbol:)` must return the stock/ETF, never an option on that underlying whose uppercase ID sorts first.
        let tslaStock = try Contract.stock("TSLA", conId: 76_792_991, name: "Tesla Inc", primaryExchange: "NASDAQ")
        let tslaPut = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put, conId: 912_345)
        let spyETF = try Contract.etf("SPY", conId: 756_733, name: "SPDR S&P 500 ETF Trust", primaryExchange: "ARCA")
        let spyCall = try Contract.option(underlying: "SPY", expiry: "20261218", strike: 610, right: .call, conId: 912_346)
        try await diskStore.cacheContracts([
            CachedContractRecord(contract: tslaPut, cachedAt: refNow),
            CachedContractRecord(contract: tslaStock, cachedAt: refNow),
            CachedContractRecord(contract: spyCall, cachedAt: refNow),
            CachedContractRecord(contract: spyETF, cachedAt: refNow)
        ])

        #expect(try await diskStore.cachedContract(symbol: "TSLA")?.contract.kind == .stock)
        #expect(try await diskStore.cachedContract(symbol: "SPY")?.contract.kind == .etf)
        #expect(try await diskStore.cachedContract(symbol: "TSLA", kind: .option)?.contract.kind == .option)

        // 2. Symlink inside `storeRoot/data/escape` pointing to `outsideSibling` must be blocked before reading or writing.
        try FileManager.default.createDirectory(at: diskStore.dataDirectory, withIntermediateDirectories: true)
        let symlinkDir = diskStore.dataDirectory.appendingPathComponent("escape", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDir, withDestinationURL: outsideSibling)
        let escapedFileURL = symlinkDir.appendingPathComponent("leaked.json")
        await #expect(throws: StorageError.self) {
            try await diskStore.writeJSON(["leak": true], to: escapedFileURL)
        }
        #expect(!FileManager.default.fileExists(atPath: outsideSibling.appendingPathComponent("leaked.json").path(percentEncoded: false)))

        // 3. Standard (`100` sh, `AAPL`) vs adjusted (`150` sh, `AAPL1`) held-option bars and contract cache do not collide.
        let stdOpt = try Contract.option(
            underlying: "AAPL",
            expiry: "20261218",
            strike: 220,
            right: .call,
            multiplier: 100,
            conId: 500_001,
            tradingClass: "AAPL"
        )
        let adjOpt = try Contract.option(
            underlying: "AAPL",
            expiry: "20261218",
            strike: 220,
            right: .call,
            multiplier: 150,
            conId: 500_002,
            tradingClass: "AAPL1"
        )
        let stdBar = Bar(timestamp: refNow, open: 5.0, high: 5.2, low: 4.9, close: 5.1, volume: 10, interval: .minute5)
        let adjBar = Bar(timestamp: refNow, open: 8.0, high: 8.4, low: 7.9, close: 8.3, volume: 4, interval: .minute5)
        _ = try await diskStore.recordHeldOptionBars(contract: stdOpt, interval: .minute5, bars: [stdBar], at: refNow)
        _ = try await diskStore.recordHeldOptionBars(contract: adjOpt, interval: .minute5, bars: [adjBar], at: refNow)
        #expect(try await diskStore.heldOptionBars(contract: stdOpt, interval: .minute5)?.bars.first?.close == 5.1)
        #expect(try await diskStore.heldOptionBars(contract: adjOpt, interval: .minute5)?.bars.first?.close == 8.3)
        #expect(try await diskStore.allHeldOptionBarSeries().count == 2)

        // 4. `cacheLockBars` / `CachedLockBarsRecord` rejects read-only indices (`SPX`, `VIX`) and validates/sorts on JSON decode.
        await #expect(throws: StorageError.self) {
            try await diskStore.cacheLockBars(symbol: "SPX", bars: [stdBar], at: refNow)
        }
        #expect(throws: DomainScopeError.self) {
            _ = try CachedLockBarsRecord(symbol: "VIX", bars: [stdBar], cachedAt: refNow)
        }
        let earlierBar = Bar(timestamp: refNow.addingTimeInterval(-900), open: 4.8, high: 5.0, low: 4.7, close: 4.9, volume: 7, interval: .minute15)
        let rawLockRecord = try CachedLockBarsRecord(symbol: "brk.b", bars: [stdBar, earlierBar, stdBar], cachedAt: refNow)
        let encodedLock = try DiskStore.makeJSONEncoder(prettyPrinted: false).encode(rawLockRecord)
        let decodedLock = try DiskStore.makeJSONDecoder().decode(CachedLockBarsRecord.self, from: encodedLock)
        #expect(decodedLock.symbol == "BRK B")
        #expect(decodedLock.bars.count == 2)
        #expect(decodedLock.bars[0].timestamp < decodedLock.bars[1].timestamp)
    }

    // MARK: - 11. JSON Decode Invariants, Legacy Notification Array, Retention Reload, & Undo Exception Safety

    @Test("Watchlist/Settings/Notification JSON decode invariants, 40-char list naming, legacy notification arrays, and throwing Undo/Redo rollback hold")
    func decodeInvariantsLegacyNotificationsAndUndoExceptionSafety() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let refNow = try easternDate(year: 2026, month: 12, day: 4, hour: 13, minute: 52)

        // 1. Write a plain `[NotificationItem]` array directly to `data/notifications.json`; `NotificationStore.load` must accept it.
        let plainItem = NotificationItem(
            id: "legacy-1",
            timestamp: refNow,
            kind: .fill,
            symbol: "NVDA",
            title: "Bought 100 NVDA @ 181.20",
            body: "Filled on NASDAQ."
        )
        try await diskStore.writeJSON([plainItem], to: diskStore.notificationsFileURL)

        let notifStore1 = NotificationStore(diskStore: diskStore)
        let loadedLegacy = try await notifStore1.load(asOf: refNow)
        #expect(loadedLegacy.map(\.id) == ["legacy-1"])

        // Non-actionable notification cannot be marked `isHandled = true`.
        #expect(try await notifStore1.setHandled(id: "legacy-1", isHandled: true) == nil)

        // Custom `retentionDays` persists across `NotificationStore` reloads.
        _ = try await notifStore1.setRetentionDays(30, asOf: refNow)
        let day45Old = NotificationItem(
            id: "n-45d",
            timestamp: refNow.addingTimeInterval(-45.0 * 86_400.0),
            kind: .system,
            title: "Old notice",
            body: "45 days old"
        )
        let notifStore2 = NotificationStore(diskStore: diskStore)
        _ = try await notifStore2.load()
        _ = try await notifStore2.append(day45Old, asOf: refNow)
        #expect(try await notifStore2.allItems().map(\.id) == ["legacy-1"])

        // Inconsistent `StoredNotificationEntry` JSON (`isHandled: true` + `needsAction: true`) normalizes `item.needsAction` to `false`.
        let rawEntryJSON = Data("""
        {"isHandled":true,"originallyNeededAction":true,"item":{"id":"n-inc","timestamp":"2026-12-04T18:52:00.000Z","kind":"reject","title":"Rejected","body":"Body","needsAction":true,"isUnread":false}}
        """.utf8)
        let decodedEntry = try DiskStore.makeJSONDecoder().decode(StoredNotificationEntry.self, from: rawEntryJSON)
        #expect(!decodedEntry.activeNeedsAction)
        #expect(!decodedEntry.item.needsAction)

        // 2. Malformed `WatchlistWorkspaceSnapshot` and `DataBudgetTelemetry` JSON enforce invariants on decode.
        let malformedWatchlistsJSON = Data("""
        {
          "schemaVersion": 1,
          "lists": [
            {"id": "custom", "name": "Custom", "symbols": ["brk.b", "SHOP.TO", "NVDA"], "isAutomatic": false, "isHidden": true}
          ],
          "selectedListId": "nonexistent",
          "columnLayout": {"columns": ["last"], "customWidths": {"last": 999, "chg": 5}},
          "sortByListId": {"custom": {"field": "my", "ascending": false}},
          "nextListSequence": -10
        }
        """.utf8)
        try malformedWatchlistsJSON.write(to: diskStore.watchlistsFileURL)
        let wlStore = WatchlistStore(diskStore: diskStore)
        let repairedSnap = try await wlStore.load()
        #expect(repairedSnap.lists.first?.symbols == ["BRK B", "NVDA"])
        #expect(repairedSnap.selectedListId == "custom")
        #expect(repairedSnap.columnLayout.columns == [.symbol, .last, .change, .changePercent])
        #expect(repairedSnap.columnLayout.width(for: .last) == 132)
        #expect(repairedSnap.columnLayout.width(for: .change) == 44)
        #expect(repairedSnap.sortByListId["custom"] == WatchlistSortState(field: .myOrder, ascending: true))
        #expect(repairedSnap.nextListSequence == 1)

        let malformedBudgetJSON = Data("""
        {"marketDataLinesUsed":-5,"marketDataLinesLimit":0,"depthLinesLimit":-2,"depthSubscribedSymbols":["brk.b","SHOP.TO","NVDA"]}
        """.utf8)
        let decodedBudget = try JSONDecoder().decode(DataBudgetTelemetry.self, from: malformedBudgetJSON)
        #expect(decodedBudget.marketDataLinesUsed == 0)
        #expect(decodedBudget.marketDataLinesLimit == 1)
        #expect(decodedBudget.depthLinesLimit == 1)
        #expect(decodedBudget.depthSubscribedSymbols == ["BRK B", "NVDA"])

        // 3. 40-char list name auto-numbering, `moveSymbol` missing-source guard, `setListHidden` `"mine"` fallback, & `deleteList` sort/collapse cleanup + Undo.
        let undo = UndoStack()
        let freshRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-t07-wl")
        defer { cleanupTempRoot(freshRoot) }
        let freshDisk = try DiskStore(rootDirectory: freshRoot)
        let freshWL = WatchlistStore(diskStore: freshDisk, undoStack: undo, firstLists: WatchlistSet.sevenTestLists)
        _ = try await freshWL.load()

        let fortyA = String(repeating: "A", count: 40)
        let long1 = try await freshWL.createList(name: fortyA)
        let long2 = try await freshWL.createList(name: fortyA)
        let long3 = try await freshWL.createList(name: fortyA)
        #expect(long1.name.count == 40)
        #expect(long2.name.count <= 40)
        #expect(long3.name.count <= 40)
        #expect(Set([long1.name, long2.name, long3.name]).count == 3)

        await #expect(throws: StorageError.self) {
            try await freshWL.moveSymbol("NVDA", fromListId: "missing-source", toListId: "macro")
        }

        _ = try await freshWL.selectList(id: "semis")
        _ = try await freshWL.setListHidden(id: "semis", isHidden: true)
        #expect(try await freshWL.snapshot().selectedListId == "mine")

        try await freshWL.setSort(WatchlistSortState(field: .last, ascending: false), forListId: long3.id)
        _ = try await freshWL.deleteList(id: long3.id)
        #expect(try await freshWL.snapshot().lists.contains(where: { $0.id == long3.id }) == false)
        #expect(try await freshWL.snapshot().sortByListId[long3.id] == nil)
        _ = try await undo.undo()
        #expect(try await freshWL.snapshot().lists.contains(where: { $0.id == long3.id }) == true)
        #expect(try await freshWL.snapshot().sortByListId[long3.id] == WatchlistSortState(field: .last, ascending: false))

        // 4. `UndoStack` preserves stack & inline note when `undoAction` or `redoAction` throws.
        actor FailureToggle {
            var shouldFail = true
            func set(_ v: Bool) { shouldFail = v }
        }
        let toggle = FailureToggle()
        let resilientUndo = UndoStack()
        _ = await resilientUndo.record(
            label: "Risky Edit",
            area: .settings,
            noteText: "Changed risky preference.",
            undo: {
                if await toggle.shouldFail {
                    throw StorageError.ioFailure(path: "test", detail: "Simulated write error")
                }
            },
            redo: {
                if await toggle.shouldFail {
                    throw StorageError.ioFailure(path: "test", detail: "Simulated redo error")
                }
            }
        )
        await #expect(throws: StorageError.self) {
            _ = try await resilientUndo.undo()
        }
        #expect(await resilientUndo.canUndo)
        #expect(!(await resilientUndo.canRedo))
        #expect(await resilientUndo.note(for: .settings)?.text == "Changed risky preference.")

        await toggle.set(false)
        _ = try await resilientUndo.undo()
        #expect(!(await resilientUndo.canUndo))
        #expect(await resilientUndo.canRedo)
        #expect(await resilientUndo.note(for: .settings) == nil)

        await toggle.set(true)
        await #expect(throws: StorageError.self) {
            _ = try await resilientUndo.redo()
        }
        #expect(!(await resilientUndo.canUndo))
        #expect(await resilientUndo.canRedo)
        #expect(await resilientUndo.note(for: .settings) == nil)
    }
}
