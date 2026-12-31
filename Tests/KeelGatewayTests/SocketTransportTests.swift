import Foundation
import Testing
import KeelDomain
@testable import KeelGateway
import KeelIB
import KeelMock
import KeelRehearsalKit
import KeelStorage
import KeelTestSupport
import KeelWire

/// The socket, on this Mac only (`H01`).
@Suite("H01: the socket to IB Gateway", .timeLimit(.minutes(1)))
struct SocketTransportTests {
    private static func transport(_ port: Int, clock: any KeelClock = SystemClock()) -> SocketTransport {
        SocketTransport(host: SocketListener.host, port: port, clock: clock)
    }

    /// The error of `body`, after it was searched for the address.
    private static func error(of body: () async throws -> Void) async -> (any Error)? {
        do {
            try await body()
            return nil
        } catch {
            var dumped = ""
            dump(error, to: &dumped)
            for text in ["\(error)", String(reflecting: error), error.localizedDescription, dumped] {
                #expect(!text.contains(SocketListener.host) && !text.contains("localhost"), "\(text)")
            }
            return error
        }
    }

    private static func everything(from transport: SocketTransport) async throws -> Data {
        var all = Data()
        while let chunk = try await transport.receive() { all.append(chunk) }
        return all
    }

    // MARK: - Bytes

    @Test("Bytes keep their order, however many go out at once")
    func order() async throws {
        let listener = try await SocketListener(.echoes)
        let transport = Self.transport(listener.port)
        #expect(await !transport.isConnected)
        try await transport.connect()
        #expect(await transport.isConnected)
        var sent = Data()
        for number in 0..<400 {
            let piece = Data(repeating: UInt8(number % 251), count: 1 + number % 97)
            sent.append(piece)
            try await transport.send(piece)
        }
        var back = Data()
        while back.count < sent.count, let chunk = try await transport.receive() { back.append(chunk) }
        #expect(back == sent)
        await transport.close()
        await listener.end()
    }

    @Test("The other side says something and ends: everything arrives, then the end")
    func endAfterBytes() async throws {
        let listener = try await SocketListener(.says(Array(1...200)))
        let transport = Self.transport(listener.port)
        try await transport.connect()
        #expect(try await Self.everything(from: transport) == Data(1...200))
        #expect(try await transport.receive() == nil)
        #expect(await !transport.isConnected)
        await listener.end()
    }

    @Test("Closing wakes who reads, and a socket is used once")
    func closeWhileReading() async throws {
        let listener = try await SocketListener(.silent)
        let transport = Self.transport(listener.port)
        try await transport.connect()
        let reading = Task { try await transport.receive() }
        try await Task.sleep(for: .milliseconds(30))
        await transport.close()
        #expect(try await reading.value == nil)
        #expect(await Self.error { try await transport.send(Data([1])) } as? IBTransportError == .notConnected)
        #expect(await Self.error { try await transport.connect() } as? IBTransportError == .connectionClosed)
        await listener.end()
    }

    @Test("Who stops waiting for bytes is let go")
    func cancelledReading() async throws {
        let listener = try await SocketListener(.silent)
        let transport = Self.transport(listener.port)
        try await transport.connect()
        let reading = Task { try await transport.receive() }
        try await Task.sleep(for: .milliseconds(30))
        reading.cancel()
        await #expect(throws: CancellationError.self) { try await reading.value }
        await transport.close()
        await listener.end()
    }

    // MARK: - What arrived (`A246`)

    @Test("Bytes that nobody has read yet are counted, and a Gateway that only confirms ours has sent none")
    func arrivals() async throws {
        let listener = try await SocketListener(.echoes)
        let transport = Self.transport(listener.port)
        #expect(await transport.arrivals() == nil)
        try await transport.connect()
        #expect(await transport.arrivals() == nil, "Nobody began to count.")
        await transport.beginArrivals()
        try await transport.send(Data(repeating: 7, count: 500))
        try await Task.sleep(for: .milliseconds(300))
        let unread = try #require(await transport.arrivals())
        #expect(unread.bytes == 500 && unread.packets > 0, "\(unread)")
        #expect(await transport.arrivals() == nil, "One count, one answer.")
        await transport.close()
        #expect(await transport.arrivals() == nil)
        await listener.end()

        let silent = try await SocketListener(.silent)
        let other = Self.transport(silent.port)
        try await other.connect()
        await other.beginArrivals()
        try await other.send(Data(repeating: 7, count: 500))
        try await Task.sleep(for: .milliseconds(300))
        let nothing = try #require(await other.arrivals())
        #expect(nothing.bytes == 0, "\(nothing)")
        await other.close()
        await silent.end()
    }

    // MARK: - Attempts that fail

    @Test("Nobody listens: refused, at once")
    func refused() async throws {
        let transport = Self.transport(try await SocketListener.freePort())
        let began = Date()
        let error = await Self.error { try await transport.connect() }
        guard case .connectionRefused? = error as? IBTransportError else { Issue.record("\(String(describing: error))"); return }
        #expect(Date().timeIntervalSince(began) < 5)
        #expect(await !transport.isConnected)
    }

    @Test("No port, no name")
    func nowhere() async throws {
        #expect(await Self.error { try await Self.transport(0).connect() } != nil)
        #expect(await Self.error { try await Self.transport(70_000).connect() } != nil)
        let nameless = SocketTransport(host: "", port: 9, clock: SystemClock())
        #expect(await Self.error { try await nameless.connect() } as? IBTransportError == .unknownName)
    }

    @Test("A name with two addresses, and the Gateway listens at one of them")
    func twoAddresses() async throws {
        let listener = try await SocketListener(.echoes)
        let transport = SocketTransport(host: "localhost", port: listener.port, clock: SystemClock())
        try await transport.connect()
        #expect(await transport.isConnected)
        await transport.close()
        await listener.end()
    }

    @Test("Given up or closed while the way is opened: it ends, whatever had been reached", arguments: [true, false])
    func givenUp(_ isClosed: Bool) async throws {
        let listener = try await SocketListener(.silent)
        for _ in 0..<20 {
            let transport = Self.transport(listener.port)
            let connecting = Task { try await transport.connect() }
            await Task.yield()
            if isClosed { await transport.close() } else { connecting.cancel() }
            let result = await connecting.result
            if case .failure(let error) = result { #expect(error is CancellationError || error as? IBTransportError == .connectionClosed, "\(error)") }
            if isClosed { #expect(await !transport.isConnected) }
            await transport.close()
        }
        await listener.end()
    }

    @Test("What the system says becomes a reason: a refusal ends the attempt, a missing way is waited for")
    func verdicts() {
        #expect(SocketTransport.verdict(posix: ECONNREFUSED) == .ends(.connectionRefused("nobody listens at this port")))
        #expect(SocketTransport.verdict(posix: ECONNRESET) == .ends(.connectionClosed))
        #expect(SocketTransport.verdict(posix: ETIMEDOUT) == .waits(.timedOut))
        for code in [EHOSTUNREACH, ENETUNREACH, ENETDOWN, EPERM, EACCES] { #expect(SocketTransport.verdict(posix: code) == .waits(.noWay)) }
        #expect(SocketTransport.verdict(dns: -65_554, isLocalName: false) == .ends(.unknownName))
        #expect(SocketTransport.verdict(dns: -65_538, isLocalName: true) == .waits(.unknownName))
        #expect(SocketTransport.verdict(dns: -65_570, isLocalName: true) == .waits(.noWay))
    }

    // MARK: - A whole connection

    private static func broker(_ port: Int, clock: any KeelClock, log: KeelLog = .silent) -> any KeelBroker & BrokerGatewayControl {
        GatewayMarket.broker(
            place: GatewayPlace(host: SocketListener.host, port: port, clientId: 41), isReadOnly: true, isForced: false, autoReconnect: false,
            clock: clock, log: log
        )
    }

    @Test("Positions and a chart over the socket, in pieces of any size", arguments: [1, 7, 1_000, 65_536])
    func wholeConnection(_ atMost: Int) async throws {
        let scenario = WireScenarioBuilder.paperDay()
        // The clock of the mock and of Keel is the same, and goes on like a real one.
        let clock = TestClock(now: scenario.moment)
        let ticker = Task { while (try? await Task.sleep(for: .milliseconds(5))) != nil { clock.advance(by: .milliseconds(5)) } }
        let gateway = MockGateway(scenario, clock: clock, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: atMost))
        let broker = Self.broker(listener.port, clock: clock)
        try await broker.connect()
        #expect(await broker.connectionState().isConnected)
        #expect(await broker.positions(of: .sample).count == 8)
        let bars = try await broker.barAnswer(contract: .stock("AAPL"), interval: .minute5, query: BarQuery(maxCount: 20), extendedHours: true, keepUpToDate: false)
        #expect(!bars.bars.isEmpty)
        #expect(await gateway.connectedClients == [41])
        #expect(await gateway.wireFaults == [])
        await broker.disconnect()
        await listener.end()
        await gateway.shutDown()
        ticker.cancel()
    }

    @Test("Refused, ended at once, ended in the middle of a message: each with its reason and without the address")
    func problems() async throws {
        let closed = Self.broker(try await SocketListener.freePort(), clock: SystemClock())
        #expect(await Self.error { try await closed.connect() } as? BrokerError == .gatewayProblem(.refused))
        #expect(await closed.gatewayInfo().problem == .refused)
        for manner in [SocketListener.Manner.hangsUp, .says([0, 0, 0, 40, 50, 50])] {
            let listener = try await SocketListener(manner)
            let broker = Self.broker(listener.port, clock: SystemClock())
            #expect(await Self.error { try await broker.connect() } as? BrokerError == .gatewayProblem(.endedAtOnce))
            await listener.end()
        }
    }

    @Test("Neither the log nor what the person is told holds the address, whether a connection fails, works or breaks")
    func noAddressInTheLog() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "keel-h01-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(
            rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"), macClock: SystemClock(),
            limits: LogLimits(longestWait: .seconds(60))
        )
        let closed = Self.broker(try await SocketListener.freePort(), clock: SystemClock(), log: writer.log)
        _ = await Self.error { try await closed.connect() }

        let scenario = WireScenarioBuilder.paperDay()
        let clock = TestClock(now: scenario.moment)
        let ticker = Task { while (try? await Task.sleep(for: .milliseconds(5))) != nil { clock.advance(by: .milliseconds(5)) } }
        let gateway = MockGateway(scenario, clock: clock, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: 1_000))
        let broker = Self.broker(listener.port, clock: clock, log: writer.log)
        try await broker.connect()
        await listener.end()
        while await broker.connectionState().isConnected { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await broker.gatewayInfo().problem != .endedAtOnce, "It stood: only an attempt ends at once (A94).")
        await broker.disconnect()
        await gateway.shutDown()
        ticker.cancel()
        writer.end(why: "test")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        let texts = files.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
        #expect(texts.contains { $0.contains("no-connection") })
        #expect(!texts.contains { $0.contains(SocketListener.host) })
    }

    @Test("A Gateway that takes the connection and says nothing: no answer, after the limit")
    func noAnswer() async throws {
        let listener = try await SocketListener(.silent)
        let clock = TestClock()
        let broker = Self.broker(listener.port, clock: clock)
        let connecting = Task { await Self.error { try await broker.connect() } }
        let ticker = Task { while (try? await Task.sleep(for: .milliseconds(10))) != nil { clock.advance(seconds: 0.2) } }
        #expect(await connecting.value as? BrokerError == .gatewayProblem(.noAnswer))
        ticker.cancel()
        await listener.end()
    }
}
