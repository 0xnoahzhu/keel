import Foundation
import KeelSimulate
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// The simulated market and a Gateway on one folder, in turns (`PLAN.md` `H03`). The other market of the tests stands for the Gateway.
@Suite("H03: the simulated market and IB Gateway take turns on one folder")
@MainActor
struct TwoMarketsTests {
    private static let elsewhere = AccountNumber(written: "U0000000")
    private static let common = ["data/watchlists.json", "config/settings.json", "config/layout.json", "config/lock/pin.json", "data/lock-symbols.json"]

    private func newFolder() throws -> URL { try DiskStore.makeTemporaryRootDirectory(prefix: "keel-two-markets") }

    private func simulated(_ root: URL, start: Bool = true) async throws -> KeelStore {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, _) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, rootDirectory: root, initialPIN: nil, firstStart: DemoContent.sampleDay,
            waitsForFirstAnswers: true, keepsMarketsApart: true
        )
        if start { try await store.start() }
        return store
    }

    private func gateway(_ root: URL, start: Bool = true, lockOnLaunch: Bool = false) async throws -> KeelStore {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let (store, _) = try await KeelStore.makeIsolated(
            broker: OtherMarketBroker(clock: clock), clock: clock, rootDirectory: root, initialPIN: lockOnLaunch ? "135790" : nil,
            lockOnLaunch: lockOnLaunch, keepsMarketsApart: true
        )
        if start { try await store.start() }
        return store
    }

    private func bytes(_ root: URL, _ path: String) -> Data? { try? Data(contentsOf: root.appendingPathComponent(path)) }

    /// What the person made in a file. The settings hold the channels of notices in no fixed order: the lines are compared, not their order.
    private func made(_ file: Data?) -> [String] {
        String(decoding: file ?? Data(), as: UTF8.self).split(separator: "\n")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }.sorted()
    }

    private func alert(_ id: String, _ symbol: String, above level: Double, at date: Date = TestClock.canonicalNow) throws -> AlertRule {
        try AlertRule(id: id, subject: .symbol(Contract(symbol: symbol, kind: .stock)), condition: .priceAbove(level), hours: .allSessions, createdAt: date)
    }

    private func statement(_ account: AccountNumber) -> Data {
        StatementWriter(
            account: account.text, period: "November 2, 2026 - November 6, 2026", generated: "2026-11-07, 06:00:00 EST",
            rows: [.init(symbol: "NVDA", time: "2026-11-03, 10:15:00", quantity: "10", price: "181", commission: "-0.35")]
        ).data
    }

    /// A folder as the Keel of today leaves it: everything in one place.
    private func folderOfToday() async throws -> URL {
        let root = try newFolder()
        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root, initialPIN: nil)
        try await store.start()
        try await store.addOrReplaceAlertRule(alert("on-price", "NVDA", above: 9_999))
        let position = try #require(store.livePositions.first { $0.contract.option == nil })
        try await store.addOrReplaceAlertRule(AlertRule(id: "on-position", subject: .stockPosition(position), condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(1_000_000)])))
        #expect(await store.tradeHistory.importStatement(statement(store.shownAccount ?? Self.elsewhere)))
        #expect(await store.tradeHistory.importStatement(statement(Self.elsewhere)))
        try await store.changeSetting(.theme(.dark))
        await store.addLockSymbolForTest("KO")
        _ = try await store.watchlistStore.createList(name: "Chips")
        await store.saveWatchedUntil()
        await store.saveWorkspaceLayout()
        await store.shutdown()
        for (path, text) in [("config/lock/pin.json", "a check value"), ("caches/contracts.json", "[]"), ("caches/lock-bars.json", "{}")] {
            let place = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: place)
        }
        #expect(bytes(root, "data/alerts.json") != nil && bytes(root, "data/alerts-watched.json") != nil)
        return root
    }

    /// The Gateway's file begins empty, in a version that the app of before the two markets leaves alone (`A74`).
    private func holdsNoAlert(_ root: URL) -> Bool {
        let file = bytes(root, "data/alerts.json").flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        return (file?["alerts"] as? [Any])?.isEmpty == true && file?["schemaVersion"] as? Int == 3
    }

    @Test("Simulated, Gateway, simulated, Gateway: what the person made is as they left it, and each market has its own alerts")
    func inTurns() async throws {
        let root = try await folderOfToday()
        defer { try? FileManager.default.removeItem(at: root) }

        var store = try await simulated(root)
        let ofSimulated = Set(store.alertEngineState.rules.map(\.id))
        #expect(ofSimulated.isSuperset(of: ["on-price", "on-position"]))
        await store.shutdown()
        let left = Dictionary(uniqueKeysWithValues: Self.common.map { ($0, bytes(root, $0)) })
        for (path, content) in left { #expect(content != nil, "\(path)") }
        let simulatedAlerts = bytes(root, "simulated/data/alerts.json")
        #expect(simulatedAlerts != nil && holdsNoAlert(root))

        store = try await gateway(root)
        #expect(store.alertEngineState.rules.isEmpty && store.alertWatch.gap == nil)
        #expect(store.notificationEntries.allSatisfy { !$0.item.id.hasPrefix("missed-") })
        #expect(store.connectionBanner?.title == store.localizer.string("markets.alerts.title"))
        store.dismissConnectionBanner()
        #expect(store.connectionBanner == nil)
        // The two with a statement, and the account of the Gateway, whose fill of today is kept (`A247`).
        await store.tradeHistory.finishPendingWrites()
        let ofTheLogin = try #require(store.shownAccount)
        #expect(Set(store.tradeHistory.accounts).count == 3 && store.tradeHistory.accounts.contains(ofTheLogin))
        try await store.addOrReplaceAlertRule(alert("real", "ZZTA", above: 9_999, at: store.clock.now))
        await store.shutdown()
        #expect(bytes(root, "simulated/data/alerts.json") == simulatedAlerts)
        for (path, content) in left { #expect(made(bytes(root, path)) == made(content), "\(path)") }

        store = try await simulated(root)
        #expect(Set(store.alertEngineState.rules.map(\.id)) == ofSimulated)
        let ofGateway = bytes(root, "data/alerts.json")
        try await store.addOrReplaceAlertRule(alert("later", "NVDA", above: 8_888))
        await store.shutdown()
        #expect(bytes(root, "data/alerts.json") == ofGateway)

        store = try await gateway(root)
        #expect(store.alertEngineState.rules.map(\.id) == ["real"])
        #expect(store.connectionBanner == nil)
        await store.shutdown()
        for (path, content) in left { #expect(made(bytes(root, path)) == made(content), "\(path)") }
    }

    @Test("Reset Keel in one market leaves the alerts of both")
    func resetBetween() async throws {
        let root = try await folderOfToday()
        defer { try? FileManager.default.removeItem(at: root) }
        var store = try await simulated(root)
        let ofSimulated = Set(store.alertEngineState.rules.map(\.id))
        await store.shutdown()
        store = try await gateway(root)
        try await store.addOrReplaceAlertRule(alert("real", "ZZTA", above: 9_999))
        try await store.diskStore.resetConfigurationAndCaches()
        await store.shutdown()
        store = try await simulated(root)
        #expect(Set(store.alertEngineState.rules.map(\.id)) == ofSimulated)
        await store.shutdown()
        store = try await gateway(root)
        #expect(store.alertEngineState.rules.map(\.id) == ["real"])
        await store.shutdown()
    }

    @Test("The disk refuses the move: the Gateway is not asked, a line says why, and it goes on when the disk works again")
    func diskRefuses() async throws {
        let root = try await folderOfToday()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = root.appendingPathComponent("data").path(percentEncoded: false), before = bytes(root, "data/alerts.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: data)

        var store = try await simulated(root)
        #expect(store.alertEngineState.rules.contains { $0.id == "on-price" })
        await store.shutdown()

        store = try await gateway(root, start: false)
        await store.open()
        await store.connect()
        #expect(store.isAwaitingFirstConnection && !store.connectionState.isConnected && store.alertEngineState.rules.isEmpty)
        #expect(store.connectionBanner?.body.hasPrefix("Keel could not put its files in order") == true)
        #expect(bytes(root, "data/alerts.json") == before)

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data)
        await store.connect()
        #expect(store.connectionState.isConnected && store.alertEngineState.rules.isEmpty && holdsNoAlert(root))
        await store.shutdown()
        store = try await simulated(root)
        #expect(store.alertEngineState.rules.contains { $0.id == "on-position" })
        await store.shutdown()
    }

    @Test("A file of before that is damaged, that macOS does not give, or that leads out of the folder does not stand in the way", arguments: [
        "data/alerts.json", "data/lock-symbols.json", "data/notifications.json"
    ], ["damaged", "locked", "outside"])
    func harmedFiles(_ path: String, _ harm: String) async throws {
        let (root, elsewhere) = (try newFolder(), try newFolder())
        defer { for folder in [root, elsewhere] { try? FileManager.default.removeItem(at: folder) } }
        let file = root.appendingPathComponent(path), other = elsewhere.appendingPathComponent("file.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if harm == "outside" {
            try Data("{}".utf8).write(to: other)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
        } else {
            try Data("{ no file of Keel".utf8).write(to: file)
            if harm == "locked" { try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path(percentEncoded: false)) }
        }
        let store = try await gateway(root)
        #expect(store.connectionState.isConnected && store.diskStore.areMarketsApart && store.alertEngineState.rules.isEmpty)
        #expect(harm != "outside" || bytes(elsewhere, "file.json") == Data("{}".utf8))
        await store.shutdown()
    }

    @Test("The lock without a Gateway shows no candle of the simulated market")
    func lockWithoutGateway() async throws {
        let root = try newFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let old = try DiskStore(rootDirectory: root)
        let bar = Bar.invented(at: TestClock.canonicalNow)
        for symbol in LockSymbolList.builtInSymbols.map(\.symbol) { try await old.cacheLockBars(symbol: symbol, bars: [bar], at: TestClock.canonicalNow) }
        let store = try await gateway(root, start: false, lockOnLaunch: true)
        await store.open()
        #expect(store.isLocked)
        #expect(try await store.marketDisk.passing.cachedLockBars(symbol: "NVDA") == nil)
        await store.shutdown()
        let again = try await simulated(root)
        #expect(again.marketDisk.passing.rootDirectory == again.diskStore.sampleDayDirectory)
        await again.shutdown()
    }

    // MARK: - The File for Another Mac

    @Test("The file takes and brings real alerts only, from both markets; the stamps have the time of this Mac")
    func anotherMac() async throws {
        let (here, there) = (try newFolder(), try newFolder())
        defer { for root in [here, there] { try? FileManager.default.removeItem(at: root) } }
        var store = try await gateway(there)
        try await store.addOrReplaceAlertRule(alert("real", "KO", above: 77, at: store.clock.now))
        let place = there.appendingPathComponent("file.keel")
        #expect(await store.anotherMac.save(to: place))
        await store.shutdown()

        // The simulated market is open here: its alerts stay as they are, and the file's wait for the Gateway.
        store = try await simulated(here)
        let ofSimulated = store.alertEngineState.rules
        store.anotherMac.open(place)
        await store.anotherMac.settled()
        let row = try #require(store.anotherMac.importViewModel(in: store).rows.first { $0.id == "alerts" })
        #expect(row.text.contains(store.localizer.string("markets.import.alerts")))
        #expect(await store.anotherMac.confirmImport())
        #expect(store.alertEngineState.rules.map(\.id) == ofSimulated.map(\.id))
        let own = try await store.anotherMac.makeFile()
        #expect(own.state.data.alerts.map(\.id) == ["real"])
        let entry = try #require(store.undoSnapshot.topUndo?.id)
        _ = await store.performUndo(entryId: entry)
        #expect(try await store.anotherMac.makeFile().state.data.alerts.isEmpty)
        #expect(store.alertEngineState.rules.map(\.id) == ofSimulated.map(\.id))
        store.anotherMac.open(place)
        await store.anotherMac.settled()
        #expect(await store.anotherMac.confirmImport())
        await store.shutdown()

        store = try await gateway(here)
        #expect(store.alertEngineState.rules.map(\.id) == ["real"])
        #expect(store.alertWatch.gap == nil)
        await store.shutdown()
    }

    @Test("The window of the export says that the alerts of the simulated market are not in the file, and only where there are some")
    func exportSaysSo() async throws {
        let (first, second) = (try newFolder(), try newFolder())
        defer { for root in [first, second] { try? FileManager.default.removeItem(at: root) } }
        var store = try await simulated(first)
        #expect(!store.alertEngineState.rules.isEmpty)
        #expect(store.anotherMac.exportViewModel(in: store).remark == store.localizer.string("markets.export.alerts"))
        for rule in store.alertEngineState.rules { try await store.deleteAlert(id: rule.id) }
        #expect(store.anotherMac.exportViewModel(in: store).remark == nil)
        await store.shutdown()
        store = try await gateway(second)
        try await store.addOrReplaceAlertRule(alert("real", "KO", above: 77, at: store.clock.now))
        #expect(store.anotherMac.exportViewModel(in: store).remark == nil)
        await store.shutdown()
    }

    @Test("Quitting waits for an alert of the simulated market that is still being written")
    func quittingWaits() async throws {
        let root = try newFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await simulated(root), disk = store.marketDisk.alerts
        #expect(await store.waitForPendingWrites())
        let writing = disk.beginWriteScope(), clock = try #require(store.clock as? TestClock), sleepers = clock.pendingSleeperCount
        let waiting = Task { await store.waitForPendingWrites() }
        await clock.waitForSleepers(atLeast: sleepers + 1)
        clock.advance(by: .seconds(3))
        #expect(await waiting.value == false)
        disk.endWriteScope(writing)
        #expect(await store.waitForPendingWrites())
        await store.shutdown()
    }

    @Test("Stamps come from the clock of the Mac while the simulated market plays its own day")
    func clockOfTheMac() async throws {
        let root = try newFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let today = TestClock.canonicalNow.addingTimeInterval(30 * 86_400), clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let store = try KeelStore(
            broker: broker, simulationControl: broker, clock: clock, diskStore: DiskStore(rootDirectory: root, clock: TestClock(now: today)),
            firstStart: DemoContent.sampleDay, useIsolatedSampleDayFolder: true
        )
        try await store.start()
        _ = try await store.settingsStore.setTheme(.dark)
        let state = try await store.diskStore.personState().state
        #expect(state.settings.values.compactMap(\.stamp).map(\.time).max() == Int64(today.timeIntervalSince1970 * 1_000))
        #expect(try await store.anotherMac.makeFile().savedAt == today)
        #expect(await store.tradeHistory.importStatement(statement(Self.elsewhere)))
        let kept = try await store.tradeHistory.database.statements(account: Self.elsewhere)
        #expect(kept.map(\.importedAt) == [today])
        await store.shutdown()
    }

    // MARK: - The History of Another Account

    @Test("An account that the Gateway does not name is only looked at: its statements are shown, and the connection holds")
    func lookingAtAnother() async throws {
        let root = try newFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try await gateway(root)
        let connected = try #require(store.shownAccount)
        #expect(await store.tradeHistory.importStatement(statement(Self.elsewhere)))
        #expect(store.tradeHistory.shown.account == Self.elsewhere && store.tradeHistory.shown.trades.count == 1)
        let positions = store.livePositions

        #expect(store.shownAccount == connected && store.connectionState.accountId == connected && store.livePositions == positions)
        // The account of the login has no statement, only its own fill of today, which Keel keeps (`A247`).
        await store.tradeHistory.finishPendingWrites()
        #expect(store.tradeHistory.content.statementTrades.isEmpty && store.tradeHistory.content.statements.isEmpty)
        #expect(store.tradeHistory.content.trades.map(\.contract.symbol) == ["ZZTA"])
        #expect(store.tradeHistory.content.trades.allSatisfy { $0.account == connected })
        let trade = try #require(store.tradeHistory.shown.trades.first)
        #expect(store.tradeHistory.trade(trade.id) != nil && store.tradeHistory.trades(on: trade.tradeDate).isEmpty)
        let line = try #require(store.tradeHistory.accountViewModel(localizer: store.localizer).line)
        #expect(line == "Trades of \(store.fullName(of: Self.elsewhere)). Signed in now: \(store.fullName(of: connected)).")

        // Another reading begins before the statements are there: what was asked for is not forgotten.
        let look = Task { await store.tradeHistory.look(at: Self.elsewhere) }, reading = Task { await store.tradeHistory.load() }
        _ = await (look.value, reading.value)
        #expect(store.tradeHistory.shown.account == Self.elsewhere)

        // Another statement of it stays on show, and one that is removed goes.
        await store.tradeHistory.load()
        #expect(store.tradeHistory.shown.account == Self.elsewhere)
        await store.tradeHistory.remove(try #require(store.tradeHistory.shown.statements.first))
        #expect(store.tradeHistory.shown.statementTrades.isEmpty && store.tradeHistory.shown.account == connected)
        #expect(store.tradeHistory.shown.trades.map(\.contract.symbol) == ["ZZTA"])
        #expect(store.connectionState.isConnected && store.shownAccount == connected)
        await store.shutdown()
    }
}

private extension Bar {
    static func invented(at date: Date) -> Bar {
        Bar(timestamp: date, open: 1, high: 2, low: 1, close: 2, volume: 100)
    }
}

private extension KeelStore {
    func addLockSymbolForTest(_ symbol: String) async {
        guard let entry = try? LockSymbolEntry(symbol: symbol, name: "Coca-Cola Co", primaryExchange: "NYSE", kind: .stock, conId: 9_001) else { return }
        try? await addLockSymbol(entry)
    }
}
