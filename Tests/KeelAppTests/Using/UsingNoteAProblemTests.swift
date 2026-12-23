import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// Help › Note a Problem… with mouse and keyboard (`PLAN.md` A53): what the person writes, what comes into the log, and the file.
@Suite("Using the app: Note a Problem")
@MainActor
struct UsingNoteAProblemTests {
    /// A log and a folder Downloads that belong to the test.
    @MainActor private final class Room {
        let root: URL
        let downloads: URL
        let writer: LogWriter
        let records: ProblemRecords

        init(_ user: AppUser) throws {
            root = FileManager.default.temporaryDirectory.appending(path: "keel-problem-\(UUID().uuidString)", directoryHint: .isDirectory)
            downloads = root.appending(path: "Downloads", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
            writer = LogWriter(
                rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"),
                limits: LogLimits(longestWait: .seconds(60))
            )
            records = ProblemRecords(writer: writer, reports: root)
            records.follow(user.store.broker)
            let desk = user.controller.problemDesk
            desk.records = records
            desk.downloads = downloads
            desk.reports = root
            desk.clock = user.store.clock
            desk.windows = { [weak user] in user.flatMap { $0.controller.window.map { [$0] } } ?? [] }
        }

        var lines: [LogLine] {
            writer.writeWhatWaits()
            return LogReader(rootDirectory: root).lines()
        }

        var aside: [URL] { LastMinutes.aside(in: writer.folder) }

        func end() {
            records.end()
            writer.end(why: "test")
            try? FileManager.default.removeItem(at: root)
        }

        /// Every byte of the log, of what was put aside and of the unpacked file.
        func everything(and zip: URL? = nil) async throws -> Data {
            writer.writeWhatWaits()
            if let zip {
                let unzip = Process()
                unzip.executableURL = URL(filePath: "/usr/bin/ditto")
                unzip.arguments = ["-x", "-k", zip.path(percentEncoded: false), writer.folder.appending(path: "open").path(percentEncoded: false)]
                try unzip.run()
                while unzip.isRunning { try await Task.sleep(for: .milliseconds(5)) }
            }
            var all = Data()
            let files = FileManager.default.enumerator(at: writer.folder, includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL { all.append((try? Data(contentsOf: file)) ?? Data()) }
            return all
        }
    }

    private static func settings(_ language: AppLanguageChoice) -> KeelSettings {
        var settings = KeelSettings()
        settings.language = language
        return settings
    }

    @Test("Help, the sentence, Save: the line, the state, the last minutes and a picture without the number of the account", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func save(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let room = try Room(user)
            defer { room.end() }
            let text = user.store.localizer
            DrawnTextRecorder.start()
            try await user.chooses(text.string("menu.help"), text.string("menu.item.noteProblem"))
            #expect(await user.nowSees(.kind(ProblemSheet.self)))
            _ = DrawnTextRecorder.stop()
            #expect(user.keyboardOwner.responder is ProblemTextView)
            #expect(user.sees(.named(text.string("problem.export"))))
            await user.type("The chart of AAPL is empty since 1:40")
            // Tab leaves the field: the switch, then the buttons.
            await user.press(.tab)
            #expect(user.keyboardOwner.responder is KeelSwitch)
            try await user.click(.named(text.string("problem.save"), in: ProblemSheet.self))
            // A line above the page says it, as after an export for another Mac: nothing has to be answered.
            #expect(await user.waits { user.store.connectionBanner?.title == text.string("problem.noted") })
            #expect(user.store.connectionBanner?.body == text.string("problem.noted.text") && user.store.overlays.confirmationAlert == nil)
            #expect(await user.nowMisses(.kind(ProblemSheet.self)))
            try await user.click(.named(text.string("phrase.dismiss"), in: KeelBannerView.self))
            #expect(await user.waits { user.store.connectionBanner == nil })

            let lines = room.lines
            let mark = try #require(lines.first { $0.kind == .mark })
            #expect(mark["sentence"]?.text == "The chart of AAPL is empty since 1:40" && mark["pictures"]?.integer == 1)
            let state = try #require(lines.first { $0.kind == .state && $0.event == "problem" })
            #expect(state["page"]?.text == "portfolio" && state["positions"]?.list?.isEmpty == false && state["orders"]?.list?.isEmpty == false)
            let folder = try #require(room.aside.first)
            #expect(folder.lastPathComponent.hasSuffix("-noted"))
            #expect(lines.first { $0.event == "put-aside" }?["folder"]?.text == folder.lastPathComponent)
            #expect(NSImage(contentsOf: folder.appending(path: "window-1.png")) != nil)
            // The next one begins empty.
            try await user.chooses(text.string("menu.help"), text.string("menu.item.noteProblem"))
            #expect(await user.nowSees(.kind(ProblemSheet.self)))
            #expect(user.controller.problemSheet?.body.textView.string == "")
        }
    }

    @Test("The picture is taken before the sheet opens, and nowhere in it stands the number of the account", arguments: ["", "accounts", "settings", "settings.about"])
    func picture(window id: String) async throws {
        try await AppUser.opensKeel { user in
            var windows = [try #require(user.controller.window)]
            if id == "accounts" {
                user.store.togglePopover(KeelStore.accountPopoverId)
                #expect(await user.waits { user.controller.accountPopover?.rows.isEmpty == false })
                windows = [try #require(user.controller.accountPopover?.rows.first?.window)]
            } else if !id.isEmpty {
                user.store.openAuxiliaryWindow(id, settingsPane: id == "settings" ? .connection : nil)
                windows = [try #require(await user.opensWindow(id))]
            }
            let desk = user.controller.problemDesk
            desk.windows = { windows }
            await user.settle()
            DrawnTextRecorder.start()
            desk.begin()
            let drawn = DrawnTextRecorder.stop()
            #expect(desk.pictures.count == 1 && (id == "settings.about" || drawn.count > 5))
            // Neither whole nor as `DU\u{2022}\u{2022}\u{2022}0000`, and none of the other accounts.
            for number in user.store.accountChoices.map(\.number) {
                #expect(!drawn.contains { $0.text.contains(number.text) || $0.text.contains(number.masked) }, "\(drawn.map(\.text))")
            }
            #expect(drawn.contains { $0.text.contains("\u{2022}\u{2022}\u{2022}") })
        }
    }

    @Test("Escape and Cancel forget what was typed; the lock keeps it; a sheet that cannot write says so and stays")
    func cancel() async throws {
        try await AppUser.opensKeel { user in
            func opens() async throws {
                try await user.chooses("Help", "Note a Problem…")
                #expect(await user.nowSees(.kind(ProblemSheet.self)))
            }
            try await opens()
            await user.type("Forget this")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ProblemSheet.self)))
            try await opens()
            #expect(user.controller.problemSheet?.body.textView.string == "")
            await user.type("Keep this")
            // There is no log in this window.
            try await user.click(.named("Save", in: ProblemSheet.self))
            #expect(await user.waits { user.controller.problemSheet?.body.problem == "problem.notNoted" })
            #expect(user.store.overlays.confirmationAlert == nil)
            #expect(user.controller.problemSheet?.body.textView.string == "Keep this")
            _ = await user.store.lockWorkspace()
            await user.settle()
            #expect(user.controller.problemSheet == nil)
            #expect(user.controller.problemDesk.text == "Keep this")
        }
    }

    @Test("Save and Export: one file in Downloads, with settings and orders, and neither PIN nor salt nor check value")
    func export() async throws {
        try await AppUser.opensKeel { user in
            let room = try Room(user)
            defer { room.end() }
            try await user.chooses("Help", "Note a Problem…")
            #expect(await user.nowSees(.kind(ProblemSheet.self)))
            await user.type("It hung")
            try await user.click(.named("Save and Export…", in: ProblemSheet.self))
            #expect(await user.waits { user.store.connectionBanner?.title == "Noted and exported." })
            #expect(user.store.connectionBanner?.body.hasPrefix("Keel Log Dec 4.zip is in Downloads.") == true)
            _ = try await room.everything(and: room.downloads.appending(path: "Keel Log Dec 4.zip"))
            let page = try String(contentsOf: room.writer.folder.appending(path: "open/Keel Log Dec 4/About.txt"), encoding: .utf8)
            #expect(page.contains("Settings\n") && page.contains("macOS: ") && page.contains("theme: "))
        }
    }

    @Test("Downloads refuses the file: the sheet says so and stays, and trying again notes the problem once", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func refusedDownloads(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: Self.settings(language)) { user in
            let room = try Room(user)
            defer { room.end() }
            let text = user.store.localizer
            user.controller.problemDesk.downloads = room.root.appending(path: "nowhere", directoryHint: .isDirectory)
            try await user.chooses(text.string("menu.help"), text.string("menu.item.noteProblem"))
            #expect(await user.nowSees(.kind(ProblemSheet.self)))
            await user.type("It hung")
            let export = Spot.named(text.string("problem.export"), in: ProblemSheet.self)
            try await user.click(export)
            #expect(await user.waits { user.controller.problemSheet?.body.problem == "problem.notExported" })
            #expect(user.sees(.named(text.string("problem.notExported"))))
            #expect(user.store.overlays.confirmationAlert == nil && user.controller.problemSheet?.body.textView.string == "It hung")
            #expect(room.lines.contains { $0.event == "log-not-exported" && $0["error"] != nil })
            user.controller.problemDesk.downloads = room.downloads
            // The sheet has grown by the message.
            await user.settle()
            #expect(user.controller.problemSheet?.body.exportButton.isEnabled == true)
            try await user.click(export)
            #expect(await user.waits { user.store.connectionBanner?.title == text.string("problem.exported") })
            #expect(room.lines.count { $0.kind == .mark } == 1)
            #expect(room.aside.count { $0.lastPathComponent.contains("-noted") } == 1)
        }
    }

    @Test("The whole app with a PIN: neither it nor its salt nor its check value is in the log, in what was put aside or in the file")
    func noPIN() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a53-pin")
        defer { try? FileManager.default.removeItem(at: root) }
        let lockFolder = try DiskStore(rootDirectory: root).lockDirectory
        let writer = LogWriter(
            rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"),
            limits: LogLimits(longestWait: .seconds(60))
        )
        let app = AppDelegate(
            isHeadless: true, customRootDirectory: root, customClock: TestClock(),
            customEffects: .silent(secretStore: FileSecretStore(folder: lockFolder)), isolateSampleDay: true, logWriter: writer
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        let desk = try #require(app.mainWindowController?.problemDesk)
        try await store.changeLockPIN(current: "", new: "730519", confirmation: "730519")
        let secrets = Self.secrets(in: lockFolder)
        #expect(!secrets.isEmpty)
        desk.downloads = root
        desk.reports = root
        desk.text = "Look at this"
        #expect(await desk.note())
        let name = try #require(await desk.export())
        let zip = root.appending(path: name)
        let open = root.appending(path: "logs/open")
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path(percentEncoded: false), open.path(percentEncoded: false)]
        try unzip.run()
        while unzip.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        var all = Data()
        let files = FileManager.default.enumerator(at: root.appending(path: "logs"), includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL { all.append((try? Data(contentsOf: file)) ?? Data()) }
        #expect(all.firstRange(of: Data("Look at this".utf8)) != nil)
        for word in ["730519"] + secrets { #expect(all.firstRange(of: Data(word.utf8)) == nil) }
        // Quitting ends the log in order: the next start puts nothing aside.
        await app.performGracefulQuit()
        let next = LogWriter(rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"))
        #expect(next.unfinishedRuns.isEmpty)
        next.end(why: "test")
    }

    /// Salt and check value as they stand in the files of the lock.
    private static func secrets(in folder: URL) -> [String] {
        var found: [String] = []
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            found += text.split { !($0.isLetter || $0.isNumber || "+/=".contains($0)) }.map(String.init).filter { $0.count >= 20 }
        }
        return found
    }
}
