import Foundation
import KeelMock
import KeelWire
import Network
import Synchronization

/// The other end of a socket, on this Mac only and at a port that macOS picks. The one helper of the tests that listens (rule 13).
actor SocketListener {
    enum Manner: Sendable {
        /// Carries the bytes to and from a mock gateway, no more than so many at once.
        case gateway(MockGateway, atMost: Int)
        /// Takes the connection and says nothing.
        case silent
        /// Ends the connection as soon as it is there.
        case hangsUp
        /// Says this and ends.
        case says([UInt8])
        /// Sends back what it gets.
        case echoes
    }

    static let host = "127.0.0.1"

    let port: Int
    private let listener: NWListener
    private let connections = Connections()
    /// Ends when nobody listens any more.
    private nonisolated let ended: AsyncStream<Void>

    /// The connections that are open, reached from the queue of the listener.
    private final class Connections: Sendable {
        private let all = Mutex<[NWConnection]>([])
        func add(_ connection: NWConnection) { all.withLock { $0.append(connection) } }
        func end() {
            let open = all.withLock { all in
                defer { all = [] }
                return all
            }
            for connection in open { connection.cancel() }
        }
    }

    init(_ manner: Manner) async throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "keel.tests.listener")
        let connections = self.connections
        listener.newConnectionHandler = { connection in
            connections.add(connection)
            connection.start(queue: queue)
            Task { await Self.serve(connection, manner) }
        }
        let (ready, teller) = AsyncStream.makeStream(of: Bool.self)
        let (ended, last) = AsyncStream.makeStream(of: Void.self)
        self.ended = ended
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: teller.yield(true)
            case .failed, .cancelled:
                teller.yield(false)
                last.finish()
            default: break
            }
        }
        listener.start(queue: queue)
        var isReady = false
        for await answer in ready {
            isReady = answer
            break
        }
        guard isReady, let port = listener.port else { throw IBTransportError.ioFailure("the test cannot listen") }
        self.port = Int(port.rawValue)
    }

    /// A port of this Mac at which nobody listens: one that was given back.
    static func freePort() async throws -> Int {
        let listener = try await SocketListener(.silent)
        let port = listener.port
        await listener.end()
        // The port is free once macOS has taken the listener down.
        for await _ in listener.ended {}
        return port
    }

    func dropConnections() { connections.end() }

    func end() {
        listener.cancel()
        connections.end()
    }

    private static func serve(_ connection: NWConnection, _ manner: Manner) async {
        switch manner {
        case .silent: break
        case .hangsUp: connection.cancel()
        case .says(let bytes):
            await write(Data(bytes), to: connection)
            connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        case .echoes: while let data = await read(from: connection) { await write(data, to: connection) }
        case .gateway(let gateway, let atMost):
            guard let inner = try? await gateway.openTransport() else { return connection.cancel() }
            let out = Task {
                while let data = try? await inner.receive() {
                    var rest = data[...]
                    while !rest.isEmpty {
                        await write(Data(rest.prefix(atMost)), to: connection)
                        rest = rest.dropFirst(atMost)
                    }
                }
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
            while let data = await read(from: connection) { try? await inner.send(data) }
            await inner.close()
            await out.value
        }
    }

    private static func write(_ data: Data, to connection: NWConnection) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in done.resume() })
        }
    }

    private static func read(from connection: NWConnection) async -> Data? {
        await withCheckedContinuation { (done: CheckedContinuation<Data?, Never>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                done.resume(returning: data?.isEmpty == false ? data : nil)
            }
        }
    }
}
