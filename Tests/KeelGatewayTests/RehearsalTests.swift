import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock
@testable import KeelStorage

/// The first of the ports of a real Gateway: no test writes one down, and none is opened.
private let realPorts = Rehearsal.gatewayPorts.sorted()

private func environment(_ word: String?, clock: String? = nil, hand: String? = "/hand", readOnly: String? = nil) -> [String: String] {
    ["KEEL_TEST_REHEARSAL": word, "KEEL_TEST_CLOCK": clock, "KEEL_HAND": hand, "KEEL_READ_ONLY": readOnly].compactMapValues { $0 }
}

private func eastern(_ day: Int, _ hour: Int, _ minute: Int, month: Int = 12) -> Date {
    TradeDate(year: 2026, month: month, day: day).easternDate(minuteOfDay: hour * 60 + minute)
}

@Suite("A77: who may do what in a rehearsal")
struct RehearsalGuardTests {
    @Test("The words count only for a copy of the hidden hand, and a port of a real Gateway is none")
    func words() throws {
        #expect(realPorts.count == 4)
        #expect(Rehearsal(environment: environment("50123", hand: nil)) == nil)
        #expect(Rehearsal(environment: environment("50123", hand: "")) == nil)
        #expect(Rehearsal(environment: environment(nil, clock: "2026-12-22T10:30")) == nil, "The clock alone is no rehearsal.")
        let reading = try #require(Rehearsal(environment: environment("50123")))
        #expect(reading.port == 50_123 && !reading.maySend && reading.clock == nil)
        #expect(try #require(Rehearsal(environment: environment("50123 orders"))).maySend)
        #expect(try #require(Rehearsal(environment: environment("50123 orders", readOnly: "1"))).maySend == false)
        for word in realPorts.map({ "\($0) orders" }) + ["", "orders", "50123 orders now", "50123 yes", "80 orders", "x"] {
            let run = try #require(Rehearsal(environment: environment(word, clock: "2026-12-22T10:30")), "The word is there, so it is a rehearsal.")
            #expect(!run.maySend && run.clock == nil, "\(word)")
            for port in realPorts + [0, 80, 50_123] {
                #expect(!run.admits(GatewayPlace(host: Rehearsal.host, port: port, clientId: 41)), "\(word) reaches \(port)")
            }
        }
    }

    @Test("One place and no other")
    func place() throws {
        let run = try #require(Rehearsal(environment: environment("50123 orders")))
        #expect(run.admits(GatewayPlace(host: "127.0.0.1", port: 50_123, clientId: 41)))
        for host in ["localhost", "192.0.2.7", "gateway.example", "::1", "127.0.0.2", ""] {
            #expect(!run.admits(GatewayPlace(host: host, port: 50_123, clientId: 41)), "\(host)")
        }
        for port in realPorts + [50_124] { #expect(!run.admits(GatewayPlace(host: "127.0.0.1", port: port, clientId: 41))) }
    }

    @Test("Every copy of the hand only reads, but for a rehearsal with orders")
    @MainActor func forced() {
        #expect(AppDelegate.isForcedToRead(by: environment(nil)))
        #expect(AppDelegate.isForcedToRead(by: environment("50123")))
        #expect(AppDelegate.isForcedToRead(by: environment("50123 orders", readOnly: "1")))
        #expect(AppDelegate.isForcedToRead(by: environment("\(realPorts[0]) orders")))
        #expect(!AppDelegate.isForcedToRead(by: environment("50123 orders")))
        #expect(!AppDelegate.isForcedToRead(by: environment("50123 orders", hand: nil)), "Without the hand the words mean nothing at all.")
    }

    @Test("The clock starts at the moment, and two programs that read the same word agree")
    func clock() throws {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        let begun = try #require(Rehearsal.start(from: "2026-12-22T10:30", now: now))
        #expect(begun.shown == eastern(22, 10, 30) && begun.at == now)
        let word = Rehearsal.word(for: begun)
        #expect(word == "2026-12-22T10:30:00@1798000000.000")
        // Three seconds later another program reads it.
        let later = now.addingTimeInterval(3)
        let run = try #require(Rehearsal.start(from: word, now: later))
        let (one, two) = (Rehearsal.clock(from: begun, now: now).now, Rehearsal.clock(from: run, now: later).now)
        #expect(abs(two.timeIntervalSince(one) - 3) < 1)
        for wrong in ["", "10:30", "2026-12-22", "2026-13-22T10:30", "2026-12-22T24:00", "2026-12-22T10:30@", "2026-12-22T10:30@x", "2026-12-22T10:30@1@2"] {
            #expect(Rehearsal.start(from: wrong, now: now) == nil, "\(wrong)")
        }
    }

    static func connects(_ rehearsal: Rehearsal?, host: String = Rehearsal.host, port: Int) async -> (error: BrokerError?, broker: any KeelBroker & BrokerGatewayControl) {
        let broker = GatewayMarket.broker(
            place: GatewayPlace(host: host, port: port, clientId: 41), isReadOnly: false, isForced: rehearsal?.maySend != true, autoReconnect: false,
            clock: SystemClock(), log: .silent, rehearsal: rehearsal
        )
        do { try await broker.connect() } catch { return (error as? BrokerError, broker) }
        return (nil, broker)
    }

    @Test("A copy that may send refuses another host and another port, and hears why")
    func otherPlaces() async throws {
        let listener = try await SocketListener(.silent)
        defer { Task { await listener.end() } }
        let run = try #require(Rehearsal(environment: environment("\(listener.port) orders")))
        for (host, port) in [("gateway.test", listener.port), (Rehearsal.host, listener.port == 50_123 ? 50_124 : 50_123)] + realPorts.map({ (Rehearsal.host, $0) }) {
            #expect(await Self.connects(run, host: host, port: port).error == .gatewayProblem(.notPaper))
        }
    }

    @Test("A copy that may send stays only with the one account of every rehearsal, alone or with the second one of the word two", arguments: ["DU0000000", "DU0000001", "U0000000", "DU0000000,DU0000001"])
    func otherAccounts(_ accounts: String) async throws {
        let isInvented = ["DU0000000", "DU0000000,DU0000001"].contains(accounts)
        let scenario = WireScenarioBuilder.paperDay()
        let gateway = MockGateway(scenario, clock: SystemClock(), limits: .none)
        if accounts != "DU0000000" { await gateway.setAccountsList(accounts) }
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let run = try #require(Rehearsal(environment: environment("\(listener.port) orders")))
        let (error, broker) = await Self.connects(run, port: listener.port)
        #expect(error == (isInvented ? nil : .gatewayProblem(.notPaper)))
        #expect(await broker.connectionState().isConnected == isInvented)
        await broker.disconnect()
        await listener.end()
        await gateway.shutDown()
    }
}

@Suite("A118: the invented accounts count only in a rehearsal with orders")
struct InventedAccountsTests {
    @Test("The usual rule lets both of them in as paper accounts, so the exception opens nothing that is shut otherwise")
    func narrower() throws {
        for name in Rehearsal.accounts { #expect(try AccountNumber(name).mode == .paper) }
    }

    /// `nil` is every run that a person opens; without the hand the same words mean nothing.
    @Test("Without the hidden hand, and in a copy that only reads, the usual rule holds: any paper login, and never one with a live account", arguments: [
        ("DU0000001", true), ("DU0000000,DU0000002", true), ("DU0000000,U0000000", false), ("U0000001", false)
    ])
    func usualRule(_ accounts: String, _ isPaper: Bool) async throws {
        for (word, hand) in [("orders", nil), ("", "/hand"), ("orders", "/hand")] as [(String, String?)] {
            let gateway = MockGateway(WireScenarioBuilder.paperDay(), clock: SystemClock(), limits: .none)
            await gateway.setAccountsList(accounts)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            let words = environment("\(listener.port) \(word)".trimmingCharacters(in: .whitespaces), hand: hand)
            let run = Rehearsal(environment: words)
            #expect((run != nil) == (hand != nil) && run?.maySend ?? false == (hand != nil && word == "orders"))
            let (error, broker) = await RehearsalGuardTests.connects(run, port: listener.port)
            // None of these logins is the one of a rehearsal.
            let isLetIn = isPaper && run?.maySend != true
            #expect(error == (isLetIn ? nil : .gatewayProblem(.notPaper)), "\(accounts), \(words)")
            #expect(await broker.connectionState().isConnected == isLetIn, "\(accounts), \(words)")
            await broker.disconnect()
            await listener.end()
            await gateway.shutDown()
        }
    }
}

@Suite("A77: the program of a rehearsal", .serialized)
struct RehearsalProgramTests {
    private static let program: URL = {
        var image = Dl_info()
        dladdr(#dsohandle, &image)
        var folder = URL(filePath: String(cString: image.dli_fname))
        var program = folder
        repeat {
            folder.deleteLastPathComponent()
            program = folder.appending(path: "KeelRehearsal")
        } while !FileManager.default.isExecutableFile(atPath: program.path(percentEncoded: false)) && folder.pathComponents.count > 2
        return program
    }()

    private static func start(_ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = program
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    private static func ends(_ process: Process, within seconds: Double) async -> Bool {
        let limit = ContinuousClock.now + .seconds(seconds)
        while process.isRunning, ContinuousClock.now < limit { try? await Task.sleep(for: .milliseconds(20)) }
        defer { if process.isRunning { process.terminate() } }
        return !process.isRunning
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "keel-a77-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test("Nobody listens at a port of a real Gateway or at another address, and it is said before there is a socket")
    func refusals() async throws {
        for port in realPorts {
            #expect(SocketListener.refusal(host: Rehearsal.host, port: port) != nil)
            await #expect(throws: IBTransportError.self) { _ = try await SocketListener(.silent, port: port) }
        }
        for host in ["0.0.0.0", "localhost", "192.0.2.7", "::", ""] {
            #expect(SocketListener.refusal(host: host, port: 0) != nil, "\(host)")
            await #expect(throws: IBTransportError.self) { _ = try await SocketListener(.silent, host: host) }
        }
        #expect(SocketListener.refusal(host: Rehearsal.host, port: 0) == nil)
        let known = ["--port-file", "/nowhere/port", "--for", "2"]
        for place in realPorts.map({ "127.0.0.1:\($0)" }) + ["0.0.0.0:0", "192.0.2.7:50123", "50123"] {
            #expect(throws: RehearsalPlan.Mistake.self, "\(place)") { try RehearsalPlan(arguments: known + ["--listen", place]) }
        }
        for wrong in [["--port-file", "x"], known + ["--at", "half past ten"], known + ["shout"], known + ["--ask", "x"], known + ["--client", "0"]] {
            #expect(throws: RehearsalPlan.Mistake.self, "\(wrong)") { try RehearsalPlan(arguments: wrong) }
        }
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let port = folder.appending(path: "port").path(percentEncoded: false)
        let refused = try Self.start(["--port-file", port, "--for", "\(getpid())", "--listen", "127.0.0.1:\(realPorts[0])"])
        #expect(await Self.ends(refused, within: 30))
        #expect(refused.terminationStatus == 2 && !FileManager.default.fileExists(atPath: port))
    }

    @Test("It writes its port, answers, and ends when the process ends that it was started for")
    func endsWithItsProcess() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func path(_ name: String) -> String { folder.appending(path: name).path(percentEncoded: false) }
        let other = Process()
        other.executableURL = URL(filePath: "/bin/sleep")
        other.arguments = ["300"]
        try other.run()
        defer { if other.isRunning { other.terminate() } }
        // The number comes later, in a file, as from open.sh.
        let program = try Self.start([
            "--port-file", path("port"), "--for", path("pid"), "--ask", path("ask"), "--answer", path("answer"), "--at", "2026-12-22T10:30"
        ])
        defer { if program.isRunning { program.terminate() } }
        let limit = ContinuousClock.now + .seconds(60)
        while !FileManager.default.fileExists(atPath: path("port")), program.isRunning, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(20)) }
        let lines = try String(contentsOfFile: path("port"), encoding: .utf8).split(separator: "\n").map(String.init)
        try #require(lines.count == 2)
        let port = try #require(Int(lines[0]))
        #expect(Rehearsal.isUsable(port))
        try "\(other.processIdentifier)\n".write(toFile: path("pid"), atomically: true, encoding: .utf8)

        let run = try #require(Rehearsal(environment: environment(lines[0], clock: lines[1])))
        let clock = try #require(run.clock)
        #expect(abs(clock.now.timeIntervalSince(eastern(22, 10, 30))) < 90)
        let broker = GatewayMarket.broker(
            place: GatewayPlace(host: Rehearsal.host, port: port, clientId: 41), isReadOnly: true, isForced: true, autoReconnect: false,
            clock: clock, log: .silent, rehearsal: run
        )
        try await broker.connect()
        #expect(await broker.positions(of: .sample).count == 12)
        await broker.disconnect()

        try "messages\nfaults".write(toFile: path("ask.new"), atomically: false, encoding: .utf8)
        #expect(rename(path("ask.new"), path("ask")) == 0)
        while !FileManager.default.fileExists(atPath: path("answer")), program.isRunning, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(20)) }
        let answer = try String(contentsOfFile: path("answer"), encoding: .utf8)
        #expect(answer.contains("changing: 0") && answer.contains("could not be read: 0") && answer.contains("rules of IB broken: 0"), "\(answer)")

        #expect(program.isRunning)
        other.terminate()
        #expect(await Self.ends(program, within: 30))
        #expect(program.terminationStatus == 0)
    }
}
