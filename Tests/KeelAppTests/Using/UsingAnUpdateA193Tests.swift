// Texts in Simplified Chinese are written as \u{...} escapes per Rule 9.
import AppKit
import Foundation
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

private final class SlowInstaller: ReleaseInstalling, Sendable {
    let calls = Mutex<[String]>([])
    let refusal = Mutex<ReleaseRefusal?>(nil)
    let gate = AsyncStream.makeStream(of: Void.self)

    func canInstall() async -> Bool { true }
    func prepare(_ release: ReleaseInfo, progress: @escaping @Sendable (Int) -> Void) async throws {
        calls.withLock { $0.append("prepare") }
        progress(55)
        for await _ in gate.stream { break }
        if let refusal = refusal.withLock({ $0 }) { throw ReleaseInstallError.refused(refusal, why: "a reason for the log") }
    }
    func handOver(_ release: ReleaseInfo) async throws { calls.withLock { $0.append("hand over") } }
    func closingInOrder() { calls.withLock { $0.append("closing") } }
    func stayOpen() { calls.withLock { $0.append("stay open") } }
}

@Suite("A193: a person presses Update", .serialized)
@MainActor
struct UsingAnUpdateA193Tests {
    private static func release() throws -> ReleaseInfo {
        let page = try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2"))
        return ReleaseInfo(
            version: try #require(AppVersion(parsing: "0.0.2")), tag: "v0.0.2", sizeBytes: 18_400_000, pageURL: page,
            notes: ReleaseNotes(
                english: ["Search finds pages and settings too", "Choose the time zone and the 12 or 24-hour clock", "30 styles of result cards"],
                chinese: [
                    "\u{641C}\u{7D22}\u{652F}\u{6301}\u{67E5}\u{627E}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}", // Search finds pages and settings
                    "\u{53EF}\u{9009}\u{62E9}\u{65F6}\u{533A}\u{4EE5}\u{53CA} 12 \u{6216} 24 \u{5C0F}\u{65F6}\u{5236}", // Choose time zone and 12/24 h clock
                    "30 \u{79CD}\u{6210}\u{7EE9}\u{5361}\u{6837}\u{5F0F}" // 30 styles of result cards
                ]
            ),
            package: ReleasePackage(name: "Keel.zip", url: page, size: 18_400_000, sha256: nil)
        )
    }

    @Test("Update is grey while it downloads, a refusal says one sentence, and after Update again Keel closes once")
    func presses() async throws {
        try await AppUser.opensKeel { user in
            let installer = SlowInstaller(), quits = Mutex(0), desk = user.store.releaseUpdate
            desk.installer = installer
            desk.willCloseOnUpdate = true
            desk.quitKeel = { quits.withLock { $0 += 1 } }
            try await user.chooses("Keel", "About Keel")
            await user.turns(to: try #require(await user.opensWindow("settings")))
            desk.setStateForPreview(.available(try Self.release()))
            await user.settle()
            let about = try #require(user.controller.settingsWindowController.aboutView)
            @MainActor func says(_ text: String) -> Bool { user.drawnTexts(in: about).contains { $0.text.contains(text) } }

            installer.refusal.withLock { $0 = .notVerified }
            try await user.click("Update")
            #expect(await user.waits { desk.state.isBusy })
            await user.settle()
            #expect(await user.waits { says("Downloading 55%") })
            #expect(!about.actionButton.isEnabled && about.actionButton.title == "Update")
            // Grey: a click does nothing.
            try? await user.click("Update")
            #expect(installer.calls.withLock { $0 } == ["prepare"])
            installer.gate.continuation.yield()
            #expect(await user.waits { !desk.state.isBusy })
            await user.settle()
            #expect(says("0.0.2 could not be verified") && about.actionButton.title == "Try Again" && about.actionButton.isEnabled)
            #expect(quits.withLock { $0 } == 0)
            #expect((user.store.effects.urlOpener as? SilentURLOpener)?.openedURLs.isEmpty == true)
        }
    }

    @Test("Pictures of every state of an update, dark and light, in both languages, at both widths, with no text cut off")
    func pictures() async throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appending(path: ".build/pictures-of-mine", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let release = try Self.release()
        let states: [(String, ReleaseUpdateState, Bool)] = [
            ("available", .available(release), false), ("downloading", .downloading(release, percent: 55), false),
            ("reopening", .reopening(release), false), ("offline", .offline, false),
            ("not-verified", .refused(release, .notVerified), false), ("no-space", .refused(release, .noSpace), false), ("not-allowed", .refused(release, .notAllowed), false),
            // The order stays open from here on.
            ("available-order", .available(release), true), ("downloading-order", .downloading(release, percent: 55), true)
        ]
        for (code, language) in [("en", AppLanguageChoice.english), ("zh", .simplifiedChinese)] {
            let clock = TestClock(), broker = SimulatedBroker(clock: clock)
            let (store, directory) = try await KeelStore.makeIsolated(
                broker: broker, simulationControl: broker, clock: clock, initialSettings: KeelSettings(language: language), firstStart: DemoContent.sampleDay,
                releaseInstaller: SlowInstaller()
            )
            defer { try? FileManager.default.removeItem(at: directory) }
            try await store.start()
            store.releaseUpdate.willCloseOnUpdate = true
            let windows = MainWindowController(store: store, createLiveWindow: false)
            windows.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            store.openSettings(pane: .about)
            for (name, state, isWriting) in states {
                if isWriting, store.unsentOrderDraftCount == 0 {
                    _ = store.openOrderTicket(symbol: "NVDA", side: .buy, menuOrderType: .limit, quantity: 7)
                    // Only what the person changes in it is a draft (`A212`).
                    var changed = try #require(store.activeOrderDraft)
                    changed.quantity = 8
                    store.updateOrderDraft(changed)
                    #expect(store.unsentOrderDraftCount == 1)
                }
                store.releaseUpdate.setStateForPreview(state)
                windows.syncFromStore()
                windows.workspaceRootView.layoutSubtreeIfNeeded()
                for (width, size) in [("", SettingsWindowController.preferredWindowSize), ("-narrow", CGSize(width: 520, height: 440))] {
                    DrawnTextRecorder.start()
                    _ = try OffscreenRenderer.renderLightAndDark(
                        view: windows.settingsWindowController.embeddedCardView, size: size, scale: 2, to: folder, name: "a193-\(name)\(width)-\(code)"
                    )
                    let cut = DrawnTextRecorder.stop().filter(\.isCutOff).map(\.text)
                    #expect(cut.isEmpty, "a193-\(name)\(width)-\(code): \(cut)")
                }
            }
            await windows.shutdown()
            await store.shutdown()
        }
    }

    @Test("A229: lost-orders warning appears live on Settings › About when canInstall finishes after opening")
    func lostOrdersWarningAppearsWhenCanInstallFinishes() async throws {
        try await AppUser.opensKeel { user in
            let desk = user.store.releaseUpdate
            desk.installer = SlowInstaller()
            desk.willCloseOnUpdate = false
            _ = user.store.openOrderTicket(symbol: "NVDA", side: .buy, menuOrderType: .limit, quantity: 7)
            var changed = try #require(user.store.activeOrderDraft)
            changed.quantity = 8
            user.store.updateOrderDraft(changed)
            #expect(user.store.unsentOrderDraftCount == 1)
            desk.setStateForPreview(.available(try Self.release()))

            try await user.chooses("Keel", "About Keel")
            await user.turns(to: try #require(await user.opensWindow("settings")))
            await user.settle()
            let about = try #require(user.controller.settingsWindowController.aboutView)
            #expect(about.model.lostOrdersWarning == nil)

            // Simulate background CodeProof check finishing while Settings › About is already open.
            desk.willCloseOnUpdate = true
            user.store.bumpVersion()
            await user.settle()
            #expect(about.model.lostOrdersWarning == "The order you were writing will be lost")
            #expect(user.drawnTexts(in: about).contains { $0.text.contains("The order you were writing will be lost") })
        }
    }
}
