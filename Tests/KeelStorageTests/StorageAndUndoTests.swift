import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport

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
        #expect(WatchlistColumnId.last.defaultWidth == 66)
        #expect(WatchlistColumnId.change.defaultWidth == 54)
        #expect(WatchlistColumnId.changePercent.defaultWidth == 60)
        #expect(WatchlistColumnId.changePercent.minWidth == 54)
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

        // 6. Watchlist column bounds (`Symbol` pinned first, bounded widths, `< 276 pt` omission) and `.columns` note isolation.
        var colLayout = WatchlistColumnLayout()
        colLayout = colLayout.movingColumn(.symbol, to: 3)
        #expect(colLayout.columns.first == .symbol)
        #expect(colLayout.resolved(forContainerWidth: 260, activeSortField: .myOrder).omittedColumn == .change)
        #expect(colLayout.resolved(forContainerWidth: 260, activeSortField: .change).omittedColumn == .changePercent)
        #expect(colLayout.resolved(forContainerWidth: 260, activeSortField: .scannerFigure).omittedColumn == .changePercent)
        colLayout = colLayout.movingColumn(.changePercent, to: 1).settingWidth(300, for: .last).settingWidth(10, for: .change)
        #expect(colLayout.columns == [.symbol, .changePercent, .last, .change])
        #expect(colLayout.width(for: .last) == WatchlistColumnId.last.maxWidth)
        #expect(colLayout.width(for: .change) == WatchlistColumnId.change.minWidth)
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

    // MARK: - 2. Six-Pane SettingsStore, 7 Languages, Launch Page, & Market Strip Reorder

    @Test("Six-pane SettingsStore defaults to Portfolio, supports 7 languages, and reorders Market Strip with Undo/Redo")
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

        // Trading hours defaults allow Regular and Extended, rejecting 24/7 (`HOURS-SPEC.md` §2).
        _ = try await settingsStore.setDefaultTradingHours(.extended)
        #expect(try await settingsStore.current().defaultTradingHours == .extended)
        // A word of an earlier version falls back to Regular hours and takes nothing else of the file with it.
        for word in ["early", "earlyDay"] {
            let old = try JSONDecoder().decode(KeelSettings.self, from: Data(#"{"defaultTradingHours":"\#(word)","defaultRiskPerTradeUSD":750}"#.utf8))
            #expect(old.defaultTradingHours == .regular && old.defaultRiskPerTradeUSD == 750)
        }
        await #expect(throws: StorageError.self) {
            _ = try await settingsStore.setDefaultTradingHours(.always)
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

    // MARK: - 3. 90-Day Notification Pruning

    @Test("90-day notification pruning removes >90d notifications and supports Needs Action + Undo")
    func ninetyDayNotificationPruning() async throws {
        let (diskStore, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }

        let now = try easternDate(year: 2026, month: 12, day: 4, hour: 13, minute: 52)
        let clock = TestClock(now: now)
        let undoStack = UndoStack()
        let notificationStore = NotificationStore(diskStore: diskStore, undoStack: undoStack, retentionDays: 90)

        let day120Ago = clock.now.addingTimeInterval(-120.0 * 86_400.0)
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

        // Advance TestClock by 2 days -> `n-90d` expires and is pruned, the others stay.
        clock.advance(by: .seconds(2 * 86_400))
        let prunedCount = try await notificationStore.pruneExpired(asOf: clock.now)
        #expect(prunedCount == 1)
        #expect(try await notificationStore.allItems().map(\.id) == ["n-reject", "n-yest"])

        // Dismissing `n-yest` supports `⌘Z` Undo!
        _ = try await notificationStore.dismiss(id: "n-yest")
        #expect(try await notificationStore.allItems().map(\.id) == ["n-reject"])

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

    // MARK: - 6. Atomic Temp-Dir Writes, Caches, Reset Keel Split, and Zero `~/Library` Access

    @Test("Atomic temp-dir writes leave zero temp files, isolate away from ~/Library, cache contracts/option bars, and honor Reset Keel split")
    func atomicTempWritesCachesAndResetKeelSplit() async throws {
        let (_, rootURL) = try makeIsolatedDiskStore()
        defer { cleanupTempRoot(rootURL) }
        let logWriter = LogWriter(rootDirectory: rootURL)
        let logReader = LogReader(rootDirectory: rootURL)
        let diskStore = try DiskStore(rootDirectory: rootURL, logWriter: logWriter)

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
        try await diskStore.saveAlerts([alertRule], for: .sample)

        // Fills that an earlier version of Keel kept. Nothing reads them, and nothing deletes them (`docs/DECISIONS.md`, 2026-12-22).
        let oldFills = diskStore.ledgerRootDirectory.appendingPathComponent("DU0000000/fills.jsonl")
        try FileManager.default.createDirectory(at: oldFills.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{}\n".utf8).write(to: oldFills)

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
        logWriter.log.write(.do, "session", ["said": "Session started"])

        #expect(try await diskStore.cachedContract(conId: 481_574)?.contract.symbol == "NVDA")
        #expect(try await diskStore.cachedMarketRule(ruleId: 26)?.increment(forPrice: 184.0) == 0.01)
        #expect(try await diskStore.cachedLockBars(symbol: "nvda")?.bars.count == 2)
        #expect(logReader.lines(run: logWriter.run, kind: .do).first?["said"]?.text == "Session started")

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
        logWriter.writeWhatWaits()
        #expect(logReader.lines(kind: .do).isEmpty)
        #expect(logReader.lines(kind: .log).allSatisfy { $0["why"]?.text == "reset" })
        #expect(try await SettingsStore(diskStore: diskStore).load().theme == .auto)

        // Every `data/` store survived `Reset Keel` unscathed!
        #expect(try await WatchlistStore(diskStore: diskStore).load().lists.contains { $0.name == "Semiconductor Focus" })
        #expect(try await NotificationStore(diskStore: diskStore).load().map(\.id) == ["n-keep"])
        #expect(try await diskStore.loadAlerts(for: .sample)?.map(\.id) == ["al-1"])
        #expect(try Data(contentsOf: oldFills) == Data("{}\n".utf8))
        #expect(try await diskStore.heldOptionBars(contract: tslaPut, interval: .minute5)?.bars.count == 2)
    }

    // MARK: - 7. Undo Depth Cap

    @Test("UndoStack keeps the last 50 entries, and its menu names the next one")
    func undoDepthCap() async throws {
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
        // The array names no account: a notice of an order goes to the first account that connects.
        #expect(try await notifStore1.load(asOf: refNow).isEmpty)
        try await notifStore1.claim(for: .sample)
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
        #expect(repairedSnap.columnLayout.width(for: .last) == 154)
        #expect(repairedSnap.columnLayout.width(for: .change) == 48)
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
