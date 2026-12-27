import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelDomain
@testable import KeelGateway
import KeelRehearsalKit
import KeelStorage
@testable import KeelUpdate
import KeelUpdateRehearsalKit

/// The download of a new version over a real socket of this Mac, never over a network (`A193`).
@Suite("A193: the download", .timeLimit(.minutes(1)))
struct ReleaseDownloadA193Tests {
    private static let archive = Data((0..<900_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

    private static func answer(_ status: String = "200 OK", length: Int? = nil, headers: String = "", body: Data) -> [UInt8] {
        Array("HTTP/1.1 \(status)\r\nConnection: close\r\n\(headers)\(length.map { "Content-Length: \($0)\r\n" } ?? "")\r\n".utf8) + Array(body)
    }

    private struct Run {
        var result: Result<String, ReleaseTransportError>
        var file: Data?
        var percents: [Int]
        var requests: [String]
    }

    private func run(size: Int = archive.count, _ reply: @escaping @Sendable (_ request: String, _ port: Int) -> (chunks: [[UInt8]], abortConnection: Bool)) async throws -> Run {
        let requests = Mutex<[String]>([]), percents = Mutex<[Int]>([]), port = Mutex(0)
        let listener = try await SocketListener(.http { data in
            let text = String(decoding: data, as: UTF8.self)
            requests.withLock { $0.append(text) }
            return reply(text, port.withLock { $0 })
        })
        port.withLock { $0 = listener.port }
        let own = listener.port
        let transport = ReleaseTransport(
            endpoint: URL(string: "http://\(SocketListener.host):\(own)/latest"),
            policy: ReleaseTransport.HostPolicy { $0.host == SocketListener.host && $0.port == own && !$0.path.hasPrefix("/elsewhere") }
        )
        let file = FileManager.default.temporaryDirectory.appending(path: "keel download \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let package = ReleasePackage(name: "Keel.zip", url: try #require(URL(string: "http://\(SocketListener.host):\(own)/Keel.zip")), size: Int64(size), sha256: nil)
        let result: Result<String, ReleaseTransportError>
        do {
            result = .success(try await transport.download(package, to: file) { percent in percents.withLock { $0.append(percent) } })
        } catch { result = .failure(try #require(error as? ReleaseTransportError)) }
        await listener.end()
        return Run(result: result, file: try? Data(contentsOf: file), percents: percents.withLock { $0 }, requests: requests.withLock { $0 })
    }

    @Test("What comes is written, added up and counted; the request says no more about this Mac than the check does")
    func whole() async throws {
        let run = try await run { request, port in
            // As GitHub does it: the release names a place that sends on to another one.
            request.hasPrefix("GET /Keel.zip ")
                ? ([Self.answer("302 Found", length: 0, headers: "Location: http://\(SocketListener.host):\(port)/store/Keel.zip\r\nSet-Cookie: a=b\r\n", body: Data())], false)
                : ([Self.answer(length: Self.archive.count, body: Self.archive)], false)
        }
        #expect(try run.result.get() == SHA256.hash(data: Self.archive).map { String(format: "%02x", $0) }.joined())
        #expect(run.file == Self.archive)
        #expect(run.percents.last == 100 && run.percents == run.percents.sorted() && Set(run.percents).count == run.percents.count)
        #expect(run.requests.count == 2)
        for request in run.requests {
            #expect(request.contains("User-Agent: Keel\r\n") && request.contains("Accept: application/octet-stream\r\n") && !request.lowercased().contains("cookie"))
            #expect(request.contains("Accept-Language: en\r\n") && !request.contains("If-None-Match"))
        }
    }

    @Test("One that breaks, one that ends early, an empty one and an error of the server are no download")
    func broken() async throws {
        let half = Self.archive.prefix(400_000)
        let breaks = try await run { _, _ in ([Self.answer(length: Self.archive.count, body: Data(half))], true) }
        guard case .failure(.networkError) = breaks.result else { return #expect(Bool(false), "\(breaks.result)") }
        // Without a length in the answer a break looks like an end.
        let short = try await run { _, _ in ([Self.answer(body: Data(half))], false) }
        #expect(short.result == .failure(.networkError("ended after 400000 of 900000 bytes")))
        let empty = try await run { _, _ in ([Self.answer(body: Data())], false) }
        #expect(empty.result == .failure(.networkError("ended after 0 of 900000 bytes")))
        #expect(try await run { _, _ in ([Self.answer(length: 0, body: Data())], false) }.result == .failure(.wrongLength(announced: 900_000, got: 0)))
        #expect(try await run { _, _ in ([Self.answer("404 Not Found", length: 0, body: Data())], false) }.result == .failure(.badStatus(404)))
    }

    @Test("A longer one than announced is cut off, whether it says so or not")
    func longer() async throws {
        let says = try await run(size: 1_000) { _, _ in ([Self.answer(length: Self.archive.count, body: Self.archive)], false) }
        #expect(says.result == .failure(.wrongLength(announced: 1_000, got: 900_000)))
        let hides = try await run(size: 1_000) { _, _ in ([Self.answer(body: Self.archive)], false) }
        guard case .failure(.wrongLength(announced: 1_000, _)) = hides.result else { return #expect(Bool(false), "\(hides.result)") }
        #expect((hides.file?.count ?? 0) <= 1_000)
    }

    @Test("Another host, at the start or after a hop, is not asked")
    func hosts() async throws {
        let hop = try await run { _, port in
            ([Self.answer("302 Found", length: 0, headers: "Location: http://\(SocketListener.host):\(port)/elsewhere/Keel.zip\r\n", body: Data())], false)
        }
        #expect(hop.result == .failure(.redirectRefused) && hop.requests.count == 1)
        let file = FileManager.default.temporaryDirectory.appending(path: "keel download \(UUID().uuidString)")
        let outside = ReleasePackage(name: "Keel.zip", url: try #require(URL(string: "https://example.com/Keel.zip")), size: 1, sha256: nil)
        let real = ReleaseTransport(endpoint: ReleaseTransport.latestReleaseURL)
        await #expect(throws: ReleaseTransportError.disallowedURL) { _ = try await real.download(outside, to: file) { _ in } }
        // Tests, snapshots, the hidden hand and a rehearsal have no address: there is no download either, whatever a release names.
        let none = ReleaseTransport(endpoint: nil)
        let allowed = ReleasePackage(name: "Keel.zip", url: try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/download/v0.0.2/Keel.zip")), size: 1, sha256: nil)
        await #expect(throws: ReleaseTransportError.noAddress) { _ = try await none.download(allowed, to: file) { _ in } }
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    @Test("Called off in the middle, it ends")
    func calledOff() async throws {
        let listener = try await SocketListener(.silent)
        let own = listener.port
        let transport = ReleaseTransport(endpoint: URL(string: "http://\(SocketListener.host):\(own)/latest"), policy: ReleaseTransport.HostPolicy { _ in true })
        let package = ReleasePackage(name: "Keel.zip", url: try #require(URL(string: "http://\(SocketListener.host):\(own)/Keel.zip")), size: 10, sha256: nil)
        let file = FileManager.default.temporaryDirectory.appending(path: "keel download \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let work = Task { try await transport.download(package, to: file) { _ in } }
        try await Task.sleep(for: .milliseconds(200))
        work.cancel()
        await #expect(throws: (any Error).self) { _ = try await work.value }
        await listener.end()
    }

    @Test("From the socket to the version that waits beside Keel, with the proofs between them")
    func together() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "keel whole way \(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: home) }
        func folder(_ name: String) throws -> URL {
            let folder = home.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }
        let app = try InventedApp(version: "0.0.1").write(into: folder("My Apps")), made = try folder("made")
        try InventedApp(version: "0.0.2").write(into: made)
        let archive = ZipWriter.archive(try ZipWriter.entries(of: "Keel.app", in: made, isDeflated: true))
        let listener = try await SocketListener(.http { _ in ([Self.answer(length: archive.count, body: archive)], false) })
        let own = listener.port
        let transport = ReleaseTransport(endpoint: URL(string: "http://\(SocketListener.host):\(own)/latest"), policy: ReleaseTransport.HostPolicy { $0.port == own })
        let installer = UpdateInstaller(app: app, version: try #require(AppVersion(parsing: "0.0.1")), downloads: home.appending(path: "update"), transport: transport,
                                        prover: AppProver(code: InventedProof()), log: .silent)
        let url = try #require(URL(string: "http://\(SocketListener.host):\(own)/Keel.zip")), next = try #require(AppVersion(parsing: "0.0.2"))
        let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        func release(_ digest: String) -> ReleaseInfo {
            ReleaseInfo(version: next, tag: "v0.0.2", sizeBytes: nil, pageURL: url, notes: .empty,
                        package: ReleasePackage(name: "Keel.zip", url: url, size: Int64(archive.count), sha256: digest))
        }
        await #expect(throws: ReleaseInstallError.refused(.notVerified, why: "another digest")) {
            try await installer.prepare(release(String(digest.reversed()))) { _ in }
        }
        try await installer.prepare(release(digest)) { _ in }
        #expect(try AppProver.version(of: UpdatePlaces(app: app).waiting) == next)
        await listener.end()
    }

    // MARK: Who may

    @Test("Only a Keel that may ask GitHub has something that can replace it", arguments: [
        ([:], "app.nevorix.keel", true), (["KEEL_HAND": "x"], "app.nevorix.keel", false), (["KEEL_TEST_REHEARSAL": "1"], "app.nevorix.keel", false),
        (["KEEL_TEST_SIMULATED": "1"], "app.nevorix.keel", false), (["XCTestBundlePath": "x"], "app.nevorix.keel", false), ([:], "app.nevorix.keel.probe", false)
    ] as [([String: String], String, Bool)])
    @MainActor func who(_ environment: [String: String], _ identifier: String, _ may: Bool) throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a193-who")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        let delegate = AppDelegate(isHeadless: false, environment: environment, bundleIdentifier: identifier, appVersion: "0.0.1")
        #expect((delegate.makeDefaultReleaseInstaller(disk: disk, transport: ReleaseTransport(endpoint: nil)) != nil) == may)
        let headless = AppDelegate(isHeadless: true, environment: environment, bundleIdentifier: identifier, appVersion: "0.0.1")
        #expect(headless.makeDefaultReleaseInstaller(disk: disk, transport: ReleaseTransport(endpoint: nil)) == nil)
    }
}
