// Texts in Simplified Chinese are written as \u{...} escapes per Rule 9.
import Foundation
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

private final class A236LogSpy: LogSink, Sendable {
    private let entries = Mutex<[LogEntry]>([])
    var recorded: [LogEntry] { entries.withLock { $0 } }
    func take(_ entry: LogEntry) { entries.withLock { $0.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int { 1 }
}

private final class A236Installer: ReleaseInstalling, Sendable {
    struct Script: Sendable {
        var can = true
        var prepare: (@Sendable (@Sendable (Int) -> Void) async throws -> Void)?
        var handOver: ReleaseInstallError?
        var calls: [String] = []
    }

    let script: Mutex<Script>
    private let log: KeelLog

    init(log: KeelLog = .silent, _ change: (inout Script) -> Void = { _ in }) {
        var s = Script()
        change(&s)
        self.script = Mutex(s)
        self.log = log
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
        log.write(.do, "update-handed-over", ["version": release.version.displayString])
    }

    func closingInOrder() { note("closing") }
    func stayOpen() { note("stay open") }
    func discard() { note("discard") }
}

private final class A236Answers: ReleaseTransportProtocol, Sendable {
    let hasAddress = true
    private let answers: Mutex<[Result<ReleaseHTTPResponse, any Error & Sendable>]>

    init(_ responses: [ReleaseHTTPResponse]) {
        self.answers = Mutex(responses.map { .success($0) })
    }

    init(results: [Result<ReleaseHTTPResponse, any Error & Sendable>]) {
        self.answers = Mutex(results)
    }

    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse {
        try answers.withLock { queue in
            guard !queue.isEmpty else { throw ReleaseTransportError.networkError("no answer left") }
            return try queue.removeFirst().get()
        }
    }
}

@MainActor
private final class A236Quits { var count = 0 }

@Suite("A236: Download on Update, Restart Only When Asked")
@MainActor
struct UpdateReadyA236Tests {
    nonisolated private static func answer(_ version: String, hasPackage: Bool = true) throws -> ReleaseHTTPResponse {
        let assets: [[String: Any]] = hasPackage ? [[
            "name": "Keel-\(version).zip",
            "size": 18_400_000,
            "digest": "sha256:" + String(repeating: "a", count: 64),
            "browser_download_url": "https://github.com/0xnoahzhu/keel/releases/download/v\(version)/Keel-\(version).zip"
        ]] : []
        let release: [String: Any] = [
            "tag_name": "v\(version)",
            "html_url": "https://github.com/0xnoahzhu/keel/releases/tag/v\(version)",
            "body": "## English\n- Ready note\n\n## \u{4E2D}\u{6587}\n- \u{51C6}\u{5907}\u{5C31}\u{7EEA}", // Ready note
            "assets": assets
        ]
        return ReleaseHTTPResponse(
            statusCode: 200,
            headers: ["etag": "\"\(version)\""],
            body: try JSONSerialization.data(withJSONObject: release)
        )
    }

    private static func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1_000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private func page(_ store: KeelStore, _ language: SupportedLanguage = .english) -> AboutPagePresentation {
        store.releaseUpdate.presentation(localizer: Localizer(language: language), unsentOrderDraftCount: store.unsentOrderDraftCount)
    }

    private func makeStore(
        installer: A236Installer,
        responses: [Result<ReleaseHTTPResponse, any Error & Sendable>],
        root: URL? = nil,
        clock: TestClock = TestClock(),
        log: KeelLog = .silent,
        currentVersion: String = "0.0.1"
    ) async throws -> (KeelStore, URL, A236Quits) {
        let folder = try root ?? DiskStore.makeTemporaryRootDirectory(prefix: "keel-a236")
        let disk = try DiskStore(rootDirectory: folder, clock: clock, log: log)
        let broker = SimulatedBroker(clock: clock)
        let store = try KeelStore(
            broker: broker,
            simulationControl: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent(),
            firstStart: DemoContent.sampleDay,
            releaseTransport: A236Answers(results: responses),
            releaseInstaller: installer,
            currentAppVersion: currentVersion
        )
        try await store.start()
        let quits = A236Quits()
        store.releaseUpdate.quitKeel = { quits.count += 1 }
        return (store, folder, quits)
    }

    @Test("Update downloads and proves into ready without closing, logs update-ready before update-handed-over, and Restart to Update hands over and closes once")
    func updateReachesReadyThenRestartHandsOverOnce() async throws {
        let spy = A236LogSpy()
        let log = KeelLog(sink: spy)
        let installer = A236Installer(log: log)
        let (store, root, quits) = try await makeStore(
            installer: installer,
            responses: [.success(try Self.answer("0.0.2"))],
            log: log
        )
        defer { try? FileManager.default.removeItem(at: root) }

        store.openSettings(pane: .about)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(await Self.until { store.releaseUpdate.willCloseOnUpdate })
        // Check never downloads.
        #expect(installer.calls.isEmpty)
        let noticesBefore = store.toldNotices.count

        // Press Update -> downloads and proves -> enters ready, does NOT close or hand over.
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until {
            if case .ready = store.releaseUpdate.state { return true }
            return false
        })
        #expect(quits.count == 0)
        #expect(installer.calls == ["prepare 0.0.2"])
        #expect(store.releaseUpdate.cache.placeToReturnTo == nil)
        // No new bell message when reaching ready.
        #expect(store.toldNotices.count == noticesBefore)

        // Presentation in both languages + statusRoom & buttonRoom include the new strings.
        let en = page(store, .english)
        #expect(en.statusText == "0.0.2 is ready")
        #expect(en.buttonTitle == "Restart to Update")
        #expect(en.isButtonPrimary && en.isButtonEnabled && en.primaryAction == .restart)
        #expect(en.statusRoom.contains("0.0.2 is ready"))
        #expect(en.buttonRoom.contains("Restart to Update"))

        let zh = page(store, .simplifiedChinese)
        #expect(zh.statusText == "0.0.2 \u{5DF2}\u{4E0B}\u{8F7D}\u{5B8C}\u{6210}") // 0.0.2 is ready
        #expect(zh.buttonTitle == "\u{91CD}\u{65B0}\u{542F}\u{52A8}\u{4EE5}\u{66F4}\u{65B0}") // Restart to Update
        #expect(zh.isButtonPrimary && zh.isButtonEnabled && zh.primaryAction == .restart)
        #expect(zh.statusRoom.contains("0.0.2 \u{5DF2}\u{4E0B}\u{8F7D}\u{5B8C}\u{6210}"))
        #expect(zh.buttonRoom.contains("\u{91CD}\u{65B0}\u{542F}\u{52A8}\u{4EE5}\u{66F4}\u{65B0}"))

        // Log has update-ready and NOT update-handed-over yet.
        let readyIdx = try #require(spy.recorded.firstIndex { $0.kind == .do && $0.event == "update-ready" && $0.fields["version"]?.text == "0.0.2" })
        #expect(!spy.recorded.contains { $0.event == "update-handed-over" })

        // Now press Restart to Update (even twice rapidly) -> hands over and quits ONCE, saves placeToReturnTo, logs update-handed-over after update-ready.
        await store.selectSymbol("MSFT", page: .trade, tradeSubView: .optionChain)
        store.releaseUpdate.pressPrimaryAction()
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { quits.count == 1 })
        #expect(installer.calls == ["prepare 0.0.2", "hand over 0.0.2"])
        #expect(page(store).statusText == "Opening again\u{2026}" && !page(store).isButtonEnabled)
        #expect(store.releaseUpdate.cache.placeToReturnTo == .init(page: WorkspacePageId.trade.rawValue, symbol: "MSFT", tradeSubView: TradeSubView.optionChain.rawValue))
        let handedOverIdx = try #require(spy.recorded.firstIndex { $0.kind == .do && $0.event == "update-handed-over" && $0.fields["version"]?.text == "0.0.2" })
        #expect(readyIdx < handedOverIdx)

        await store.shutdown()
    }

    @Test("Ready never restarts by itself across time, sleep, closing Settings, or same-version check; a newer version replaces ready and discards the older copy")
    func readyStaysUntilNewerVersion() async throws {
        let clock = TestClock()
        let installer = A236Installer()
        let (store, root, quits) = try await makeStore(
            installer: installer,
            responses: [
                .success(try Self.answer("0.0.2")), // initial check
                .success(ReleaseHTTPResponse(statusCode: 304)), // 4h auto check: same version via 304
                .success(try Self.answer("0.0.2")), // after wake: same version via 200
                .failure(ReleaseTransportError.networkError("offline")), // transient error keeps ready
                .success(try Self.answer("0.0.2")), // manual check: same version keeps ready
                .success(try Self.answer("0.0.3")) // later check: newer version replaces ready & discards 0.0.2
            ],
            clock: clock
        )
        defer { try? FileManager.default.removeItem(at: root) }

        store.openSettings(pane: .about)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(await Self.until { store.releaseUpdate.willCloseOnUpdate })
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })

        // 1. Closing Settings keeps ready and never restarts.
        store.closeAuxiliaryWindow("settings")
        #expect(page(store).statusText == "0.0.2 is ready" && quits.count == 0)

        // 2. Passing 4 hours (automatic 304) keeps ready and never restarts or discards.
        let beforeAuto = store.releaseUpdate.cache.lastCheckedAt
        clock.advance(seconds: 4 * 3_600)
        #expect(await Self.until { store.releaseUpdate.cache.lastCheckedAt != beforeAuto && !store.releaseUpdate.isCheckInFlight })
        #expect(page(store).statusText == "0.0.2 is ready" && quits.count == 0)
        #expect(installer.calls == ["prepare 0.0.2"])

        // 3. Sleep & wake (> 4h later, 200 same version) keeps ready and never restarts or discards.
        await store.macWillSleep()
        clock.setWallClock(to: clock.now.addingTimeInterval(5 * 3_600), passed: .zero)
        store.macDidWake()
        let beforeWake = store.releaseUpdate.cache.lastCheckedAt
        clock.advance(seconds: 30)
        #expect(await Self.until { store.releaseUpdate.cache.lastCheckedAt != beforeWake && !store.releaseUpdate.isCheckInFlight })
        #expect(page(store).statusText == "0.0.2 is ready" && quits.count == 0)
        #expect(installer.calls == ["prepare 0.0.2"])

        // 4. Network error on check keeps ready.
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(page(store).statusText == "0.0.2 is ready" && quits.count == 0)

        // 5. Manual check finding same version keeps ready without new bell notice.
        let noticesBeforeSame = store.toldNotices.count
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(page(store).statusText == "0.0.2 is ready" && quits.count == 0)
        #expect(store.toldNotices.count == noticesBeforeSame)
        #expect(installer.calls == ["prepare 0.0.2"])

        // 6. Later check finding a newer version (0.0.3) discards the downloaded 0.0.2 and shows 0.0.3 as available.
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(page(store).statusText == "0.0.3 is available, 18.4 MB")
        #expect(page(store).buttonTitle == "Update" && page(store).primaryAction == .install)
        #expect(installer.calls == ["prepare 0.0.2", "discard"])
        #expect(quits.count == 0)

        await store.shutdown()
    }

    @Test("Quitting normally while ready hands over nothing, discards the downloaded copy, and next start shows the version as available again")
    func ordinaryQuitWhileReadyDiscardsAndNextStartShowsAvailable() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a236-quit")
        defer { try? FileManager.default.removeItem(at: root) }

        let installer = A236Installer()
        let (store1, _, quits1) = try await makeStore(
            installer: installer,
            responses: [.success(try Self.answer("0.0.2"))],
            root: root
        )
        store1.openSettings(pane: .about)
        await store1.releaseUpdate.checkNow(isManual: true)
        #expect(await Self.until { store1.releaseUpdate.willCloseOnUpdate })
        store1.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { page(store1).statusText == "0.0.2 is ready" })

        // Ordinary quit (as AppDelegate.performGracefulQuit does: shutdown then keelIsClosing).
        await store1.shutdown()
        store1.releaseUpdate.keelIsClosing()
        #expect(quits1.count == 0)
        #expect(installer.calls == ["prepare 0.0.2", "discard", "closing"])
        #expect(!installer.calls.contains { $0.hasPrefix("hand over") })
        #expect(store1.releaseUpdate.cache.placeToReturnTo == nil)

        // Next start (still version 0.0.1): 0.0.2 is simply available again (not ready), default launch page kept.
        let installer2 = A236Installer()
        let (store2, _, _) = try await makeStore(
            installer: installer2,
            responses: [],
            root: root,
            currentVersion: "0.0.1"
        )
        #expect(store2.navigation.page == .portfolio)
        #expect(page(store2).statusText == "0.0.2 is available, 18.4 MB")
        #expect(page(store2).buttonTitle == "Update" && page(store2).isButtonPrimary && page(store2).isButtonEnabled)
        #expect(installer2.calls.isEmpty)
        await store2.shutdown()
    }

    @Test("Lost-orders warning shows only in ready and downloading when Keel will close, never in plain available or browser-only mode")
    func lostOrdersWarningOnlyWhereButtonClosesKeel() throws {
        let v001 = AppVersion.initial
        let now = TestClock.canonicalNow
        let url = try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2"))
        let release = ReleaseInfo(
            version: try #require(AppVersion(parsing: "0.0.2")),
            tag: "v0.0.2",
            sizeBytes: 18_400_000,
            pageURL: url,
            notes: .empty,
            package: ReleasePackage(name: "Keel-0.0.2.zip", url: url, size: 18_400_000, sha256: String(repeating: "a", count: 64))
        )
        let en = Localizer(language: .english)
        let zh = Localizer(language: .simplifiedChinese)

        let noWarningStates: [ReleaseUpdateState] = [
            .idle(lastCheckedAt: nil), .checking, .upToDate(checkedAt: now), .available(release),
            .offline, .reopening(release), .refused(release, .notVerified)
        ]
        for state in noWarningStates {
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: en, now: now, unsentOrderDraftCount: 2, willCloseOnUpdate: true).lostOrdersWarning == nil, "\(state)")
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: zh, now: now, unsentOrderDraftCount: 2, willCloseOnUpdate: true).lostOrdersWarning == nil, "\(state)")
        }

        for state in [ReleaseUpdateState.downloading(release, percent: 40), .ready(release)] {
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: en, now: now, unsentOrderDraftCount: 1, willCloseOnUpdate: true).lostOrdersWarning == "The order you were writing will be lost", "\(state)")
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: en, now: now, unsentOrderDraftCount: 2, willCloseOnUpdate: true).lostOrdersWarning == "The 2 orders you were writing will be lost", "\(state)")
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: zh, now: now, unsentOrderDraftCount: 1, willCloseOnUpdate: true).lostOrdersWarning == "\u{6B63}\u{5728}\u{586B}\u{5199}\u{7684}\u{8BA2}\u{5355}\u{5C06}\u{4F1A}\u{4E22}\u{5931}", "\(state)")
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: zh, now: now, unsentOrderDraftCount: 2, willCloseOnUpdate: true).lostOrdersWarning == "\u{6B63}\u{5728}\u{586B}\u{5199}\u{7684} 2 \u{7B14}\u{8BA2}\u{5355}\u{5C06}\u{4F1A}\u{4E22}\u{5931}", "\(state)")
            // Browser-only (willCloseOnUpdate == false) never warns.
            #expect(AboutPagePresentation.build(currentVersion: v001, state: state, localizer: en, now: now, unsentOrderDraftCount: 2, willCloseOnUpdate: false).lostOrdersWarning == nil, "\(state)")
        }
    }

    @Test("HandOver refusal after Restart to Update leaves Keel open; Try Again re-checks and downloads back to ready without auto-restarting")
    func handOverRefusalThenTryAgainReturnsToReady() async throws {
        let installer = A236Installer { $0.handOver = .refused(.notAllowed, why: "helper refused") }
        let (store, root, quits) = try await makeStore(
            installer: installer,
            responses: [.success(try Self.answer("0.0.2")), .success(try Self.answer("0.0.2"))]
        )
        defer { try? FileManager.default.removeItem(at: root) }

        store.openSettings(pane: .about)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(await Self.until { store.releaseUpdate.willCloseOnUpdate })

        // 1. Update -> ready (proves cleanly; refusal happens only on Restart to Update).
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
        #expect(quits.count == 0)

        // 2. Restart to Update -> handOver refused -> Keel stays open, shows refusal + Try Again.
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { page(store).statusText == "No permission to replace Keel" })
        #expect(page(store).buttonTitle == "Try Again" && page(store).isButtonEnabled && quits.count == 0)

        // 3. Fix handOver and press Try Again -> re-checks, downloads to ready (does NOT auto-quit).
        installer.script.withLock { $0.handOver = nil }
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { page(store).statusText == "0.0.2 is ready" })
        #expect(quits.count == 0)
        #expect(installer.calls == ["prepare 0.0.2", "hand over 0.0.2", "prepare 0.0.2"])

        // 4. Confirm Restart to Update -> hands over and quits once.
        store.releaseUpdate.pressPrimaryAction()
        #expect(await Self.until { quits.count == 1 })
        #expect(installer.calls == ["prepare 0.0.2", "hand over 0.0.2", "prepare 0.0.2", "hand over 0.0.2"])
        await store.shutdown()
    }
}
