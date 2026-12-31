import Foundation

/// Errors thrown by `IBTransport` implementations.
public enum IBTransportError: Error, Sendable, Equatable {
    case notConnected
    case alreadyConnected
    case connectionClosed
    case connectionRefused(String)
    case timedOut
    /// No computer of this name was found.
    case unknownName
    /// There is no way to the address, or macOS does not let Keel use the local network.
    case noWay
    case ioFailure(String)
    /// An open connection ended with an error of the system: its kind and its number, as `posix 54`, and never an address.
    case ended(system: String)
}

/// Errors thrown by `KeelWire` framing, handshake, classic NUL-field, and binary Protobuf codecs.
public enum IBWireError: Error, Sendable, Equatable {
    case emptyFrame
    case frameTooLarge(length: Int, maxLength: Int)
    case unexpectedEOF(remainingBytes: Int)
    case invalidAPIMagicHeader(Data)
    case invalidHandshakeVersionRange(min: Int, max: Int)
    case malformedHandshakeBanner(String)
    case truncatedMessageHeader
    case invalidMessageId(Int)
    case protobufUnsupportedForServerVersion(messageId: Int, serverVersion: Int)
    case unterminatedClassicField
    case classicFieldOutOfBounds
    case invalidClassicCharacter(field: String)
    case invalidClassicUTF8
    case invalidClassicInteger(String)
    case invalidClassicDouble(String)
    case invalidClassicBoolean(String)
    case invalidProtoFieldNumber(Int)
    case invalidProtoWireType(UInt8)
    case unexpectedProtoWireType(expected: UInt8, actual: UInt8)
    case malformedProtoVarint
    case protoIntegerOutOfRange(UInt64)
    case truncatedProtoField
    case negativeProtoLength(Int64)
    case invalidProtoUTF8
    case unsupportedProtoGroupWireType(UInt8)
    case protoRecursionLimitExceeded(maxDepth: Int)
}

/// What the system saw of a connection between two moments, whether or not Keel has read it yet (`A246`).
public struct IBTransportArrivals: Sendable, Equatable {
    public var bytes: Int
    public var packets: Int
    /// Bytes of Keel that had to be sent once more, because nobody confirmed them.
    public var bytesResent: Int

    public init(bytes: Int, packets: Int, bytesResent: Int) {
        self.bytes = bytes
        self.packets = packets
        self.bytesResent = bytesResent
    }
}

/// Byte-stream transport boundary for IB Gateway wire sessions (`PLAN.md` §1.1, `T09`; rule 13).
///
/// `SocketTransport` of `KeelGateway` and in-memory `MockTransport` pipes conform to
/// this single byte-stream protocol so `KeelWire` and `KeelIB` operate exclusively on `Data` chunks.
public protocol IBTransport: Sendable {
    /// Whether this transport endpoint is currently open for sending and receiving bytes.
    var isConnected: Bool { get async }

    /// Opens the underlying byte stream if not yet connected.
    func connect() async throws

    /// Writes `data` in order onto the outbound byte stream.
    func send(_ data: Data) async throws

    /// Reads the next non-empty chunk of bytes from the inbound byte stream, or returns `nil` on clean EOF.
    func receive() async throws -> Data?

    /// Closes this endpoint of the byte stream and wakes any suspended `receive()` call cleanly.
    func close() async

    /// Begins to count what arrives.
    func beginArrivals() async

    /// What arrived since `beginArrivals()`, or `nil` when nobody knows.
    func arrivals() async -> IBTransportArrivals?
}

extension IBTransport {
    public func beginArrivals() async {}
    public func arrivals() async -> IBTransportArrivals? { nil }

    /// Convenience helper writing a sequence of `UInt8` bytes onto the transport.
    public func send(_ bytes: some Sequence<UInt8>) async throws {
        try await send(Data(bytes))
    }

    /// Exposes incoming non-empty byte chunks as an `AsyncThrowingStream<Data, any Error>` ending at EOF (`receive() == nil`).
    public func incomingChunks() -> AsyncThrowingStream<Data, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    while !Task.isCancelled {
                        guard let chunk = try await self.receive() else {
                            continuation.finish()
                            return
                        }
                        continuation.yield(chunk)
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
