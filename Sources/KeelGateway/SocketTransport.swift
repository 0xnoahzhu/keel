import Foundation
import KeelDomain
import KeelWire
import Network

/// The bytes between Keel and an IB Gateway, over TCP. The only file of Keel with networking code (rule 13).
///
/// It is used once: after `close()`, or after the other side has ended, a new connection needs a new one. No error holds the address:
/// what the system says about an error can name it, so only the kind of the error is handed on.
public actor SocketTransport: IBTransport {
    /// Why an attempt is not through.
    enum Verdict: Equatable {
        /// It is over.
        case ends(IBTransportError)
        /// It may still work, for example when macOS asks the person about the local network. If not, this is why.
        case waits(IBTransportError)
    }

    private enum Sign: Sendable {
        case ready
        case trouble(Verdict)
        case cancelled
        case timeIsUp
    }

    private enum Stage { case fresh, opening, open, closed }

    /// How long one attempt may take in all.
    public static let attemptSeconds: TimeInterval = 10
    /// How long the system may take to say what arrived.
    private static let reportSeconds: TimeInterval = 1

    private let host: String
    private let port: Int
    private let clock: any KeelClock
    private let attemptSeconds: TimeInterval
    private let queue = DispatchQueue(label: "app.nevorix.keel.gateway")
    private var stage = Stage.fresh
    private var connection: NWConnection?
    private var hasEnded = false
    private var report: NWConnection.PendingDataTransferReport?

    public init(host: String, port: Int, clock: any KeelClock, attemptSeconds: TimeInterval = SocketTransport.attemptSeconds) {
        self.host = host
        self.port = port
        self.clock = clock
        self.attemptSeconds = attemptSeconds
    }

    deinit { connection?.cancel() }

    public var isConnected: Bool { stage == .open && !hasEnded }

    // MARK: - Opening

    public func connect() async throws {
        switch stage {
        case .fresh: break
        case .opening, .open: throw IBTransportError.alreadyConnected
        case .closed: throw IBTransportError.connectionClosed
        }
        guard !host.isEmpty else { throw IBTransportError.unknownName }
        guard let number = UInt16(exactly: port), number > 0, let port = NWEndpoint.Port(rawValue: number) else {
            throw IBTransportError.ioFailure("no such port")
        }
        let tcp = NWProtocolTCP.Options()
        // An order is a few bytes and leaves at once.
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        // The address is told to nobody but the Gateway.
        parameters.preferNoProxies = true
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: parameters)
        self.connection = connection
        stage = .opening

        let isLocalName = host.lowercased().hasSuffix(".local")
        let (signs, teller) = AsyncStream.makeStream(of: Sign.self)
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: teller.yield(.ready)
            case .waiting(let error): teller.yield(.trouble(Self.verdict(on: error, isLocalName: isLocalName, isFinal: false)))
            case .failed(let error): teller.yield(.trouble(Self.verdict(on: error, isLocalName: isLocalName, isFinal: true)))
            case .cancelled: teller.yield(.cancelled)
            case .setup, .preparing: break
            @unknown default: break
            }
        }
        let limit = Task { [clock, attemptSeconds] in
            guard (try? await clock.sleep(seconds: attemptSeconds)) != nil else { return }
            teller.yield(.timeIsUp)
        }
        defer {
            limit.cancel()
            connection.stateUpdateHandler = nil
            teller.finish()
        }
        connection.start(queue: queue)

        var reason = IBTransportError.timedOut
        for await sign in signs {
            // Somebody closed it meanwhile.
            guard stage == .opening else { break }
            switch sign {
            case .ready:
                stage = .open
                return
            case .trouble(.waits(let why)): reason = why
            case .trouble(.ends(let why)):
                close()
                throw why
            case .timeIsUp:
                close()
                throw reason
            case .cancelled:
                close()
                throw IBTransportError.connectionClosed
            }
        }
        close()
        try Task.checkCancellation()
        throw IBTransportError.connectionClosed
    }

    private static func verdict(on error: NWError, isLocalName: Bool, isFinal: Bool) -> Verdict {
        let verdict: Verdict = switch error {
        case .posix(let code): Self.verdict(posix: code.rawValue)
        case .dns(let code): Self.verdict(dns: code, isLocalName: isLocalName)
        default: .ends(.ioFailure("the connection failed"))
        }
        if isFinal, case .waits(let why) = verdict { return .ends(why) }
        return verdict
    }

    static func verdict(posix code: Int32) -> Verdict {
        switch code {
        case ECONNREFUSED: .ends(.connectionRefused("nobody listens at this port"))
        case ECONNRESET, ECONNABORTED, EPIPE, ENOTCONN: .ends(.connectionClosed)
        case ETIMEDOUT: .waits(.timedOut)
        // No network, no way to that computer, or no leave of macOS for the local network: the person may be reading its question.
        default: .waits(.noWay)
        }
    }

    static func verdict(dns code: Int32, isLocalName: Bool) -> Verdict {
        // kDNSServiceErr_NoSuchName, _NoSuchRecord. A computer in the local network can take a moment to answer to its name.
        guard code == -65_538 || code == -65_554 else { return .waits(code == -65_570 ? .noWay : .unknownName) }
        return isLocalName ? .waits(.unknownName) : .ends(.unknownName)
    }

    // MARK: - Bytes

    public func send(_ data: Data) async throws {
        guard stage == .open, let connection else { throw IBTransportError.notConnected }
        guard !data.isEmpty else { return }
        // Nothing waits before the bytes are handed over, so they leave in the order of the calls.
        let error = await withCheckedContinuation { (continuation: CheckedContinuation<NWError?, Never>) in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0) })
        }
        if let error { throw stage == .closed ? IBTransportError.connectionClosed : Self.failure(error) }
    }

    public func receive() async throws -> Data? {
        switch stage {
        case .fresh, .opening: throw IBTransportError.notConnected
        case .closed: return nil
        case .open: break
        }
        guard !hasEnded, let connection else { return nil }
        // Who stops reading in the middle would lose bytes: the connection is of no use after that.
        let (data, isLast, error) = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<(Data?, Bool, NWError?), Never>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isLast, error in
                    continuation.resume(returning: (data, isLast, error))
                }
            }
        } onCancel: {
            connection.cancel()
        }
        if isLast || error != nil { hasEnded = true }
        if let data, !data.isEmpty { return data }
        try Task.checkCancellation()
        guard stage == .open, let error else { return nil }
        throw Self.failure(error)
    }

    // MARK: - What arrived

    // `async` like the one of the protocol: otherwise a call on this type finds the empty one of `IBTransport`.
    public func beginArrivals() async {
        report = stage == .open ? connection?.startDataTransferReport() : nil
    }

    public func arrivals() async -> IBTransportArrivals? {
        guard let report else { return nil }
        self.report = nil
        let (answers, teller) = AsyncStream.makeStream(of: IBTransportArrivals?.self)
        report.collect(queue: queue) { report in
            let path = report.aggregatePathReport
            teller.yield(IBTransportArrivals(
                bytes: Int(clamping: path.receivedTransportByteCount), packets: Int(clamping: path.receivedIPPacketCount),
                bytesResent: Int(clamping: path.retransmittedTransportByteCount)
            ))
        }
        let limit = Task { [clock] in
            guard (try? await clock.sleep(seconds: Self.reportSeconds)) != nil else { return }
            teller.yield(nil)
        }
        defer {
            limit.cancel()
            teller.finish()
        }
        for await answer in answers { return answer }
        return nil
    }

    /// The kind of the error and its number: enough to look it up, and nothing of the address.
    static func code(of error: NWError) -> String {
        switch error {
        case .posix(let code): "posix \(code.rawValue)"
        case .dns(let code): "dns \(code)"
        case .tls(let status): "tls \(status)"
        default: "network"
        }
    }

    private static func failure(_ error: NWError) -> IBTransportError {
        .ended(system: code(of: error))
    }

    public func close() {
        guard stage != .closed else { return }
        stage = .closed
        // Wakes who reads and who writes.
        connection?.cancel()
        connection = nil
        report = nil
    }
}
