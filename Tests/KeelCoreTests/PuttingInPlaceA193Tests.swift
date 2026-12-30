// Texts in Simplified Chinese are written as \u{...} escapes per Rule 9.
import Foundation
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

/// Does what a test says in the place of what downloads, proves and starts the helper.
final class ScriptedInstaller: ReleaseInstalling, Sendable {
    struct Script: Sendable {
        var can = true
        var prepare: (@Sendable (@Sendable (Int) -> Void) async throws -> Void)?
        var handOver: ReleaseInstallError?
        var calls: [String] = []
    }

    let script: Mutex<Script>

    init(_ change: (inout Script) -> Void = { _ in }) {
        var script = Script()
        change(&script)
        self.script = Mutex(script)
    }

    var calls: [String] { script.withLock { $0.calls } }
    private func note(_ call: String) { script.withLock { $0.calls.append(call) } }

    func canInstall() async -> Bool { script.withLock { $0.can } }

    func prepare(_ release: ReleaseInfo, progress: @escaping @Sendable (Int) -> Void) async throws {
        note("prepare \(release.version)")
        if let work = script.withLock({ $0.prepare }) { try await work(progress) }
    }

    func handOver(_ release: ReleaseInfo) async throws {
        note("hand over \(release.version)")
        if let error = script.withLock({ $0.handOver }) { throw error }
    }

    func closingInOrder() { note("closing") }
    func stayOpen() { note("stay open") }
    func discard() { note("discard") }
}

private final class Answers: ReleaseTransportProtocol, Sendable {
    let hasAddress = true
    let answers: Mutex<[ReleaseHTTPResponse]>
    let count = Mutex(0)
    init(_ answers: [ReleaseHTTPResponse]) { self.answers = Mutex(answers) }
    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse {
        count.withLock { $0 += 1 }
        return try answers.withLock { answers in
            guard !answers.isEmpty else { throw ReleaseTransportError.networkError("no answer left") }
            return answers.removeFirst()
        }
    }
}

/// How often Keel was told to quit.
@MainActor
private final class Quits { var count = 0 }

@Suite("A193: Update downloads, proves, closes Keel and opens it again")
@MainActor
struct PuttingInPlaceA193Tests {
    nonisolated private static func answer(_ version: String, hasDigest: Bool = true) throws -> ReleaseHTTPResponse {
        var asset: [String: Any] = [
            "name": "Keel-\(version).zip", "size": 18_400_000,
            "browser_download_url": "https://github.com/0xnoahzhu/keel/releases/download/v\(version)/Keel-\(version).zip"
        ]
        if hasDigest { asset["digest"] = "sha256:" + String(repeating: "a", count: 64) }
        let release: [String: Any] = [
            "tag_name": "v\(version)", "html_url": "https://github.com/0xnoahzhu/keel/releases/tag/v\(version)", "body": "## English\n- One line", "assets": [asset]
        ]
        return ReleaseHTTPResponse(statusCode: 200, headers: ["etag": "\"\(version)\""], body: try JSONSerialization.data(withJSONObject: release))
    }

    /// A Keel that has found 0.0.2, with the window About in front.
    private func opens(
        _ installer: ScriptedInstaller, more: [ReleaseHTTPResponse] = [], at root: URL? = nil, clock: TestClock = TestClock(),
        _ work: (KeelStore, Quits, URL) async throws -> Void
    ) async throws {
        let broker = SimulatedBroker(clock: clock)
        let (store, folder) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, rootDirectory: root, firstStart: DemoContent.sampleDay,
            releaseTransport: Answers([try Self.answer("0.0.2")] + more), releaseInstaller: installer
        )
        defer { if root == nil { try? FileManager.default.removeItem(at: folder) } }
        try await store.start()
        let quits = Quits()
        store.releaseUpdate.quitKeel = { quits.count += 1 }
        store.openSettings(pane: .about)
        await store.releaseUpdate.checkNow(isManual: true)
        _ = await Self.until { store.releaseUpdate.willCloseOnUpdate == installer.script.withLock { $0.can } }
        try await work(store, quits, folder)
        await store.shutdown()
    }

    private static func until(_ isSo: () -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if isSo() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return isSo()
    }

    private func page(_ store: KeelStore, _ language: SupportedLanguage = .english) -> AboutPagePresentation {
        store.releaseUpdate.presentation(localizer: Localizer(language: language), unsentOrderDraftCount: store.unsentOrderDraftCount)
    }

    @Test("One press downloads into ready without closing; Restart to Update hands over and closes Keel once; percents only rise")
    func oneWay() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let installer = ScriptedInstaller { $0.prepare = { progress in
            progress(55)
            progress(54)
            for await _ in gate { break }
        } }
        try await opens(installer) { store, quits, _ in
            #expect(page(store).primaryAction == .install && page(store).buttonTitle == "Update")
            store.releaseUpdate.pressPrimaryAction()
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "Downloading 55%" })
            #expect(!page(store).isButtonEnabled && page(store).releaseNotes == ["One line"])
            store.releaseUpdate.pressPrimaryAction()
            open.yield()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            #expect(quits.count == 0)
            #expect(page(store).buttonTitle == "Restart to Update" && page(store).isButtonPrimary && page(store).isButtonEnabled)
            #expect(page(store).primaryAction == .restart && page(store).releaseNotes == ["One line"])
            #expect(installer.calls == ["prepare 0.0.2"])
            store.releaseUpdate.pressPrimaryAction()
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { quits.count == 1 })
            #expect(page(store).statusText == "Opening again\u{2026}" && !page(store).isButtonEnabled)
            #expect(installer.calls == ["prepare 0.0.2", "hand over 0.0.2"])
            store.releaseUpdate.pressPrimaryAction()
            store.releaseUpdate.keelIsClosing()
            #expect(installer.calls == ["prepare 0.0.2", "hand over 0.0.2", "closing"])
        }
    }

    @Test("A refusal has one sentence, in both languages, and Try Again asks GitHub anew and downloads to ready", arguments: [
        (ReleaseRefusal.notVerified, "0.0.2 could not be verified", "0.0.2 \u{6CA1}\u{6709}\u{901A}\u{8FC7}\u{9A8C}\u{8BC1}"),
        (.noSpace, "Not enough space for 0.0.2", "\u{7A7A}\u{95F4}\u{4E0D}\u{591F}\u{FF0C}\u{88C5}\u{4E0D}\u{4E0B} 0.0.2"), // Not enough space for 0.0.2
        // No right to replace the Keel in this folder
        (.notAllowed, "No permission to replace Keel", "\u{6CA1}\u{6709}\u{6743}\u{9650}\u{66FF}\u{6362}\u{8FD9}\u{4E2A}\u{6587}\u{4EF6}\u{5939}\u{91CC}\u{7684} Keel")
    ])
    func refused(_ refusal: ReleaseRefusal, _ english: String, _ chinese: String) async throws {
        let installer = ScriptedInstaller { $0.prepare = { _ in throw ReleaseInstallError.refused(refusal, why: "a reason for the log") } }
        try await opens(installer, more: [try Self.answer("0.0.2")]) { store, quits, _ in
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == english })
            #expect(page(store, .simplifiedChinese).statusText == chinese)
            #expect(page(store).buttonTitle == "Try Again" && page(store, .simplifiedChinese).buttonTitle == "\u{91CD}\u{8BD5}")
            #expect(page(store).isButtonEnabled && page(store).lostOrdersWarning == nil && quits.count == 0)
            installer.script.withLock { $0.prepare = nil }
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            #expect(quits.count == 0 && installer.calls == ["prepare 0.0.2", "prepare 0.0.2"])
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { quits.count == 1 })
            #expect(installer.calls == ["prepare 0.0.2", "prepare 0.0.2", "hand over 0.0.2"])
        }
    }

    @Test("When another version is the latest by then, Try Again only shows it; closing the window puts a refusal away")
    func refusedThenNewer() async throws {
        let installer = ScriptedInstaller { $0.prepare = { _ in throw ReleaseInstallError.refused(.notVerified, why: "x") } }
        try await opens(installer, more: [try Self.answer("0.0.3")]) { store, _, _ in
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).buttonTitle == "Try Again" })
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.3 is available, 18.4 MB" })
            #expect(installer.calls == ["prepare 0.0.2"])
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.3 could not be verified" })
            store.closeAuxiliaryWindow("settings")
            #expect(page(store).statusText == "0.0.3 is available, 18.4 MB")
        }
    }

    @Test("A download that breaks says No connection to GitHub; the version found is there again after the window was closed")
    func breaks() async throws {
        let installer = ScriptedInstaller { $0.prepare = { _ in throw ReleaseInstallError.connection("gone") } }
        try await opens(installer) { store, quits, _ in
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "No connection to GitHub" })
            #expect(page(store).buttonTitle == "Try Again" && quits.count == 0)
            store.closeAuxiliaryWindow("settings")
            #expect(page(store).buttonTitle == "Update")
        }
    }

    @Test("A helper that refuses after Restart to Update leaves Keel open")
    func helperRefuses() async throws {
        let installer = ScriptedInstaller { $0.handOver = .refused(.notVerified, why: "the helper: refused") }
        try await opens(installer) { store, quits, _ in
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            #expect(quits.count == 0)
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 could not be verified" })
            #expect(quits.count == 0)
        }
    }

    @Test("A copy signed ad hoc, and a release without an archive, open the release in the browser, without a word about orders")
    func inTheBrowser() async throws {
        let installer = ScriptedInstaller { $0.can = false }
        try await opens(installer) { store, _, _ in
            _ = store.openOrderTicket(symbol: "NVDA", side: .buy, menuOrderType: .limit, quantity: 7)
            // What Keel filled in is no loss; what the person changes in it is (`A212`).
            #expect(store.unsentOrderDraftCount == 0)
            var changed = try #require(store.activeOrderDraft)
            changed.quantity = 8
            store.updateOrderDraft(changed)
            #expect(store.unsentOrderDraftCount == 1 && page(store).lostOrdersWarning == nil)
            store.releaseUpdate.pressPrimaryAction()
            #expect((store.effects.urlOpener as? SilentURLOpener)?.openedURLs.map(\.absoluteString) == ["https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2"])
            #expect(installer.calls.isEmpty)
            // In plain available, Update only downloads so there is no warning; downloading and ready warn (`A236`).
            store.releaseUpdate.willCloseOnUpdate = true
            #expect(page(store).lostOrdersWarning == nil)
            let release = try #require(store.releaseUpdate.state.release)
            store.releaseUpdate.setStateForPreview(.downloading(release, percent: 3))
            #expect(page(store).lostOrdersWarning == "The order you were writing will be lost")
            store.releaseUpdate.setStateForPreview(.ready(release))
            #expect(page(store).lostOrdersWarning == "The order you were writing will be lost")
            store.releaseUpdate.setStateForPreview(.available(ReleaseInfo(version: release.version, tag: "v0.0.2", sizeBytes: 1, pageURL: release.pageURL, notes: .empty)))
            #expect(page(store).lostOrdersWarning == nil && page(store).primaryAction == .openRelease(release.pageURL))
        }
    }

    @Test("A question before quitting stops the update; Quit after all goes on with it, and staying keeps ready")
    func question() async throws {
        let installer = ScriptedInstaller()
        try await opens(installer) { store, quits, _ in
            #expect(store.releaseUpdate.quitWasCalledOff() == nil)
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            #expect(store.releaseUpdate.quitWasCalledOff() == nil)
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { quits.count == 1 })
            let waits = try #require(store.releaseUpdate.quitWasCalledOff())
            #expect(page(store).buttonTitle == "Restart to Update" && page(store).isButtonEnabled)
            #expect(installer.calls.last == "stay open")
            store.releaseUpdate.quitAfterAll(for: waits)
            #expect(await Self.until { quits.count == 2 })
            #expect(installer.calls == ["prepare 0.0.2", "hand over 0.0.2", "stay open", "hand over 0.0.2"])
        }
    }

    @Test("A check of its own does not disturb a download, and the next one comes four hours later")
    func checksMeanwhile() async throws {
        let clock = TestClock(), (gate, open) = AsyncStream.makeStream(of: Void.self)
        let installer = ScriptedInstaller { $0.prepare = { progress in
            progress(10)
            for await _ in gate { break }
            throw ReleaseInstallError.connection("gone")
        } }
        try await opens(installer, more: [try Self.answer("0.0.2")], clock: clock) { store, _, _ in
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "Downloading 10%" })
            await store.releaseUpdate.checkNow(isManual: false)
            await store.releaseUpdate.checkNow(isManual: true)
            #expect(page(store).statusText == "Downloading 10%")
            open.yield()
            #expect(await Self.until { page(store).statusText == "No connection to GitHub" })
            store.closeAuxiliaryWindow("settings")
            let before = store.releaseUpdate.cache.lastCheckedAt
            clock.advance(seconds: 4 * 3_600)
            #expect(await Self.until { store.releaseUpdate.cache.lastCheckedAt != before })
        }
    }

    @Test("Quitting in the middle ends the download, and Keel does not come back by itself")
    func quitsInTheMiddle() async throws {
        let wasCancelled = Mutex(false)
        let installer = ScriptedInstaller { $0.prepare = { _ in
            do { try await Task.sleep(for: .seconds(60)) } catch {
                wasCancelled.withLock { $0 = true }
                throw error
            }
        } }
        try await opens(installer) { store, quits, _ in
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { installer.calls == ["prepare 0.0.2"] })
            await store.shutdown()
            #expect(await Self.until { wasCancelled.withLock { $0 } })
            #expect(installer.calls == ["prepare 0.0.2"] && quits.count == 0)
        }
    }

    @Test("Afterwards: the same page and symbol, whatever page the settings name, no second message out of the bell, and only this once")
    func afterwards() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a193")
        defer { try? FileManager.default.removeItem(at: root) }
        try await opens(ScriptedInstaller(), at: root) { store, quits, _ in
            await store.selectSymbol("MSFT", page: .trade, tradeSubView: .optionChain)
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { quits.count == 1 })
        }
        func startsAs(_ version: String, _ look: (KeelStore) async throws -> Void) async throws {
            let clock = TestClock(), broker = SimulatedBroker(clock: clock)
            let (store, _) = try await KeelStore.makeIsolated(
                broker: broker, simulationControl: broker, clock: clock, rootDirectory: root, firstStart: DemoContent.sampleDay,
                releaseTransport: Answers([try Self.answer("0.0.2")]), releaseInstaller: ScriptedInstaller(), currentAppVersion: version
            )
            // As the app does it: the window first, the connection afterwards.
            await store.open()
            await store.connect()
            try await look(store)
            await store.shutdown()
        }
        try await startsAs("0.0.2") { store in
            #expect(store.settings.launchPage == .portfolio)
            #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "MSFT" && store.navigation.tradeSubView == .optionChain)
            #expect(store.selection == .symbol("MSFT"))
            await store.releaseUpdate.checkNow(isManual: false)
            #expect(store.noticeDesk.queue.shown?.key != ReleaseUpdateDesk.noticeKey)
            let entries = try await store.notificationStore.allEntries(for: nil, isLocked: false)
            #expect(entries.filter { $0.id == "update-0.0.2" }.count <= 1)
            if case .idle = store.releaseUpdate.state {} else { Issue.record("\(store.releaseUpdate.state)") }
        }
        try await startsAs("0.0.2") { store in #expect(store.navigation.page == .portfolio) }
    }

    @Test("The old version that was opened again says so on the page About, and the log says why; the new one says nothing")
    func arrives() async throws {
        try await opens(ScriptedInstaller()) { store, _, _ in
            let (old, new) = (try #require(AppVersion(parsing: "0.0.1")), try #require(AppVersion(parsing: "0.0.2")))
            store.releaseUpdate.arrived(ReleaseArrival(from: old, to: new, failure: nil, refusal: nil))
            #expect(page(store).statusText == "0.0.2 is available, 18.4 MB")
            store.releaseUpdate.arrived(ReleaseArrival(from: old, to: new, failure: "the new one did not stand in time", refusal: .notVerified))
            #expect(page(store).statusText == "0.0.2 could not be verified")
        }
    }

    @Test("A229: with an empty first start, returning to the first watchlist symbol survives held positions arriving on connect")
    func afterwardsFirstWatchlistSymbolSurvivesPositions() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a229-place")
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            let clock = TestClock(), broker = SimulatedBroker(clock: clock)
            let (store, _) = try await KeelStore.makeIsolated(
                broker: broker, simulationControl: broker, clock: clock, rootDirectory: root, firstStart: .empty,
                releaseTransport: Answers([try Self.answer("0.0.2")]), releaseInstaller: ScriptedInstaller()
            )
            await store.open()
            await store.connect()
            _ = try await store.watchlistStore.createList(name: "Mine", symbols: ["MSFT", "AAPL"])
            await store.selectSymbol("MSFT", page: .trade, tradeSubView: .chart)
            let quits = Quits()
            store.releaseUpdate.quitKeel = { quits.count += 1 }
            store.openSettings(pane: .about)
            await store.releaseUpdate.checkNow(isManual: true)
            _ = await Self.until { store.releaseUpdate.willCloseOnUpdate }
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { quits.count == 1 })
            await store.shutdown()
        }
        // Relaunch as 0.0.2 with firstStart: .empty (as real interactive Keel does with IB Gateway):
        // pre-connection chooseFirstSymbol() picks "MSFT" from the saved watchlist, then connect() brings NVDA as the first position.
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, _) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, rootDirectory: root, firstStart: .empty,
            releaseTransport: Answers([try Self.answer("0.0.2")]), releaseInstaller: ScriptedInstaller(), currentAppVersion: "0.0.2"
        )
        await store.open()
        #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "MSFT")
        await store.connect()
        #expect(store.livePositions.first?.contract.symbol == "NVDA")
        #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "MSFT" && store.selection == .symbol("MSFT"))
        await store.shutdown()
    }

    @Test("A229: with a PIN set, 0.0.2 launches locked, records arrival, and unlocks at the same page and symbol")
    func afterwardsWithPINLaunchesLockedAndUnlocksToSamePlace() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a229-pin")
        defer { try? FileManager.default.removeItem(at: root) }
        let sharedEffects = SystemEffects.silent()
        do {
            let clock = TestClock(), broker = SimulatedBroker(clock: clock)
            let (store, _) = try await KeelStore.makeIsolated(
                broker: broker, simulationControl: broker, clock: clock, rootDirectory: root,
                initialPIN: "123456", lockOnLaunch: false, effects: sharedEffects, firstStart: DemoContent.sampleDay,
                releaseTransport: Answers([try Self.answer("0.0.2")]), releaseInstaller: ScriptedInstaller()
            )
            try await store.start()
            await store.selectSymbol("MSFT", page: .trade, tradeSubView: .optionChain)
            let quits = Quits()
            store.releaseUpdate.quitKeel = { quits.count += 1 }
            store.openSettings(pane: .about)
            await store.releaseUpdate.checkNow(isManual: true)
            _ = await Self.until { store.releaseUpdate.willCloseOnUpdate }
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
            store.releaseUpdate.pressPrimaryAction()
            #expect(await Self.until { quits.count == 1 })
            await store.shutdown()
        }
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, _) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, rootDirectory: root,
            initialPIN: nil, lockOnLaunch: false, effects: sharedEffects, firstStart: DemoContent.sampleDay,
            releaseTransport: Answers([try Self.answer("0.0.2")]), releaseInstaller: ScriptedInstaller(), currentAppVersion: "0.0.2"
        )
        await store.open()
        #expect(store.isLocked)
        let (old, new) = (try #require(AppVersion(parsing: "0.0.1")), try #require(AppVersion(parsing: "0.0.2")))
        store.releaseUpdate.arrived(ReleaseArrival(from: old, to: new, failure: nil, refusal: nil))
        await store.connect()
        #expect(store.isLocked)
        _ = await store.enterLockPINText("123456")
        #expect(!store.isLocked)
        #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "MSFT" && store.navigation.tradeSubView == .optionChain)
        await store.shutdown()
    }
}
