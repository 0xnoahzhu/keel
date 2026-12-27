import Foundation
import KeelGateway
import KeelMock
import KeelWire
import Network
import Synchronization

/// The other end of a socket, on this Mac only and at a port that macOS picks. The one helper of the tests and of the rehearsal that
/// listens (rule 13).
package actor SocketListener {
    package enum Manner: Sendable {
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
        /// Reads one HTTP request, passes its bytes to the handler, sends the returned chunks, and optionally drops mid-stream (`A192`).
        case http(@Sendable (Data) async -> (chunks: [[UInt8]], abortConnection: Bool))
    }

    package static let host = Rehearsal.host

    /// Why nobody may listen there, or `nil`. It is asked before there is a socket. Port 0 lets macOS pick one.
    package static func refusal(host: String, port: Int) -> String? {
        guard host == Self.host else { return "it listens on \(Self.host) and nowhere else" }
        return port == 0 || Rehearsal.isUsable(port) ? nil : "port \(port) is not one to listen at"
    }

    package nonisolated let port: Int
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

    package init(_ manner: Manner, host: String = SocketListener.host, port wanted: Int = 0) async throws {
        if let reason = Self.refusal(host: host, port: wanted) { throw IBTransportError.ioFailure(reason) }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: UInt16(wanted)) ?? .any)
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
    package static func freePort() async throws -> Int {
        let listener = try await SocketListener(.silent)
        let port = listener.port
        await listener.end()
        // The port is free once macOS has taken the listener down.
        for await _ in listener.ended {}
        return port
    }

    package func dropConnections() { connections.end() }

    package func end() {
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
        case .http(let handler):
            var received = Data()
            while let chunk = await read(from: connection) {
                received.append(chunk)
                if received.range(of: Data("\r\n\r\n".utf8)) != nil || received.count > 65_536 {
                    break
                }
            }
            let reply = await handler(received)
            for chunk in reply.chunks {
                guard !chunk.isEmpty else { continue }
                await write(Data(chunk), to: connection)
            }
            if reply.abortConnection {
                connection.cancel()
            } else {
                connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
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
