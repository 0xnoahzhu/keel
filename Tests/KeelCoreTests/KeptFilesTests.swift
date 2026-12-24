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
            let rules = try #require(await disk.loadAlerts(for: .sample))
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
            let count = try #require(await disk.loadAlerts(for: .sample)).count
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
                #expect(store.notificationEntries.count { !$0.id.hasPrefix("risk-") } == entries)
                // The damaged one told the risk of the TSLA put: nobody knows it any more, so its two risks are told again (G03).
                #expect(!store.notificationEntries.contains { $0.id == "n2" })
                #expect(Set(store.notificationEntries.filter { $0.id.hasPrefix("risk-") }.map(\.item.symbol)) == ["TSLA"])
                let body = try #require(notices(store).first).body
                for name in ["settings.json", "watchlists.json", "layout.json", "lock-symbols.json", "notifications.json"] {
                    #expect(body.contains(name))
                }
                #expect(notices(store).count == 1)
            }
        }
    }

    @Test("A file that a newer Keel wrote is read as far as possible and never written")
    func newerVersion() async throws {
        // The file of the settings is there when a person has changed one.
        try await withFiles(prepare: { store in try await store.changeSetting(.theme(.dark)) }) { disk, root in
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
