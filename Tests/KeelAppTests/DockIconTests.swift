import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp
import KeelTestSupport

@Suite("KeelApp A86 — The picture in the Dock follows light and dark")
@MainActor
struct DockIconTests {
    /// The follower asks a view for the look of macOS, so that a test can change it.
    private func follow(
        theme: AppearanceThemeChoice, macOS: NSAppearance.Name,
        _ work: (KeelStore, InMemoryDockIcon, NSView) async throws -> Void
    ) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        var settings = KeelSettings()
        settings.theme = theme
        let dock = InMemoryDockIcon()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(initialSettings: settings, effects: .silent(dockIcon: dock))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let mac = NSView()
        mac.appearance = NSAppearance(named: macOS)
        let follower = DockIconFollower(store: store, macOS: mac)
        do { try await work(store, dock, mac) } catch { follower.stop(); await store.shutdown(); throw error }
        follower.stop()
        await store.shutdown()
    }

    @Test("A change of the theme gives the other picture exactly once, and nothing else gives one")
    func themeChangesThePictureOnce() async throws {
        try await follow(theme: .light, macOS: .darkAqua) { store, dock, mac in
            #expect(dock.shownLooks == [.light])
            try await store.setTheme(.dark)
            #expect(dock.shownLooks == [.light, .dark])
            // The look of macOS has no say while Keel has one of its own.
            mac.appearance = NSAppearance(named: .aqua)
            mac.appearance = NSAppearance(named: .darkAqua)
            // Neither has anything else that happens in Keel.
            try await store.setLanguage(.simplifiedChinese)
            #expect(dock.shownLooks == [.light, .dark])
            // From dark to Auto on a dark Mac: the same picture.
            try await store.setTheme(.auto)
            #expect(dock.shownLooks == [.light, .dark])
            try await store.setTheme(.light)
            #expect(dock.shownLooks == [.light, .dark, .light])
        }
    }

    @Test("With Auto a change of macOS gives the other picture exactly once, at once")
    func autoFollowsMacOS() async throws {
        try await follow(theme: .auto, macOS: .aqua) { _, dock, mac in
            #expect(dock.shownLooks == [.light])
            mac.appearance = NSAppearance(named: .darkAqua)
            #expect(dock.shownLooks == [.light, .dark])
            // More contrast is not another look.
            mac.appearance = NSAppearance(named: .accessibilityHighContrastDarkAqua)
            #expect(dock.shownLooks == [.light, .dark])
            mac.appearance = NSAppearance(named: .aqua)
            #expect(dock.shownLooks == [.light, .dark, .light])
        }
    }

    @Test("The app hands the first picture over when it starts, the number on the badge survives a change, and after Quit nothing follows")
    func theAppFollowsAndTheBadgeStays() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a86-dock")
        defer { try? FileManager.default.removeItem(at: root) }
        var settings = KeelSettings()
        settings.theme = .dark
        let disk = try DiskStore(rootDirectory: root)
        try await disk.writeJSON(settings, to: disk.settingsFileURL)

        let (dock, notifier) = (InMemoryDockIcon(), SilentUserNotifier())
        let app = AppDelegate(
            isHeadless: true, customRootDirectory: root, customClock: TestClock(),
            customEffects: .silent(notifier: notifier, dockIcon: dock), isolateSampleDay: true
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        #expect(dock.shownLooks == [.dark])
        let unread = notifier.currentBadgeCount
        #expect(unread > 0 && unread == store.notificationBadge.unreadCount)

        try await store.setTheme(.light)
        #expect(dock.shownLooks == [.dark, .light])
        #expect(notifier.currentBadgeCount == unread)

        _ = await app.performGracefulQuit()
        try await store.setTheme(.dark)
        #expect(dock.shownLooks == [.dark, .light])
    }

    @Test("Outside the packaged app there is no picture to hand over, and a process without a place in the Dock changes nothing")
    func nothingToShowOutsideTheApp() {
        OffscreenRenderer.prepareHeadlessApplication()
        let dock = LiveDockIcon()
        for look in DockIconLook.allCases {
            #expect(dock.picture(of: look) == nil)
        }
        #expect(NSApplication.shared.activationPolicy() != .regular)
    }
}
