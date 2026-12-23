import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// Starts Keel on a folder with files of its own that somebody or something has damaged (`PLAN.md` `A36`).
@Suite("KeelCore A36 — a file that cannot be read costs nobody the rest of it")
@MainActor
struct KeptFilesTests {
    /// The files that one start and one quit leave, and the disk they are on.
    private func withFiles(
        prepare: @MainActor (KeelStore) async throws -> Void = { _ in },
        _ body: @MainActor (DiskStore, URL) async throws -> Void
    ) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await prepare(store)
        await store.saveWorkspaceLayout()
        await store.shutdown()
        try await body(store.diskStore, root)
    }

    private func started(on root: URL, _ body: @MainActor (KeelStore) async throws -> Void) async throws {
        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        try await body(store)
        await store.shutdown()
    }

    private nonisolated func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    private nonisolated func write(_ text: String, to url: URL) throws { try Data(text.utf8).write(to: url) }

    /// The copies that stand beside a file, by name.
    private nonisolated func copies(of url: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(url.lastPathComponent + ".damaged-") }
    }

    private func notices(_ store: KeelStore) -> [NotificationItem] {
        store.notificationEntries.map(\.item).filter { $0.id.hasPrefix("kept-files") }
    }

    @Test("One alert of a kind this version does not know: the others stay, the file is put aside, one notification names it")
    func oneAlertOfAnUnknownKind() async throws {
        try await withFiles { disk, root in
            let before = try text(disk.alertsFileURL)
            let rules = try #require(await disk.loadAlerts())
            #expect(rules.count > 2)
            let kind = "\"\(rules[1].condition.kind.rawValue)\""
            let place = try #require(before.range(of: kind))
            let damaged = before.replacingCharacters(in: place, with: "\"futureKind\"")
            try write(damaged, to: disk.alertsFileURL)

            try await started(on: root) { store in
                #expect(store.alertEngineState.rules.count == rules.count - 1)
                let copy = try #require(copies(of: disk.alertsFileURL).first)
                #expect(try text(copy) == damaged)
                #expect(notices(store).count == 1)
                #expect(notices(store).first?.body.contains("alerts.json") == true)
            }
            // The next start finds a whole file and says nothing new.
            try await started(on: root) { store in
                #expect(store.alertEngineState.rules.count == rules.count - 1)
                #expect(copies(of: disk.alertsFileURL).count == 1)
                #expect(notices(store).count == 1)
            }
        }
    }

    @Test("A damaged byte that breaks the whole file costs the alert it stands in and no other")
    func damagedByte() async throws {
        try await withFiles { disk, root in
            let count = try #require(await disk.loadAlerts()).count
            var bytes = try Data(contentsOf: disk.alertsFileURL)
            // A quotation mark in the middle becomes a byte that no text has.
            let middle = try #require(bytes[(bytes.count / 2)...].firstIndex(of: UInt8(ascii: "\"")))
            bytes[middle] = 0xFF
            try bytes.write(to: disk.alertsFileURL)
            try await started(on: root) { store in
                #expect(store.alertEngineState.rules.count == count - 1)
                #expect(copies(of: disk.alertsFileURL).count == 1)
            }
        }
    }

    @Test("Lists, notifications, lock symbols, settings and the layout keep what can be read of them")
    func everyFile() async throws {
        try await withFiles(prepare: { store in
            try await store.changeSetting(.theme(.dark))
            try await store.changeSetting(.lockSound(false))
            _ = try await store.watchlistStore.createList(name: "Mine too", symbols: ["AMD", "MSFT"])
            _ = try await store.lockSymbolList.addSymbol("brk.b")
            store.setWatchlistSidebarWidth(260)
        }) { disk, root in
            let lists = try await WatchlistStore(diskStore: disk).load().lists.count
            @MainActor func damage(_ url: URL, _ old: String, _ new: String) throws {
                let before = try text(url)
                #expect(before.contains(old), "\(url.lastPathComponent)")
                try write(before.replacingOccurrences(of: old, with: new), to: url)
            }
            try damage(disk.settingsFileURL, "\"theme\" : \"dark\"", "\"theme\" : \"sepia\"")
            try damage(disk.watchlistsFileURL, "\"name\" : \"Mine too\"", "\"name\" : 17")
            try damage(disk.layoutFileURL, "\"tradeDisplayMode\" : \"list\"", "\"tradeDisplayMode\" : \"wall\"")
            try damage(disk.lockSymbolsFileURL, "\"activeSymbol\" : ", "\"activeSymbol\" : 1, \"old\" : ")
            let notifications = try text(disk.notificationsFileURL)
            let entries = try await NotificationStore(diskStore: disk).load().count
            #expect(entries > 2)
            let kind = try #require(notifications.range(of: "\"kind\" : \"[A-Za-z]+\"", options: .regularExpression))
            try write(notifications.replacingCharacters(in: kind, with: "\"kind\" : \"smoke\""), to: disk.notificationsFileURL)

            try await started(on: root) { store in
                #expect(store.settings.theme == .auto)
                #expect(store.settings.lockSoundEnabled == false)
                #expect(store.watchlists.count == lists - 1)
                #expect(store.watchlistUIState.sidebarWidth == 260)
                let lockSymbols = try await store.lockSymbolList.load()
                #expect(lockSymbols.userSymbols.contains { $0.symbol == "BRK B" })
                // One is damaged, and one more says so.
                #expect(store.notificationEntries.count == entries)
                let body = try #require(notices(store).first).body
                for name in ["settings.json", "watchlists.json", "layout.json", "lock-symbols.json", "notifications.json"] {
                    #expect(body.contains(name))
                }
                #expect(notices(store).count == 1)
            }
        }
    }

    // MARK: The record of fills

    private func ledger(of store: KeelStore) throws -> (fills: URL, known: URL) {
        (try store.diskStore.fillsLedgerFileURL(forAccountId: "DU0000000"), try store.diskStore.knownTradeDatesFileURL(forAccountId: "DU0000000"))
    }

    @Test("One broken line in the record of fills costs that line, and no day counts as known by the old list")
    func brokenLineInTheLedger() async throws {
        try await withFiles { disk, root in
            let fills = try disk.fillsLedgerFileURL(forAccountId: "DU0000000")
            let known = try disk.knownTradeDatesFileURL(forAccountId: "DU0000000")
            let count = try await OrderLedger(diskStore: disk, accountId: "DU0000000").allExecutions(currentTradeDate: .canonicalMockToday).count
            #expect(count > 3)
            // A day that only the list of known days speaks of.
            let old = TradeDate(year: 2020, month: 9, day: 1)
            try await disk.writeJSON(["tradeDates": [old]], to: known)
            var lines = try text(fills).split(separator: "\n").map(String.init)
            lines.insert("{\"accountId\":\"DU0000000\",\"exec", at: 2)
            try write(lines.joined(separator: "\n") + "\n", to: fills)

            let ledger = try OrderLedger(diskStore: disk, accountId: "DU0000000")
            #expect(try await ledger.allExecutions(currentTradeDate: .canonicalMockToday).count == count)
            #expect(try await ledger.knownTradeDates(currentTradeDate: .canonicalMockToday).isEmpty)
            #expect(copies(of: fills).count == 1)

            lines.insert("nonsense", at: 1)
            try write(lines.joined(separator: "\n") + "\n", to: fills)
            try await started(on: root) { store in
                let kept = try await store.orderLedger.allExecutions(currentTradeDate: .canonicalMockToday)
                #expect(kept.count == count)
                #expect(notices(store).first?.body.contains("fills.jsonl") == true)
                let days = try await store.orderLedger.knownTradeDates(currentTradeDate: .canonicalMockToday)
                #expect(!days.contains(old))
            }
        }
    }

    @Test("A damaged list of known days leaves the fills alone and does not stop the start")
    func damagedListOfKnownDays() async throws {
        try await withFiles { disk, root in
            let fills = try disk.fillsLedgerFileURL(forAccountId: "DU0000000")
            let known = try disk.knownTradeDatesFileURL(forAccountId: "DU0000000")
            let before = try text(fills)
            try write("{\"tradeDates\" : [", to: known)
            try await started(on: root) { store in
                let after = try text(fills)
                #expect(after.split(separator: "\n").count >= before.split(separator: "\n").count)
                #expect(copies(of: known).count == 1)
                #expect(copies(of: fills).isEmpty)
            }
        }
    }

    // MARK: A file of a newer version

    @Test("A file that a newer Keel wrote is read as far as possible and never written")
    func newerVersion() async throws {
        try await withFiles { disk, root in
            let newer = try text(disk.settingsFileURL)
                .replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 9")
                .replacingOccurrences(of: "\"showSidebar\" : true", with: "\"showSidebar\" : false")
            #expect(newer.contains("\"schemaVersion\" : 9"))
            try write(newer, to: disk.settingsFileURL)
            try await started(on: root) { store in
                #expect(store.settings.showSidebar == false)
                try await store.changeSetting(.theme(.light))
                // The change counts while Keel runs.
                #expect(store.settings.theme == .light)
                #expect(try text(disk.settingsFileURL) == newer)
                #expect(copies(of: disk.settingsFileURL).isEmpty)
                #expect(notices(store).first?.body.contains("settings.json") == true)
            }
        }
    }

    @Test("A file that the disk does not give is left where it is, and Keel starts without it")
    func unreadableFile() async throws {
        try await withFiles(prepare: { store in
            _ = try await store.watchlistStore.createList(name: "Mine too", symbols: ["AMD"])
        }) { disk, root in
            let path = disk.watchlistsFileURL.path(percentEncoded: false)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path) }
            try await started(on: root) { store in
                #expect(!store.watchlists.isEmpty)
                _ = try await store.watchlistStore.createList(name: "New", symbols: ["AMD"])
                #expect(notices(store).first?.body.contains("watchlists.json") == true)
            }
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            let after = try text(disk.watchlistsFileURL)
            #expect(after.contains("Mine too") && !after.contains("\"New\""))
        }
    }
}

/// What is written has to be what is true now, not what the store read earlier.
@Suite("KeelCore A36 — the last page")
@MainActor
struct LastPageTests {
    @Test("Hiding the sidebar, the details, the replay bar, the volume or the averages does not write back an older page")
    func lastPageStays() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await store.setLaunchPage(.lastPage)
        let switches: [(page: WorkspacePageId, act: @MainActor () async -> Void, isOff: @MainActor (KeelSettings) -> Bool)] = [
            (.charts, { await store.setSidebarVisible(false) }, { !$0.showSidebar }),
            (.notifications, { await store.setTradeDetailsVisible(false) }, { !$0.showTradeDetails }),
            (.trade, { await store.setReplayTimelineCollapsed(true) }, { !$0.showReplayBar }),
            (.charts, { await store.setVolumeProfileVisible(!store.settings.showVolumeProfile) }, { _ in true }),
            (.notifications, { await store.setMovingAveragesVisible(!store.settings.showMovingAverages) }, { _ in true })
        ]
        for item in switches {
            await store.navigate(to: item.page)
            await item.act()
            let written = try await SettingsStore(diskStore: store.diskStore).load()
            #expect(written.lastVisitedPage == item.page)
            #expect(item.isOff(written) && item.isOff(store.settings))
            #expect(written.showVolumeProfile == store.settings.showVolumeProfile)
            #expect(written.showMovingAverages == store.settings.showMovingAverages)
        }
        await store.shutdown()

        let (next, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await next.start()
        #expect(next.navigation.page == .notifications)
        #expect(!next.settings.showSidebar)
        await next.shutdown()
    }
}

/// The rows of Filled and what Settings says about a statement.
@Suite("KeelCore A36 — fills of earlier days and statements")
@MainActor
struct EarlierFillsTests {
    @Test("A fill of an earlier day opens that day, whatever day counted as today when it was written", arguments: [
        (hour: 10, minute: 15, day: 0, relative: 615),
        // After 8:00 PM it is the next trade date, and stands before its midnight.
        (hour: 20, minute: 30, day: 1, relative: -210)
    ])
    func fillOfAnEarlierDay(hour: Int, minute: Int, day: Int, relative: Int) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let monday = TradeDate(year: 2026, month: 11, day: 30)
        let moment = monday.easternDate(hour: hour, minute: minute)
        _ = try await store.orderLedger.recordExecutions([try OrderExecution(
            id: "a36.1", execId: "a36.0001.01", orderId: 7, accountId: "DU0000000", contract: try Contract.stock("AMD"),
            side: .buy, quantity: 100, price: 141, venue: "NASDAQ", timestamp: moment,
            // It arrived as a fill of the day it was made on.
            tradeDayOffset: 0, source: .recordedByKeel
        )])
        store.portfolioState.fillRange = .all
        let rows = await store.portfolioViewModel().filledTab.daySections.flatMap(\.rows)
        let row = try #require(rows.first { $0.executionId == "a36.1" })
        #expect(row.happenedAt == moment)
        #expect(store.enterReplay(at: row.happenedAt))
        #expect(store.replayEngine.moment.tradeDate == monday.addingCalendarDays(day))
        #expect(store.replayEngine.moment.relativeMinuteET == relative)
        await store.shutdown()
    }

    @Test("Settings says how many options that ended, and how many trades, are not in the ledger")
    func whatAStatementLeavesOut() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let model = SettingsViewModel(store: store)
        model.choosePane(.connection)
        func row() -> SettingsRow? {
            model.sections.lazy.compactMap { section -> SettingsRow? in
                guard case .rows(let rows) = section.content else { return nil }
                return rows.first { $0.id == "statements.import" }
            }.first
        }
        func trade(_ rest: String) -> String { "<Trade accountId=\"DU0000000\" currency=\"USD\" \(rest) />" }
        let ended = trade("symbol=\"TSLA  261113P00340000\" assetCategory=\"OPT\" buySell=\"BUY\" quantity=\"2\" tradePrice=\"0\" notes=\"Ep\" dateTime=\"20261113;162000\"")
        let stock = trade("symbol=\"AMD\" assetCategory=\"STK\" buySell=\"BUY\" quantity=\"10\" tradePrice=\"141.5\" ibExecID=\"e.1\" dateTime=\"20261112;103000\"")
        func statement(_ trades: String) -> String {
            "<FlexQueryResponse><FlexStatements count=\"1\"><FlexStatement accountId=\"DU0000000\" fromDate=\"20261110\" toDate=\"20261113\"><Trades>"
                + trades + "</Trades></FlexStatement></FlexStatements></FlexQueryResponse>"
        }
        let usual = row()?.help
        await model.importStatement(statement(stock + ended))
        guard case .button(let button) = try #require(row()).control else { return }
        #expect(button.text == "1 fill added")
        #expect(row()?.help == "1 expired, assigned or exercised option left out")
        await model.importStatement(statement(stock + ended + ended))
        #expect(row()?.help == "2 expired, assigned or exercised options left out")
        await model.importStatement(statement(stock))
        #expect(row()?.help == usual)
        await store.shutdown()
    }
}
