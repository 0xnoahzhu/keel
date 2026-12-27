import Darwin
import Foundation
import KeelDomain
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

/// The helper as a program of its own, between two invented apps that are programs too. Nothing here is Keel: the apps lie in the folder of the
/// test, know no data and open no window, and every test waits until all of them have ended.
@Suite("A193: putting a new version in place", .serialized, .timeLimit(.minutes(3)))
struct UpdateHelperTests {
    /// 0.0.1 at its place, 0.0.2 beside it, as the running Keel leaves it after the proof.
    private final class Stage {
        let test: TestFolder
        let home: URL
        let places: UpdatePlaces

        init(in home: URL? = nil, old: (inout InventedApp) -> Void = { _ in }, new: (inout InventedApp) -> Void = { _ in }) throws {
            test = try TestFolder()
            self.home = try home ?? test.folder("My Apps")
            let program = try Built.program("KeelPlacerRehearsal")
            var first = InventedApp(version: "0.0.1"), second = InventedApp(version: "0.0.2")
            (first.program, second.program) = (program, program)
            old(&first)
            new(&second)
            places = UpdatePlaces(app: try first.write(into: self.home))
            try places.makeFolder()
            try second.write(into: places.folder)
        }

        /// Runs the old one until it has ended by itself.
        func update(_ way: String, to version: String = "0.0.2") async throws -> Int32 {
            let process = Process()
            process.executableURL = places.app.appending(path: "Contents/MacOS/KeelApp")
            process.arguments = ["hand-over", version, way]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            while process.isRunning { try await Task.sleep(for: .milliseconds(20)) }
            return process.terminationStatus
        }

        var lines: [String] {
            ((try? String(contentsOf: home.appending(path: "starts.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }

        /// The lines without the numbers of the processes.
        var story: [String] { lines.map { $0.hasPrefix("opened") ? $0.split(separator: " ").dropLast().joined(separator: " ") : $0 } }

        func waits(for line: String) async throws {
            for _ in 0..<1_200 where !story.contains(line) { try await Task.sleep(for: .milliseconds(50)) }
            #expect(story.contains(line), "\(story)")
        }

        var here: String? { try? AppProver.version(of: places.app).displayString }

        var isFolderGone: Bool { !FileManager.default.fileExists(atPath: places.folder.path(percentEncoded: false)) }

        /// Lets the apps end and waits for it; one that does not is ended by its own number, after a look at what it is.
        func end() async throws {
            try Data().write(to: home.appending(path: "end"))
            for process in lines.filter({ $0.hasPrefix("opened") }).compactMap({ $0.split(separator: " ").last.flatMap { pid_t($0) } }) {
                func isOurs() -> Bool { UpdatePlaces.program(of: process)?.hasSuffix("/Keel.app/Contents/MacOS/KeelApp") == true && UpdatePlaces.program(of: process)?.contains("keel update ") == true }
                for _ in 0..<100 where isOurs() { try await Task.sleep(for: .milliseconds(50)) }
                if isOurs() { kill(process, SIGKILL) }
            }
        }
    }

    @Test("Keel closes, the new version takes its place, opens and stands; then the old one and the folder are gone", arguments: [true, false])
    func done(inOneStep: Bool) async throws {
        let stage = try Stage(old: { $0.exchangesInOneStep = inOneStep }, new: { $0.exchangesInOneStep = inOneStep })
        #expect(try await stage.update("goes") == 0)
        try await stage.waits(for: "helper done")
        #expect(stage.story == ["handed over", "opened 0.0.2", "arrived 0.0.2 stands", "helper done"])
        #expect(stage.here == "0.0.2" && stage.isFolderGone)
        try await stage.end()
        // Nothing of the two is left beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: stage.home.path(percentEncoded: false)).sorted() == ["Keel.app", "end", "starts.txt"])
    }

    @Test("A new version that is silent, or ends at once, goes again: the old one is back, open, and knows why", arguments: [
        (InventedApp.Manner.silent, "the new one did not stand in time"), (.ends, "the new one ended before it stood")
    ])
    func putBack(_ manner: InventedApp.Manner, _ why: String) async throws {
        let stage = try Stage(old: { $0.patience = 3 }, new: { $0.manner = manner })
        #expect(try await stage.update("goes") == 0)
        try await stage.waits(for: "helper putBack")
        try await stage.waits(for: "arrived 0.0.1 \(why)")
        #expect(stage.here == "0.0.1" && stage.isFolderGone)
        // Of the silent one nothing runs any more.
        let first = try #require(stage.lines.first { $0.hasPrefix("opened 0.0.2") }?.split(separator: " ").last.flatMap { pid_t($0) })
        #expect(UpdatePlaces.program(of: first) == nil)
        try await stage.end()
    }

    @Test("A new version that somebody changes while Keel closes is not put in place; the old one opens again")
    func exchangedMeanwhile() async throws {
        let stage = try Stage()
        #expect(try await stage.update("meddles") == 0)
        try await stage.waits(for: "helper putBack")
        for _ in 0..<200 where !stage.story.contains(where: { $0.hasPrefix("arrived 0.0.1") }) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(stage.story.contains { $0.hasPrefix("arrived 0.0.1 the signature does not hold") }, "\(stage.story)")
        #expect(stage.here == "0.0.1" && !stage.story.contains("opened 0.0.2"))
        try await stage.end()
    }

    @Test("When Keel stays open, or ends without having closed in order, nothing is changed and nothing is opened", arguments: ["stays", "crashes"])
    func calledOff(_ way: String) async throws {
        let stage = try Stage()
        _ = try await stage.update(way)
        try await stage.waits(for: "helper calledOff")
        #expect(stage.here == "0.0.1" && stage.story == ["handed over", "helper calledOff"])
        #expect(try AppProver.version(of: stage.places.waiting).displayString == "0.0.2")
        try await stage.end()
    }

    @Test("The helper proves for itself before Keel closes: another version than told, another team, one that was changed")
    func refusedBefore() async throws {
        let stage = try Stage()
        #expect(try await stage.update("goes", to: "0.0.3") == 3)
        let other = try Stage(new: { $0.team = "INVENTED02" })
        #expect(try await other.update("goes") == 3)
        #expect(other.here == "0.0.1" && other.lines.contains { $0.contains("signed by somebody else") }, "\(other.lines)")
        let changed = try Stage()
        try Data("x".utf8).write(to: changed.places.waiting.appending(path: "Contents/Resources/more.txt"))
        #expect(try await changed.update("goes") == 3)
        #expect(changed.here == "0.0.1" && !changed.story.contains { $0.hasPrefix("opened") })
    }

    @Test("The real helper refuses an app that is signed ad hoc: no way around the certificate in the program that is shipped")
    func realHelper() async throws {
        let real = try Built.program("KeelPlacer")
        let stage = try Stage(old: { $0.helper = real })
        #expect(try await stage.update("goes") == 3)
        #expect(stage.here == "0.0.1" && stage.lines.contains { $0.contains("no team") }, "\(stage.lines)")
    }

    @Test("Started by hand, with arguments, by another program or outside an app, the helper changes nothing")
    func byHand() async throws {
        let stage = try Stage()
        let inside = stage.places.app.appending(path: "Contents/MacOS/KeelPlacer")
        let order = String(decoding: try JSONEncoder().encode(UpdateOrder(from: version("0.0.1"), to: version("0.0.2"))), as: UTF8.self) + "\ngo\n"
        for program in [inside, try Built.program("KeelPlacer")] {
            for arguments in [[], ["--put-in-place", stage.places.waiting.path(percentEncoded: false), "/Applications"]] {
                let process = Process(), input = Pipe(), output = Pipe()
                process.executableURL = program
                process.arguments = arguments
                process.standardInput = input
                process.standardOutput = output
                try process.run()
                _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? input.fileHandleForWriting.write(contentsOf: Data(order.utf8))
                try input.fileHandleForWriting.close()
                while process.isRunning { try await Task.sleep(for: .milliseconds(20)) }
                #expect(process.terminationStatus == UpdateHelper.Outcome.notCalledByKeel.rawValue)
                #expect(output.fileHandleForReading.availableData.isEmpty)
            }
        }
        #expect(stage.here == "0.0.1" && !stage.story.contains { $0.hasPrefix("opened") })
        #expect(try AppProver.version(of: stage.places.waiting).displayString == "0.0.2")
    }

    @Test("On another volume, one of its own that is made for this test")
    func anotherVolume() async throws {
        let test = try TestFolder()
        let image = test.url.appending(path: "volume.sparseimage").path(percentEncoded: false), mount = try test.folder("Other Volume")
        try InventedApp.run("/usr/bin/hdiutil", ["create", "-size", "600m", "-type", "SPARSE", "-fs", "HFS+", "-volname", "KeelTest", image])
        try InventedApp.run("/usr/bin/hdiutil", ["attach", image, "-nobrowse", "-noautoopen", "-mountpoint", mount.path(percentEncoded: false)])
        let stage: Stage
        do {
            stage = try Stage(in: mount.appending(path: "My Apps", directoryHint: .isDirectory))
            #expect(try await stage.update("goes") == 0)
            try await stage.waits(for: "helper done")
            #expect(stage.here == "0.0.2" && stage.isFolderGone)
            try await stage.end()
        } catch {
            Issue.record(error)
        }
        try await Task.sleep(for: .milliseconds(300))
        try InventedApp.run("/usr/bin/hdiutil", ["detach", mount.path(percentEncoded: false), "-force"])
    }

    @Test("A folder that a helper works with is left alone; one that nobody holds is made anew; a link there is no folder")
    func folder() throws {
        let test = try TestFolder()
        let places = UpdatePlaces(app: test.url.appending(path: "Keel.app"))
        try places.makeFolder()
        try Data().write(to: places.folder.appending(path: "left"))
        let lock = try places.lockFolder()
        #expect(refusal { try places.makeFolder() } == "another update is under way")
        lock.release()
        #expect(refusal { try places.makeFolder() } == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: places.folder.path(percentEncoded: false)).isEmpty)
        try places.removeFolder()
        let precious = try test.folder("precious")
        try FileManager.default.createSymbolicLink(at: places.folder, withDestinationURL: precious)
        #expect(refusal { try places.makeFolder() } == "something else lies at the folder of the update")
        #expect(FileManager.default.fileExists(atPath: precious.path(percentEncoded: false)))
    }
}
