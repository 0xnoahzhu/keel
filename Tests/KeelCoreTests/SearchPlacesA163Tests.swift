// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

@Suite("A163: toolbar search finds pages, Portfolio tabs, shortcuts and settings")
@MainActor
struct SearchPlacesA163Tests {
    private func makeStore(
        language: AppLanguageChoice = .english,
        connected: Bool = true
    ) async throws -> (store: KeelStore, clock: TestClock, cleanup: () -> Void) {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, dir) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: broker,
            clock: clock,
            initialSettings: KeelSettings(language: language)
        )
        if connected {
            try await store.start()
        } else {
            await store.open()
        }
        return (store, clock, { try? FileManager.default.removeItem(at: dir) })
    }

    @Test("A163-1: empty field shows four recent symbols and five Go To places, with nothing chosen")
    func a163EmptyFieldFourRecentsAndGoTo() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        for symbol in ["META", "SPY", "AAPL", "TSLA", "NVDA"] {
            await store.selectSymbol(symbol, page: .trade)
        }
        let palette = try #require(store.commandPalette())
        #expect(CommandPaletteViewModel.maximumRecents == 4)
        #expect(palette.highlighted == nil)
        #expect(palette.sections.map(\.title) == ["Recent", "Go To"])
        let titles = palette.rows.map { $0.symbol.isEmpty ? $0.name : $0.symbol }
        #expect(titles == ["NVDA", "TSLA", "AAPL", "SPY", "Portfolio", "Trade", "Charts", "History", "Settings"])
        await store.shutdown()
    }

    @Test("A163-2: search finds pages, Portfolio tabs, Notifications, Keyboard Shortcuts, Settings, panes and single settings")
    func a163FindsPagesTabsShortcutsSettingsAndPanes() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        var palette = try #require(store.commandPalette())

        for (query, expected) in [
            ("portfolio", "Portfolio"),
            ("orders", "Orders"),
            ("positions", "Positions"),
            ("filled", "Filled"),
            ("cancelled", "Cancelled"),
            ("notifications", "Notifications"),
            ("keyboard shortcuts", "Keyboard Shortcuts"),
            ("settings", "Settings"),
            ("connection", "Settings \u{203A} Connection"),
            ("server version", "Server version"),
            ("market strip", "Show the market strip"),
            ("lock screen stocks", "Lock Screen Stocks"),
            ("depth lines", "Depth lines")
        ] {
            palette.type(query)
            #expect(palette.rows.contains { $0.name == expected }, "query '\(query)' expected '\(expected)', got \(palette.rows.map(\.name))")
        }
        palette.type("market strip")
        #expect(palette.rows.contains { $0.place == .setting(pane: .general, targetId: "strip.symbols") })
        await store.shutdown()
    }

    @Test("A163-3: search finds settings via extra words and matches both English and Chinese in either interface")
    func a163FindsSettingsAndExtraWordsInBothLanguages() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let (store, _, cleanup) = try await makeStore(language: language)
            defer { cleanup() }
            var palette = try #require(store.commandPalette())

            for query in ["sound", "dark", "red", "good till cancelled", "pin", "touch id", "time",
                          "\u{8BBE}", // Chinese "Set" (Settings)
                          "\u{6DF1}\u{8272}", // Chinese "dark"
                          "\u{58F0}\u{97F3}"] { // Chinese "sound"
                palette.type(query)
                #expect(!palette.rows.isEmpty, "language=\(language) query='\(query)' returned no rows")
            }
            await store.shutdown()
        }
    }

    @Test("A163-4: order obeys SEARCH.md tiers: exact symbol, 2+ letter places/settings, other symbols, other settings")
    func a163TierOrderAndSingleLetterRule() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        var palette = try #require(store.commandPalette())

        // Single Latin letter: symbols only, no Trade / Trading / Time in force.
        palette.type("t")
        #expect(!palette.rows.isEmpty)
        #expect(palette.rows.allSatisfy { !$0.symbol.isEmpty })

        // "or": Orders (Go To) before Settings rows before ORCL.
        let orcl = SymbolSearchMatch(contract: try Contract.stock("ORCL", name: "Oracle Corporation"))
        palette.type("or")
        palette.receive(matches: [orcl], for: "or")
        #expect(palette.sections.map(\.title) == ["Go To", "Settings", "Symbols"])
        #expect(palette.rows.first?.name == "Orders")
        #expect(palette.rows.contains { $0.name == "Order wording" })
        #expect(palette.rows.contains { $0.symbol == "ORCL" })

        // "co": tier-2 Settings (Connection), then Symbols (8 max), then More Settings (extra word "color").
        palette.type("co")
        #expect(palette.sections.map(\.title) == ["Settings", "Symbols", "More Settings"])
        #expect(palette.rows.filter { $0.symbolRow != nil }.count <= CommandPaletteViewModel.maximumMatches)
        #expect(palette.rows.filter { $0.placeRow != nil }.count <= CommandPaletteViewModel.maximumSettings + CommandPaletteViewModel.maximumPlaces)

        // "se" without SE symbol: Settings first.
        palette.type("se")
        #expect(palette.rows.first?.name == "Settings")

        // Exact symbol "T" wins over other symbols; group titles are Symbols + More Symbols.
        let att = SymbolSearchMatch(contract: try Contract.stock("T", name: "AT&T Inc"))
        palette.type("t")
        palette.receive(matches: [att], for: "t")
        #expect(palette.rows.first?.symbol == "T")
        #expect(palette.sections.first?.title == "Symbols")
        if palette.sections.count > 1 {
            #expect(palette.sections[1].title == "More Symbols")
        }
        await store.shutdown()
    }

    @Test("A163-5: late answer keeps chosen row in place (arrow or pointer, even row 0) and inserts higher-ranked SE directly under it")
    func a163LateAnswerKeepsChosenRowAndReturnOnPlace() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        var palette = try #require(store.commandPalette())
        let sea = SymbolSearchMatch(contract: try Contract.stock("SE", name: "Sea Limited"))

        // Case 1: pointer hover on Settings (already row 0) locks it so late SE goes directly under it at row 1.
        palette.type("se")
        palette.receive(.waiting, for: "se")
        #expect(palette.rows.first?.name == "Settings")
        let settingsId = try #require(palette.rows.first?.id)
        palette.highlight(settingsId)
        palette.receive(matches: [sea], for: "se")
        #expect(palette.highlighted == 0)
        #expect(palette.rows.first?.id == settingsId)
        #expect(palette.rows.dropFirst().first?.symbol == "SE")
        #expect(palette.handleKey(KeyInputEvent(key: .return)) == .go(.settings))

        // Case 2: arrow down to a lower setting (row 2) keeps rows 0..2 fixed and puts late SE at row 3.
        palette.type("")
        palette.type("se")
        palette.receive(.waiting, for: "se")
        #expect(palette.rows.count >= 3)
        palette.moveHighlight(by: 1)
        palette.moveHighlight(by: 1)
        #expect(palette.highlighted == 2)
        let lockedPrefixIds = Array(palette.rows.prefix(3).map(\.id))
        palette.receive(matches: [sea], for: "se")
        #expect(palette.highlighted == 2)
        #expect(Array(palette.rows.prefix(3).map(\.id)) == lockedPrefixIds)
        #expect(palette.rows[3].symbol == "SE")

        // Case 3: without arrow or pointer choice, exact symbol SE wins at row 0.
        palette.type("")
        palette.type("se")
        palette.receive(.waiting, for: "se")
        palette.receive(matches: [sea], for: "se")
        #expect(palette.rows.first?.symbol == "SE")
        #expect(palette.highlighted == 0)

        // Case 4: Return on "portfolio", "time zone", or Chinese while waiting goes AT ONCE without waiting for IBKR.
        for immediate in ["portfolio", "settings", "server version", "\u{8BBE}\u{7F6E}"] {
            palette.type(immediate)
            palette.receive(.waiting, for: immediate)
            let outcome = palette.handleKey(KeyInputEvent(key: .return))
            if case .go = outcome {
                // Expected immediate navigation.
            } else {
                Issue.record("Expected immediate .go for '\(immediate)', got \(outcome)")
            }
        }

        // Case 5: Return on 2..5 letter ASCII query ("se", "por") while waiting waits; if IB brings no exact symbol, place is taken.
        palette.type("por")
        palette.receive(.waiting, for: "por")
        #expect(palette.handleKey(KeyInputEvent(key: .return)) == .wait)
        palette.receive(matches: [], for: "por")
        #expect(palette.handleKey(KeyInputEvent(key: .return)) == .go(.page(.portfolio)))

        // Case 6: Return on "se" while waiting waits; if IB brings exact SE, SE is taken.
        palette.type("se")
        palette.receive(.waiting, for: "se")
        #expect(palette.handleKey(KeyInputEvent(key: .return)) == .wait)
        palette.receive(matches: [sea], for: "se")
        #expect(palette.handleKey(KeyInputEvent(key: .return)) == .open(sea.contract))
        await store.shutdown()
    }

    @Test("A163-6: wording matches SEARCH.md 5 and offline search still finds settings with offline message below")
    func a163WordsAndOfflineSearch() async throws {
        let (store, _, cleanup) = try await makeStore(connected: false)
        defer { cleanup() }
        var palette = try #require(store.commandPalette())
        #expect(palette.placeholder == "Search symbols, pages, settings")
        #expect(palette.compactPlaceholder == "Search")

        palette.type("connection")
        palette.receive(.refused(.notConnected), for: "connection")
        #expect(palette.rows.contains { $0.name == "Settings \u{203A} Connection" })
        #expect(palette.searchingText == store.localizer.string("market.notConnected"))

        // Offline Return on "connection" opens Connection pane immediately.
        #expect(palette.handleKey(KeyInputEvent(key: .return)) == .go(.settingsPane(.connection)))

        palette.type("zzzzq")
        #expect(palette.rows.isEmpty)
        let (connectedStore, _, cleanup2) = try await makeStore(connected: true)
        defer { cleanup2() }
        var connectedPalette = try #require(connectedStore.commandPalette())
        connectedPalette.type("zzzzq")
        #expect(connectedPalette.emptyText == "Nothing matches \u{201C}zzzzq\u{201D}.")
        await connectedStore.shutdown()
        await store.shutdown()
    }

    @Test("A163-7: safety invariant — visiting every place in the index changes no orders, connection, lock, lists or settings")
    func a163EveryIndexedPlaceChangesNothing() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        let places = store.palettePlaces()
        #expect(!places.isEmpty)

        let ordersBefore = store.liveOpenOrders
        let connectionBefore = store.connectionState
        let lockedBefore = store.isLocked
        let watchlistsBefore = store.watchlists
        let settingsBefore = store.settings

        for entry in places {
            await store.openFromSearch(entry.place)
        }

        #expect(store.liveOpenOrders == ordersBefore)
        #expect(store.connectionState == connectionBefore)
        #expect(store.isLocked == lockedBefore)
        #expect(store.watchlists == watchlistsBefore)
        #expect(store.settings == settingsBefore)
        await store.shutdown()
    }

    @Test("A163-8: settings index reads all 6 panes, keeps hand-table keys valid, skips help/choices/group titles, honors conditionals, and caches")
    func a163SettingsIndexAuditAndCache() async throws {
        let (store, _, cleanup) = try await makeStore(connected: true)
        defer { cleanup() }

        let places = store.palettePlaces()
        let indexedSettingIds = Set(places.compactMap { entry -> String? in
            if case .setting(_, let targetId) = entry.place { return targetId }
            return nil
        })

        // 1. Every visible row of every pane is in the index.
        var allVisibleRowIds = Set<String>()
        for pane in SettingsPane.allCases {
            let sections = SettingsViewModel.indexSections(for: pane, store: store, localizer: store.localizer)
            for item in PalettePlaceIndex.extractRows(from: sections) {
                allVisibleRowIds.insert(item.id)
                #expect(indexedSettingIds.contains(item.id), "Visible setting '\(item.id)' in pane '\(pane)' missing from search index")
            }
        }

        // 2. Every key in shortNameKeys and extraWordKeysForRows belongs to an existing row id.
        let validIds = allVisibleRowIds
        for key in PalettePlaceIndex.shortNameKeys.keys {
            #expect(validIds.contains(key), "shortNameKeys contains unknown row id '\(key)'")
        }
        for key in PalettePlaceIndex.extraWordKeysForRows.keys {
            #expect(validIds.contains(key), "extraWordKeysForRows contains unknown row id '\(key)'")
        }

        // 3. Help text, choice values and group titles do NOT match.
        var palette = try #require(store.commandPalette())
        for nonMatching in ["10197", "competing", "hollow rising", "language and display", "ib budget"] {
            palette.type(nonMatching)
            let settingMatches = palette.rows.filter { $0.placeRow != nil }
            #expect(settingMatches.isEmpty, "Query '\(nonMatching)' should not match any setting, got \(settingMatches.map(\.name))")
        }

        // 4. Conditional rows: before connection gateway.version & gateway.readOnly are absent; dimmed alerts.focus IS present.
        let (offlineStore, _, cleanupOffline) = try await makeStore(connected: false)
        defer { cleanupOffline() }
        let offlineSettingIds = Set(offlineStore.palettePlaces().compactMap { entry -> String? in
            if case .setting(_, let targetId) = entry.place { return targetId }
            return nil
        })
        #expect(!offlineSettingIds.contains("gateway.version"))
        #expect(!offlineSettingIds.contains("gateway.readOnly"))
        #expect(offlineSettingIds.contains("alerts.focus"))
        #expect(indexedSettingIds.contains("gateway.version"))
        #expect(indexedSettingIds.contains("gateway.readOnly"))

        // 5. Cache reuse and language invalidation.
        let cached1 = store.palettePlaces()
        let cached2 = store.palettePlaces()
        #expect(cached1 == cached2)
        var zhSettings = store.settings
        zhSettings.language = .simplifiedChinese
        store.applyLoadedSettings(zhSettings)
        let zhPlaces = store.palettePlaces()
        #expect(zhPlaces.first { $0.place == .settings }?.title == "\u{8BBE}\u{7F6E}")

        await offlineStore.shutdown()
        await store.shutdown()
    }

    @Test("A163-9: shortcuts match the menu bar table and Keyboard Shortcuts sheet includes Search")
    func a163ShortcutsParityAndCheatSheet() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        let menus = store.menus()
        let places = store.palettePlaces()

        let expectedCommands: [(PalettePlace, CommandId)] = [
            (.page(.portfolio), .portfolio),
            (.page(.trade), .trade),
            (.page(.charts), .charts),
            (.page(.history), .history),
            (.page(.notifications), .notifications),
            (.keyboardShortcuts, .shortcuts),
            (.settings, .settings)
        ]
        for (place, cmd) in expectedCommands {
            let entry = try #require(places.first { $0.place == place })
            let menuShortcut = CommandRouter.shortcutDisplay(for: cmd, in: menus, localizer: store.localizer)
            #expect(entry.shortcutText == menuShortcut, "Shortcut mismatch for \(place)")
        }

        let sheet = CommandRouter.shortcutCheatSheet(from: store.menus(), localizer: store.localizer)
        #expect(sheet.contains { $0.title == "Search" && $0.rows.count == 2 })
        let fileGroup = try #require(sheet.first { $0.title == "File" })
        #expect(fileGroup.rows.contains { $0.actionDescription == "Search\u{2026}" && $0.keys == "\u{2318}K" })
        #expect(!fileGroup.rows.contains { $0.actionDescription.contains("Order") })
        await store.shutdown()
    }

    @Test("A163-10: navigation keeps page state, Portfolio list/gallery mode, navigateBack, already-there and Settings last pane")
    func a163NavigationAndStatePreservation() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }

        // Trade remembers option chain mode when visited via search.
        _ = await store.dispatchCommand(.trade)
        _ = await store.dispatchCommand(.chain)
        #expect(store.navigation.tradeSubView == .optionChain)
        _ = await store.dispatchCommand(.portfolio)
        store.setDisplayMode(.gallery, for: .portfolio)
        #expect(store.navigation.portfolioDisplayMode == .gallery)

        // Open Portfolio tab via search keeps gallery mode.
        await store.openFromSearch(.portfolioTab(.orders))
        #expect(store.navigation.page == .portfolio)
        #expect(store.portfolioState.activeTab == .orders)
        #expect(store.navigation.portfolioDisplayMode == .gallery)

        // Already there: backStack unchanged and popover closes.
        _ = await store.dispatchCommand(.search)
        let backCount = store.navigation.backStack.count
        await store.openFromSearch(.portfolioTab(.orders))
        #expect(store.overlays.popover == nil)
        #expect(store.navigation.backStack.count == backCount)

        // Go to Trade via search keeps optionChain and allows navigateBack() to Portfolio.
        await store.openFromSearch(.page(.trade))
        #expect(store.navigation.page == .trade)
        #expect(store.navigation.tradeSubView == .optionChain)
        #expect(await store.navigateBack())
        #expect(store.navigation.page == .portfolio)

        // Settings pane updates lastSettingsPane; opening .settings reopens it without highlight.
        await store.openFromSearch(.settingsPane(.connection))
        #expect(store.auxiliaryWindow("settings")?.settingsPane == .connection)
        #expect(store.lastSettingsPane == .connection)
        #expect(store.settingsHighlightRequest == nil)
        store.closeAuxiliaryWindow("settings")
        await store.openFromSearch(.settings)
        #expect(store.auxiliaryWindow("settings")?.settingsPane == .connection)
        #expect(store.settingsHighlightRequest == nil)

        // Single setting opens its pane with highlightTarget.
        await store.openFromSearch(.setting(pane: .trading, targetId: "tif"))
        #expect(store.auxiliaryWindow("settings")?.settingsPane == .trading)
        #expect(store.settingsHighlightRequest?.pane == .trading)
        #expect(store.settingsHighlightRequest?.targetId == "tif")
        await store.shutdown()
    }

    @Test("A163-speed: measure median of 40 single-letter keystrokes from key to finished rows")
    func a163SpeedMedianOf40() async throws {
        let (store, _, cleanup) = try await makeStore()
        defer { cleanup() }
        var palette = try #require(store.commandPalette())
        let letters = ["a", "s", "t", "p", "c", "n", "m", "i", "q", "v"]
        // Warm up once.
        palette.type("a")
        palette.type("")

        var samplesUs: [Double] = []
        samplesUs.reserveCapacity(40)
        for i in 0..<40 {
            palette.type("")
            let letter = letters[i % letters.count]
            let start = ContinuousClock.now
            palette.type(letter)
            let elapsed = start.duration(to: .now)
            let us = Double(elapsed.components.seconds) * 1_000_000.0
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000.0
            samplesUs.append(us)
            #expect(!palette.rows.isEmpty, "letter='\(letter)' returned empty rows")
        }
        samplesUs.sort()
        let medianUs = (samplesUs[19] + samplesUs[20]) * 0.5
        print("A163_SPEED_MEDIAN_US=\(String(format: "%.1f", medianUs)) min=\(String(format: "%.1f", samplesUs.first ?? 0)) max=\(String(format: "%.1f", samplesUs.last ?? 0))")
        await store.shutdown()
    }

    private struct StubGatewayControl: BrokerGatewayControl {
        func setReadOnly(_ isOn: Bool) async {}
        func use(_ place: GatewayPlace) async throws {}
        func leaveConnection() async {}
        func setAutoReconnect(_ isOn: Bool) async {}
    }

    @Test("A163-11: index has no duplicate id in either language across every PaletteIndexCacheKey and PIN state")
    func a163IndexHasUniqueIdsAcrossAllStates() async throws {
        @MainActor func assertUnique(_ store: KeelStore, label: String) {
            let ids = store.palettePlaces().map(\.id)
            #expect(!ids.isEmpty, "\(label)")
            #expect(Set(ids).count == ids.count, "Duplicate ids in \(label): \(ids)")
        }

        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            for pin in ["123456" as String?, nil] {
                let clock = TestClock()
                let broker = SimulatedBroker(clock: clock)
                let (store, dir) = try await KeelStore.makeIsolated(
                    broker: broker,
                    simulationControl: broker,
                    clock: clock,
                    initialSettings: KeelSettings(language: language),
                    initialPIN: pin
                )
                defer { try? FileManager.default.removeItem(at: dir) }

                // 1. Disconnected (before first connection)
                await store.open()
                #expect(!store.connectionState.isConnected)
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/disconnected")

                // 2. Connected
                await store.connect()
                #expect(store.connectionState.isConnected)
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/connected")

                // 3. View only ON then OFF
                _ = await store.changeGateway(.viewOnly(true))
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/viewOnlyOn")
                _ = await store.changeGateway(.viewOnly(false))
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/viewOnlyOff")

                // 4. Unread messages > 0
                await broker.say([.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: CanonicalMarket.accountId, unreadMessages: 3))])
                await store.flushBrokerEvents()
                #expect((store.gatewayInfo?.unreadMessages ?? 0) > 0)
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/unreadMessages")

                // 5. Nightly restart known vs unknown
                await broker.say([.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: CanonicalMarket.accountId, nightlyRestartMinuteET: 360, nightlyRestartLabel: "6:00 AM"))])
                await store.flushBrokerEvents()
                #expect(store.gatewayInfo?.nightlyRestartMinuteET != nil)
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/nightlyRestartKnown")

                await broker.say([.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: CanonicalMarket.accountId, nightlyRestartMinuteET: nil, nightlyRestartLabel: nil))])
                await store.flushBrokerEvents()
                #expect(store.gatewayInfo?.nightlyRestartMinuteET == nil)
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/nightlyRestartUnknown")

                // 6. Servers away
                await broker.say([
                    .gatewayInfoUpdated(GatewayInfoSnapshot(accountId: CanonicalMarket.accountId, problem: .serversAway)),
                    .connectionChanged(.reconnecting(lostAt: clock.now, attempt: 1))
                ])
                await store.flushBrokerEvents()
                #expect(store.areServersAway)
                assertUnique(store, label: "\(language)/pin=\(pin != nil)/serversAway")

                await store.shutdown()
            }

            // 7. Gateway choice unsaved (`market.unsaved` row visible in Connection)
            let clock = TestClock()
            let broker = SimulatedBroker(clock: clock)
            let run = GatewayRun(choice: GatewayChoice(host: "gateway.example", port: 4_002), control: StubGatewayControl())
            let (store, dir) = try await KeelStore.makeIsolated(
                broker: broker,
                clock: clock,
                initialSettings: KeelSettings(language: language),
                gateway: run
            )
            let configPath = dir.appendingPathComponent("config").path(percentEncoded: false)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: configPath)
                try? FileManager.default.removeItem(at: dir)
            }
            try await store.start()
            try FileManager.default.createDirectory(atPath: configPath, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: configPath)
            _ = await store.changeGateway(.port(4_321))
            #expect(store.isGatewayChoiceUnsaved)
            assertUnique(store, label: "\(language)/choiceUnsaved")
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: configPath)
            await store.shutdown()
        }
    }

    @Test("A163-12: environment with two places sharing one id and an arrow-chosen row does not crash on late answer")
    func a163DuplicatePlaceIdWithArrowChoiceDoesNotCrash() throws {
        let first = PaletteIndexedPlace(
            id: "dup-place",
            place: .settings,
            category: .place,
            kindRank: 0,
            title: "Settings",
            searchNames: ["settings"],
            orderIndex: 0
        )
        let duplicate = PaletteIndexedPlace(
            id: "dup-place",
            place: .settingsPane(.connection),
            category: .setting,
            kindRank: 2,
            title: "Settings \u{203A} Connection",
            searchNames: ["settings", "connection"],
            orderIndex: 1
        )
        let second = PaletteIndexedPlace(
            id: "place-other",
            place: .setting(pane: .connection, targetId: "gateway.version"),
            category: .setting,
            kindRank: 3,
            title: "Server version",
            subtitle: "Settings \u{203A} Connection",
            searchNames: ["server version"],
            orderIndex: 2
        )
        let env = PaletteEnvironment(
            contracts: [],
            places: [first, duplicate, second],
            now: Date(timeIntervalSince1970: 1_764_871_200),
            localizer: .english
        )
        var palette = CommandPaletteViewModel(environment: env)
        palette.type("se")
        palette.receive(.waiting, for: "se")
        #expect(palette.rows.map(\.id) == ["dup-place", "place-other"])
        #expect(palette.rows.first?.name == "Settings")

        // Choose row via arrow key so PointedAnchor is active, then deliver a late exact SE symbol.
        _ = palette.handleKey(KeyInputEvent(key: .arrowDown))
        #expect(palette.highlighted == 1)
        let sea = SymbolSearchMatch(contract: try Contract.stock("SE", name: "Sea Limited"))
        palette.receive(matches: [sea], for: "se")

        let ids = palette.rows.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(palette.highlighted == 1)
        #expect(palette.rows[0].id == "dup-place" && palette.rows[0].name == "Settings")
        #expect(palette.rows[1].id == "place-other")
        #expect(palette.rows[2].symbol == "SE")
    }
}
