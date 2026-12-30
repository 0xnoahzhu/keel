import Darwin
import Foundation
import KeelDomain
import Synchronization
import Testing
@testable import KeelUpdate
import KeelUpdateRehearsalKit

/// Gives the bytes a test wants; no network is anywhere near it. The download itself is tested in `ReleaseDownloadA193Tests`.
private final class HandedOver: ReleaseTransportProtocol {
    let hasAddress = true
    let data: Data
    let error: (any Error & Sendable)?
    let digest: String?
    let calls = Mutex(0)
    let waits: Bool

    init(_ data: Data, digest: String? = nil, error: (any Error & Sendable)? = nil, waits: Bool = false) {
        (self.data, self.digest, self.error, self.waits) = (data, digest, error, waits)
    }

    func fetchLatestRelease(etag: String?) async throws -> ReleaseHTTPResponse { throw ReleaseTransportError.noAddress }

    func download(_ package: ReleasePackage, to file: URL, progress: @escaping @Sendable (Int) -> Void) async throws -> String {
        calls.withLock { $0 += 1 }
        try data.write(to: file)
        progress(50)
        if waits { try await Task.sleep(for: .seconds(60)) }
        if let error { throw error }
        progress(100)
        return digest ?? UpdateInstallerTests.sha(data)
    }
}

@Suite("A193: from the archive to the version that waits beside Keel", .timeLimit(.minutes(2)))
struct UpdateInstallerTests {
    static func sha(_ data: Data) -> String { KeelUpdateTests.sha256(data) }

    private struct Try {
        let test: TestFolder
        let places: UpdatePlaces
        let downloads: URL
        let log = LogLines()
        let archive: Data

        init(new: (inout InventedApp) -> Void = { _ in }) throws {
            test = try TestFolder()
            places = UpdatePlaces(app: try InventedApp(version: "0.0.1").write(into: test.folder("My Apps")))
            downloads = test.url.appending(path: "update", directoryHint: .isDirectory)
            var invented = InventedApp(version: "0.0.2")
            new(&invented)
            let made = try test.folder("made")
            try invented.write(into: made)
            archive = ZipWriter.archive(try ZipWriter.entries(of: "Keel.app", in: made, isDeflated: true))
        }

        func installer(_ transport: any ReleaseTransportProtocol, prover: AppProver = AppProver(code: InventedProof()), free: Int64? = nil) throws -> UpdateInstaller {
            let room: @Sendable (URL) -> Int64? = { place in free ?? UpdateInstaller.freeSpace(at: place) }
            return UpdateInstaller(
                app: places.app, version: try version("0.0.1"), downloads: downloads, transport: transport, prover: prover, freeSpace: room, log: KeelLog(sink: log)
            )
        }

        func release(_ name: String = "0.0.2", size: Int? = nil, digest: String?? = nil) throws -> ReleaseInfo {
            let page = try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/download/v\(name)/Keel.zip"))
            let package = ReleasePackage(name: "Keel.zip", url: page, size: Int64(size ?? archive.count), sha256: digest ?? UpdateInstallerTests.sha(archive))
            return ReleaseInfo(version: try version(name), tag: "v\(name)", sizeBytes: nil, pageURL: page, notes: .empty, package: package)
        }

        /// The verdict; after a refusal nothing may have changed and nothing may be left.
        func verdict(_ installer: UpdateInstaller, _ release: ReleaseInfo) async -> ReleaseInstallError? {
            do {
                try await installer.prepare(release) { _ in }
                return nil
            } catch {
                #expect(Self.names(places.app.deletingLastPathComponent()) == ["Keel.app"])
                #expect(!FileManager.default.fileExists(atPath: downloads.path(percentEncoded: false)))
                #expect(refusal { _ = try InventedProof().team(of: places.app, identifier: AppProver.identifier) } == nil)
                return error as? ReleaseInstallError
            }
        }

        static func names(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted() }
    }

    @Test("A right package waits beside Keel, proved; the download is gone, and the log has sizes and no path")
    func right() async throws {
        let it = try Try()
        // Half a download of another day lies there.
        try FileManager.default.createDirectory(at: it.downloads, withIntermediateDirectories: true)
        try Data("half".utf8).write(to: it.downloads.appending(path: "Keel.zip"))
        #expect(await it.verdict(try it.installer(HandedOver(it.archive)), try it.release()) == nil)
        #expect(try AppProver.version(of: it.places.waiting).displayString == "0.0.2")
        #expect(try AppProver.version(of: it.places.app).displayString == "0.0.1")
        #expect(Try.names(it.test.url) == ["My Apps", "made"])
        #expect(it.log.entries.map(\.event) == ["update-download", "update-proved"])
        #expect(it.log.entries.first?.fields["bytes"]?.integer == it.archive.count)
    }

    @Test("Refused: no archive, no digest, another digest, another length, not newer")
    func announced() async throws {
        let it = try Try()
        let installer = try it.installer(HandedOver(it.archive))
        #expect(await it.verdict(installer, try it.release(digest: .some(nil))) == .refused(.notVerified, why: "no digest"))
        #expect(await it.verdict(installer, try it.release(digest: String(repeating: "0", count: 64))) == .refused(.notVerified, why: "another digest"))
        #expect(await it.verdict(installer, try it.release(size: it.archive.count + 1))
            == .refused(.notVerified, why: "\(it.archive.count) bytes, announced were \(it.archive.count + 1)"))
        #expect(await it.verdict(installer, try it.release("0.0.1")) == .refused(.notVerified, why: "version 0.0.1 is not newer than 0.0.1"))
        let bare = ReleaseInfo(version: try version("0.0.2"), tag: "v0.0.2", sizeBytes: 1, pageURL: try it.release().pageURL, notes: .empty)
        #expect(await it.verdict(installer, bare) == .refused(.notVerified, why: "no archive"))
        // So large that it cannot be counted with.
        #expect(await it.verdict(installer, try it.release(size: .max)) == .refused(.notVerified, why: "an archive of \(Int.max) bytes"))
        #expect(it.log.reasons("update-refused").count == 6)
    }

    @Test("Refused: a package with the right digest that holds another version, another team, or an app that was changed")
    func inside() async throws {
        let lower = try Try(new: { $0.version = "0.0.1" })
        #expect(await lower.verdict(try lower.installer(HandedOver(lower.archive)), try lower.release()) == .refused(.notVerified, why: "version 0.0.1, announced was 0.0.2"))
        let other = try Try(new: { $0.team = "INVENTED02" })
        #expect(await other.verdict(try other.installer(HandedOver(other.archive)), try other.release())
            == .refused(.notVerified, why: "signed by somebody else or under another name"))
        let empty = try Try()
        #expect(await empty.verdict(try empty.installer(HandedOver(Data())), try empty.release(size: 0, digest: Self.sha(Data()))) == .refused(.notVerified, why: "not an archive"))
    }

    @Test("A download that breaks is no doubt about the package: no connection")
    func breaks() async throws {
        let it = try Try()
        let broken = HandedOver(it.archive.prefix(100), error: ReleaseTransportError.networkError("gone"))
        guard case .connection = await it.verdict(try it.installer(broken), try it.release()) else { return #expect(Bool(false), "not told as a connection") }
        let long = HandedOver(it.archive, error: ReleaseTransportError.wrongLength(announced: 1, got: 2))
        #expect(await it.verdict(try it.installer(long), try it.release()) == .refused(.notVerified, why: "2 bytes, announced were 1"))
        let full = HandedOver(it.archive, error: ReleaseTransportError.cannotWrite(ENOSPC))
        #expect(await it.verdict(try it.installer(full), try it.release()) == .refused(.noSpace, why: "the download: the disk is full"))
    }

    @Test("A full disk is seen before a byte is asked for")
    func fullDisk() async throws {
        let it = try Try()
        let transport = HandedOver(it.archive)
        guard case .refused(.noSpace, _) = await it.verdict(try it.installer(transport, free: 1_000), try it.release()) else { return #expect(Bool(false)) }
        #expect(transport.calls.withLock { $0 } == 0)
    }

    @Test("Without the right to write where Keel lies nothing is asked for")
    func noRight() async throws {
        let it = try Try()
        let transport = HandedOver(it.archive), place = it.places.app.deletingLastPathComponent().path(percentEncoded: false)
        chmod(place, 0o555)
        defer { chmod(place, 0o755) }
        guard case .refused(.notAllowed, _) = await it.verdict(try it.installer(transport), try it.release()) else { return #expect(Bool(false)) }
        #expect(transport.calls.withLock { $0 } == 0)
    }

    @Test("Quit in the middle of a download: nothing is left, and Keel is as it was")
    func quits() async throws {
        let it = try Try()
        let transport = HandedOver(it.archive, waits: true)
        let installer = try it.installer(transport), release = try it.release()
        let work = Task { try await installer.prepare(release) { _ in } }
        while transport.calls.withLock({ $0 }) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        installer.closingInOrder()
        // The process ends right after this: nobody else cleans up.
        #expect(Try.names(it.places.app.deletingLastPathComponent()) == ["Keel.app"] && !FileManager.default.fileExists(atPath: it.downloads.path(percentEncoded: false)))
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(Try.names(it.places.app.deletingLastPathComponent()) == ["Keel.app"] && !FileManager.default.fileExists(atPath: it.downloads.path(percentEncoded: false)))
        #expect(it.log.entries.contains { $0.event == "update-called-off" })
    }

    @Test("A236: discard and ordinary quit while ready remove .Keel Update without touching Keel.app")
    func readyDiscardAndOrdinaryQuit() async throws {
        // 1. Discarding a ready update (e.g. when a newer version is found) removes .Keel Update and lets a newer prepare succeed.
        let it = try Try()
        let installer = try it.installer(HandedOver(it.archive))
        #expect(await it.verdict(installer, try it.release()) == nil)
        #expect(FileManager.default.fileExists(atPath: it.places.waiting.path(percentEncoded: false)))
        #expect(!FileManager.default.fileExists(atPath: it.downloads.path(percentEncoded: false)))

        installer.discard()
        #expect(Try.names(it.places.app.deletingLastPathComponent()) == ["Keel.app"])
        #expect(!FileManager.default.fileExists(atPath: it.places.folder.path(percentEncoded: false)))
        #expect(try AppProver.version(of: it.places.app).displayString == "0.0.1")
        // Idempotent second discard.
        installer.discard()
        #expect(Try.names(it.places.app.deletingLastPathComponent()) == ["Keel.app"])

        // 2. Ordinary quit while ready (closingInOrder without handOver) removes .Keel Update and installs nothing.
        let it2 = try Try()
        let installer2 = try it2.installer(HandedOver(it2.archive))
        #expect(await it2.verdict(installer2, try it2.release()) == nil)
        #expect(FileManager.default.fileExists(atPath: it2.places.waiting.path(percentEncoded: false)))
        installer2.closingInOrder()
        #expect(Try.names(it2.places.app.deletingLastPathComponent()) == ["Keel.app"])
        #expect(!FileManager.default.fileExists(atPath: it2.places.folder.path(percentEncoded: false)))
        #expect(try AppProver.version(of: it2.places.app).displayString == "0.0.1")
        #expect(!it2.log.entries.contains { $0.event == "update-handed-over" })
    }

    @Test("The installer of a finished build does not install over a copy that is signed ad hoc")
    func adHoc() async throws {
        let it = try Try()
        let transport = HandedOver(it.archive)
        let installer = UpdateInstaller(app: it.places.app, version: try version("0.0.1"), downloads: it.downloads, transport: transport, log: KeelLog(sink: it.log))
        #expect(await installer.canInstall() == false)
        #expect(await it.verdict(installer, try it.release()) == .refused(.notVerified, why: "no team"))
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "no team")) { try await installer.handOver(try it.release()) }
        #expect(transport.calls.withLock { $0 } == 0)
        #expect(await (try it.installer(transport)).canInstall())
    }

    @Test("A229: an unwritable app in a writable folder, or an app on a read-only disk image, is refused before download")
    func unwritableAppAndReadOnlyDiskImageRefused() async throws {
        // 1. Writable parent folder, non-writable Keel.app (models another user's 0755 app inside group-writable /Applications).
        let it = try Try()
        let transport = HandedOver(it.archive)
        let appPath = it.places.app.path(percentEncoded: false)
        #expect(chmod(appPath, 0o555) == 0)
        defer { chmod(appPath, 0o755) }
        guard case .refused(.notAllowed, _) = await it.verdict(try it.installer(transport), try it.release()) else {
            return #expect(Bool(false))
        }
        #expect(transport.calls.withLock { $0 } == 0)
        chmod(appPath, 0o755)

        // 2. Read-only UDZO disk image (models running directly from Keel-0.0.1.dmg or a read-only App Translocation mount).
        var rootStat = stat(), tmpStat = stat()
        let bootTemp = (stat("/", &rootStat) == 0 && stat(it.test.url.path(percentEncoded: false), &tmpStat) == 0 && rootStat.st_dev == tmpStat.st_dev)
            ? it.test.url
            : URL(filePath: "/tmp/keel-a229-dmg-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        let createdBootTemp = bootTemp != it.test.url
        if createdBootTemp { try FileManager.default.createDirectory(at: bootTemp, withIntermediateDirectories: true) }
        defer { if createdBootTemp { try? FileManager.default.removeItem(at: bootTemp) } }

        let stage = bootTemp.appending(path: "dmg-stage", directoryHint: .isDirectory)
        let mount = bootTemp.appending(path: "dmg-mount", directoryHint: .isDirectory)
        let dmg = bootTemp.appending(path: "Keel.dmg")
        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        _ = try InventedApp(version: "0.0.1").write(into: stage)
        try InventedApp.run("/usr/bin/hdiutil", ["create", "-srcfolder", stage.path(percentEncoded: false), "-volname", "KeelReadOnly",
                                                 "-fs", "HFS+", "-format", "UDZO", "-ov", dmg.path(percentEncoded: false)])
        try InventedApp.run("/usr/bin/hdiutil", ["attach", dmg.path(percentEncoded: false), "-readonly", "-nobrowse", "-noautoopen",
                                                 "-mountpoint", mount.path(percentEncoded: false)])
        defer {
            _ = try? InventedApp.run("/usr/bin/hdiutil", ["detach", mount.path(percentEncoded: false), "-force"])
        }
        let mountedApp = mount.appending(path: "Keel.app", directoryHint: .isDirectory)
        let dmgTransport = HandedOver(it.archive)
        let dmgInstaller = UpdateInstaller(
            app: mountedApp, version: try version("0.0.1"), downloads: it.downloads,
            transport: dmgTransport, prover: AppProver(code: InventedProof()), log: KeelLog(sink: it.log)
        )
        #expect(await dmgInstaller.canInstall())
        do {
            try await dmgInstaller.prepare(try it.release()) { _ in }
            Issue.record("Expected read-only disk image to be refused")
        } catch let error as ReleaseInstallError {
            #expect(error == .refused(.notAllowed, why: "the place of Keel: not allowed (\(EROFS))"))
        }
        #expect(dmgTransport.calls.withLock { $0 } == 0)
        #expect(!FileManager.default.fileExists(atPath: it.downloads.path(percentEncoded: false)))
    }
}
