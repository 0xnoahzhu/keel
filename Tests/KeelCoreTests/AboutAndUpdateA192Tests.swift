// Texts in Simplified Chinese are written as \u{...} escapes per Rule 9.
import Foundation
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

private final class ScriptedReleaseTransport: ReleaseTransportProtocol, Sendable {
    struct Call: Sendable {
        let etag: String?
    }

    private struct State: Sendable {
        var calls: [Call] = []
        var handlers: [@Sendable (String?) async throws -> ReleaseHTTPResponse] = []
    }

    let hasAddress: Bool
    private let state = Mutex(State())

    init(hasAddress: Bool = true, handlers: [@Sendable (String?) async throws -> ReleaseHTTPResponse] = []) {
        self.hasAddress = hasAddress
        self.state.withLock { $0.handlers = handlers }
    }

    var calls: [Call] { state.withLock { $0.calls } }

    func enqueue(_ handler: @escaping @Sendable (String?) async throws -> ReleaseHTTPResponse) {
        state.withLock { $0.handlers.append(handler) }
    }

    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse {
        let handler: (@Sendable (String?) async throws -> ReleaseHTTPResponse)? = state.withLock { s in
            s.calls.append(Call(etag: etag))
            return s.handlers.isEmpty ? nil : s.handlers.removeFirst()
        }
        guard hasAddress else { throw ReleaseTransportError.noAddress }
        guard let handler else { throw ReleaseTransportError.networkError("no scripted answer") }
        return try await handler(etag)
    }
}

private final class LogSpy: LogSink, Sendable {
    private let entries = Mutex<[LogEntry]>([])
    var recorded: [LogEntry] { entries.withLock { $0 } }
    func take(_ entry: LogEntry) { entries.withLock { $0.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int { 1 }
}

@Suite("A192: About page states, scheduler clock, HTTP/304/rate-limit, bell notice, menus and search")
@MainActor
struct AboutAndUpdateA192Tests {
    private static func sampleRelease(
        version: String = "0.0.2",
        sizeBytes: Int64? = 18_400_000,
        notes: ReleaseNotes = ReleaseNotes(
            english: [
                "Search finds pages and settings too",
                "Choose the time zone and the 12 or 24-hour clock",
                "30 styles of result cards"
            ],
            chinese: [
                "\u{641C}\u{7D22}\u{652F}\u{6301}\u{67E5}\u{627E}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}", // Search finds pages and settings
                "\u{53EF}\u{9009}\u{62E9}\u{65F6}\u{533A}\u{4EE5}\u{53CA} 12 \u{6216} 24 \u{5C0F}\u{65F6}\u{5236}", // Choose timezone and 12/24h clock
                "30 \u{79CD}\u{6210}\u{7EE9}\u{5361}\u{6837}\u{5F0F}" // 30 styles of result cards
            ]
        )
    ) throws -> ReleaseInfo {
        ReleaseInfo(
            version: try #require(AppVersion(parsing: version)),
            tag: "v\(version)",
            sizeBytes: sizeBytes,
            pageURL: try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v\(version)")),
            notes: notes
        )
    }

    private nonisolated static func releaseJSON(
        tag: String = "v0.0.2",
        size: Int64 = 18_400_000,
        body: String = "## English\n- Search finds pages and settings too\n- Choose the time zone and the 12 or 24-hour clock\n\n## \u{4E2D}\u{6587}\n- \u{641C}\u{7D22}\u{652F}\u{6301}\u{67E5}\u{627E}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}\n- \u{53EF}\u{9009}\u{62E9}\u{65F6}\u{533A}\u{4EE5}\u{53CA} 12 \u{6216} 24 \u{5C0F}\u{65F6}\u{5236}",
        draft: Bool = false,
        prerelease: Bool = false
    ) throws -> Data {
        let obj: [String: Any] = [
            "tag_name": tag,
            "draft": draft,
            "prerelease": prerelease,
            "html_url": "https://github.com/0xnoahzhu/keel/releases/tag/\(tag)",
            "body": body,
            "assets": [["name": "Keel-\(tag).dmg", "size": size]]
        ]
        return try JSONSerialization.data(withJSONObject: obj)
    }

    // MARK: - 1. Every state in English and Simplified Chinese

    @Test("Every About page state matches the prototype wording in English and Simplified Chinese")
    func everyStateBothLanguages() throws {
        let v001 = AppVersion.initial
        let release = try Self.sampleRelease()
        let checkedDate = TestClock.canonicalNow.addingTimeInterval(-32 * 60) // 1:20 PM ET
        let nowDate = TestClock.canonicalNow // 1:52 PM ET

        let en = Localizer(language: .english)
        let zh = Localizer(language: .simplifiedChinese)

        #expect(ReleaseCheckTimeFormat.timeText(for: checkedDate, now: nowDate, localizer: en) == "1:20 PM")
        #expect(ReleaseCheckTimeFormat.timeText(for: nowDate, now: nowDate, localizer: zh) == "1:52 PM")

        // Idle (never checked)
        let idleNeverEn = AboutPagePresentation.build(currentVersion: v001, state: .idle(lastCheckedAt: nil), localizer: en, now: nowDate)
        #expect(idleNeverEn.versionText == "Version 0.0.1")
        #expect(idleNeverEn.statusText == nil)
        #expect(idleNeverEn.buttonTitle == "Check for Updates")
        #expect(!idleNeverEn.isButtonPrimary && idleNeverEn.isButtonEnabled)
        #expect(idleNeverEn.releaseNotes.isEmpty && idleNeverEn.releaseNotesTitle == nil)
        #expect(idleNeverEn.allVersionsTitle == "All Versions on GitHub")
        #expect(idleNeverEn.copyrightText == "\u{00A9} 2026 Keel")
        // The year is the one of today (owner, 2027-01-01: it still said 2026).
        for localizer in [en, zh] {
            let nextYear = AboutPagePresentation.build(
                currentVersion: v001, state: .idle(lastCheckedAt: nil), localizer: localizer, now: nowDate.addingTimeInterval(40 * 86_400)
            )
            #expect(nextYear.copyrightText == "\u{00A9} 2027 Keel")
        }

        let idleNeverZh = AboutPagePresentation.build(currentVersion: v001, state: .idle(lastCheckedAt: nil), localizer: zh, now: nowDate)
        #expect(idleNeverZh.versionText == "\u{7248}\u{672C} 0.0.1") // Version 0.0.1
        #expect(idleNeverZh.buttonTitle == "\u{68C0}\u{67E5}\u{66F4}\u{65B0}") // Check for Updates

        // Idle (checked at 1:20 PM)
        let idleCheckedEn = AboutPagePresentation.build(currentVersion: v001, state: .idle(lastCheckedAt: checkedDate), localizer: en, now: nowDate)
        #expect(idleCheckedEn.statusText == "Checked at 1:20 PM")
        let idleCheckedZh = AboutPagePresentation.build(currentVersion: v001, state: .idle(lastCheckedAt: checkedDate), localizer: zh, now: nowDate)
        #expect(idleCheckedZh.statusText?.contains("1:20 PM") == true)
        #expect(idleCheckedZh.statusText != idleCheckedEn.statusText)

        // Checking
        let checkingEn = AboutPagePresentation.build(currentVersion: v001, state: .checking, localizer: en, now: nowDate)
        #expect(checkingEn.statusText == "Checking\u{2026}")
        #expect(checkingEn.buttonTitle == "Check for Updates")
        #expect(!checkingEn.isButtonEnabled && !checkingEn.isButtonPrimary)
        let checkingZh = AboutPagePresentation.build(currentVersion: v001, state: .checking, localizer: zh, now: nowDate)
        #expect(checkingZh.statusText == "\u{6B63}\u{5728}\u{68C0}\u{67E5}\u{2026}") // Checking...
        #expect(!checkingZh.isButtonEnabled)

        // Up to date
        let latestEn = AboutPagePresentation.build(currentVersion: v001, state: .upToDate(checkedAt: nowDate), localizer: en, now: nowDate)
        #expect(latestEn.statusText == "Up to date at 1:52 PM")
        #expect(latestEn.buttonTitle == "Check for Updates" && latestEn.isButtonEnabled)
        let latestZh = AboutPagePresentation.build(currentVersion: v001, state: .upToDate(checkedAt: nowDate), localizer: zh, now: nowDate)
        #expect(latestZh.statusText?.contains("1:52 PM") == true && latestZh.statusText != latestEn.statusText)

        // Available (with size and notes)
        let availEn = AboutPagePresentation.build(currentVersion: v001, state: .available(release), localizer: en, now: nowDate)
        #expect(availEn.statusText == "0.0.2 is available, 18.4 MB")
        #expect(availEn.buttonTitle == "Update" && availEn.isButtonPrimary && availEn.isButtonEnabled)
        #expect(availEn.releaseNotesTitle == "New in 0.0.2")
        #expect(availEn.releaseNotes == release.notes.english)
        #expect(availEn.lostOrdersWarning == nil)

        let availZh = AboutPagePresentation.build(currentVersion: v001, state: .available(release), localizer: zh, now: nowDate)
        #expect(availZh.statusText == "0.0.2 \u{53EF}\u{7528}\u{FF0C}18.4 MB") // 0.0.2 is available, 18.4 MB
        #expect(availZh.buttonTitle == "\u{66F4}\u{65B0}" && availZh.isButtonPrimary && availZh.isButtonEnabled) // Update
        #expect(availZh.releaseNotesTitle == "0.0.2 \u{65B0}\u{589E}\u{5185}\u{5BB9}") // New in 0.0.2
        #expect(availZh.releaseNotes == release.notes.chinese)

        // System language follows system preferredLanguages
        let sysZh = Localizer(choice: .system, preferredSystemLanguages: ["zh-Hans-CN"])
        let sysEn = Localizer(choice: .system, preferredSystemLanguages: ["en-US"])
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .available(release), localizer: sysZh, now: nowDate).releaseNotes == release.notes.chinese)
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .available(release), localizer: sysEn, now: nowDate).releaseNotes == release.notes.english)

        // Available with neither language's notes: list omitted, update still works
        let noNotes = try Self.sampleRelease(sizeBytes: nil, notes: .empty)
        let noNotesEn = AboutPagePresentation.build(currentVersion: v001, state: .available(noNotes), localizer: en, now: nowDate)
        #expect(noNotesEn.statusText == "0.0.2 is available")
        #expect(noNotesEn.releaseNotesTitle == nil && noNotesEn.releaseNotes.isEmpty)
        #expect(noNotesEn.isButtonPrimary && noNotesEn.isButtonEnabled)

        // Offline
        let offEn = AboutPagePresentation.build(currentVersion: v001, state: .offline, localizer: en, now: nowDate)
        #expect(offEn.statusText == "No connection to GitHub")
        #expect(offEn.buttonTitle == "Try Again" && !offEn.isButtonPrimary && offEn.isButtonEnabled)
        let offZh = AboutPagePresentation.build(currentVersion: v001, state: .offline, localizer: zh, now: nowDate)
        #expect(offZh.statusText == "\u{65E0}\u{6CD5}\u{8FDE}\u{63A5}\u{5230} GitHub") // No connection to GitHub
        #expect(offZh.buttonTitle == "\u{91CD}\u{8BD5}") // Try Again

        // Downloading (exists in view model, Update button grey/disabled)
        let dlEn = AboutPagePresentation.build(currentVersion: v001, state: .downloading(release, percent: 55), localizer: en, now: nowDate)
        #expect(dlEn.statusText == "Downloading 55%")
        #expect(dlEn.buttonTitle == "Update" && !dlEn.isButtonPrimary && !dlEn.isButtonEnabled)
        #expect(dlEn.releaseNotesTitle == "New in 0.0.2")
        let dlZh = AboutPagePresentation.build(currentVersion: v001, state: .downloading(release, percent: 55), localizer: zh, now: nowDate)
        #expect(dlZh.statusText == "\u{6B63}\u{5728}\u{4E0B}\u{8F7D} 55%") // Downloading 55%
        #expect(!dlZh.isButtonPrimary && !dlZh.isButtonEnabled)

        // Ready (A236: downloaded and proved, waiting for Restart to Update confirmation)
        let readyEn = AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: en, now: nowDate, willCloseOnUpdate: true)
        #expect(readyEn.statusText == "0.0.2 is ready")
        #expect(readyEn.buttonTitle == "Restart to Update" && readyEn.isButtonPrimary && readyEn.isButtonEnabled)
        #expect(readyEn.primaryAction == .restart && readyEn.releaseNotesTitle == "New in 0.0.2")
        let readyZh = AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: zh, now: nowDate, willCloseOnUpdate: true)
        #expect(readyZh.statusText == "0.0.2 \u{5DF2}\u{4E0B}\u{8F7D}\u{5B8C}\u{6210}") // 0.0.2 is ready
        #expect(readyZh.buttonTitle == "\u{91CD}\u{65B0}\u{542F}\u{52A8}\u{4EE5}\u{66F4}\u{65B0}" && readyZh.isButtonPrimary && readyZh.isButtonEnabled) // Restart to Update

        // Opening again (Restart to Update button grey/disabled)
        let openEn = AboutPagePresentation.build(currentVersion: v001, state: .reopening(release), localizer: en, now: nowDate)
        #expect(openEn.statusText == "Opening again\u{2026}")
        #expect(openEn.buttonTitle == "Restart to Update" && !openEn.isButtonPrimary && !openEn.isButtonEnabled)
        let openZh = AboutPagePresentation.build(currentVersion: v001, state: .reopening(release), localizer: zh, now: nowDate)
        #expect(openZh.statusText == "\u{6B63}\u{5728}\u{91CD}\u{65B0}\u{6253}\u{5F00}\u{2026}") // Opening again...

        // Unsent-order warning (A236): hidden in plain available (Update only downloads) and when willCloseOnUpdate == false; shown in ready & downloading
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .available(release), localizer: en, now: nowDate, unsentOrderDraftCount: 2, willCloseOnUpdate: false).lostOrdersWarning == nil)
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .available(release), localizer: en, now: nowDate, unsentOrderDraftCount: 2, willCloseOnUpdate: true).lostOrdersWarning == nil)
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: en, now: nowDate, unsentOrderDraftCount: 2, willCloseOnUpdate: false).lostOrdersWarning == nil)
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: en, now: nowDate, unsentOrderDraftCount: 0, willCloseOnUpdate: true).lostOrdersWarning == nil)
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: en, now: nowDate, unsentOrderDraftCount: 1, willCloseOnUpdate: true).lostOrdersWarning == "The order you were writing will be lost")
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: en, now: nowDate, unsentOrderDraftCount: 3, willCloseOnUpdate: true).lostOrdersWarning == "The 3 orders you were writing will be lost")
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: zh, now: nowDate, unsentOrderDraftCount: 1, willCloseOnUpdate: true).lostOrdersWarning == "\u{6B63}\u{5728}\u{586B}\u{5199}\u{7684}\u{8BA2}\u{5355}\u{5C06}\u{4F1A}\u{4E22}\u{5931}")
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .ready(release), localizer: zh, now: nowDate, unsentOrderDraftCount: 2, willCloseOnUpdate: true).lostOrdersWarning == "\u{6B63}\u{5728}\u{586B}\u{5199}\u{7684} 2 \u{7B14}\u{8BA2}\u{5355}\u{5C06}\u{4F1A}\u{4E22}\u{5931}")
        #expect(AboutPagePresentation.build(currentVersion: v001, state: .downloading(release, percent: 55), localizer: en, now: nowDate, unsentOrderDraftCount: 1, willCloseOnUpdate: true).lostOrdersWarning == "The order you were writing will be lost")
    }

    // MARK: - 2. Clock schedule: 30 s, 4 h, sleep/wake, manual reset, single-flight

    @Test("Clock checks at 30 s, every 4 h, immediately after sleep >= 4 h, resets 4 h on manual check, and runs one check at a time")
    func clockScheduleSleepManualAndSingleFlight() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            { _ in ReleaseHTTPResponse(statusCode: 404) }
        ])
        let (store, root) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, releaseTransport: transport
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        // 1. Not before 30 s
        clock.advance(seconds: 29)
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.isEmpty)

        // 2. Fires at 30 s (automatic 404 stays silent in .idle, not .upToDate)
        clock.advance(seconds: 1)
        for _ in 0..<100 where transport.calls.count < 1 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 1)
        if case .idle(let checkedAt) = store.releaseUpdate.state {
            #expect(checkedAt != nil)
        } else {
            Issue.record("Automatic 404 should stay silent in .idle, got \(store.releaseUpdate.state)")
        }

        // 3. Does not fire at 3 h 59 m, fires at 4 h
        clock.advance(seconds: 4 * 3_600 - 1)
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 1)
        clock.advance(seconds: 1)
        for _ in 0..<100 where transport.calls.count < 2 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 2)

        // 4. Manual check at +1 h restarts the 4 h timer anew (so +4 h from previous does NOT fire; +5 h does)
        clock.advance(seconds: 3_600)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(transport.calls.count == 3)
        if case .upToDate = store.releaseUpdate.state {
            // manual check shows "Up to date at ..."
        } else {
            Issue.record("Expected .upToDate after manual 404")
        }
        clock.advance(seconds: 3 * 3_600 + 3_599) // 3h59m59s after manual check
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 3)
        clock.advance(seconds: 1) // 4h after manual check
        for _ in 0..<100 where transport.calls.count < 4 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 4)

        // 5. Sleep < 4 h: wake does NOT check immediately
        await store.macWillSleep()
        clock.setWallClock(to: clock.now.addingTimeInterval(2 * 3_600), passed: .zero)
        store.macDidWake()
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 4)

        // 6. Sleep >= 4 h: wake waits 30 s before checking (Round 2 #6)!
        await store.macWillSleep()
        clock.setWallClock(to: clock.now.addingTimeInterval(2 * 3_600 + 60), passed: .zero)
        store.macDidWake()
        clock.advance(seconds: 29)
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 4)
        clock.advance(seconds: 1)
        for _ in 0..<100 where transport.calls.count < 5 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 5)

        // 7. Single-flight: overlapping manual + auto checks issue only ONE request
        actor Gate {
            var waiters: [CheckedContinuation<Void, Never>] = []
            func wait() async { await withCheckedContinuation { waiters.append($0) } }
            func release() { waiters.forEach { $0.resume() }; waiters.removeAll() }
        }
        let gate = Gate()
        transport.enqueue { _ in
            await gate.wait()
            return ReleaseHTTPResponse(statusCode: 404)
        }
        transport.enqueue { _ in ReleaseHTTPResponse(statusCode: 404) }

        let t1 = Task { @MainActor in await store.releaseUpdate.checkNow(isManual: false) }
        for _ in 0..<50 where transport.calls.count < 6 { try await Task.sleep(for: .milliseconds(5)) }
        let t2 = Task { @MainActor in await store.releaseUpdate.checkNow(isManual: true) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 6, "Only one request may be in flight at a time")
        #expect(store.releaseUpdate.state == .checking, "Manual promotion shows Checking...")
        await gate.release()
        await t1.value
        await t2.value
        #expect(transport.calls.count == 6)

        await store.shutdown()
    }

    // MARK: - 3. HTTP codes: 403/429 wait, 304 across restart in both languages, 500, broken JSON, invalid tags

    @Test("403 and 429 are waited out for as long as GitHub says; automatic errors stay silent")
    func rateLimit403And429Wait() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let resetAt = Int(clock.now.timeIntervalSince1970) + 5 * 3_600 // 5 hours (> normal 4h)
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 429, headers: ["Retry-After": "600"]) },
            { _ in ReleaseHTTPResponse(statusCode: 403, headers: ["X-RateLimit-Reset": "\(resetAt)"]) },
            { _ in ReleaseHTTPResponse(statusCode: 404) }
        ])
        let (store, root) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, releaseTransport: transport
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        // 429 with Retry-After: 600 on manual check -> offline, and refuses requests before 600 s
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(transport.calls.count == 1)
        #expect(store.releaseUpdate.state == .offline)

        clock.advance(seconds: 300)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(transport.calls.count == 1, "Must not send request before Retry-After elapses")

        // After 600 s -> automatic retry fires and hits 403 with X-RateLimit-Reset = +5h
        clock.advance(seconds: 300)
        for _ in 0..<100 where transport.calls.count < 2 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 2)

        // At +4 h (normal cadence), still rate-limited until +5 h -> zero requests
        clock.advance(seconds: 4 * 3_600)
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 2)

        // At +5 h -> check runs and succeeds
        clock.advance(seconds: 3_600)
        for _ in 0..<100 where transport.calls.count < 3 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 3)

        await store.shutdown()
    }

    @Test("304 Not Modified keeps version, size, page, and both languages of notes across a restart; broken file sends no ETag")
    func status304AcrossRestartBothLanguages() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-restart-304")
        defer { try? FileManager.default.removeItem(at: root) }

        // First run: 200 OK with ETag and bilingual release notes
        let clock1 = TestClock()
        let broker1 = SimulatedBroker(clock: clock1)
        let body = try Self.releaseJSON()
        let transport1 = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"v002-etag\""], body: body) }
        ])
        let (store1, _) = try await KeelStore.makeIsolated(
            broker: broker1, simulationControl: broker1, clock: clock1, rootDirectory: root, releaseTransport: transport1
        )
        try await store1.start()
        await store1.releaseUpdate.checkNow(isManual: false)
        #expect(transport1.calls.first?.etag == nil)
        #expect(store1.releaseUpdate.state.release?.version == AppVersion(parsing: "0.0.2"))
        await store1.shutdown()

        // Second run (restart on same folder): sends stored ETag, gets empty 304 -> still shows release in BOTH languages!
        let clock2 = TestClock(now: clock1.now.addingTimeInterval(3_600))
        let broker2 = SimulatedBroker(clock: clock2)
        let transport2 = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 304, headers: [:], body: Data()) }
        ])
        let (store2, _) = try await KeelStore.makeIsolated(
            broker: broker2, simulationControl: broker2, clock: clock2, rootDirectory: root, releaseTransport: transport2
        )
        try await store2.start()
        await store2.releaseUpdate.checkNow(isManual: true)
        #expect(transport2.calls.first?.etag == "\"v002-etag\"")

        let vm = SettingsViewModel(store: store2)
        let enView = vm.aboutPresentation
        #expect(enView.statusText == "0.0.2 is available, 18.4 MB")
        #expect(enView.releaseNotes == ["Search finds pages and settings too", "Choose the time zone and the 12 or 24-hour clock"])

        // Switch language to Simplified Chinese with page open: Chinese notes appear immediately without another request!
        try await store2.changeSetting(.language(.simplifiedChinese))
        let zhView = vm.aboutPresentation
        #expect(zhView.statusText == "0.0.2 \u{53EF}\u{7528}\u{FF0C}18.4 MB")
        #expect(zhView.releaseNotes == [
            "\u{641C}\u{7D22}\u{652F}\u{6301}\u{67E5}\u{627E}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}",
            "\u{53EF}\u{9009}\u{62E9}\u{65F6}\u{533A}\u{4EE5}\u{53CA} 12 \u{6216} 24 \u{5C0F}\u{65F6}\u{5236}"
        ])
        #expect(transport2.calls.count == 1)
        await store2.shutdown()

        // Third run with corrupted cache file: reads as never checked and sends NO ETag
        let disk = try DiskStore(rootDirectory: root, clock: clock2)
        try Data("not-json".utf8).write(to: disk.releaseCheckCacheFileURL)
        let transport3 = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 404) }
        ])
        let (store3, _) = try await KeelStore.makeIsolated(
            broker: SimulatedBroker(clock: clock2), clock: clock2, rootDirectory: root, releaseTransport: transport3
        )
        try await store3.start()
        #expect(store3.releaseUpdate.state == .idle(lastCheckedAt: nil))
        await store3.releaseUpdate.checkNow(isManual: true)
        #expect(transport3.calls.first?.etag == nil)
        await store3.shutdown()
    }

    @Test("500, broken JSON, drafts, prereleases, and non-3-number tags are handled cleanly and logged")
    func serverErrorsBrokenJSONAndIgnoredReleases() async throws {
        let clock = TestClock()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-errors")
        defer { try? FileManager.default.removeItem(at: root) }
        let spy = LogSpy()
        let log = KeelLog(sink: spy)
        let disk = try DiskStore(rootDirectory: root, clock: clock, log: log)
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 500) },
            { _ in ReleaseHTTPResponse(statusCode: 200, body: Data("{bad".utf8)) },
            { _ in ReleaseHTTPResponse(statusCode: 200, body: try Self.releaseJSON(tag: "1.0")) },
            { _ in ReleaseHTTPResponse(statusCode: 200, body: try Self.releaseJSON(tag: "garbage")) },
            { _ in ReleaseHTTPResponse(statusCode: 200, body: try Self.releaseJSON(tag: "v0.0.9", draft: true)) },
            { _ in ReleaseHTTPResponse(statusCode: 200, body: try Self.releaseJSON(tag: "v0.0.9", prerelease: true)) }
        ])
        let desk = ReleaseUpdateDesk(
            currentVersion: .initial,
            transport: transport,
            cacheStore: ReleaseCacheStore(diskStore: disk),
            clock: clock,
            log: log
        )

        // 500 -> manual shows offline, logged
        await desk.checkNow(isManual: true)
        #expect(desk.state == .offline)

        // Broken JSON -> manual shows offline, logged
        await desk.checkNow(isManual: true)
        #expect(desk.state == .offline)

        // Invalid tags ("1.0", "garbage"), draft, prerelease -> ignored (not shown as update) and logged
        for _ in 0..<4 {
            await desk.checkNow(isManual: true)
            #expect(desk.state.release == nil)
        }
        let events = spy.recorded.map(\.event)
        #expect(events.contains("release-http-error"))
        #expect(events.contains("release-invalid-json"))
        #expect(events.filter { $0 == "release-ignored" }.count == 4)
    }

    // MARK: - 4. Bell notice: once per version, across restart, never over order draft, never on lock screen

    @Test("Bell notice fires once per version, survives restart, waits behind order draft and lock screen, and opens About on click")
    func bellNoticeOncePerVersionAndDeferral() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-bell")
        defer { try? FileManager.default.removeItem(at: root) }
        let clock = TestClock()
        let v002Body = try Self.releaseJSON(tag: "v0.0.2")
        let v003Body = try Self.releaseJSON(tag: "v0.0.3")

        // 1. Lock screen defers the bell notice until unlocked
        let transport1 = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"e2\""], body: v002Body) },
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"e2\""], body: v002Body) }
        ])
        let (store1, _) = try await KeelStore.makeIsolated(
            broker: SimulatedBroker(clock: clock),
            clock: clock,
            rootDirectory: root,
            lockOnLaunch: true,
            releaseTransport: transport1
        )
        try await store1.start()
        #expect(store1.isLocked)

        await store1.releaseUpdate.checkNow(isManual: false)
        #expect(store1.notice == nil)
        #expect(!store1.notificationEntries.contains { $0.id == "update-0.0.2" })

        // Unlock -> bell notice appears and stays in list!
        _ = await store1.enterLockPINText("123456")
        for _ in 0..<50 where !store1.notificationEntries.contains(where: { $0.id == "update-0.0.2" }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store1.notice?.title == "Keel 0.0.2 is available")
        #expect(store1.notificationEntries.contains { $0.id == "update-0.0.2" && $0.item.isUnread })

        // Clicking the capsule opens Settings › About and marks the entry read while keeping it in the list
        let capsule = try #require(store1.notice)
        _ = await store1.open(capsule)
        #expect(store1.auxiliaryWindow("settings")?.settingsPane == .about)
        #expect(store1.notificationEntries.contains { $0.id == "update-0.0.2" && !$0.item.isUnread })

        // Checking again for the same 0.0.2 does NOT re-notify
        let toldBefore = store1.toldNotices.count
        await store1.releaseUpdate.checkNow(isManual: false)
        #expect(store1.toldNotices.count == toldBefore)
        await store1.shutdown()

        // 2. Restart on same folder: 0.0.2 is NOT re-announced; 0.0.3 waits while an order is being written!
        let transport2 = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"e2\""], body: v002Body) },
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"e3\""], body: v003Body) }
        ])
        let (store2, _) = try await KeelStore.makeIsolated(
            broker: SimulatedBroker(clock: clock),
            clock: clock,
            rootDirectory: root,
            releaseTransport: transport2
        )
        try await store2.start()

        await store2.releaseUpdate.checkNow(isManual: false)
        #expect(store2.notice?.title != "Keel 0.0.2 is available", "Must not re-notify 0.0.2 after restart")

        // Open an order ticket (writing an order) -> 0.0.3 must NOT notify over the order!
        _ = store2.openOrderTicket(symbol: "NVDA", side: .buy)
        #expect(store2.isWritingOrderForUpdateNotice)
        await store2.releaseUpdate.checkNow(isManual: false)
        #expect(store2.notice == nil)
        #expect(!store2.notificationEntries.contains { $0.id == "update-0.0.3" })

        // Close order window -> deferred 0.0.3 notice arrives immediately!
        store2.closeOrderWindowParkingDraft()
        for _ in 0..<50 where !store2.notificationEntries.contains(where: { $0.id == "update-0.0.3" }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store2.notice?.title == "Keel 0.0.3 is available")
        #expect(store2.notificationEntries.contains { $0.id == "update-0.0.3" })

        // Bell entry translates to Chinese when language switches and opens About when clicked
        try await store2.changeSetting(.language(.simplifiedChinese))
        let notifVM = NotificationsViewModel(store: store2)
        let row = try #require(notifVM.popoverGroups.flatMap(\.rows).first { $0.id == "update-0.0.3" })
        #expect(row.title == "Keel 0.0.3 \u{53EF}\u{7528}") // Keel 0.0.3 is available
        let dest = await notifVM.openFromPopover("update-0.0.3")
        #expect(dest == .about)
        #expect(store2.auxiliaryWindow("settings")?.settingsPane == .about)

        await store2.shutdown()
    }

    // MARK: - 5. Menus, Search, and single link opener

    @Test("Keel menu has About Keel and Check for Updates below it, Search finds About, and links open through URLOpener")
    func menusSearchAndLinkOpener() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let opener = SilentURLOpener()
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 200, body: try Self.releaseJSON(tag: "v0.0.2")) }
        ])
        let (store, root) = try await KeelStore.makeIsolated(
            broker: broker,
            simulationControl: broker,
            clock: clock,
            effects: .silent(urlOpener: opener),
            releaseTransport: transport
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        // Keel menu order: About Keel, then Check for Updates... immediately below it
        let keelEntries = try #require(store.menus().first { $0.id == .keel }?.entries)
        let commandIds = keelEntries.compactMap { entry -> CommandId? in
            if case .item(let cmd) = entry { return cmd.id }
            return nil
        }
        let aboutIdx = try #require(commandIds.firstIndex(of: .about))
        #expect(commandIds[aboutIdx + 1] == .checkForUpdates)

        // Search finds Settings > About in English and Chinese
        var palette = try #require(store.commandPalette())
        for query in ["about", "version", "update", "github", "\u{5173}\u{4E8E}", "\u{66F4}\u{65B0}"] {
            palette.type(query)
            #expect(palette.rows.contains { $0.place == .settingsPane(.about) }, "Search '\(query)' must find Settings > About")
        }

        // Keel > Check for Updates... opens About and triggers check
        #expect(await store.dispatchCommand(.checkForUpdates))
        #expect(store.auxiliaryWindow("settings")?.settingsPane == .about)
        for _ in 0..<50 where store.releaseUpdate.state.release == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.releaseUpdate.state.release?.version == AppVersion(parsing: "0.0.2"))

        // Update button and All Versions both go through the single URLOpener
        let vm = SettingsViewModel(store: store)
        vm.pressAboutPrimaryAction()
        vm.openAllVersionsOnGitHub()
        #expect(opener.openedURLs.map(\.absoluteString) == [
            "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2",
            "https://github.com/0xnoahzhu/keel/releases"
        ])

        await store.shutdown()
    }

    // MARK: - Round 2 Repair 3: Concurrent loadCache Waits for First Read

    @Test("Round 2 #3: Second caller of loadCache / checkNow waits for first disk read, sends stored ETag, and is not overwritten")
    func concurrentLoadCacheWaitsForFirstRead() async throws {
        let clock = TestClock()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-loadcache-race")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: clock)

        let v002 = try Self.sampleRelease(version: "0.0.2")
        let initialCache = ReleaseCheckCache(
            etag: "\"disk-etag\"",
            lastCheckedAt: clock.now.addingTimeInterval(-3_600),
            availableRelease: v002,
            notifiedVersion: v002.version
        )
        await ReleaseCacheStore(diskStore: disk).save(initialCache)

        actor LoadGate {
            var entered = false
            var enterWaiters: [CheckedContinuation<Void, Never>] = []
            var releaseWaiters: [CheckedContinuation<Void, Never>] = []
            var released = false

            func enterAndWait() async {
                entered = true
                enterWaiters.forEach { $0.resume() }
                enterWaiters.removeAll()
                if !released {
                    await withCheckedContinuation { releaseWaiters.append($0) }
                }
            }

            func waitUntilEntered() async {
                if !entered {
                    await withCheckedContinuation { enterWaiters.append($0) }
                }
            }

            func release() {
                released = true
                releaseWaiters.forEach { $0.resume() }
                releaseWaiters.removeAll()
            }
        }

        let gate = LoadGate()
        let gatedStore = ReleaseCacheStore(diskStore: disk) {
            await gate.enterAndWait()
        }
        let v003Body = try Self.releaseJSON(tag: "v0.0.3")
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"v003-etag\""], body: v003Body) }
        ])
        let desk = ReleaseUpdateDesk(
            currentVersion: .initial,
            transport: transport,
            cacheStore: gatedStore,
            clock: clock
        )

        let loadTask = Task { @MainActor in await desk.loadCache() }
        await gate.waitUntilEntered()

        // While the first loadCache() is suspended reading disk, start a manual check!
        let checkTask = Task { @MainActor in await desk.checkNow(isManual: true) }
        try await Task.sleep(for: .milliseconds(25))
        #expect(transport.calls.isEmpty, "checkNow must wait for in-flight loadCache before sending a request")

        await gate.release()
        await loadTask.value
        await checkTask.value

        #expect(transport.calls.count == 1)
        #expect(transport.calls.first?.etag == "\"disk-etag\"", "Must send the ETag loaded from disk")
        #expect(desk.state.release?.version == AppVersion(parsing: "0.0.3"), "Disk read must not overwrite newer check result")
    }

    // MARK: - Round 2 Repair 4: Offline Restores on Close and Auto Checks While Manual Answer Stays Open

    @Test("Round 2 #4: Offline returns to cached version or last true check on close and auto checks, while manual answer stays while open")
    func offlineRestoresOnCloseAndAutoChecks() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let v002Body = try Self.releaseJSON(tag: "v0.0.2")
        let transport = ScriptedReleaseTransport(handlers: [
            // 1. Auto check finds 0.0.2
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"e2\""], body: v002Body) },
            // 2. Manual check fails -> .offline
            { _ in throw ReleaseTransportError.networkError("offline") },
            // 3. Auto check fails while Settings is OPEN -> .offline stays
            { _ in throw ReleaseTransportError.networkError("still offline") },
            // 4. Auto check fails while Settings is CLOSED -> restores cached 0.0.2 (if ever offline)
            { _ in throw ReleaseTransportError.networkError("offline closed") },
            // 5. Manual check returns 404 (clears available, records true check at T1)
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            // 6. Manual check fails -> .offline (does NOT overwrite last true check T1)
            { _ in throw ReleaseTransportError.networkError("offline after 404") },
            // 7. Auto check succeeds (404) while Settings is OPEN -> manual .offline stays while open!
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            // 8. Auto check fails while Settings is CLOSED -> returns to rest (not .offline)
            { _ in throw ReleaseTransportError.networkError("offline 8") }
        ])
        let (store, root) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, releaseTransport: transport
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        // 1. Find 0.0.2
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(store.releaseUpdate.state.release?.version == AppVersion(parsing: "0.0.2"))

        // 2. Open Settings, manual check hits network error -> .offline
        store.openSettings(pane: .about)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(store.releaseUpdate.state == .offline)

        // 3. While Settings stays open, automatic check fails -> manual .offline stays
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(store.releaseUpdate.state == .offline)

        // 4. Close Settings -> returns to previously found 0.0.2!
        store.closeAuxiliaryWindow("settings")
        #expect(store.releaseUpdate.state.release?.version == AppVersion(parsing: "0.0.2"))
        // Automatic failure while closed keeps cached 0.0.2
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(store.releaseUpdate.state.release?.version == AppVersion(parsing: "0.0.2"))

        // 5. Open Settings, manual check returns 404 at T1 -> .upToDate(T1)
        store.openSettings(pane: .about)
        let t1 = clock.now
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(store.releaseUpdate.state == .upToDate(checkedAt: t1))

        // 6. Advance 10 min, manual check fails -> .offline
        clock.advance(seconds: 600)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(store.releaseUpdate.state == .offline)

        // 7. While Settings stays OPEN, automatic 404 arrives -> manual .offline STAYS until window closes!
        clock.advance(seconds: 600)
        let t2 = clock.now
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(store.releaseUpdate.state == .offline, "While Settings is open, manual answer must stay")

        // Close Settings -> returns to rest with last true check (t2)
        store.closeAuxiliaryWindow("settings")
        #expect(store.releaseUpdate.state == .idle(lastCheckedAt: t2))

        // 8. If manual check fails while closed, a later automatic failure restores rest (not .offline)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(store.releaseUpdate.state == .offline)
        await store.releaseUpdate.checkNow(isManual: false)
        #expect(store.releaseUpdate.state == .idle(lastCheckedAt: t2), "Automatic failure must leave page at rest, not stuck offline")

        await store.shutdown()
    }

    // MARK: - Round 2 Repair 5: Checked at of Another Calendar Day (Not Trade Day)

    @Test("Round 2 #5: Checked at includes the day when not the same calendar day (not trade day), in both languages")
    func checkedAtOfAnotherDayCalendarVsTradeDay() async throws {
        // Canonical now: Fri Dec 4, 2026 at 1:52 PM ET.
        let dec4_152pm = TestClock.canonicalNow
        let dec4_120pm = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 20)
        let dec3_120pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 13, minute: 20)
        // Trade-day vs calendar-day boundary:
        // Thu Dec 3 7:00 PM ET (Thu trade day) vs Thu Dec 3 9:00 PM ET (Fri trade day): SAME calendar day -> time only!
        let dec3_700pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 19, minute: 0)
        let dec3_900pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 21, minute: 0)
        // Thu Dec 3 9:00 PM ET (Fri trade day) vs Fri Dec 4 9:00 AM ET (Fri trade day): DIFFERENT calendar day -> includes Dec 3!
        let dec4_900am = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 9, minute: 0)

        let clock = TestClock(now: dec4_152pm)
        let (store, root) = try await KeelStore.makeIsolated(broker: SimulatedBroker(clock: clock), clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        let vm = SettingsViewModel(store: store)

        // Same day (Dec 4 1:20 PM vs Dec 4 1:52 PM) -> time only
        store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: dec4_120pm))
        #expect(vm.aboutPresentation.statusText == "Checked at 1:20 PM")

        // Previous calendar day (Dec 3 1:20 PM vs Dec 4 1:52 PM) -> includes Dec 3 (English and Simplified Chinese)
        store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: dec3_120pm))
        #expect(vm.aboutPresentation.statusText == "Checked Dec 3, 1:20 PM")
        try await store.changeSetting(.language(.simplifiedChinese))
        #expect(vm.aboutPresentation.statusText == "\u{5DF2}\u{4E8E} 12\u{6708}3\u{65E5} 1:20 PM \u{68C0}\u{67E5}")

        // Same calendar day across 8 PM trade-day rollover (Dec 3 7:00 PM shown at Dec 3 9:00 PM) -> time only!
        try await store.changeSetting(.language(.english))
        clock.setWallClock(to: dec3_900pm, passed: .zero)
        store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: dec3_700pm))
        #expect(vm.aboutPresentation.statusText == "Checked at 7:00 PM")

        // Same trade day across midnight (Dec 3 9:00 PM shown at Dec 4 9:00 AM) -> includes Dec 3!
        clock.setWallClock(to: dec4_900am, passed: .zero)
        store.releaseUpdate.setStateForPreview(.idle(lastCheckedAt: dec3_900pm))
        #expect(vm.aboutPresentation.statusText == "Checked Dec 3, 9:00 PM")
        try await store.changeSetting(.language(.simplifiedChinese))
        #expect(vm.aboutPresentation.statusText == "\u{5DF2}\u{4E8E} 12\u{6708}3\u{65E5} 9:00 PM \u{68C0}\u{67E5}")

        await store.shutdown()
    }

    // MARK: - Round 3 Repairs 1 & 2: Chosen Clock (NY 12h, HK 24h, London 12h) & Day Wording

    @Test("Round 3 #1 & #2: Checked/Up to date follow chosen clock (NY 12h, HK 24h, London 12h) across midnights in EN and ZH with own day keys")
    func chosenClockAndDayWordingAcrossZonesAndLanguages() async throws {
        // Own localization keys for with-day wording exist in both catalogs (no string cutting in code)
        let enBase = Localizer(language: .english)
        let zhBase = Localizer(language: .simplifiedChinese)
        for key in ["about.checkedAt", "about.checkedOn", "about.upToDateAt", "about.upToDateOn"] {
            #expect(enBase.hasKey(key), "Missing EN key \(key)")
            #expect(zhBase.hasKey(key), "Missing ZH key \(key)")
        }

        let ny12 = ShownClock(zone: .newYork, format: .hour12)
        let hk24 = ShownClock(zone: .hongKong, format: .hour24)
        let london12 = ShownClock(zone: .london, format: .hour12)

        func expectStatus(
            checked: Date,
            now: Date,
            clock: ShownClock,
            enChecked: String,
            enUpToDate: String,
            zhChecked: String,
            zhUpToDate: String,
            sourceLocation: SourceLocation = #_sourceLocation
        ) {
            let en = Localizer(language: .english, clock: clock)
            let zh = Localizer(language: .simplifiedChinese, clock: clock)
            let enIdle = AboutPagePresentation.build(currentVersion: .initial, state: .idle(lastCheckedAt: checked), localizer: en, now: now)
            let enUp = AboutPagePresentation.build(currentVersion: .initial, state: .upToDate(checkedAt: checked), localizer: en, now: now)
            let zhIdle = AboutPagePresentation.build(currentVersion: .initial, state: .idle(lastCheckedAt: checked), localizer: zh, now: now)
            let zhUp = AboutPagePresentation.build(currentVersion: .initial, state: .upToDate(checkedAt: checked), localizer: zh, now: now)

            #expect(enIdle.statusText == enChecked, sourceLocation: sourceLocation)
            #expect(enUp.statusText == enUpToDate, sourceLocation: sourceLocation)
            #expect(zhIdle.statusText == zhChecked, sourceLocation: sourceLocation)
            #expect(zhUp.statusText == zhUpToDate, sourceLocation: sourceLocation)

            // No zone name stands beside the check time in either language
            for text in [enIdle.statusText, enUp.statusText, zhIdle.statusText, zhUp.statusText].compactMap({ $0 }) {
                for zoneWord in ["ET", "HKT", "London", "\u{7F8E}\u{4E1C}", "\u{9999}\u{6E2F}", "\u{4F26}\u{6566}"] {
                    #expect(!text.contains(zoneWord), "Unexpected zone '\(zoneWord)' in '\(text)'", sourceLocation: sourceLocation)
                }
            }
        }

        // 1. Standard same-day & previous-day instants: Dec 4, 2026 1:20 PM ET viewed at 1:52 PM ET (and Dec 3, 1:20 PM ET)
        let dec4_120pmET = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 20)
        let dec4_152pmET = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 52)
        let dec3_120pmET = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 13, minute: 20)

        // New York 12h: same day vs another day
        expectStatus(
            checked: dec4_120pmET, now: dec4_152pmET, clock: ny12,
            enChecked: "Checked at 1:20 PM",
            enUpToDate: "Up to date at 1:20 PM",
            zhChecked: "\u{5DF2}\u{4E8E} 1:20 PM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 1:20 PM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: dec3_120pmET, now: dec4_152pmET, clock: ny12,
            enChecked: "Checked Dec 3, 1:20 PM",
            enUpToDate: "Up to date Dec 3, 1:20 PM",
            zhChecked: "\u{5DF2}\u{4E8E} 12\u{6708}3\u{65E5} 1:20 PM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 12\u{6708}3\u{65E5} 1:20 PM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )

        // Hong Kong 24h (+13h from EST): Dec 4 1:20 PM ET = Dec 5 02:20 HKT; Dec 3 1:20 PM ET = Dec 4 02:20 HKT
        expectStatus(
            checked: dec4_120pmET, now: dec4_152pmET, clock: hk24,
            enChecked: "Checked at 02:20",
            enUpToDate: "Up to date at 02:20",
            zhChecked: "\u{5DF2}\u{4E8E} 02:20 \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 02:20 \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: dec3_120pmET, now: dec4_152pmET, clock: hk24,
            enChecked: "Checked Dec 4, 02:20",
            enUpToDate: "Up to date Dec 4, 02:20",
            zhChecked: "\u{5DF2}\u{4E8E} 12\u{6708}4\u{65E5} 02:20 \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 12\u{6708}4\u{65E5} 02:20 \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )

        // London 12h (+5h from EST): Dec 4 1:20 PM ET = Dec 4 6:20 PM London; Dec 3 1:20 PM ET = Dec 3 6:20 PM London
        expectStatus(
            checked: dec4_120pmET, now: dec4_152pmET, clock: london12,
            enChecked: "Checked at 6:20 PM",
            enUpToDate: "Up to date at 6:20 PM",
            zhChecked: "\u{5DF2}\u{4E8E} 6:20 PM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 6:20 PM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: dec3_120pmET, now: dec4_152pmET, clock: london12,
            enChecked: "Checked Dec 3, 6:20 PM",
            enUpToDate: "Up to date Dec 3, 6:20 PM",
            zhChecked: "\u{5DF2}\u{4E8E} 12\u{6708}3\u{65E5} 6:20 PM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 12\u{6708}3\u{65E5} 6:20 PM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )

        // 2. Check at 11:30 PM NY time (Dec 3 23:30 ET) looked at 1 hour later (Dec 4 00:30 ET):
        //    another day in New York, the same day in Hong Kong (12:30 -> 13:30 Dec 4) and London (4:30 AM -> 5:30 AM Dec 4)
        let ny1130pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 23, minute: 30)
        let ny1230am = ny1130pm.addingTimeInterval(3_600)
        expectStatus(
            checked: ny1130pm, now: ny1230am, clock: ny12,
            enChecked: "Checked Dec 3, 11:30 PM",
            enUpToDate: "Up to date Dec 3, 11:30 PM",
            zhChecked: "\u{5DF2}\u{4E8E} 12\u{6708}3\u{65E5} 11:30 PM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 12\u{6708}3\u{65E5} 11:30 PM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: ny1130pm, now: ny1230am, clock: hk24,
            enChecked: "Checked at 12:30",
            enUpToDate: "Up to date at 12:30",
            zhChecked: "\u{5DF2}\u{4E8E} 12:30 \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 12:30 \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: ny1130pm, now: ny1230am, clock: london12,
            enChecked: "Checked at 4:30 AM",
            enUpToDate: "Up to date at 4:30 AM",
            zhChecked: "\u{5DF2}\u{4E8E} 4:30 AM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 4:30 AM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )

        // 3. The other way round: check at 10:30 AM NY time (Dec 4 23:30 HKT) looked at 1 hour later (11:30 AM NY = Dec 5 00:30 HKT):
        //    same day in New York and London, another day in Hong Kong!
        let hk2330 = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 10, minute: 30)
        let hk0030 = hk2330.addingTimeInterval(3_600)
        expectStatus(
            checked: hk2330, now: hk0030, clock: ny12,
            enChecked: "Checked at 10:30 AM",
            enUpToDate: "Up to date at 10:30 AM",
            zhChecked: "\u{5DF2}\u{4E8E} 10:30 AM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 10:30 AM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: hk2330, now: hk0030, clock: hk24,
            enChecked: "Checked Dec 4, 23:30",
            enUpToDate: "Up to date Dec 4, 23:30",
            zhChecked: "\u{5DF2}\u{4E8E} 12\u{6708}4\u{65E5} 23:30 \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 12\u{6708}4\u{65E5} 23:30 \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )
        expectStatus(
            checked: hk2330, now: hk0030, clock: london12,
            enChecked: "Checked at 3:30 PM",
            enUpToDate: "Up to date at 3:30 PM",
            zhChecked: "\u{5DF2}\u{4E8E} 3:30 PM \u{68C0}\u{67E5}",
            zhUpToDate: "\u{622A}\u{81F3} 3:30 PM \u{5DF2}\u{662F}\u{6700}\u{65B0}"
        )

        // 4. Bell notice for a new version also follows Hong Kong 24h in NotificationsViewModel
        let clock = TestClock(now: hk2330)
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 200, headers: ["ETag": "\"e2\""], body: try Self.releaseJSON(tag: "v0.0.2")) }
        ])
        let (store, root) = try await KeelStore.makeIsolated(
            broker: SimulatedBroker(clock: clock),
            clock: clock,
            initialSettings: KeelSettings(timeZone: .hongKong, timeFormat: .hour24),
            releaseTransport: transport
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.releaseUpdate.checkNow(isManual: false)

        let notifVM = NotificationsViewModel(store: store)
        let rowSameDay = try #require(notifVM.popoverGroups.flatMap(\.rows).first { $0.id == "update-0.0.2" })
        #expect(rowSameDay.timeText == "23:30", "got \(rowSameDay.timeText)")
        await notifVM.select("update-0.0.2")
        let readerSameDay = try #require(notifVM.reader(width: 400))
        #expect(readerSameDay.whenText.contains("23:30 HKT"), "got \(readerSameDay.whenText)")

        // Advance past HK midnight -> bell notice row reflects previous HK day in 24h
        clock.advance(seconds: 3_600)
        let rowNextDay = try #require(notifVM.popoverGroups.flatMap(\.rows).first { $0.id == "update-0.0.2" })
        #expect(rowNextDay.timeText == "Fri 23:30", "got \(rowNextDay.timeText)")
        await store.shutdown()
    }

    // MARK: - Round 2 Repair 6: After Sleep Waits 30 s and Cancels If Sleeping Again

    @Test("Round 2 #6: After >= 4 h sleep, wake waits 30 s before checking and sends nothing if Keel sleeps again before 30 s")
    func afterSleepWaits30SecondsAndCancelsOnReSleep() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let transport = ScriptedReleaseTransport(handlers: [
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            { _ in ReleaseHTTPResponse(statusCode: 404) },
            { _ in ReleaseHTTPResponse(statusCode: 404) }
        ])
        let (store, root) = try await KeelStore.makeIsolated(
            broker: broker, simulationControl: broker, clock: clock, releaseTransport: transport
        )
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        // Complete initial 30 s check
        clock.advance(seconds: 30)
        for _ in 0..<100 where transport.calls.count < 1 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 1)

        // Sleep for 5 hours -> wake must NOT check immediately or at +29 s, ONLY at +30 s!
        await store.macWillSleep()
        clock.setWallClock(to: clock.now.addingTimeInterval(5 * 3_600), passed: .zero)
        store.macDidWake()
        try await Task.sleep(for: .milliseconds(25))
        #expect(transport.calls.count == 1, "Must not check at the instant of waking")

        clock.advance(seconds: 29)
        try await Task.sleep(for: .milliseconds(25))
        #expect(transport.calls.count == 1, "Must not check before 30 s after waking")

        clock.advance(seconds: 1)
        for _ in 0..<100 where transport.calls.count < 2 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 2)

        // Sleep 5 hours again -> wake -> sleep again at +15 s -> advance 60 s -> NOTHING goes out!
        await store.macWillSleep()
        clock.setWallClock(to: clock.now.addingTimeInterval(5 * 3_600), passed: .zero)
        store.macDidWake()
        clock.advance(seconds: 15)
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 2)

        await store.macWillSleep()
        clock.advance(seconds: 60)
        try await Task.sleep(for: .milliseconds(25))
        #expect(transport.calls.count == 2, "Sleeping again before 30 s must send nothing")

        // Wake again -> waits 30 s -> sends check #3
        store.macDidWake()
        clock.advance(seconds: 29)
        try await Task.sleep(for: .milliseconds(20))
        #expect(transport.calls.count == 2)
        clock.advance(seconds: 1)
        for _ in 0..<100 where transport.calls.count < 3 || store.releaseUpdate.isCheckInFlight {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(transport.calls.count == 3)

        await store.shutdown()
    }
}
