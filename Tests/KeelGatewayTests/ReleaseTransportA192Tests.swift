import Foundation
import Synchronization
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelGateway
import KeelRehearsalKit
import KeelSimulate
import KeelStorage

private final class GatewayLogSpy: LogSink, Sendable {
    private let items = Mutex<[LogEntry]>([])
    var entries: [LogEntry] { items.withLock { $0 } }
    func take(_ entry: LogEntry) { items.withLock { $0.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int { 1 }
}

/// Real loopback HTTP tests for `ReleaseTransport` using `SocketListener` only (zero internet access; `A192`).
@Suite("A192: release transport over loopback socket, redirects, 1 MB cutoff, and no-address guards", .timeLimit(.minutes(1)))
struct ReleaseTransportA192Tests {
    private static func loopbackURL(port: Int, path: String = "/latest") throws -> URL {
        try #require(URL(string: "http://\(SocketListener.host):\(port)\(path)"))
    }

    private static func allowPorts(_ ports: Set<Int>) -> ReleaseTransport.HostPolicy {
        ReleaseTransport.HostPolicy { url in
            url.scheme == "http" && url.host == SocketListener.host && url.port.map { ports.contains($0) } == true
        }
    }

    private static func httpReply(
        status: String,
        headers: [(String, String)] = [],
        body: Data = Data()
    ) -> [UInt8] {
        var head = "HTTP/1.1 \(status)\r\nConnection: close\r\n"
        var hasLength = false
        for (k, v) in headers {
            if k.lowercased() == "content-length" { hasLength = true }
            head += "\(k): \(v)\r\n"
        }
        if !hasLength {
            head += "Content-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        return Array(head.utf8) + Array(body)
    }

    // MARK: - Wire Headers, 200, 304, 404, 403/429, 500

    @Test("Sends GET with User-Agent: Keel, If-None-Match, no cookies, and reads status codes faithfully")
    func wireHeadersAndStatuses() async throws {
        let captured = Mutex<[String]>([])
        let listener = try await SocketListener(.http { requestData in
            let text = String(decoding: requestData, as: UTF8.self)
            let count = captured.withLock { list -> Int in
                list.append(text)
                return list.count
            }
            switch count {
            case 1:
                let body = Data(#"{"tag_name":"v0.0.2","draft":false,"prerelease":false}"#.utf8)
                return ([Self.httpReply(status: "200 OK", headers: [("ETag", "\"abc\""), ("Set-Cookie", "sid=secret")], body: body)], false)
            case 2:
                return ([Self.httpReply(status: "304 Not Modified")], false)
            case 3:
                return ([Self.httpReply(status: "404 Not Found")], false)
            default:
                return ([Self.httpReply(status: "429 Too Many Requests", headers: [("Retry-After", "90")])], false)
            }
        })
        defer { Task { await listener.end() } }

        let transport = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: listener.port),
            policy: Self.allowPorts([listener.port])
        )

        let r1 = try await transport.fetchLatestRelease(etag: nil)
        #expect(r1.statusCode == 200)
        #expect(r1.header("etag") == "\"abc\"")

        // Second request must send If-None-Match and must NOT echo Set-Cookie back!
        let r2 = try await transport.fetchLatestRelease(etag: "\"abc\"")
        #expect(r2.statusCode == 304)
        #expect(r2.body.isEmpty)

        let r3 = try await transport.fetchLatestRelease(etag: nil)
        #expect(r3.statusCode == 404)

        let r4 = try await transport.fetchLatestRelease(etag: nil)
        #expect(r4.statusCode == 429)
        #expect(r4.header("retry-after") == "90")

        let requests = captured.withLock { $0 }
        #expect(requests.count == 4)
        #expect(requests[0].hasPrefix("GET /latest HTTP/1.1"))
        #expect(requests[0].contains("User-Agent: Keel\r\n"))
        #expect(!requests[0].lowercased().contains("if-none-match:"))
        #expect(requests[1].contains("If-None-Match: \"abc\"\r\n"))
        #expect(!requests[1].lowercased().contains("cookie:"), "Ephemeral session must never store or resend cookies")
    }

    // MARK: - 1 MB Cutoff

    @Test("Multi-megabyte response is cut off at 1 MB (both with and without Content-Length)")
    func multiMegabyteCutoff() async throws {
        // 1. Declared 3 MB Content-Length
        let largeWithLength = try await SocketListener(.http { _ in
            let header = Array("HTTP/1.1 200 OK\r\nContent-Length: 3145728\r\nConnection: close\r\n\r\n".utf8)
            let chunk = Array(repeating: UInt8(ascii: "x"), count: 65_536)
            return ([header, chunk, chunk], false)
        })
        defer { Task { await largeWithLength.end() } }

        let spy = GatewayLogSpy()
        let t1 = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: largeWithLength.port),
            policy: Self.allowPorts([largeWithLength.port]),
            log: KeelLog(sink: spy)
        )
        await #expect(throws: ReleaseTransportError.responseTooLarge) {
            _ = try await t1.fetchLatestRelease(etag: nil)
        }

        // 2. Streaming without Content-Length exceeding 1 MB (2 MB streamed in 64 KB chunks)
        let streamedLarge = try await SocketListener(.http { _ in
            let header = Array("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".utf8)
            let chunk = Array(repeating: UInt8(ascii: "y"), count: 65_536)
            return ([header] + Array(repeating: chunk, count: 32), false)
        })
        defer { Task { await streamedLarge.end() } }

        let t2 = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: streamedLarge.port),
            policy: Self.allowPorts([streamedLarge.port]),
            log: KeelLog(sink: spy)
        )
        await #expect(throws: ReleaseTransportError.responseTooLarge) {
            _ = try await t2.fetchLatestRelease(etag: nil)
        }
        #expect(spy.entries.contains { $0.event == "release-response-too-large" })
    }

    // MARK: - Redirects (Allowed vs Refused + Logged)

    @Test("Redirect to an allowed host succeeds; redirect to another host is refused, receives 0 bytes, and is logged")
    func redirectsAllowedAndRefused() async throws {
        let allowedTarget = try await SocketListener(.http { _ in
            let body = Data(#"{"tag_name":"v0.0.2"}"#.utf8)
            return ([Self.httpReply(status: "200 OK", body: body)], false)
        })
        defer { Task { await allowedTarget.end() } }

        let forbiddenHits = Mutex(0)
        let forbiddenTarget = try await SocketListener(.http { _ in
            forbiddenHits.withLock { $0 += 1 }
            return ([Self.httpReply(status: "200 OK", body: Data("secret".utf8))], false)
        })
        defer { Task { await forbiddenTarget.end() } }

        let allowedRedirector = try await SocketListener(.http { _ in
            let dest = "http://\(SocketListener.host):\(allowedTarget.port)/final"
            return ([Self.httpReply(status: "302 Found", headers: [("Location", dest)])], false)
        })
        defer { Task { await allowedRedirector.end() } }

        let forbiddenRedirector = try await SocketListener(.http { _ in
            let dest = "http://\(SocketListener.host):\(forbiddenTarget.port)/evil"
            return ([Self.httpReply(status: "302 Found", headers: [("Location", dest)])], false)
        })
        defer { Task { await forbiddenRedirector.end() } }

        let policy = Self.allowPorts([allowedRedirector.port, allowedTarget.port, forbiddenRedirector.port])
        let spy = GatewayLogSpy()

        // Allowed redirect succeeds
        let tAllowed = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: allowedRedirector.port),
            policy: policy,
            log: KeelLog(sink: spy)
        )
        let response = try await tAllowed.fetchLatestRelease(etag: nil)
        #expect(response.statusCode == 200)
        #expect(String(decoding: response.body, as: UTF8.self).contains("v0.0.2"))

        // Disallowed redirect is refused, logs refusal, and sends ZERO bytes to the forbidden host
        let tForbidden = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: forbiddenRedirector.port),
            policy: policy,
            log: KeelLog(sink: spy)
        )
        await #expect(throws: ReleaseTransportError.redirectRefused) {
            _ = try await tForbidden.fetchLatestRelease(etag: nil)
        }
        #expect(forbiddenHits.withLock { $0 } == 0)
        #expect(spy.entries.contains { $0.event == "release-redirect-refused" })
    }

    // MARK: - No Connection & Broken Connection Mid-Body

    @Test("No connection and connection broken mid-body both fail cleanly")
    func noConnectionAndBrokenConnection() async throws {
        // 1. No connection (free loopback port)
        let closedPort = try await SocketListener.freePort()
        let tClosed = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: closedPort),
            policy: Self.allowPorts([closedPort])
        )
        do {
            _ = try await tClosed.fetchLatestRelease(etag: nil)
            Issue.record("Expected network error on closed port")
        } catch let err as ReleaseTransportError {
            if case .networkError = err {
                // expected
            } else {
                Issue.record("Expected .networkError, got \(err)")
            }
        }

        // 2. Connection breaks mid-body (declares 50,000 bytes, sends 20 bytes and cancels socket)
        let broken = try await SocketListener(.http { _ in
            let partial = Array("HTTP/1.1 200 OK\r\nContent-Length: 50000\r\n\r\n{\"tag_name\":\"v0.0.2\"".utf8)
            return ([partial], true)
        })
        defer { Task { await broken.end() } }

        let tBroken = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: broken.port),
            policy: Self.allowPorts([broken.port])
        )
        do {
            _ = try await tBroken.fetchLatestRelease(etag: nil)
            Issue.record("Expected network error when connection breaks mid-body")
        } catch let err as ReleaseTransportError {
            if case .networkError = err {
                // expected
            } else {
                Issue.record("Expected .networkError, got \(err)")
            }
        }
    }

    // MARK: - Production Policy & Who May Ask GitHub at All

    @Test("Production policy refuses http and non-GitHub hosts before sending a single byte")
    func productionPolicyBlocksBeforeWire() async throws {
        let hits = Mutex(0)
        let listener = try await SocketListener(.http { _ in
            hits.withLock { $0 += 1 }
            return ([Self.httpReply(status: "200 OK")], false)
        })
        defer { Task { await listener.end() } }

        let spy = GatewayLogSpy()
        let transport = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: listener.port),
            log: KeelLog(sink: spy)
        )
        await #expect(throws: ReleaseTransportError.disallowedURL) {
            _ = try await transport.fetchLatestRelease(etag: nil)
        }
        #expect(hits.withLock { $0 } == 0)
        #expect(spy.entries.contains { $0.event == "release-url-refused" })

        #expect(ReleaseTransport.isAllowedURL(try #require(URL(string: "https://api.github.com/repos/0xnoahzhu/keel/releases/latest"))))
        #expect(ReleaseTransport.isAllowedURL(try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases"))))
        #expect(ReleaseTransport.isAllowedURL(try #require(URL(string: "https://objects.githubusercontent.com/asset"))))
        #expect(!ReleaseTransport.isAllowedURL(try #require(URL(string: "http://api.github.com/repos/0xnoahzhu/keel/releases/latest"))))
        #expect(!ReleaseTransport.isAllowedURL(try #require(URL(string: "https://example.com/latest"))))
    }

    @Test("Tests, snapshot mode, the hidden hand, and rehearsal never have an address and send zero bytes even on click")
    @MainActor
    func testSnapshotHiddenHandAndRehearsalSendNoByte() async throws {
        // 1. Policy checks for every launch mode
        #expect(AppDelegate.allowsGitHubReleaseChecks(
            isHeadless: false, environment: [:], bundleIdentifier: "app.nevorix.keel"
        ))
        #expect(!AppDelegate.allowsGitHubReleaseChecks(
            isHeadless: true, environment: [:], bundleIdentifier: "app.nevorix.keel"
        ), "Tests / headless must never ask GitHub")
        #expect(!AppDelegate.allowsGitHubReleaseChecks(
            isHeadless: false, environment: ["KEEL_HAND": "1"], bundleIdentifier: "app.nevorix.keel"
        ), "Hidden hand must never ask GitHub")
        #expect(!AppDelegate.allowsGitHubReleaseChecks(
            isHeadless: false, environment: ["KEEL_HAND": "1", "KEEL_TEST_REHEARSAL": "54321"], bundleIdentifier: "app.nevorix.keel"
        ), "Rehearsal must never ask GitHub")
        #expect(!AppDelegate.allowsGitHubReleaseChecks(
            isHeadless: false, environment: ["KEEL_TEST_SIMULATED": "1"], bundleIdentifier: "app.nevorix.keel"
        ))
        #expect(!AppDelegate.allowsGitHubReleaseChecks(
            isHeadless: false, environment: [:], bundleIdentifier: nil
        ), "Bare binary without app bundle id must never ask GitHub")

        // 2. AppDelegate in test mode: hasAddress == false, clicking Check for Updates sends zero bytes
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-nobyte")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = AppDelegate(isHeadless: true, customRootDirectory: root, customClock: TestClock(), customEffects: .silent())
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        #expect(!store.releaseUpdate.hasAddress)
        await store.releaseUpdate.checkNow(isManual: true)
        #expect(store.releaseUpdate.state == .offline)
        _ = await app.performGracefulQuit()

        // 3. Snapshot mode: default isolated store has no address
        let snapClock = TestClock()
        let (snapStore, snapDir) = try await KeelStore.makeIsolated(
            broker: SimulatedBroker(clock: snapClock), clock: snapClock
        )
        defer { try? FileManager.default.removeItem(at: snapDir) }
        #expect(!snapStore.releaseUpdate.hasAddress)
        await snapStore.shutdown()

        // 4. Hidden hand & rehearsal AppDelegates have no address
        let handApp = AppDelegate(
            isHeadless: true,
            environment: ["KEEL_HAND": "1"],
            bundleIdentifier: "app.nevorix.keel"
        )
        #expect(!handApp.allowsGitHubReleaseChecks)
        let rehearsalApp = AppDelegate(
            isHeadless: true,
            environment: ["KEEL_HAND": "1", "KEEL_TEST_REHEARSAL": "54321"],
            bundleIdentifier: "app.nevorix.keel"
        )
        #expect(!rehearsalApp.allowsGitHubReleaseChecks)

        // 5. ReleaseTransport(endpoint: nil) throws .noAddress without creating any connection
        let empty = ReleaseTransport(endpoint: nil)
        #expect(!empty.hasAddress)
        await #expect(throws: ReleaseTransportError.noAddress) {
            _ = try await empty.fetchLatestRelease(etag: nil)
        }
    }

    // MARK: - Round 2 Repair 1: Exact Minimal Request Headers (Initial & After Redirect)

    private static func parseHTTPHeaders(_ raw: Data) -> [String: String] {
        let text = String(decoding: raw, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n")
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        return headers
    }

    @Test("Round 2 #1: Exact outbound header set includes Accept-Language: en and nothing else, initial and after redirect")
    func outboundHeadersAreExactInitialAndAfterRedirect() async throws {
        let targetHeaders = Mutex<[[String: String]]>([])
        let target = try await SocketListener(.http { raw in
            targetHeaders.withLock { $0.append(Self.parseHTTPHeaders(raw)) }
            let body = Data(#"{"tag_name":"v0.0.2"}"#.utf8)
            return ([Self.httpReply(status: "200 OK", body: body)], false)
        })
        defer { Task { await target.end() } }

        let initialHeaders = Mutex<[[String: String]]>([])
        let primary = try await SocketListener(.http { raw in
            let parsed = Self.parseHTTPHeaders(raw)
            let count = initialHeaders.withLock { list -> Int in
                list.append(parsed)
                return list.count
            }
            if count <= 2 {
                return ([Self.httpReply(status: "200 OK", body: Data(#"{"tag_name":"v0.0.2"}"#.utf8))], false)
            }
            let loc = "http://\(SocketListener.host):\(target.port)/redirected"
            return ([Self.httpReply(status: "302 Found", headers: [("Location", loc)])], false)
        })
        defer { Task { await primary.end() } }

        let transport = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: primary.port),
            policy: Self.allowPorts([primary.port, target.port])
        )

        // 1. Initial without ETag
        _ = try await transport.fetchLatestRelease(etag: nil)
        // 2. Initial with ETag
        _ = try await transport.fetchLatestRelease(etag: "\"etag-123\"")
        // 3. Redirect hop (initial with ETag -> redirected target)
        _ = try await transport.fetchLatestRelease(etag: "\"etag-456\"")

        let baseKeys: Set<String> = ["host", "user-agent", "accept", "accept-language", "accept-encoding", "connection"]
        let etagKeys = baseKeys.union(["if-none-match"])

        let sentPrimary = initialHeaders.withLock { $0 }
        let sentTarget = targetHeaders.withLock { $0 }
        #expect(sentPrimary.count == 3)
        #expect(sentTarget.count == 1)

        func verify(_ headers: [String: String], expectedKeys: Set<String>, expectedPort: Int, expectedETag: String?, label: String) {
            #expect(Set(headers.keys) == expectedKeys, "\(label): unexpected headers \(headers)")
            #expect(headers["host"] == "\(SocketListener.host):\(expectedPort)", "\(label): host")
            #expect(headers["user-agent"] == "Keel", "\(label): user-agent")
            #expect(headers["accept"] == "application/json", "\(label): accept")
            #expect(headers["accept-language"] == "en", "\(label): accept-language was \(headers["accept-language"] ?? "<nil>")")
            #expect(headers["accept-encoding"]?.isEmpty == false, "\(label): accept-encoding")
            #expect(headers["connection"]?.isEmpty == false, "\(label): connection")
            #expect(headers["if-none-match"] == expectedETag, "\(label): if-none-match")
        }

        verify(sentPrimary[0], expectedKeys: baseKeys, expectedPort: primary.port, expectedETag: nil, label: "initial-no-etag")
        verify(sentPrimary[1], expectedKeys: etagKeys, expectedPort: primary.port, expectedETag: "\"etag-123\"", label: "initial-with-etag")
        verify(sentPrimary[2], expectedKeys: etagKeys, expectedPort: primary.port, expectedETag: "\"etag-456\"", label: "redirect-origin")
        verify(sentTarget[0], expectedKeys: baseKeys, expectedPort: target.port, expectedETag: nil, label: "redirect-target")
    }

    // MARK: - Round 2 Repair 2: Pre-Cancelled Check Never Hangs

    @Test("Round 2 #2: Cancelling before or during fetchLatestRelease never hangs across many runs")
    func preCancelledAndRacedCancellationNeverHangs() async throws {
        let silent = try await SocketListener(.silent)
        defer { Task { await silent.end() } }

        let transport = ReleaseTransport(
            endpoint: try Self.loopbackURL(port: silent.port),
            policy: Self.allowPorts([silent.port])
        )

        enum RaceOutcome: Sendable { case finished, timedOut }

        for iteration in 0..<25 {
            let outcome = await withTaskGroup(of: RaceOutcome.self) { group in
                group.addTask {
                    let task = Task<Void, Never> {
                        _ = try? await transport.fetchLatestRelease(etag: nil)
                    }
                    task.cancel()
                    await task.value
                    return .finished
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(2))
                    return .timedOut
                }
                let first = await group.next() ?? .timedOut
                group.cancelAll()
                return first
            }
            #expect(outcome == .finished, "Cancel race hung on iteration \(iteration)")
            if outcome == .timedOut { break }
        }

        // Also test calling fetchLatestRelease from an already-cancelled task
        for iteration in 0..<25 {
            enum PreOutcome: Sendable { case cancelled, otherError, timedOut }
            let outcome = await withTaskGroup(of: PreOutcome.self) { group in
                group.addTask {
                    let preCancelled = Task<PreOutcome, Never> {
                        while !Task.isCancelled { await Task.yield() }
                        do {
                            _ = try await transport.fetchLatestRelease(etag: nil)
                            return .otherError
                        } catch is CancellationError {
                            return .cancelled
                        } catch {
                            return .otherError
                        }
                    }
                    preCancelled.cancel()
                    return await preCancelled.value
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(2))
                    return .timedOut
                }
                let first = await group.next() ?? .timedOut
                group.cancelAll()
                return first
            }
            #expect(outcome == .cancelled, "Pre-cancelled call outcome was \(outcome) on iteration \(iteration)")
            if outcome == .timedOut { break }
        }
    }

    // MARK: - Round 2 Repair 7: One Rule for GitHub Address and Browser Opener

    @Test("Round 2 #7: Hidden hand, rehearsal, snapshot, and tests use SilentURLOpener; only ordinary Keel uses LiveURLOpener")
    @MainActor
    func oneRuleForGitHubAddressAndBrowserOpener() async throws {
        let lockDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-opener")
        defer { try? FileManager.default.removeItem(at: lockDir) }

        let cases: [(label: String, headless: Bool, env: [String: String], bundleId: String?, expectLive: Bool)] = [
            ("ordinary", false, [:], "app.nevorix.keel", true),
            ("hidden-hand", false, ["KEEL_HAND": "1"], "app.nevorix.keel", false),
            ("rehearsal", false, ["KEEL_HAND": "1", "KEEL_TEST_REHEARSAL": "54321"], "app.nevorix.keel", false),
            ("simulated", false, ["KEEL_TEST_SIMULATED": "1"], "app.nevorix.keel", false),
            ("xctest", false, ["XCTestConfigurationFilePath": "/tmp/x"], "app.nevorix.keel", false),
            ("headless", true, [:], "app.nevorix.keel", false),
            ("bare-binary", false, [:], nil, false)
        ]

        for entry in cases {
            let app = AppDelegate(
                isHeadless: entry.headless,
                environment: entry.env,
                bundleIdentifier: entry.bundleId
            )
            let effects = app.makeDefaultEffects(lockFolder: lockDir, log: .silent)
            let transport = app.makeDefaultReleaseTransport(log: .silent)
            if entry.expectLive {
                #expect(effects.urlOpener is LiveURLOpener, "\(entry.label) must use LiveURLOpener")
                #expect(transport.hasAddress, "\(entry.label) must have GitHub address")
            } else {
                #expect(effects.urlOpener is SilentURLOpener, "\(entry.label) must use SilentURLOpener")
                #expect(!transport.hasAddress, "\(entry.label) must have no GitHub address")
            }
        }

        // Snapshot mode (isolated store) also uses SilentURLOpener and has no GitHub address.
        let snapClock = TestClock()
        let (snapStore, snapDir) = try await KeelStore.makeIsolated(
            broker: SimulatedBroker(clock: snapClock), clock: snapClock
        )
        defer { try? FileManager.default.removeItem(at: snapDir) }
        #expect(snapStore.effects.urlOpener is SilentURLOpener)
        #expect(!snapStore.releaseUpdate.hasAddress)
        await snapStore.shutdown()
    }
}
