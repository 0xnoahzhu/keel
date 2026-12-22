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
        let watchlistStore = WatchlistStore(diskStore: diskStore, undoStack: undoStack)

        // 1. Canonical defaults load cleanly.
        let initial = try await watchlistStore.load()
        #expect(initial.selectedListId == "mine")
        #expect(initial.collapsedListIds == Set(["all", "held"]))
        #expect(initial.lists.map(\.id) == ["all", "held", "mine", "macro", "semis", "etfs", "alerts"])

        // Automatic lists resolve live held positions & active alerts dynamically.
        let dynamicResolved = try await watchlistStore.lists(
            heldSymbols: ["NVDA", "TSLA"],
            activeAlertSymbols: ["AAPL", "brk.b"]
        )
        let heldSet = try #require(dynamicResolved.first { $0.id == "held" })
        let alertsSet = try #require(dynamicResolved.first { $0.id == "alerts" })
        #expect(heldSet.symbols == ["NVDA", "TSLA"])
        #expect(alertsSet.symbols == ["AAPL", "BRK B"])

        // Automatic lists cannot be renamed, deleted, or have symbols manually removed.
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
        #expect(autoWarnNote?.text == "All is filled by Keel: its symbols cannot be removed.")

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

        // 4. IB Scanner list lifecycle.
        let scannerList = try await watchlistStore.createScannerList(
            preset: .topPercentGainers,
            symbols: ["NVDA", "AMD"]
        )
        #expect(scannerList.isScanner)
        #expect(scannerList.manageListsTitle == "Top % gainers (IB scanner)")
        await #expect(throws: StorageError.self) {
            _ = try await watchlistStore.removeSymbol("NVDA", fromListId: scannerList.id)
        }
        #expect(await undoStack.note(for: .lists)?.text == "Top % gainers is filled by IB\u{2019}s scanner: its symbols cannot be removed.")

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

        // 6. Watchlist column bounds (`Symbol` pinned first, bounded widths) and `.columns` note isolation.
        var colLayout = WatchlistColumnLayout()
        colLayout = colLayout.movingColumn(.symbol, to: 3)
        #expect(colLayout.columns.first == .symbol)
        colLayout = colLayout.movingColumn(.changePercent, to: 1).settingWidth(300, for: .last).settingWidth(10, for: .change)
        #expect(colLayout.columns == [.symbol, .changePercent, .last, .change])
        #expect(colLayout.width(for: .last) == 132)
        #expect(colLayout.width(for: .change) == 44)
        _ = try await watchlistStore.updateColumnLayout(colLayout, noteText: "Moved Chg %.")
        // `.columns` note coexists independently alongside `.lists` note!
        #expect(await undoStack.note(for: .columns)?.text == "Moved Chg %.")
        #expect(await undoStack.note(for: .lists)?.text == "List \u{201C}Breakouts\u{201D} deleted.")

        // 3-click sort cycle (`asc -> desc -> myOrder`).
        let s0 = WatchlistSortState()
        let s1 = s0.next(toggling: .changePercent)
        let s2 = s1.next(toggling: .changePercent)
        let s3 = s2.next(toggling: .changePercent)
        #expect(s1 == WatchlistSortState(field: .changePercent, ascending: true))
        #expect(s2 == WatchlistSortState(field: .changePercent, ascending: false))
        #expect(s3 == WatchlistSortState(field: .myOrder, ascending: true))

        // 7. Multi-step `⌘Z` (`undo()`) and `⇧⌘Z` (`redo()`) with disk verification!
        // Step back 1: undo column change.
        let u1 = try await undoStack.undo()
        #expect(u1?.label == "Undo Column Change")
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
        #expect(r1?.label == "Undo Column Change")
        #expect(try await watchlistStore.snapshot().columnLayout.columns == [.symbol, .changePercent, .last, .change])

        // Reload fresh WatchlistStore from DiskStore to verify atomic persistence.
        let reloadedWatchlists = WatchlistStore(diskStore: diskStore)
        let persistedSnap = try await reloadedWatchlists.load()
        #expect(persistedSnap.columnLayout.columns == [.symbol, .changePercent, .last, .change])
        #expect(persistedSnap.lists.contains(where: { $0.id == created1.id }))
        #expect(persistedSnap.lists.contains(where: { $0.id == scannerList.id }))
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

        // All 7 Rule 16 languages + `system` round-trip, with Arabic marked RTL.
        #expect(AppLanguageChoice.supportedBundleLanguages.count == 7)
        for lang in AppLanguageChoice.supportedBundleLanguages {
            _ = try await settingsStore.setLanguage(lang)
            #expect(try await settingsStore.current().language == lang)
            #expect(lang.isRightToLeft == (lang == .arabic))
        }

        // Mockup `"zh"` alias decodes cleanly to `.simplifiedChinese`.
        let zhAliasData = Data(#""zh""#.utf8)
        let decodedZh = try JSONDecoder().decode(AppLanguageChoice.self, from: zhAliasData)
        #expect(decodedZh == .simplifiedChinese)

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
        #expect(reloadedSettings.language == .bengali)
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

        // Also record a Thursday cancellation while connected on Thursday.
        let thuCancel = try CancelledOrderRecord(
            id: "c-thu-1",
            orderId: 301,
            accountId: "DU0000000",
            contract: nvda,
            side: .buy,
            orderType: "LMT",
            limitPrice: 132.00,
            quantity: 200,
            tif: .day,
            cancelledAt: try easternDate(year: 2026, month: 12, day: 3, hour: 16, minute: 0),
            reason: "Expired at the close (DAY order)",
            source: .ibGateway
        )
        _ = try await thursdaySessionLedger.recordCancellation(thuCancel)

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

        let friCancel = try CancelledOrderRecord(
            id: "c-fri-1",
            orderId: 302,
            accountId: "DU0000000",
            contract: nvda,
            side: .sell,
            orderType: "LMT",
            limitPrice: 195.00,
            quantity: 100,
            tif: .gtc,
            cancelledAt: try easternDate(year: 2026, month: 12, day: 4, hour: 11, minute: 5),
            reason: "Cancelled by you in Keel",
            source: .ibGateway
        )
        _ = try await fridaySessionLedger.recordCancellation(friCancel)

        // Verify all 3 honest source pills side by side on Friday!
        let weekGroups = try await fridaySessionLedger.fillGroups(range: .sevenDays, currentTradeDate: friday)
        #expect(weekGroups.map(\.tradeDate) == [friday, thursday, tuesday])
        #expect(weekGroups[0].pillLabel == "Today (from IBKR)")
        #expect(weekGroups[0].source == .ibGateway)
        #expect(weekGroups[1].pillLabel == "Recorded by Keel")
        #expect(weekGroups[1].source == .recordedByKeel)
        #expect(weekGroups[2].pillLabel == "IB statement")
        #expect(weekGroups[2].source == .ibStatement)

        // Range filters (`Today` = 1 day, `2 days` = Fri + Thu).
        #expect(try await fridaySessionLedger.fillGroups(range: .today, currentTradeDate: friday).map(\.tradeDate) == [friday])
        #expect(try await fridaySessionLedger.fillGroups(range: .twoDays, currentTradeDate: friday).map(\.tradeDate) == [friday, thursday])

        // Cancelled groups show `"Today (from IBKR)"` for Friday and `"Recorded by Keel"` for Thursday.
        let cancelGroups = try await fridaySessionLedger.cancelGroups(currentTradeDate: friday)
        #expect(cancelGroups.map(\.tradeDate) == [friday, thursday])
        #expect(cancelGroups[0].pillLabel == "Today (from IBKR)")
        #expect(cancelGroups[1].pillLabel == "Recorded by Keel")
        #expect(try await fridaySessionLedger.cancelledProvenanceSentence().contains("recorded by Keel since Dec 3"))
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
}
