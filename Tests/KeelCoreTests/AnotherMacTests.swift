import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Two Macs: two folders with two clocks, and the file between them (`PLAN.md` A50). Every statement is invented.
@Suite("One file for another Mac")
@MainActor
struct AnotherMacTests {
    /// One Mac with its own folder and its own clock.
    @MainActor
    private final class Mac {
        let store: KeelStore
        let folder: URL
        let clock: TestClock
        private let name: String

        init(_ name: String, clock: TestClock = TestClock()) async throws {
            self.name = name
            self.clock = clock
            (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock)
            store.anotherMac.macName = { name }
            try await store.start()
            // The clocks of these tests make long steps.
            _ = try await store.settingsStore.setAutoLockTimeout(.never)
            await store.reloadStoresAfterUndoRedo()
        }

        var state: PersonState { get async throws { try await store.diskStore.personState().state } }
        var data: PersonData { get async throws { try await state.data } }
        var mine: String { store.watchlists.first { !$0.isAutomatic && $0.scannerCode == nil }?.id ?? "" }

        func files() async throws -> [PersonPart: Data] {
            await store.diskStore.waitForPendingWrites()
            return try await store.diskStore.personFiles().bytes
        }

        /// Writes the file as the button does, and gives back where it is.
        func export() async throws -> URL {
            let place = folder.appendingPathComponent("out-\(UUID().uuidString).keel")
            store.anotherMac.openExport()
            await store.anotherMac.settled()
            #expect(await store.anotherMac.save(to: place))
            #expect(store.overlays.sheet == nil)
            return place
        }

        func open(_ file: URL) async -> ImportFromMacViewModel {
            store.anotherMac.open(file)
            await store.anotherMac.settled()
            return store.anotherMac.importViewModel(in: store)
        }

        @discardableResult
        func takeIn(_ file: URL) async throws -> ImportFromMacViewModel {
            let window = await open(file)
            #expect(window.problem == nil && store.anotherMac.waitingFile == nil && window.rows.count == 4)
            if window.canImport { #expect(await store.anotherMac.confirmImport()) } else { store.anotherMac.cancelImport() }
            return window
        }

        func undoImport() async throws {
            let entry = try #require(store.undoSnapshot.topUndo?.id)
            _ = await store.performUndo(entryId: entry)
        }

        func setAlert(_ symbol: String, above level: Double, id: String = UUID().uuidString) async throws {
            try await store.addOrReplaceAlertRule(AlertRule(
                id: id, subject: .symbol(Contract(symbol: symbol, kind: .stock)), condition: .priceAbove(level), hours: .allSessions, createdAt: clock.now
            ))
        }

        func importTrades(_ days: ClosedRange<Int>, account: String = "DU0000000") async {
            let period = "December \(days.lowerBound), 2026 - December \(days.upperBound), 2026"
            let rows = days.map { StatementWriter.Row(symbol: "NVDA", time: "2026-12-0\($0), 10:15:00", quantity: "10", price: "18\($0)", commission: "-0.35") }
            let statement = StatementWriter(account: account, period: period, generated: "2026-12-0\(days.upperBound + 1), 06:00:00 EST", rows: rows)
            #expect(await store.tradeHistory.importStatement(statement.data))
        }

        func end() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func onTwoMacs(_ body: (Mac, Mac) async throws -> Void) async throws {
        let one = try await Mac("Desk"), two = try await Mac("Travel")
        try await body(one, two)
        await one.end()
        await two.end()
    }

    private func row(_ id: String, _ window: ImportFromMacViewModel) throws -> ImportFromMacViewModel.Row {
        try #require(window.rows.first { $0.id == id })
    }

    // MARK: - There and back

    @Test("A list, an alert, trades and settings go over; the way back brings nothing new; both hold the same")
    func thereAndBack() async throws {
        try await onTwoMacs { one, two in
            #expect(try await one.state.data == two.state.data)
            _ = try await one.store.watchlistStore.addSymbol("AVGO", toListId: one.mine)
            try await one.setAlert("AMD", above: 150)
            await one.importTrades(1...2)
            try await one.store.setTheme(.dark)
            _ = try await one.store.lockSymbolList.addSymbol(LockSymbolEntry(LockStock(symbol: "ORCL", name: "Oracle", primaryExchange: "NYSE")))

            let window = await two.open(try await one.export())
            #expect(window.title == "Import from Desk" && window.canImport)
            #expect(try row("lists", window).text == "AVGO was added to Mine." && row("lists", window).status == "1 change")
            #expect(try row("alerts", window).status == "1 new" && row("alerts", window).text.contains("AMD"))
            #expect(try row("trades", window).status == "2 new" && row("trades", window).text == "For DEMO.")
            #expect(try row("settings", window).text == "ORCL was added to the lock screen stocks. Changed: appearance.")
            #expect(await two.store.anotherMac.confirmImport())

            #expect(two.store.overlays.sheet == nil && two.store.settings.theme == .dark)
            #expect(two.store.watchlists.first { $0.id == two.mine }?.symbols.contains("AVGO") == true)
            #expect(two.store.alertEngineState.rules.contains { $0.condition == .priceAbove(150) })
            #expect(try await two.store.tradeHistory.database.trades(account: AccountNumber("DU0000000")).count == 2)
            guard case .anotherMac(let title, let text, false, _) = two.store.connectionBanner else {
                Issue.record("no line above the page")
                return
            }
            #expect(title == "Imported from Desk." && text == "1 symbol, 1 alert, 2 trades new. 2 changes.")

            let back = await one.open(try await two.export())
            #expect(!back.canImport && back.remark == "Everything in this file is here already.")
            #expect(back.rows.allSatisfy { $0.isSame && $0.status == "Same as here" })
            #expect(try await one.state == two.state)
        }
    }

    @Test("Hundreds of changes on both, joined in any order: nothing is lost, and both hold the same")
    func manyChanges() async throws {
        try await onTwoMacs { one, two in
            var numbers = SeededNumbers(seed: 0xA50)
            let symbols = ["AVGO", "ORCL", "CRM", "ADBE", "INTC", "QCOM", "TXN", "MU", "UBER", "SHOP", "PLTR", "SOFI", "DIS", "KO", "PEP", "JNJ"]
            var saved: [URL] = []
            for round in 0..<6 {
                for mac in [one, two] {
                    for _ in 0..<30 { try await change(mac, symbols, &numbers) }
                    mac.clock.advance(by: .seconds(Int.random(in: 1...4_000, using: &numbers)))
                    saved.append(try await mac.export())
                }
                // An old file, or the same one again, does no harm.
                let old = saved.randomElement(using: &numbers), from = round.isMultiple(of: 2) ? (one, two) : (two, one)
                if let old { try await from.1.takeIn(old) }
                try await from.1.takeIn(try await from.0.export())
                try await from.0.takeIn(try await from.1.export())
                let (left, right) = (try await one.state, try await two.state)
                #expect(left == right, "round \(round): \(differences(left, right))")
                // The order of the alerts is no choice of the person, and each Mac keeps its own.
                var (here, there) = (await one.store.diskStore.personDataHere, await two.store.diskStore.personDataHere)
                here.alerts.sort { $0.id < $1.id }
                there.alerts.sort { $0.id < $1.id }
                #expect(here == there, "round \(round): \(differences(PersonState(untouched: here), PersonState(untouched: there)))")
                #expect(try await !one.takeIn(two.export()).canImport)
            }
            let held = try await one.data
            #expect(held.lists.count > 3 && held.alerts.count > 5)
        }
    }

    /// Which things are not the same, for the report of a failure.
    private func differences(_ left: PersonState, _ right: PersonState) -> String {
        var found: [String] = []
        let (one, two) = (left.data, right.data)
        for id in Set((one.lists + two.lists).map(\.id)) {
            let (a, b) = (one.lists.first { $0.id == id }, two.lists.first { $0.id == id })
            if a != b { found.append("list \(a.map { "\($0)" } ?? "-") / \(b.map { "\($0)" } ?? "-")") }
        }
        if one.lists.map(\.id) != two.lists.map(\.id) { found.append("order of lists \(one.lists.map(\.name)) / \(two.lists.map(\.name))") }
        for id in Set((one.alerts + two.alerts).map(\.id)) {
            let (a, b) = (one.alerts.first { $0.id == id }, two.alerts.first { $0.id == id })
            if a != b { found.append("alert \(a?.isOn ?? false) \(a?.offReason.map { "\($0)" } ?? "") / \(b?.isOn ?? false) \(b == nil)") }
        }
        if one.lockStocks != two.lockStocks { found.append("lock stocks") }
        if one.settings != two.settings { found.append("settings") }
        for id in Set(left.alerts.entries.keys).union(right.alerts.entries.keys) where left.alerts.entries[id]?.stamp != right.alerts.entries[id]?.stamp {
            found.append("stamp of alert \(id)")
        }
        for setting in Set(left.settings.keys).union(right.settings.keys) where left.settings[setting] != right.settings[setting] {
            found.append("stamp of \(setting)")
        }
        return found.joined(separator: "\n")
    }

    private func change(_ mac: Mac, _ symbols: [String], _ numbers: inout SeededNumbers) async throws {
        let store = mac.store, symbol = symbols.randomElement(using: &numbers) ?? "KO"
        let lists = try await store.watchlistStore.snapshot().lists.filter { !$0.isAutomatic && $0.scannerCode == nil }
        let list = lists.randomElement(using: &numbers)
        mac.clock.advance(by: .seconds(Int.random(in: 0...90, using: &numbers)))
        switch Int.random(in: 0..<12, using: &numbers) {
        case 0...2: if let list { _ = try? await store.watchlistStore.addSymbol(symbol, toListId: list.id) }
        case 3: if let list, let first = list.symbols.randomElement(using: &numbers) { _ = try? await store.watchlistStore.removeSymbol(first, fromListId: list.id) }
        case 4: _ = try? await store.watchlistStore.createList(name: "List \(Int.random(in: 0..<900, using: &numbers))")
        case 5: if lists.count > 3, let list { _ = try? await store.watchlistStore.deleteList(id: list.id) }
        case 6: if let list { _ = try? await store.watchlistStore.renameList(id: list.id, to: "Name \(Int.random(in: 0..<900, using: &numbers))") }
        case 7, 8: try await mac.setAlert(symbol, above: Double.random(in: 900...990, using: &numbers).rounded())
        case 9: if let rule = store.alertEngineState.rules.randomElement(using: &numbers) { try await store.deleteAlert(id: rule.id) }
        case 10: _ = try await store.settingsStore.setTheme([.auto, .light, .dark].randomElement(using: &numbers) ?? .auto)
        default: _ = try? await store.lockSymbolList.addSymbol(LockSymbolEntry(LockStock(symbol: symbol, name: symbol, primaryExchange: "NASDAQ")))
        }
    }

    @Test("Changed on both Macs: the newer one stays, and the window says so. A clock that was set back does not make a change old")
    func changedOnBoth() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.renameList(id: one.mine, to: "Desk")
            two.clock.advance(by: .seconds(600))
            _ = try await two.store.watchlistStore.renameList(id: two.mine, to: "Travel")
            let window = try await two.takeIn(try await one.export())
            #expect(!window.canImport && window.remark == "What this file has is here already, or newer here.")
            #expect(try row("lists", window).text == "Travel was changed on both Macs: the one here is newer and stays.")

            try await one.takeIn(try await two.export())
            one.clock.setWallClock(to: one.clock.now.addingTimeInterval(-86_400))
            _ = try await one.store.watchlistStore.renameList(id: one.mine, to: "Later")
            #expect(try await two.takeIn(one.export()).canImport)
            #expect(two.store.watchlists.contains { $0.name == "Later" })
        }
    }

    @Test("In Chinese the lists that Keel brings along have the names of the sidebar")
    func namesOfLists() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.addSymbol("AVGO", toListId: one.mine)
            _ = try await two.store.settingsStore.setLanguage(.simplifiedChinese)
            await two.store.reloadStoresAfterUndoRedo()
            let window = await two.open(try await one.export())
            let name = two.store.localizer.string("watchlist.default.mine")
            #expect(name != "Mine" && two.store.localizer.language == .simplifiedChinese)
            #expect(try row("lists", window).text.contains(name) && !row("lists", window).text.contains("Mine"))
        }
    }

    @Test("The file of this Mac is taken: what was deleted here later stays deleted, and the window says so")
    func fileOfThisMac() async throws {
        try await onTwoMacs { one, _ in
            _ = try await one.store.watchlistStore.addSymbol("AVGO", toListId: one.mine)
            let file = try await one.export()
            one.clock.advance(by: .seconds(60))
            _ = try await one.store.watchlistStore.removeSymbol("AVGO", fromListId: one.mine)
            let window = try await one.takeIn(file)
            #expect(window.subtitle.hasSuffix("This file was made on this Mac.") && !window.canImport)
            #expect(try row("lists", window).text == "AVGO · Mine: deleted here later, and stays deleted.")
        }
    }

    // MARK: - Undo

    @Test("Undo gives back the same bytes, and Redo brings the import again")
    func undoSameBytes() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.createList(name: "Chips")
            try await one.setAlert("AMD", above: 150)
            await one.importTrades(1...2)
            try await one.store.setTheme(.dark)
            await two.store.saveWorkspaceLayout()
            let before = try await two.files(), state = try await two.state
            try await two.takeIn(try await one.export())
            #expect(try await two.files() != before)
            try await two.undoImport()
            #expect(try await two.files() == before)
            #expect(try await two.state == state)
            #expect(two.store.settings.theme == .auto && !two.store.watchlists.contains { $0.name == "Chips" })
            #expect(!two.store.alertEngineState.rules.contains { $0.condition == .priceAbove(150) })
            #expect(try await two.store.tradeHistory.database.accounts().isEmpty)
            #expect(two.store.anotherMac.done == nil)
            _ = await two.store.performRedo()
            #expect(two.store.settings.theme == .dark && two.store.watchlists.contains { $0.name == "Chips" })
            #expect(try await one.state == two.state)
        }
    }

    @Test("What was changed after the import stays when it is undone")
    func undoKeepsLaterChanges() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.addSymbol("AVGO", toListId: one.mine)
            try await one.store.setTheme(.dark)
            try await two.takeIn(try await one.export())
            two.clock.advance(by: .seconds(60))
            _ = try await two.store.watchlistStore.addSymbol("ORCL", toListId: two.mine)
            try await two.undoImport()
            let symbols = try #require(two.store.watchlists.first { $0.id == two.mine }?.symbols)
            #expect(symbols.contains("ORCL") && !symbols.contains("AVGO") && two.store.settings.theme == .auto)
        }
    }

    // MARK: - A disk that fails

    private func setLocked(_ isLocked: Bool, _ file: URL) throws {
        try FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: file.path(percentEncoded: false))
    }

    @Test("The disk fails in the middle of an import: everything is as before, the window names the file, and Import works when it is repaired", arguments: [
        "watchlists.json", "alerts.json", "settings.json", "layout.json", "changes.json"
    ])
    func diskFailsInTheImport(_ name: String) async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.createList(name: "Chips")
            try await one.setAlert("AMD", above: 150)
            await one.importTrades(1...2)
            try await one.store.setTheme(.dark)
            one.store.watchlistUIState.sidebarWidth = 300
            try await two.setAlert("MSFT", above: 900)
            _ = try await two.store.watchlistStore.addSymbol("KO", toListId: two.mine)
            await two.store.saveWorkspaceLayout()
            let disk = two.store.diskStore
            let file = try #require([
                disk.watchlistsFileURL, disk.alertsFileURL, disk.settingsFileURL, disk.layoutFileURL, disk.dataDirectory.appendingPathComponent("changes.json")
            ].first { $0.lastPathComponent == name })
            let before = try await two.files(), state = try await two.state
            let theirs = try await one.export()
            #expect(await two.open(theirs).canImport)

            try setLocked(true, file)
            defer { try? setLocked(false, file) }
            #expect(await !two.store.anotherMac.confirmImport())
            let window = two.store.anotherMac.importViewModel(in: two.store)
            #expect(window.problem == "\(name) on this Mac could not be read or written. Nothing was changed.")
            #expect(two.store.overlays.sheet?.id == AnotherMac.importSheetId && two.store.anotherMac.done == nil)
            #expect(try await two.files() == before)
            #expect(try await two.state == state)
            #expect(two.store.settings.theme == .auto && !two.store.watchlists.contains { $0.name == "Chips" })
            #expect(two.store.alertEngineState.rules.allSatisfy { $0.condition != .priceAbove(150) })
            #expect(try await two.store.tradeHistory.database.accounts().isEmpty)

            try setLocked(false, file)
            #expect(await two.store.anotherMac.confirmImport())
            #expect(two.store.settings.theme == .dark && two.store.watchlists.contains { $0.name == "Chips" })
        }
    }

    @Test("The disk fails in the middle of an undo: the import stays whole, the line says so, and Undo works when it is repaired")
    func diskFailsInTheUndo() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.createList(name: "Chips")
            await one.importTrades(1...2)
            try await one.store.setTheme(.dark)
            try await two.takeIn(try await one.export())
            let entry = try #require(two.store.undoSnapshot.topUndo?.id)
            let after = try await two.files(), state = try await two.state, file = two.store.diskStore.settingsFileURL
            try setLocked(true, file)
            defer { try? setLocked(false, file) }
            #expect(await !two.store.performUndo(entryId: entry))
            guard case .anotherMac("The import could not be undone.", let text, true, _) = two.store.connectionBanner else {
                Issue.record("no line above the page")
                return
            }
            #expect(text == "settings.json on this Mac could not be read or written. Nothing was changed.")
            #expect(try await two.files() == after)
            #expect(try await two.state == state)
            #expect(two.store.settings.theme == .dark && two.store.watchlists.contains { $0.name == "Chips" })
            #expect(try await two.store.tradeHistory.database.accounts().count == 1)

            try setLocked(false, file)
            #expect(await two.store.performUndo(entryId: entry))
            #expect(two.store.settings.theme == .auto && !two.store.watchlists.contains { $0.name == "Chips" })
            #expect(two.store.anotherMac.done == nil)
        }
    }

    // MARK: - Two accounts

    @Test("What belongs to an account comes to that account; an alert on a position waits until the account with it is on show, and is no change")
    func twoAccounts() async throws {
        let live = CanonicalMarket.liveAccountId
        try await onTwoMacs { one, two in
            await one.importTrades(1...2)
            await one.importTrades(1...3, account: live.text)
            _ = try await one.store.settingsStore.setRiskPerTrade(250, in: CanonicalMarket.accountId)
            _ = try await one.store.settingsStore.setRiskPerTrade(900, in: live)
            await one.store.gatewaySignsIn(to: [CanonicalMarket.accountId, live])
            await one.store.changeAccount(to: live)
            let position = try #require(one.store.livePositions.first { $0.contract.kind == .stock })
            try await one.store.addOrReplaceAlertRule(AlertRule(
                id: "on-live", subject: .forPosition(position), condition: .priceAbove(9_000), hours: .allSessions, createdAt: one.clock.now
            ))

            let window = try await two.takeIn(try await one.export())
            #expect(try row("trades", window).text == "For DEMO: 2 new. For LIVE U\u{2022}\u{2022}\u{2022}7306: 3 new.")
            #expect(try row("alerts", window).text.hasSuffix("Keel watches it as soon as the position is here."))
            #expect(try await two.store.tradeHistory.database.trades(account: CanonicalMarket.accountId).count == 2)
            #expect(try await two.store.tradeHistory.database.trades(account: live).count == 3)
            #expect(two.store.settings.riskPerTradeByAccount == [CanonicalMarket.accountId: 250, live: 900])
            #expect(!two.store.alertEngineState.rules.contains { $0.id == "on-live" })
            #expect(try await one.state == two.state)

            await two.store.gatewaySignsIn(to: [CanonicalMarket.accountId, live])
            await two.store.changeAccount(to: live)
            for _ in 0..<400 where !two.store.alertEngineState.rules.contains(where: { $0.id == "on-live" }) { try await Task.sleep(for: .milliseconds(5)) }
            #expect(two.store.alertEngineState.rules.first { $0.id == "on-live" }?.subject.position?.contract.symbol == position.contract.symbol)
            #expect(try await one.state == two.state, "Its coming is no change.")
            await two.store.changeAccount(to: CanonicalMarket.accountId)
            #expect(!two.store.alertEngineState.rules.contains { $0.id == "on-live" })
            #expect(try await one.state == two.state)
        }
    }

    // MARK: - Undo, Redo and the line

    @Test("Redo after something else was changed joins the file anew: the newer choice stays")
    func redoAfterAChange() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.createList(name: "Chips")
            one.store.watchlistUIState.sidebarWidth = 300
            try await two.takeIn(try await one.export())
            try await two.undoImport()
            two.clock.advance(by: .seconds(60))
            two.store.watchlistUIState.sidebarWidth = 320
            #expect(await two.store.performRedo())
            #expect(two.store.watchlists.contains { $0.name == "Chips" } && two.store.watchlistUIState.sidebarWidth == 320)
        }
    }

    @Test("Dismiss takes the line away; an outage that comes later is more important, and what was missed in it too")
    func theLine() async throws {
        try await onTwoMacs { one, _ in
            @MainActor func isOfTheFile() -> Bool { if case .anotherMac = one.store.connectionBanner { true } else { false } }
            _ = try await one.export()
            #expect(isOfTheFile())
            one.store.dismissConnectionBanner()
            #expect(one.store.connectionBanner == nil)

            _ = try await one.export()
            one.clock.advance(by: .seconds(5))
            _ = await one.store.dispatchCommand(.connection)
            #expect(!isOfTheFile() && one.store.connectionBanner != nil)
            await one.store.reconnectNow()
            for _ in 0..<400 where one.store.lastOutageRecovery == nil { try await Task.sleep(for: .milliseconds(5)) }
            guard case .restored = one.store.connectionBanner else {
                Issue.record("not said what was missed: \(String(describing: one.store.connectionBanner))")
                return
            }
        }
    }

    @Test("What is newer here is named once and in whole sentences; much of it is counted")
    func whatStays() async throws {
        try await onTwoMacs { one, two in
            for mac in [one, two] {
                _ = try await mac.store.settingsStore.setTheme(mac === one ? .dark : .light)
                if mac === two { _ = try await mac.store.settingsStore.setRiseAndFall(.redUp) }
                _ = try await mac.store.settingsStore.setRiseAndFall(mac === one ? .redUp : .greenUp)
                two.clock.advance(by: .seconds(600))
            }
            #expect(try row("settings", try await two.takeIn(try await one.export())).text == "Appearance was changed on both Macs: the one here is newer and stays.")

            for symbol in ["AVGO", "ORCL", "CRM"] { _ = try await one.store.watchlistStore.addSymbol(symbol, toListId: one.mine) }
            let file = try await one.export()
            one.clock.advance(by: .seconds(60))
            for symbol in ["AVGO", "ORCL", "CRM"] { _ = try await one.store.watchlistStore.removeSymbol(symbol, fromListId: one.mine) }
            #expect(try row("lists", try await one.takeIn(file)).text == "3 entries were deleted here later and stay deleted.")
        }
    }

    // MARK: - What is in the file, and what is refused

    @Test("The file holds no PIN, nothing of the lock, no address of IB Gateway, no notice, order, position or place of a window")
    func nothingPrivate() async throws {
        try await onTwoMacs { one, _ in
            _ = try await one.store.settingsStore.setAutoLockTimeout(.minutes5)
            await one.importTrades(1...1)
            let document = try #require(String(data: try Data(contentsOf: try await one.export()), encoding: .utf8))
            let json = try #require(try JSONSerialization.jsonObject(with: Data(document.utf8)) as? [String: Any])
            #expect(Set(json.keys) == ["app", "check", "form", "keel", "mac", "savedAt", "content", "history"])
            for word in ["123456", "salt", "autoLock", "unlock", "127.0.0.1", "\"port\"", "\"host\"", "gateway", "notificationEntries", "orderId", "avgCost", "frame", "windowX"] {
                #expect(document.range(of: word, options: .caseInsensitive) == nil, "\(word)")
            }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: one.store.diskStore.lockDirectory.path)) ?? [] {
                #expect(!document.contains(name), "\(name)")
            }
            #expect(document.contains("DU0000000"))
        }
    }

    @Test("No file of Keel, a damaged one, one of a newer Keel and one that is gone: a sentence each, and only Close")
    func refusals() async throws {
        try await onTwoMacs { one, two in
            let good = try Data(contentsOf: try await one.export()), before = try await two.files()
            let form = String(decoding: good, as: UTF8.self).replacingOccurrences(of: "\"form\":1", with: "\"form\":99")
            for (data, sentence) in [
                (Data("Statement,Header".utf8), "This is not a Keel file."),
                (good.dropLast(40), "This file is damaged. Export it again on the other Mac."),
                (Data(form.utf8), "This file was made by a newer Keel. Update Keel on this Mac first."),
                (nil, "This file cannot be read. Check that it is still there.")
            ] as [(Data?, String)] {
                let place = two.folder.appendingPathComponent("\(UUID().uuidString).keel")
                try data?.write(to: place)
                let window = await two.open(place)
                #expect(window.problem == sentence && !window.canImport && window.rows.isEmpty)
                two.store.anotherMac.cancelImport()
                #expect(two.store.overlays.sheet == nil)
            }
            #expect(try await two.files() == before)
        }
    }

    // MARK: - When it waits, and what stays quiet

    @Test("While Keel is locked, or a sheet or a question is open, the file waits")
    func waits() async throws {
        try await onTwoMacs { one, two in
            _ = try await one.store.watchlistStore.addSymbol("AVGO", toListId: one.mine)
            let file = try await one.export()
            _ = await two.store.lockWorkspace()
            two.store.anotherMac.open(file)
            await two.store.anotherMac.settled()
            #expect(two.store.overlays.sheet == nil && two.store.anotherMac.waitingFile == file)
            _ = await two.store.enterLockPINText("123456")
            await two.store.anotherMac.settled()
            #expect(two.store.overlays.sheet?.id == AnotherMac.importSheetId && two.store.anotherMac.waitingFile == nil)
            two.store.anotherMac.cancelImport()

            two.store.openSheet("alertwin")
            two.store.anotherMac.open(file)
            await two.store.anotherMac.settled()
            #expect(two.store.overlays.sheet?.id == "alertwin")
            two.store.closeSheet("alertwin")
            await two.store.anotherMac.settled()
            #expect(two.store.anotherMac.importViewModel(in: two.store).canImport)
        }
    }

    @Test("An alert that came along does not sound for what was so before the import")
    func alertStaysQuiet() async throws {
        try await onTwoMacs { one, two in
            // NVDA has been far above that all day.
            try await one.setAlert("NVDA", above: 100, id: "came-along")
            try await two.takeIn(try await one.export())
            for _ in 0..<3 {
                two.clock.advance(by: .seconds(30))
                _ = await two.store.runLiveAlertEvaluation()
            }
            let rule = try #require(two.store.alertEngineState.rules.first { $0.id == "came-along" })
            #expect(rule.sounds.isEmpty && rule.isEnabled)
        }
    }

    @Test("A file of Keel's own that cannot be read: nothing is exported or taken in, and the window names it")
    func ownFileUnreadable() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a50-newer")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        try FileManager.default.createDirectory(at: disk.watchlistsFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"schemaVersion":999}"#.utf8).write(to: disk.watchlistsFileURL)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        store.anotherMac.openExport()
        await store.anotherMac.settled()
        #expect(store.anotherMac.exportViewModel(in: store).problem == "watchlists.json on this Mac could not be read or written. Nothing was changed.")
        await store.shutdown()
    }
}

/// The same numbers in every run.
private struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
