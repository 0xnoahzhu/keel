import Darwin
import Foundation
import KeelDomain
import Synchronization
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

private enum SignedUpdateEnvironment {
    static let oldZipKey = "KEEL_SIGNED_OLD_ZIP"
    static let newZipKey = "KEEL_SIGNED_NEW_ZIP"

    static var paths: (oldZip: URL, newZip: URL)? {
        let env = ProcessInfo.processInfo.environment
        guard let oldPath = env[oldZipKey], !oldPath.isEmpty,
              let newPath = env[newZipKey], !newPath.isEmpty else {
            return nil
        }
        return (URL(filePath: oldPath), URL(filePath: newPath))
    }

    static var isConfigured: Bool { paths != nil }
}

/// Hands over local zip bytes as a stand-in for the GitHub download; zero network.
private final class LocalZipTransport: ReleaseTransportProtocol {
    let hasAddress = true
    let data: Data
    let digest: String

    init(data: Data) {
        self.data = data
        self.digest = KeelUpdateTests.sha256(data)
    }

    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse { throw ReleaseTransportError.noAddress }

    func download(_ package: ReleasePackage, to file: URL, progress: @escaping @Sendable (Int) -> Void) async throws -> String {
        try data.write(to: file)
        progress(100)
        return digest
    }
}

/// Stands in for `WorkspaceOpener` so Keel itself is never started: spawns a harmless system process
/// (`/bin/sleep` or `/usr/bin/true`) and exercises `UpdatePlaces.arrive(as:process:)` directly.
private final class StandInOpener: AppOpening {
    enum Behavior: Sendable {
        case stand
        case exitImmediately
    }

    private struct State {
        var behaviors: [Behavior]
        var spawned: [pid_t] = []
        var arrivals: [ReleaseArrival] = []
        var arguments: [String] = []
    }

    private let state: Mutex<State>

    init(behaviors: [Behavior]) {
        state = Mutex(State(behaviors: behaviors))
    }

    var arrivals: [ReleaseArrival] { state.withLock { $0.arrivals } }
    var arguments: [String] { state.withLock { $0.arguments } }

    func open(_ app: URL, argument: String) async throws -> pid_t {
        let behavior = state.withLock { state -> Behavior in
            state.arguments.append(argument)
            return state.behaviors.isEmpty ? .stand : state.behaviors.removeFirst()
        }
        let process = Process()
        switch behavior {
        case .stand:
            process.executableURL = URL(filePath: "/bin/sleep")
            process.arguments = ["30"]
        case .exitImmediately:
            process.executableURL = URL(filePath: "/usr/bin/true")
            process.arguments = []
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        let pid = process.processIdentifier
        state.withLock { $0.spawned.append(pid) }
        if behavior == .stand {
            let version = try AppProver.version(of: app)
            if let arrival = UpdatePlaces(app: app).arrive(as: version, process: pid) {
                state.withLock { $0.arrivals.append(arrival) }
            }
        }
        return pid
    }

    /// Ends only the `/bin/sleep` processes started by this opener.
    func cleanUp() {
        let pids = state.withLock { state -> [pid_t] in
            defer { state.spawned.removeAll() }
            return state.spawned
        }
        for pid in pids {
            if UpdatePlaces.program(of: pid) == "/bin/sleep" {
                kill(pid, SIGTERM)
            }
        }
    }
}

/// Exercises the real Developer ID `CodeProof`, `AppProver`, `PackageArchive`, `UpdateInstaller`, `UpdateHelper`,
/// and the real signed `KeelPlacer` against two real signed release archives (`KEEL_SIGNED_OLD_ZIP` and `KEEL_SIGNED_NEW_ZIP`).
///
/// Only the download and the opening of the app are stood in for: Keel itself is never started.
/// Parts that cannot run without starting a real signed `KeelApp` process are `CodeProof.proveRunning` on `KeelApp`,
/// the parent-process match inside the shipped `KeelPlacer` executable, and `WorkspaceOpener`.
@Suite("A222: real-signature update trial", .serialized, .timeLimit(.minutes(3)))
struct SignedUpdateA222Tests {
    private static let skipReason: Comment = "Skipped unless KEEL_SIGNED_OLD_ZIP and KEEL_SIGNED_NEW_ZIP are set"

    private struct Fixture {
        let test: TestFolder
        let oldZipURL: URL
        let newZipURL: URL
        let oldZipData: Data
        let newZipData: Data
        let appDir: URL
        let places: UpdatePlaces
        let oldVersion: AppVersion
        let oldBuild: String
        let nextVersion: AppVersion
        let nextBuild: String
        let team: String

        init() throws {
            let env = try #require(SignedUpdateEnvironment.paths)
            test = try TestFolder()
            oldZipURL = env.oldZip
            newZipURL = env.newZip
            oldZipData = try Data(contentsOf: oldZipURL)
            newZipData = try Data(contentsOf: newZipURL)

            appDir = try test.folder("My Apps")
            try PackageArchive(contentsOf: oldZipURL).unpack(into: appDir)
            let appURL = appDir.appending(path: PackageArchive.appName, directoryHint: .isDirectory)
            places = UpdatePlaces(app: appURL)
            oldVersion = try AppProver.version(of: appURL)
            oldBuild = try #require(AppProver.information(of: appURL)["CFBundleVersion"] as? String)
            team = try AppProver(code: CodeProof()).team(of: appURL)

            // Inspect the newer archive in a separate scratch folder to learn its version and build number.
            let inspectDir = try test.folder("inspect-next")
            try PackageArchive(contentsOf: newZipURL).unpack(into: inspectDir)
            let nextApp = inspectDir.appending(path: PackageArchive.appName, directoryHint: .isDirectory)
            nextVersion = try AppProver.version(of: nextApp)
            nextBuild = try #require(AppProver.information(of: nextApp)["CFBundleVersion"] as? String)
        }

        func release(for version: AppVersion, data: Data) throws -> ReleaseInfo {
            let name = "Keel-\(version.displayString).zip"
            let url = try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/download/v\(version.displayString)/\(name)"))
            let package = ReleasePackage(name: name, url: url, size: Int64(data.count), sha256: KeelUpdateTests.sha256(data))
            return ReleaseInfo(version: version, tag: "v\(version.displayString)", sizeBytes: Int64(data.count), pageURL: url, notes: .empty, package: package)
        }

        static func packWithDitto(_ app: URL, into folder: URL) throws -> Data {
            let zip = folder.appending(path: "packed-\(UUID().uuidString.prefix(6)).zip")
            try InventedApp.run("/usr/bin/ditto", ["-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", "--keepParent",
                                                   app.path(percentEncoded: false), zip.path(percentEncoded: false)])
            return try Data(contentsOf: zip)
        }
    }

    @Test("Real signed 0.0.1 updates to real signed 0.0.2, reaches updated state, and the seal holds",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func realSignedUpdateReplacesOldAndSealHolds() async throws {
        let fx = try Fixture()
        #expect(fx.team.count == 10)
        #expect(fx.nextVersion > fx.oldVersion)
        #expect(fx.nextBuild != fx.oldBuild)

        let downloads = fx.test.url.appending(path: "downloads", directoryHint: .isDirectory)
        let log = LogLines()
        let installer = UpdateInstaller(
            app: fx.places.app,
            version: fx.oldVersion,
            downloads: downloads,
            transport: LocalZipTransport(data: fx.newZipData),
            log: KeelLog(sink: log)
        )

        #expect(await installer.canInstall() == true)
        let release = try fx.release(for: fx.nextVersion, data: fx.newZipData)
        let lastPercent = Mutex(0)
        try await installer.prepare(release) { percent in
            lastPercent.withLock { $0 = max($0, percent) }
        }
        #expect(lastPercent.withLock { $0 } == 100)
        #expect(log.entries.map(\.event) == ["update-download", "update-proved"])
        #expect(!FileManager.default.fileExists(atPath: downloads.path(percentEncoded: false)))
        #expect(try AppProver.version(of: fx.places.waiting) == fx.nextVersion)

        // Complete the replacement through UpdateHelper with the real CodeProof and a stand-in opener (Keel is never started).
        let opener = StandInOpener(behaviors: [.stand])
        defer { opener.cleanUp() }
        var patience = UpdateHelper.Patience()
        patience.standing = .seconds(10)
        let helper = UpdateHelper(prover: AppProver(code: CodeProof()), opener: opener, patience: patience)
        let order = UpdateOrder(from: fx.oldVersion, to: fx.nextVersion)
        let (team, lock) = try helper.prepareExchange(in: fx.places, order: order)
        #expect(team == fx.team)

        let outcome = await helper.completeExchange(in: fx.places, order: order, team: team, lock: lock)
        #expect(outcome == .done)
        #expect(opener.arguments == [UpdatePlaces.afterUpdateOption])
        #expect(opener.arrivals == [ReleaseArrival(from: fx.oldVersion, to: fx.nextVersion, failure: nil, refusal: nil)])

        // Verify the replaced app at the final place: version, build, clean directory, and strict real Developer ID seal.
        #expect(try AppProver.version(of: fx.places.app) == fx.nextVersion)
        #expect(try AppProver.information(of: fx.places.app)["CFBundleVersion"] as? String == fx.nextBuild)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fx.appDir.path(percentEncoded: false)) == [PackageArchive.appName])
        try CodeProof().prove(fx.places.app, identifier: AppProver.identifier, team: fx.team)
        let placer = fx.places.app.appending(path: "Contents/MacOS/KeelPlacer")
        try CodeProof.checkWhole(placer, requirement: CodeProof.requirement(identifier: "\(AppProver.identifier).placer", team: fx.team))
        try InventedApp.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fx.places.app.path(percentEncoded: false)])
    }

    @Test("Real signed update rolls back to old version when the opened process dies before standing",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func realSignedUpdateRollsBackOnFailureToStand() async throws {
        let fx = try Fixture()
        let downloads = fx.test.url.appending(path: "downloads", directoryHint: .isDirectory)
        let installer = UpdateInstaller(
            app: fx.places.app, version: fx.oldVersion, downloads: downloads,
            transport: LocalZipTransport(data: fx.newZipData), log: .silent
        )
        try await installer.prepare(try fx.release(for: fx.nextVersion, data: fx.newZipData)) { _ in }

        let opener = StandInOpener(behaviors: [.exitImmediately, .stand])
        defer { opener.cleanUp() }
        var patience = UpdateHelper.Patience()
        patience.standing = .seconds(5)
        let helper = UpdateHelper(prover: AppProver(code: CodeProof()), opener: opener, patience: patience)
        let order = UpdateOrder(from: fx.oldVersion, to: fx.nextVersion)
        let (team, lock) = try helper.prepareExchange(in: fx.places, order: order)

        let outcome = await helper.completeExchange(in: fx.places, order: order, team: team, lock: lock)
        #expect(outcome == .putBack)
        #expect(opener.arrivals == [ReleaseArrival(from: fx.oldVersion, to: fx.nextVersion, failure: "the new one ended before it stood", refusal: .notVerified)])
        #expect(try AppProver.version(of: fx.places.app) == fx.oldVersion)
        #expect(!FileManager.default.fileExists(atPath: fx.places.folder.path(percentEncoded: false)))
        try CodeProof().prove(fx.places.app, identifier: AppProver.identifier, team: fx.team)
    }

    @Test("Real signed KeelPlacer passes Developer ID proof, executes cleanly, and refuses a non-Keel parent",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func realSignedPlacerVerifiesAndRefusesNonKeelParent() async throws {
        let fx = try Fixture()
        let placer = fx.places.app.appending(path: "Contents/MacOS/KeelPlacer")
        try CodeProof.checkWhole(placer, requirement: CodeProof.requirement(identifier: "\(AppProver.identifier).placer", team: fx.team))

        let downloads = fx.test.url.appending(path: "downloads", directoryHint: .isDirectory)
        let installer = UpdateInstaller(
            app: fx.places.app, version: fx.oldVersion, downloads: downloads,
            transport: LocalZipTransport(data: fx.newZipData), log: .silent
        )
        let release = try fx.release(for: fx.nextVersion, data: fx.newZipData)
        try await installer.prepare(release) { _ in }

        // Direct launch of the real signed KeelPlacer: macOS runs it cleanly and it refuses non-Keel callers with exit 64.
        let order = UpdateOrder(from: fx.oldVersion, to: fx.nextVersion)
        let payload = String(decoding: try JSONEncoder().encode(order), as: UTF8.self) + "\ngo\n"
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = placer
        process.arguments = []
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? input.fileHandleForWriting.write(contentsOf: Data(payload.utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == UpdateHelper.Outcome.notCalledByKeel.rawValue)
        #expect(output.fileHandleForReading.readDataToEndOfFile().isEmpty)
        #expect(try AppProver.version(of: fx.places.app) == fx.oldVersion)
        #expect(try AppProver.version(of: fx.places.waiting) == fx.nextVersion)

        // Through UpdateInstaller.handOver: proves places.app with real CodeProof, starts real signed KeelPlacer,
        // refuses cleanly without modifying places.app, and cleans up .Keel Update.
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "the helper: no answer")) {
            try await installer.handOver(release)
        }
        #expect(try AppProver.version(of: fx.places.app) == fx.oldVersion)
        #expect(!FileManager.default.fileExists(atPath: fx.places.folder.path(percentEncoded: false)))
    }

    @Test("Refused with real signatures: one byte changed in a resource or in KeelPlacer",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func refusesOneByteChanged() async throws {
        let fx = try Fixture()
        let targets = ["Contents/Resources/icon-light-512.png", "Contents/MacOS/KeelPlacer"]

        for relativePath in targets {
            let scratch = try fx.test.folder("tamper-\(UUID().uuidString.prefix(6))")
            try PackageArchive(contentsOf: fx.newZipURL).unpack(into: scratch)
            let tamperedApp = scratch.appending(path: PackageArchive.appName, directoryHint: .isDirectory)
            let fileURL = tamperedApp.appending(path: relativePath)
            var bytes = try Data(contentsOf: fileURL)
            #expect(!bytes.isEmpty)
            // In the middle of the code: the last bytes of a program are its signature, and may be mere padding there.
            bytes[bytes.count / 4] ^= 0xFF
            try bytes.write(to: fileURL)

            let directWhy = refusal { try CodeProof().prove(tamperedApp, identifier: AppProver.identifier, team: fx.team) }
            #expect(directWhy?.hasPrefix("the signature does not hold") == true, "Expected signature failure for \(relativePath), got \(directWhy ?? "nil")")

            let packed = try Fixture.packWithDitto(tamperedApp, into: scratch)
            let installer = UpdateInstaller(
                app: fx.places.app, version: fx.oldVersion, downloads: fx.test.url.appending(path: "dl-\(UUID().uuidString.prefix(6))"),
                transport: LocalZipTransport(data: packed), log: .silent
            )
            do {
                try await installer.prepare(try fx.release(for: fx.nextVersion, data: packed)) { _ in }
                Issue.record("Expected tampered \(relativePath) to be refused")
            } catch let error as ReleaseInstallError {
                guard case .refused(.notVerified, let why) = error else {
                    Issue.record("Expected .refused(.notVerified), got \(error)")
                    return
                }
                #expect(why.hasPrefix("the signature does not hold"), "\(why)")
            }
            #expect(try AppProver.version(of: fx.places.app) == fx.oldVersion)
            #expect(!FileManager.default.fileExists(atPath: fx.places.folder.path(percentEncoded: false)))
        }
    }

    @Test("Refused with real signatures: an ad hoc copy of the newer version",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func refusesAdHocCopy() async throws {
        let fx = try Fixture()
        let scratch = try fx.test.folder("adhoc")
        try PackageArchive(contentsOf: fx.newZipURL).unpack(into: scratch)
        let adHocApp = scratch.appending(path: PackageArchive.appName, directoryHint: .isDirectory)
        try InventedApp.run("/usr/bin/codesign", ["--force", "--options", "runtime", "--sign", "-", "--timestamp=none",
                                                  "--identifier", "\(AppProver.identifier).placer",
                                                  adHocApp.appending(path: "Contents/MacOS/KeelPlacer").path(percentEncoded: false)])
        try InventedApp.run("/usr/bin/codesign", ["--force", "--options", "runtime", "--sign", "-", "--timestamp=none",
                                                  adHocApp.path(percentEncoded: false)])

        #expect(refusal { _ = try CodeProof().team(of: adHocApp, identifier: AppProver.identifier) } == "no team")
        #expect(refusal { try CodeProof().prove(adHocApp, identifier: AppProver.identifier, team: fx.team) } == "signed by somebody else or under another name")

        let packed = try Fixture.packWithDitto(adHocApp, into: scratch)
        let installer = UpdateInstaller(
            app: fx.places.app, version: fx.oldVersion, downloads: fx.test.url.appending(path: "dl-adhoc"),
            transport: LocalZipTransport(data: packed), log: .silent
        )
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "signed by somebody else or under another name")) {
            try await installer.prepare(try fx.release(for: fx.nextVersion, data: packed)) { _ in }
        }
        #expect(try AppProver.version(of: fx.places.app) == fx.oldVersion)
        #expect(!FileManager.default.fileExists(atPath: fx.places.folder.path(percentEncoded: false)))
    }

    @Test("Refused with real signatures: a system app of another team and identifier",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func refusesAnotherTeamOrIdentifier() async throws {
        let fx = try Fixture()
        let candidates = ["/System/Applications/TextEdit.app", "/System/Applications/Calculator.app"]
        let systemAppPath = try #require(candidates.first { FileManager.default.fileExists(atPath: $0) })
        let systemApp = URL(filePath: systemAppPath, directoryHint: .isDirectory)
        let systemID = try #require(AppProver.information(of: systemApp)["CFBundleIdentifier"] as? String)

        #expect(refusal { try CodeProof().prove(systemApp, identifier: AppProver.identifier, team: fx.team) } == "signed by somebody else or under another name")
        #expect(refusal { try CodeProof().prove(systemApp, identifier: systemID, team: fx.team) } == "signed by somebody else or under another name")
        #expect(refusal { try AppProver(code: CodeProof()).prove(systemApp, is: fx.nextVersion, after: fx.oldVersion, team: fx.team) } == "another identifier")

        // Also package the system app inside a zip named Keel.app and verify UpdateInstaller refuses it.
        let scratch = try fx.test.folder("foreign-app")
        let disguised = scratch.appending(path: PackageArchive.appName, directoryHint: .isDirectory)
        // A copy of a whole system app is not allowed: its files are protected, and `ditto` takes the protection along.
        for file in [systemApp.appending(path: "Contents/Info.plist"), try AppProver.program(of: systemApp)] {
            let copy = disguised.appending(path: file.path(percentEncoded: false).dropFirst(systemApp.path(percentEncoded: false).count))
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(contentsOf: file).write(to: copy)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path(percentEncoded: false))
        }
        let packed = try Fixture.packWithDitto(disguised, into: scratch)
        let installer = UpdateInstaller(
            app: fx.places.app, version: fx.oldVersion, downloads: fx.test.url.appending(path: "dl-foreign"),
            transport: LocalZipTransport(data: packed), log: .silent
        )
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "another identifier")) {
            try await installer.prepare(try fx.release(for: fx.nextVersion, data: packed)) { _ in }
        }
        #expect(try AppProver.version(of: fx.places.app) == fx.oldVersion)
    }

    @Test("Refused with real signatures: an older version or equal version",
          .enabled(if: SignedUpdateEnvironment.isConfigured, skipReason))
    func refusesOlderVersion() async throws {
        let fx = try Fixture()
        // Install the newer signed version (0.0.2) as the running app.
        let newerDir = try fx.test.folder("Newer Apps")
        try PackageArchive(contentsOf: fx.newZipURL).unpack(into: newerDir)
        let newerApp = newerDir.appending(path: PackageArchive.appName, directoryHint: .isDirectory)
        let newerPlaces = UpdatePlaces(app: newerApp)
        #expect(try AppProver(code: CodeProof()).team(of: newerApp) == fx.team)

        // Direct AppProver check: 0.0.1 is not newer than 0.0.2, and 0.0.2 is not newer than 0.0.2.
        #expect(refusal { try AppProver(code: CodeProof()).prove(fx.places.app, is: fx.oldVersion, after: fx.nextVersion, team: fx.team) }
            == "version \(fx.oldVersion) is not newer than \(fx.nextVersion)")
        #expect(refusal { try AppProver(code: CodeProof()).prove(newerApp, is: fx.nextVersion, after: fx.nextVersion, team: fx.team) }
            == "version \(fx.nextVersion) is not newer than \(fx.nextVersion)")

        // UpdateInstaller announcing 0.0.1 while running 0.0.2 -> refused before download.
        let installerOld = UpdateInstaller(
            app: newerApp, version: fx.nextVersion, downloads: fx.test.url.appending(path: "dl-older"),
            transport: LocalZipTransport(data: fx.oldZipData), log: .silent
        )
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "version \(fx.oldVersion) is not newer than \(fx.nextVersion)")) {
            try await installerOld.prepare(try fx.release(for: fx.oldVersion, data: fx.oldZipData)) { _ in }
        }

        // UpdateInstaller announcing a higher version (e.g. 0.0.3) whose archive actually holds real signed 0.0.1 -> refused after unpack.
        let spoofedVersion = try #require(AppVersion(major: fx.nextVersion.major, minor: fx.nextVersion.minor, patch: fx.nextVersion.patch + 1))
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "version \(fx.oldVersion), announced was \(spoofedVersion)")) {
            try await installerOld.prepare(try fx.release(for: spoofedVersion, data: fx.oldZipData)) { _ in }
        }
        #expect(try AppProver.version(of: newerApp) == fx.nextVersion)
        #expect(!FileManager.default.fileExists(atPath: newerPlaces.folder.path(percentEncoded: false)))
    }
}
