import Foundation
import Synchronization
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelWire

/// An `IBBroker` over an `IBClient` over bytes to a `MockGateway`, with a log of everything the broker told.
///
/// The clock moves by itself, a tenth of a second at a time, as fast as the machine gets on: what the broker does "a little later" happens,
/// and no test waits for a real second.
struct BrokerRig {
    let clock: TestClock
    let gateway: MockGateway
    let client: IBClient
    let broker: IBBroker
    let log: BrokerEventLog
    private let listener: Task<Void, Never>
    private let ticker: Task<Void, Never>
    private let hold = Hold()

    private final class Hold: Sendable { let isOn = Mutex(false) }

    /// Lets the clock stand still for what has to happen within one moment, however busy the machine is.
    func holdsClock(_ isOn: Bool) { hold.isOn.withLock { $0 = isOn } }

    init(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), serverVersion: Int = 228, limits: MockGateway.Limits = .none,
        budget: IBMarketDataBudgetConfiguration = IBMarketDataBudgetConfiguration(),
        configure: (inout IBBrokerConfiguration) -> Void = { _ in }, configureClient: (inout IBClientConfiguration) -> Void = { _ in },
        keelLog: KeelLog = .silent, lastMinutes: (any LastMinutesKeeper)? = nil, listings: (any OptionListingKeeper)? = nil,
        wrap: @escaping @Sendable (any IBTransport) -> any IBTransport = { $0 }
    ) async {
        let clock = TestClock(now: scenario.moment)
        let gateway = MockGateway(scenario, serverVersion: serverVersion, clock: clock, timing: .immediate, limits: limits)
        var session = MockGatewayRig.wideOpen()
        // The clock runs far ahead of a busy machine. No answer is late here unless a test says so.
        session.heartbeatIntervalSeconds = 1_000_000
        session.handshakeTimeoutSeconds = 1_000_000
        session.previewMarginWaitTimeoutSeconds = 1_000_000
        session.budget = budget
        configureClient(&session)
        let client = IBClient(
            transportFactory: { wrap(try await gateway.openTransport()) }, configuration: session, clock: clock, log: keelLog, lastMinutes: lastMinutes
        )
        var configuration = IBBrokerConfiguration(host: "gateway.test", port: 9)
        configuration.answerSeconds = 1_000_000
        configuration.loadSeconds = 1_000_000
        configuration.finishedOrdersSeconds = 1_000_000
        configuration.optionAnswerSeconds = 1_000_000
        configuration.orderAnswerSeconds = 100_000
        configuration.cancelAnswerSeconds = 100_000
        configuration.commissionSeconds = 1_000
        configure(&configuration)
        let broker = IBBroker(client: client, configuration: configuration, listingKeeper: listings)
        let log = BrokerEventLog()
        let events = broker.events()
        self.clock = clock
        self.gateway = gateway
        self.client = client
        self.broker = broker
        self.log = log
        listener = Task { for await event in events { await log.record(event) } }
        let hold = hold
        ticker = Task {
            while (try? await Task.sleep(for: .milliseconds(2))) != nil {
                // Within the lock: once `holdsClock` has returned, no step is under way.
                hold.isOn.withLock { if !$0 { clock.advance(by: .milliseconds(100)) } }
            }
        }
    }

    static func connected(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), serverVersion: Int = 228, limits: MockGateway.Limits = .none,
        budget: IBMarketDataBudgetConfiguration = IBMarketDataBudgetConfiguration(),
        configure: (inout IBBrokerConfiguration) -> Void = { _ in }, configureClient: (inout IBClientConfiguration) -> Void = { _ in },
        keelLog: KeelLog = .silent, lastMinutes: (any LastMinutesKeeper)? = nil, listings: (any OptionListingKeeper)? = nil
    ) async throws -> BrokerRig {
        let rig = await BrokerRig(
            scenario, serverVersion: serverVersion, limits: limits, budget: budget, configure: configure,
            configureClient: configureClient, keelLog: keelLog, lastMinutes: lastMinutes, listings: listings
        )
        try await rig.broker.connect()
        return rig
    }

    /// Runs `body` and waits for the first event after its start that `pick` makes something of.
    @discardableResult
    func after<T: Sendable>(
        sourceLocation: SourceLocation = #_sourceLocation, _ body: () async throws -> Void = {},
        until pick: @escaping @Sendable (BrokerEvent) -> T?
    ) async throws -> T {
        let start = await log.count
        try await body()
        return try await log.first(from: start, sourceLocation: sourceLocation, pick)
    }

    /// Asks again and again until a reading of the broker says yes.
    func until(
        _ what: String, isolation: isolated (any Actor)? = #isolation, sourceLocation: SourceLocation = #_sourceLocation,
        _ isTrue: () async throws -> Bool
    ) async throws {
        while try await !isTrue() {
            guard !Task.isCancelled else {
                Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            try? await Task.sleep(for: .milliseconds(3))
        }
    }

    /// Ends the session and asks that both sides understood every byte.
    func end(sourceLocation: SourceLocation = #_sourceLocation) async {
        #expect(await gateway.wireFaults == [], sourceLocation: sourceLocation)
        await broker.disconnect()
        await gateway.shutDown()
        listener.cancel()
        ticker.cancel()
    }

    static let apple = try! Contract.stock("AAPL")
}

/// What a broker told, in order.
actor BrokerEventLog {
    private(set) var all: [BrokerEvent] = []
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private var nextWaiter = 0

    var count: Int { all.count }

    func since(_ start: Int) -> [BrokerEvent] { Array(all.dropFirst(start)) }

    func record(_ event: BrokerEvent) {
        all.append(event)
        let ready = waiters.values
        waiters = [:]
        for waiter in ready { waiter.resume() }
    }

    /// The first event from `start` on that `pick` makes something of. The time limit of a suite ends the wait with a failure.
    func first<T: Sendable>(
        from start: Int = 0, sourceLocation: SourceLocation = #_sourceLocation, _ pick: @Sendable (BrokerEvent) -> T?
    ) async throws -> T {
        var place = start
        while true {
            while place < all.count {
                if let found = pick(all[place]) { return found }
                place += 1
            }
            guard !Task.isCancelled else {
                Issue.record("The broker never told what the test waits for. Its last words: \(all.suffix(3))", sourceLocation: sourceLocation)
                throw CancellationError()
            }
            nextWaiter += 1
            let id = nextWaiter
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiters[id] = $0 }
            } onCancel: {
                Task { await self.giveUp(id) }
            }
        }
    }

    private func giveUp(_ id: Int) { waiters.removeValue(forKey: id)?.resume() }
}
