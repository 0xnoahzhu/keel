import Foundation
import Synchronization
import KeelWire

/// Paired client/server in-memory `MockTransport` byte pipes (`PLAN.md` §1.1, `T09`; Rule 13: zero sockets).
public struct MockTransportPair: Sendable {
    public let client: MockTransport
    public let server: MockTransport

    public init(
        initiallyConnected: Bool = true,
        maxWriteChunkSize: Int? = nil
    ) {
        let pair = MockTransport.makePair(
            initiallyConnected: initiallyConnected,
            maxWriteChunkSize: maxWriteChunkSize
        )
        self.client = pair.client
        self.server = pair.server
    }
}

/// Deterministic in-memory byte-pipe transport conforming to `IBTransport` (`PLAN.md` §1.1, `T09`).
///
/// Backed by `Synchronization.Mutex` with zero blocking primitives:
/// - Writes on one endpoint enqueue chunks into the peer endpoint's inbound FIFO queue (or wake a suspended `receive()` immediately).
/// - Supports deterministic 1-byte / N-byte fragmentation (`setMaxWriteChunkSize`, `sendFragmented`), multi-frame coalescing (`sendCoalesced`),
///   clean TCP-like half/full close EOF draining, task cancellation, and scripted error injection for `KeelIB` reconnect tests.
public final class MockTransport: IBTransport, Sendable {
    fileprivate enum Side: Sendable {
        case client
        case server

        var peer: Side {
            switch self {
            case .client: return .server
            case .server: return .client
            }
        }
    }

    fileprivate struct ParkedReader: Sendable {
        let id: UInt64
        let continuation: CheckedContinuation<Data?, any Error>
    }

    fileprivate struct ChannelState: Sendable {
        var chunks: [Data] = []
        var head: Int = 0
        var writerClosed: Bool = false
        var readerClosed: Bool = false
        var injectedReadError: IBTransportError?
        var pendingWaiterIds: Set<UInt64> = []
        var parkedReader: ParkedReader?
        var readerObservers: [CheckedContinuation<Void, Never>] = []

        var bufferedChunkCount: Int {
            chunks.count - head
        }

        mutating func enqueue(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            chunks.append(chunk)
        }

        mutating func popChunk() -> Data? {
            guard head < chunks.count else {
                chunks.removeAll(keepingCapacity: true)
                head = 0
                return nil
            }
            let next = chunks[head]
            head += 1
            if head == chunks.count {
                chunks.removeAll(keepingCapacity: true)
                head = 0
            } else if head >= 256 && head * 2 >= chunks.count {
                chunks.removeSubrange(0..<head)
                head = 0
            }
            return next
        }
    }

    fileprivate struct EndpointState: Sendable {
        var isConnected: Bool
        var maxWriteChunkSize: Int?
        var nextConnectError: IBTransportError?
        var nextSendError: IBTransportError?
        var sentHistory: [Data] = []
        var bytesSent: Int = 0
        var bytesReceived: Int = 0
    }

    fileprivate struct SharedState: Sendable {
        var nextWaiterId: UInt64 = 1
        var clientToServer = ChannelState()
        var serverToClient = ChannelState()
        var clientEndpoint: EndpointState
        var serverEndpoint: EndpointState

        func endpoint(for side: Side) -> EndpointState {
            switch side {
            case .client: return clientEndpoint
            case .server: return serverEndpoint
            }
        }

        mutating func modifyEndpoint<R>(for side: Side, _ body: (inout EndpointState) throws -> R) rethrows -> R {
            switch side {
            case .client: return try body(&clientEndpoint)
            case .server: return try body(&serverEndpoint)
            }
        }

        mutating func modifyOutbound<R>(for side: Side, _ body: (inout ChannelState) throws -> R) rethrows -> R {
            switch side {
            case .client: return try body(&clientToServer)
            case .server: return try body(&serverToClient)
            }
        }

        mutating func modifyInbound<R>(for side: Side, _ body: (inout ChannelState) throws -> R) rethrows -> R {
            switch side {
            case .client: return try body(&serverToClient)
            case .server: return try body(&clientToServer)
            }
        }
    }

    fileprivate final class PipeBox: Sendable {
        let mutex: Mutex<SharedState>

        init(initiallyConnected: Bool, maxWriteChunkSize: Int?) {
            let clampedChunkSize = maxWriteChunkSize.map { max(1, $0) }
            var initial = SharedState(
                clientEndpoint: EndpointState(
                    isConnected: initiallyConnected,
                    maxWriteChunkSize: clampedChunkSize
                ),
                serverEndpoint: EndpointState(
                    isConnected: initiallyConnected,
                    maxWriteChunkSize: clampedChunkSize
                )
            )
            if !initiallyConnected {
                initial.clientToServer.writerClosed = true
                initial.clientToServer.readerClosed = true
                initial.serverToClient.writerClosed = true
                initial.serverToClient.readerClosed = true
            }
            self.mutex = Mutex(initial)
        }
    }

    private let box: PipeBox
    private let side: Side

    private init(box: PipeBox, side: Side) {
        self.box = box
        self.side = side
    }

    /// Creates a connected (or disconnected when `initiallyConnected == false`) bidirectional `MockTransport` byte-pipe pair.
    public static func makePair(
        initiallyConnected: Bool = true,
        maxWriteChunkSize: Int? = nil
    ) -> (client: MockTransport, server: MockTransport) {
        let box = PipeBox(
            initiallyConnected: initiallyConnected,
            maxWriteChunkSize: maxWriteChunkSize
        )
        return (
            client: MockTransport(box: box, side: .client),
            server: MockTransport(box: box, side: .server)
        )
    }

    // MARK: - IBTransport Conformance

    public var isConnected: Bool {
        get async {
            isConnectedSync
        }
    }

    /// Synchronous snapshot of whether this endpoint is open.
    public var isConnectedSync: Bool {
        box.mutex.withLock { state in
            switch side {
            case .client: return state.clientEndpoint.isConnected
            case .server: return state.serverEndpoint.isConnected
            }
        }
    }

    public func connect() async throws {
        try Task.checkCancellation()
        try box.mutex.withLock { state in
            let connectErr = state.modifyEndpoint(for: side) { ep -> IBTransportError? in
                let err = ep.nextConnectError
                ep.nextConnectError = nil
                return err
            }
            if let connectErr {
                throw connectErr
            }
            state.modifyEndpoint(for: side) { ep in
                ep.isConnected = true
            }
            state.modifyOutbound(for: side) { ch in
                ch.writerClosed = false
            }
            state.modifyInbound(for: side) { ch in
                ch.readerClosed = false
            }
        }
    }

    public func send(_ data: Data) async throws {
        try Task.checkCancellation()
        let chunkLimit: Int? = try box.mutex.withLock { state in
            try validateReadyToSend(in: &state)
        }
        guard !data.isEmpty else { return }

        let slices: [Data]
        if let limit = chunkLimit, limit > 0, data.count > limit {
            var pieces: [Data] = []
            pieces.reserveCapacity((data.count + limit - 1) / limit)
            var index = data.startIndex
            while index < data.endIndex {
                let end = min(index + limit, data.endIndex)
                pieces.append(Data(data[index..<end]))
                index = end
            }
            slices = pieces
        } else {
            slices = [data]
        }
        try enqueueOutboundSlices(slices)
    }

    public func receive() async throws -> Data? {
        try Task.checkCancellation()

        enum ImmediateAction {
            case returnChunk(Data?)
            case throwError(any Error)
            case park(waiterId: UInt64)
        }

        let immediate: ImmediateAction = box.mutex.withLock { state in
            let ownEndpoint = state.endpoint(for: side)
            let peerBytesSent = state.endpoint(for: side.peer).bytesSent
            let candidateWaiterId = state.nextWaiterId

            enum InboundStep {
                case pop(Data)
                case park
                case done(ImmediateAction)
            }

            let step: InboundStep = state.modifyInbound(for: side) { inbound in
                if let err = inbound.injectedReadError {
                    inbound.injectedReadError = nil
                    return .done(.throwError(err))
                }
                if let buffered = inbound.popChunk() {
                    return .pop(buffered)
                }
                if !ownEndpoint.isConnected {
                    if inbound.writerClosed && inbound.readerClosed {
                        let neverTransferred = ownEndpoint.bytesReceived == 0 && peerBytesSent == 0
                        return .done(neverTransferred ? .throwError(IBTransportError.notConnected) : .returnChunk(nil))
                    }
                    return .done(.returnChunk(nil))
                }
                if inbound.writerClosed || inbound.readerClosed {
                    return .done(.returnChunk(nil))
                }
                inbound.pendingWaiterIds.insert(candidateWaiterId)
                return .park
            }

            switch step {
            case .pop(let buffered):
                state.modifyEndpoint(for: side) { $0.bytesReceived += buffered.count }
                return .returnChunk(buffered)
            case .park:
                state.nextWaiterId += 1
                return .park(waiterId: candidateWaiterId)
            case .done(let action):
                return action
            }
        }

        switch immediate {
        case .returnChunk(let chunk):
            return chunk
        case .throwError(let error):
            throw error
        case .park(let waiterId):
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, any Error>) in
                    enum ParkOutcome {
                        case parked(evicted: CheckedContinuation<Data?, any Error>?, observers: [CheckedContinuation<Void, Never>])
                        case resumeValue(Data?)
                        case resumeError(any Error)
                    }

                    let outcome: ParkOutcome = box.mutex.withLock { state in
                        let epConnected = state.endpoint(for: side).isConnected
                        let result: ParkOutcome = state.modifyInbound(for: side) { inbound in
                            guard inbound.pendingWaiterIds.remove(waiterId) != nil, !Task.isCancelled else {
                                return .resumeError(CancellationError())
                            }
                            if let err = inbound.injectedReadError {
                                inbound.injectedReadError = nil
                                return .resumeError(err)
                            }
                            if let buffered = inbound.popChunk() {
                                return .resumeValue(buffered)
                            }
                            if !epConnected || inbound.writerClosed || inbound.readerClosed {
                                return .resumeValue(nil)
                            }
                            let previous = inbound.parkedReader?.continuation
                            inbound.parkedReader = ParkedReader(id: waiterId, continuation: continuation)
                            let observers = inbound.readerObservers
                            inbound.readerObservers.removeAll()
                            return .parked(evicted: previous, observers: observers)
                        }
                        if case .resumeValue(.some(let chunk)) = result {
                            state.modifyEndpoint(for: side) { $0.bytesReceived += chunk.count }
                        }
                        return result
                    }

                    switch outcome {
                    case .parked(let evicted, let observers):
                        evicted?.resume(returning: nil)
                        for observer in observers {
                            observer.resume()
                        }
                    case .resumeValue(let chunk):
                        continuation.resume(returning: chunk)
                    case .resumeError(let error):
                        continuation.resume(throwing: error)
                    }
                }
            } onCancel: {
                let cancelledContinuation: CheckedContinuation<Data?, any Error>? = box.mutex.withLock { state in
                    state.modifyInbound(for: side) { inbound in
                        if inbound.pendingWaiterIds.remove(waiterId) != nil {
                            return nil
                        }
                        if let parked = inbound.parkedReader, parked.id == waiterId {
                            inbound.parkedReader = nil
                            return parked.continuation
                        }
                        return nil
                    }
                }
                cancelledContinuation?.resume(throwing: CancellationError())
            }
        }
    }

    public func close() async {
        closeNow()
    }

    /// `close()` for a caller that must not suspend: an actor closes in the same turn in which it wrote its last bytes.
    public func closeNow() {
        let waitersToWake: [CheckedContinuation<Data?, any Error>] = box.mutex.withLock { state in
            state.modifyEndpoint(for: side) { ep in
                ep.isConnected = false
            }
            var waiters: [CheckedContinuation<Data?, any Error>] = []

            state.modifyOutbound(for: side) { outbound in
                outbound.writerClosed = true
                if outbound.bufferedChunkCount == 0, let peerWaiter = outbound.parkedReader {
                    outbound.parkedReader = nil
                    waiters.append(peerWaiter.continuation)
                }
            }

            state.modifyInbound(for: side) { inbound in
                inbound.readerClosed = true
                if let ownWaiter = inbound.parkedReader {
                    inbound.parkedReader = nil
                    waiters.append(ownWaiter.continuation)
                }
            }

            return waiters
        }

        let observersToWake: [CheckedContinuation<Void, Never>] = box.mutex.withLock { state in
            state.modifyInbound(for: side) { inbound in
                let obs = inbound.readerObservers
                inbound.readerObservers.removeAll()
                return obs
            }
        }

        for waiter in waitersToWake {
            waiter.resume(returning: nil)
        }
        for observer in observersToWake {
            observer.resume()
        }
    }

    // MARK: - Fragmentation, Coalescing, & Fault-Injection Controls

    /// Sets or clears an automatic maximum byte count per outbound `send(_:)` chunk (`nil` disables automatic splitting).
    public func setMaxWriteChunkSize(_ maxBytes: Int?) {
        let normalized = maxBytes.map { max(1, $0) }
        box.mutex.withLock { state in
            state.modifyEndpoint(for: side) { ep in
                ep.maxWriteChunkSize = normalized
            }
        }
    }

    /// Splits `data` across explicit `chunkSizes` (cycling through `chunkSizes` until `data` is exhausted) and delivers each slice separately.
    public func sendFragmented(_ data: Data, chunkSizes: [Int]) async throws {
        try Task.checkCancellation()
        _ = try box.mutex.withLock { state in
            try validateReadyToSend(in: &state)
        }
        guard !data.isEmpty else { return }

        let sanitized = chunkSizes.filter { $0 > 0 }
        let pattern = sanitized.isEmpty ? [1] : sanitized
        var slices: [Data] = []
        var offset = data.startIndex
        var patternIndex = 0
        while offset < data.endIndex {
            let step = pattern[patternIndex % pattern.count]
            let end = min(offset + step, data.endIndex)
            slices.append(Data(data[offset..<end]))
            offset = end
            patternIndex += 1
        }
        try enqueueOutboundSlices(slices)
    }

    /// Concatenates `frames` into a single coalesced `Data` chunk delivered to the peer in one `receive()` read, bypassing `maxWriteChunkSize`.
    public func sendCoalesced(_ frames: [Data]) async throws {
        try Task.checkCancellation()
        _ = try box.mutex.withLock { state in
            try validateReadyToSend(in: &state)
        }
        let totalCount = frames.reduce(0) { $0 + $1.count }
        guard totalCount > 0 else { return }
        var combined = Data(capacity: totalCount)
        for frame in frames where !frame.isEmpty {
            combined.append(frame)
        }
        try enqueueOutboundSlices([combined])
    }

    /// Writes `chunks` in order without suspending, each as one read for the peer. What an actor writes in one turn cannot be
    /// overtaken by its next turn, which the asynchronous `send(_:)` cannot promise (`MockGateway`, `T12`).
    public func sendNow(_ chunks: [Data]) throws {
        _ = try box.mutex.withLock { state in
            try validateReadyToSend(in: &state)
        }
        try enqueueOutboundSlices(chunks.filter { !$0.isEmpty })
    }

    /// Arms a one-shot `IBTransportError` thrown by the next `connect()` call on this endpoint.
    public func failNextConnect(with error: IBTransportError) {
        box.mutex.withLock { state in
            state.modifyEndpoint(for: side) { ep in
                ep.nextConnectError = error
            }
        }
    }

    /// Arms a one-shot `IBTransportError` thrown by the next `send(_:)` call on this endpoint.
    public func failNextSend(with error: IBTransportError) {
        box.mutex.withLock { state in
            state.modifyEndpoint(for: side) { ep in
                ep.nextSendError = error
            }
        }
    }

    /// Injects an `IBTransportError` on this endpoint's inbound stream, immediately waking a suspended `receive()` or failing the next `receive()`.
    public func failReceive(with error: IBTransportError) {
        let waiter: CheckedContinuation<Data?, any Error>? = box.mutex.withLock { state in
            state.modifyInbound(for: side) { inbound in
                if let parked = inbound.parkedReader {
                    inbound.parkedReader = nil
                    return parked.continuation
                }
                inbound.injectedReadError = error
                return nil
            }
        }
        waiter?.resume(throwing: error)
    }

    // MARK: - Test Inspection Helpers

    /// Ordered list of non-empty byte chunks sent by this endpoint so far.
    public func sentChunks() -> [Data] {
        box.mutex.withLock { state in
            switch side {
            case .client: return state.clientEndpoint.sentHistory
            case .server: return state.serverEndpoint.sentHistory
            }
        }
    }

    /// Concatenation of all bytes sent by this endpoint since initialization or `clearSentHistory()`.
    public func allSentBytes() -> Data {
        let chunks = sentChunks()
        let total = chunks.reduce(0) { $0 + $1.count }
        var out = Data(capacity: total)
        for chunk in chunks {
            out.append(chunk)
        }
        return out
    }

    /// Clears recorded `sentChunks()` without affecting queued unread chunks on the wire.
    public func clearSentHistory() {
        box.mutex.withLock { state in
            state.modifyEndpoint(for: side) { ep in
                ep.sentHistory.removeAll()
            }
        }
    }

    public var totalBytesSent: Int {
        box.mutex.withLock { state in
            switch side {
            case .client: return state.clientEndpoint.bytesSent
            case .server: return state.serverEndpoint.bytesSent
            }
        }
    }

    public var totalBytesReceived: Int {
        box.mutex.withLock { state in
            switch side {
            case .client: return state.clientEndpoint.bytesReceived
            case .server: return state.serverEndpoint.bytesReceived
            }
        }
    }

    public var pendingInboundChunkCount: Int {
        box.mutex.withLock { state in
            switch side {
            case .client: return state.serverToClient.bufferedChunkCount
            case .server: return state.clientToServer.bufferedChunkCount
            }
        }
    }

    /// Suspends deterministically (with zero polling or wall-clock sleep) until a consumer task is parked inside `receive()` on this endpoint.
    public func waitForParkedReader() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let readyImmediately = box.mutex.withLock { state in
                let epConnected = state.endpoint(for: side).isConnected
                return state.modifyInbound(for: side) { inbound in
                    if inbound.parkedReader != nil || !epConnected || inbound.readerClosed {
                        return true
                    }
                    inbound.readerObservers.append(continuation)
                    return false
                }
            }
            if readyImmediately {
                continuation.resume()
            }
        }
    }

    // MARK: - Internal Helpers

    private func validateReadyToSend(in state: inout SharedState) throws -> Int? {
        let injectedErr = state.modifyEndpoint(for: side) { ep -> IBTransportError? in
            let err = ep.nextSendError
            ep.nextSendError = nil
            return err
        }
        if let injectedErr {
            throw injectedErr
        }
        let endpoint = state.endpoint(for: side)
        guard endpoint.isConnected else {
            throw IBTransportError.notConnected
        }
        let peerClosed = state.modifyOutbound(for: side) { $0.writerClosed || $0.readerClosed }
        if peerClosed {
            throw IBTransportError.connectionClosed
        }
        return endpoint.maxWriteChunkSize
    }

    private func enqueueOutboundSlices(_ slices: [Data]) throws {
        guard !slices.isEmpty else { return }

        let resumeWaiter: (CheckedContinuation<Data?, any Error>, Data)? = try box.mutex.withLock { state in
            let endpoint = state.endpoint(for: side)
            guard endpoint.isConnected else {
                throw IBTransportError.notConnected
            }
            let peerClosed = state.modifyOutbound(for: side) { $0.writerClosed || $0.readerClosed }
            if peerClosed {
                throw IBTransportError.connectionClosed
            }

            let totalBytes = slices.reduce(0) { $0 + $1.count }
            state.modifyEndpoint(for: side) { ep in
                ep.sentHistory.append(contentsOf: slices)
                ep.bytesSent += totalBytes
            }

            let woken: (CheckedContinuation<Data?, any Error>, Data)? = state.modifyOutbound(for: side) { outbound in
                if outbound.bufferedChunkCount == 0, let parked = outbound.parkedReader {
                    outbound.parkedReader = nil
                    let firstSlice = slices[0]
                    for idx in 1..<slices.count {
                        outbound.enqueue(slices[idx])
                    }
                    return (parked.continuation, firstSlice)
                } else {
                    for slice in slices {
                        outbound.enqueue(slice)
                    }
                    return nil
                }
            }
            if let (_, firstSlice) = woken {
                state.modifyEndpoint(for: side.peer) { $0.bytesReceived += firstSlice.count }
            }
            return woken
        }

        if let (continuation, deliveredSlice) = resumeWaiter {
            continuation.resume(returning: deliveredSlice)
        }
    }
}
