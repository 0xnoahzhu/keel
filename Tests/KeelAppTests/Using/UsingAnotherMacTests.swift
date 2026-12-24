import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// One file for another Mac, with mouse and keyboard (`PLAN.md` A50).
@Suite("Using the app: one file for another Mac")
@MainActor
struct UsingAnotherMacTests {
    /// A file as another Mac would write it: its list Mine has one symbol more.
    private static func fileOfAnotherMac(for user: AppUser) async throws -> URL {
        let own = try await user.store.diskStore.personState().state, now = user.store.clock.now
        var data = own.data
        let mine = try #require(data.lists.firstIndex { !$0.isAutomatic })
        data.lists[mine].symbols.append("AVGO")
        let mac = MacNumber(0xA50)
        let file = MacFile(keelVersion: "1.0", macName: "MacBook Air", mac: mac, savedAt: now, state: own.changed(to: data, at: now, on: mac))
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a50-\(UUID().uuidString).keel")
        try file.encoded().write(to: place)
        return place
    }

    private func hasAVGO(_ user: AppUser) -> Bool { user.store.watchlists.first { !$0.isAutomatic }?.symbols.contains("AVGO") == true }

    @Test("File menu: Save writes the file, and a line above the page says where")
    func exportFromTheMenu() async throws {
        try await AppUser.opensKeel { user in
            let place = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a50-\(UUID().uuidString).keel")
            try await user.chooses("File", "Export for Another Mac\u{2026}")
            #expect(await user.nowSees("Export for Another Mac"))
            let sheet = try #require(user.sight.views(of: AnotherMacSheet.self).first as? AnotherMacSheet)
            var proposed = ""
            sheet.chooseSavePlace = { proposed = $1; return place }
            try await user.click(.named("Save\u{2026}", in: AnotherMacSheetView.self))
            #expect(await user.nowSees("Exported."))
            #expect(proposed == "Keel, Dec 4, 2026.keel")
            #expect(await user.nowMisses(.kind(AnotherMacSheet.self)))
            #expect(try MacFile.read(Data(contentsOf: place)).macName == "Mac")
            try await user.click(.named("Dismiss", in: KeelBannerView.self))
            #expect(await user.nowMisses("Exported."))
        }
    }

    @Test("Return is the blue button of both windows, and Close when nothing is new")
    func returnKey() async throws {
        try await AppUser.opensKeel { user in
            let place = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a50-\(UUID().uuidString).keel")
            try await user.chooses("File", "Export for Another Mac\u{2026}")
            let sheet = try #require(user.sight.views(of: AnotherMacSheet.self).first as? AnotherMacSheet)
            sheet.chooseSavePlace = { _, _ in place }
            #expect(await user.waits { user.store.anotherMac.contents != nil })
            await user.press(.return)
            #expect(await user.nowSees("Exported."))

            user.store.anotherMac.open(place)
            #expect(await user.nowSees("Everything in this file is here already."))
            await user.press(.return)
            #expect(await user.nowMisses(.kind(AnotherMacSheet.self)))

            user.store.anotherMac.open(try await Self.fileOfAnotherMac(for: user))
            #expect(await user.nowSees("AVGO was added to Mine."))
            await user.press(.return)
            #expect(await user.nowSees("Imported from MacBook Air."))
            #expect(hasAVGO(user))
        }
    }

    @Test("Share gives the file to the menu of macOS; whoever closes that menu is still in the window")
    func share() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("File", "Export for Another Mac\u{2026}")
            let sheet = try #require(user.sight.views(of: AnotherMacSheet.self).first as? AnotherMacSheet)
            var shared: [URL] = []
            sheet.share = { file, _ in shared.append(file); return false }
            try await user.click(.named("Share\u{2026}", in: AnotherMacSheetView.self))
            #expect(await user.waits { shared.count == 1 })
            #expect(await user.nowSees(.kind(AnotherMacSheet.self)))
            #expect(try MacFile.read(Data(contentsOf: #require(shared.first))).macName == "Mac")
            sheet.share = { _, _ in true }
            try await user.click(.named("Share\u{2026}", in: AnotherMacSheetView.self))
            #expect(await user.nowMisses(.kind(AnotherMacSheet.self)))
        }
    }

    @Test("Settings: Import closes them and shows what is new; the line above the page undoes it until something else is changed")
    func importFromSettings() async throws {
        try await AppUser.opensKeel { user in
            let file = try await Self.fileOfAnotherMac(for: user)
            user.store.anotherMac.askForFile = { file }
            let main = user.window
            user.store.openSettings(pane: .general)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            await user.settle()
            user.controller.settingsWindowController.scrollToBottom()
            await user.settle()
            try await user.click("Import\u{2026}")
            await user.turns(to: main)
            #expect(await user.nowSees("Import from MacBook Air"))
            #expect(user.store.auxiliaryWindow("settings") == nil)
            #expect(await user.nowSees("AVGO was added to Mine."))
            try await user.click(.named("Import", in: AnotherMacSheetView.self))
            #expect(await user.nowSees("Imported from MacBook Air."))
            #expect(hasAVGO(user))
            try await user.click(.named("Undo", in: KeelBannerView.self))
            #expect(await user.waits { !hasAVGO(user) })
            #expect(await user.nowMisses("Imported from MacBook Air."))
        }
    }

    @Test("A double click on the file while the order window is open: the window of the import comes after it")
    func waitsForTheOrderWindow() async throws {
        try await AppUser.opensKeel { user in
            let file = try await Self.fileOfAnotherMac(for: user)
            await user.press("b")
            #expect(await user.waits { user.store.activeOrderDraft != nil })
            user.store.anotherMac.open(file)
            await user.settle()
            #expect(await user.nowMisses(.kind(AnotherMacSheet.self)))
            await user.press(.escape)
            #expect(await user.nowSees("Import from MacBook Air"))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AnotherMacSheet.self)))
            #expect(!hasAVGO(user))
        }
    }

    @Test("While Keel is locked the file waits, and nothing of it is on the lock screen")
    func waitsForTheUnlocking() async throws {
        try await AppUser.opensKeel { user in
            let file = try await Self.fileOfAnotherMac(for: user)
            _ = await user.store.lockWorkspace()
            user.store.anotherMac.open(file)
            await user.settle()
            #expect(await user.nowMisses("Import from MacBook Air"))
            await user.type("123456")
            #expect(await user.nowSees("Import from MacBook Air"))
        }
    }

    @Test("A file that is none of Keel: one sentence, and only Close")
    func refused() async throws {
        try await AppUser.opensKeel { user in
            let place = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a50-\(UUID().uuidString).keel")
            try Data("something else".utf8).write(to: place)
            user.store.anotherMac.open(place)
            #expect(await user.nowSees("This is not a Keel file."))
            let sheet = try #require(user.sight.views(of: AnotherMacSheet.self).first as? AnotherMacSheet)
            #expect(sheet.body.mainButton.isHidden && sheet.body.secondButton.isHidden)
            try await user.click(.named("Close", in: AnotherMacSheetView.self))
            #expect(await user.nowMisses(.kind(AnotherMacSheet.self)))
        }
    }

    @Test("A file that starts Keel by a double click waits until Keel is ready; one that comes later is read at once")
    func openedInTheFinder() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a50-finder"), place = root.appendingPathComponent("other.keel")
        try Data("something else".utf8).write(to: place)
        let delegate = AppDelegate(isHeadless: true, customRootDirectory: root, customClock: TestClock(), customEffects: .silent(), isolateSampleDay: true)
        delegate.application(NSApplication.shared, open: [place])
        await delegate.bootstrapWorkspace()
        let store = try #require(delegate.store)
        await store.anotherMac.settled()
        #expect(store.overlays.sheet?.id == AnotherMac.importSheetId && store.anotherMac.problem == .refused(.notKeel))
        store.anotherMac.cancelImport()
        #expect(store.overlays.sheet == nil)
        delegate.application(NSApplication.shared, open: [place])
        await store.anotherMac.settled()
        #expect(store.overlays.sheet?.id == AnotherMac.importSheetId)
        await store.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    @Test("The Info.plist gives files of Keel to Keel")
    func documentType() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Sources/KeelApp/Resources/Info.plist")
        let values = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any])
        let documents = try #require(values["CFBundleDocumentTypes"] as? [[String: Any]])
        #expect(documents.first?["LSItemContentTypes"] as? [String] == ["app.nevorix.keel.file"])
        let types = try #require(values["UTExportedTypeDeclarations"] as? [[String: Any]])
        let tags = types.first?["UTTypeTagSpecification"] as? [String: Any]
        #expect(types.first?["UTTypeIdentifier"] as? String == "app.nevorix.keel.file")
        #expect(tags?["public.filename-extension"] as? [String] == [AnotherMac.fileExtension])
    }
}
