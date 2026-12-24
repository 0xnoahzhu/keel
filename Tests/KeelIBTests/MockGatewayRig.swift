import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelWire

/// An `IBClient` connected to a `MockGateway` over bytes, with a log of everything the client said it heard.
struct MockGatewayRig {
    let clock: TestClock
    let gateway: MockGateway
    let client: IBClient
    let log: ClientEventLog
    private let listener: Task<Void, Never>

    /// The pacing of the client is wide open unless a test is about it: the test clock stands still, so a test would wait forever
    /// for the next second.
    init(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), serverVersion: Int = 228, timing: MockGateway.Timing = .immediate,
        limits: MockGateway.Limits = .none, configuration: IBClientConfiguration = MockGatewayRig.wideOpen()
    ) async {
        let clock = TestClock(now: scenario.moment)
        let gateway = MockGateway(scenario, serverVersion: serverVersion, clock: clock, timing: timing, limits: limits)
        let client = IBClient(transportFactory: gateway.transportFactory, configuration: configuration, clock: clock)
        let log = ClientEventLog()
        let events = await client.events()
        self.clock = clock
        self.gateway = gateway
        self.client = client
        self.log = log
        listener = Task {
            for await event in events { await log.record(event) }
        }
    }

    static func wideOpen(clientId: Int32 = 0) -> IBClientConfiguration {
        var configuration = IBClientConfiguration(
            clientId: clientId,
            pacing: IBPacingConfiguration(
                initialMaxMessagesPerSecond: 100_000, maxHistoryWeightPer10Min: 100_000, identicalHistoryCooldownSeconds: 0,
                sameTargetHistoryWindowSeconds: 0, maxSameTargetHistoryRequestsPerWindow: 100_000, historicalViolationBackoffSeconds: 0,
                symbolSearchSpacingSeconds: 0
            )
        )
        configuration.pacing.maxLargerHistoryPer10Min = 100_000
        configuration.pacing.maxLargerHistoryAtOnce = 100_000
        configuration.pacing.sameTapeSeconds = 0
        // The lock has tests of its own.
        configuration.isReadOnly = false
        configuration.requestAnswerSeconds = .infinity
        configuration.previewAnswerSeconds = .infinity
        // `HangingGatewayTests` looks after the silence.
        configuration.silenceSeconds = .infinity
        return configuration
    }

    /// Forces the text protocol: the versions of the client end at 200.
    static func textOnly() -> IBClientConfiguration {
        var configuration = wideOpen()
        configuration.minServerVersion = IBServerVersion(rawValue: 200)
        configuration.maxServerVersion = IBServerVersion(rawValue: 200)
        return configuration
    }

    /// Runs `body` and returns every wire event the client heard until the gateway had answered all of it. What makes the gateway
    /// speak, a fill or a step of the clock, belongs into `body`: before it the answer may already stand in the log.
    func heard(sourceLocation: SourceLocation = #_sourceLocation, _ body: () async throws -> Void = {}) async throws -> [IBEvent] {
        let start = await log.count
        try await body()
        try await client.send(.reqCurrentTimeInMillis)
        return try await log.events(from: start, sourceLocation: sourceLocation) { event in
            if case .currentTimeInMillis = event { return true }
            return false
        }
    }

    /// Waits until so many tasks sleep on the clock: only then is it safe to move it. The clock's own function does not notice that a
    /// test ran out of time; this one does, so a sleeper that never comes fails the test instead of holding up the run.
    func sleepers(_ count: Int = 1, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let (arrival, arrived) = AsyncStream.makeStream(of: Void.self)
        Task { [clock] in
            await clock.waitForSleepers(atLeast: count)
            arrived.finish()
        }
        for await _ in arrival {}
        guard !Task.isCancelled else {
            Issue.record("There never were \(count) tasks waiting for the clock.", sourceLocation: sourceLocation)
            throw CancellationError()
        }
    }

    /// Ends the session and asks that both sides understood every byte.
    func end(sourceLocation: SourceLocation = #_sourceLocation) async {
        #expect(await gateway.wireFaults == [], sourceLocation: sourceLocation)
        await client.disconnect()
        await gateway.shutDown()
        listener.cancel()
    }
}

/// What a client emitted, in order.
actor ClientEventLog {
    private struct Waiter {
        let id: Int
        let isWanted: @Sendable (IBClientEvent) -> Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    private(set) var all: [IBClientEvent] = []
    private var waiters: [Waiter] = []
    private var nextWaiter = 0

    var count: Int { all.count }

    func record(_ event: IBClientEvent) {
        all.append(event)
        let ready = waiters.filter { $0.isWanted(event) }
        waiters.removeAll { waiter in ready.contains { $0.id == waiter.id } }
        for waiter in ready { waiter.continuation.resume() }
    }

    /// The first event from `start` on that the test wants; waits for it when it has not come yet. The time limit of a suite ends
    /// the wait: then the test fails with what came last, instead of standing there for ever.
    func first(
        from start: Int = 0, sourceLocation: SourceLocation = #_sourceLocation,
        where isWanted: @escaping @Sendable (IBClientEvent) -> Bool
    ) async throws -> IBClientEvent {
        while true {
            if let found = all.dropFirst(start).first(where: isWanted) { return found }
            guard !Task.isCancelled else {
                Issue.record("The client never said what the test waits for. Its last words: \(all.suffix(3))", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            nextWaiter += 1
            let id = nextWaiter
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiters.append(Waiter(id: id, isWanted: isWanted, continuation: $0)) }
            } onCancel: {
                Task { await self.giveUp(id) }
            }
        }
    }

    private func giveUp(_ id: Int) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume()
    }

    /// The wire events from `start` up to the first one that is the end; the end itself is left out.
    func events(
        from start: Int, sourceLocation: SourceLocation = #_sourceLocation, until isEnd: @escaping @Sendable (IBEvent) -> Bool
    ) async throws -> [IBEvent] {
        _ = try await first(from: start, sourceLocation: sourceLocation) { event in
            if case .wireEvent(let wire) = event { return isEnd(wire) }
            return false
        }
        var result: [IBEvent] = []
        for case .wireEvent(let wire) in all.dropFirst(start) {
            if isEnd(wire) { break }
            result.append(wire)
        }
        return result
    }
}

extension Array where Element == IBEvent {
    /// Code and text of the errors and notices in it.
    var errors: [IBErrorMessageEvent] {
        compactMap { if case .errorMessage(let error) = $0 { error } else { nil } }
    }

    var statuses: [IBOrderStatusEvent] {
        compactMap { if case .orderStatus(let status) = $0 { status } else { nil } }
    }

    var openOrders: [IBOpenOrderEvent] {
        compactMap { if case .openOrder(let order) = $0 { order } else { nil } }
    }

    var positions: [IBPositionEvent] {
        compactMap { if case .position(let position) = $0 { position } else { nil } }
    }
}
