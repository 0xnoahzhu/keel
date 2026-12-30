import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// Step A237: a silent finished-orders list (or silent fills / lost answers) never holds up start or recovery,
/// Connect leaves a loading session alone at the same address, and all connection surfaces agree.
@Suite("A237: silent finished orders, bounded start/recovery, Connect, and one connection word", .timeLimit(.minutes(2)))
@MainActor
struct SilentFinishedOrdersA237Tests {
    private nonisolated static let apple = try! Contract.stock("AAPL")
    private nonisolated static let host = "127.0.0.1"
    private nonisolated static let port = 4_002
    private nonisolated static let otherPort = 4_003
    private nonisolated static let clientId = 7

    /// Deterministic test desk over `MockGateway` + `IBClient` + `IBBroker` + `KeelStore` using manual `TestClock` stepping (no real waiting).
    @MainActor
    private final class Desk {
        let clock: TestClock
        let gateway: MockGateway
        let client: IBClient
        let broker: IBBroker
        let store: KeelStore
        let root: URL
        let sounds: SilentSoundOutput
        let log = BrokerEventLog()
        private let logTask: Task<Void, Never>

        init(
            scenario: WireScenario = WireScenarioBuilder.paperDay(),
            clock existingClock: TestClock? = nil,
            place: GatewayPlace = GatewayPlace(host: SilentFinishedOrdersA237Tests.host, port: SilentFinishedOrdersA237Tests.port, clientId: SilentFinishedOrdersA237Tests.clientId),
            autoReconnect: Bool = true,
            configureBroker: (inout IBBrokerConfiguration) -> Void = { _ in },
            configureClient: (inout IBClientConfiguration) -> Void = { _ in },
            transportTo: (@Sendable (GatewayPlace) async throws -> any IBTransport)? = nil
        ) async throws {
            let clock = existingClock ?? TestClock(now: scenario.moment)
            let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
            var clientConfig = MockGatewayRig.wideOpen()
            clientConfig.clientId = Int32(place.clientId)
            clientConfig.isReadOnly = false
            clientConfig.heartbeatIntervalSeconds = 1_000_000
            clientConfig.handshakeTimeoutSeconds = 10
            clientConfig.requestAnswerSeconds = 60
            configureClient(&clientConfig)
            let client: IBClient
            if let transportTo {
                client = IBClient(place: place, transportTo: transportTo, configuration: clientConfig, clock: clock)
            } else {
                client = IBClient(
                    place: place,
                    transportTo: { _ in try await gateway.openTransport() },
                    configuration: clientConfig,
                    clock: clock
                )
            }
            var brokerConfig = IBBrokerConfiguration(host: place.host, port: place.port)
            brokerConfig.autoReconnect = autoReconnect
            configureBroker(&brokerConfig)
            let broker = IBBroker(client: client, configuration: brokerConfig)
            let sounds = SilentSoundOutput()
            var settings = KeelSettings()
            settings.autoReconnect = autoReconnect
            let choice = GatewayChoice(host: place.host, port: place.port, clientId: place.clientId, isReadOnly: false)
            let (store, root) = try await KeelStore.makeIsolated(
                broker: broker,
                clock: clock,
                initialSettings: settings,
                effects: .silent(sound: sounds),
                gateway: GatewayRun(choice: choice, control: broker)
            )
            let stream = broker.events()
            let eventLog = log
            logTask = Task { for await event in stream { await eventLog.record(event) } }
            self.clock = clock
            self.gateway = gateway
            self.client = client
            self.broker = broker
            self.store = store
            self.root = root
            self.sounds = sounds
            await store.open()
        }

        /// Yields enough turns for in-memory transports, actors and `KeelStore` event processing to drain without moving the clock.
        func drain(_ rounds: Int = 20) async {
            for _ in 0..<rounds {
                await Task.yield()
            }
            try? await Task.sleep(for: .milliseconds(2))
            await store.flushBrokerEvents()
            for _ in 0..<10 {
                await Task.yield()
            }
        }

        /// Waits for an immediate asynchronous event without advancing `TestClock`.
        @discardableResult
        func waitWithoutAdvancing(rounds: Int = 2_000, until stop: () async -> Bool) async -> Bool {
            for _ in 0..<rounds {
                if await stop() { return true }
                await drain(5)
            }
            return await stop()
        }

        /// Advances the test clock in small steps until `stop` becomes true or `maxSeconds` elapse.
        @discardableResult
        func stepClock(upTo maxSeconds: Double, step: Double = 0.1, until stop: () async -> Bool = { false }) async -> Double {
            let start = clock.now
            await drain()
            while !(await stop()), clock.now.timeIntervalSince(start) < maxSeconds - 0.000_1 {
                let remaining = maxSeconds - clock.now.timeIntervalSince(start)
                clock.advance(seconds: min(step, remaining))
                await drain()
            }
            return clock.now.timeIntervalSince(start)
        }

        /// Runs `store.connect()` while stepping `TestClock` up to `maxSeconds`; returns `(done, elapsed)` without hanging if `connect()` stalls.
        func connectWithin(
            _ maxSeconds: Double,
            step: Double = 0.1,
            awaitingRequest requestName: String? = nil
        ) async -> (done: Bool, elapsed: Double, task: Task<Void, Never>) {
            var done = false
            let task = Task { @MainActor in
                await self.store.connect()
                done = true
            }
            if let requestName {
                _ = await waitWithoutAdvancing {
                    if done { return true }
                    guard await self.gateway.requests(named: requestName).count >= 1 else { return false }
                    if requestName == "CompletedOrdersRequest" {
                        return self.clock.hasSleeper(dueIn: .seconds(2))
                    }
                    return true
                }
            } else {
                _ = await waitWithoutAdvancing(rounds: 40) { done }
            }
            let elapsed = await stepClock(upTo: maxSeconds, step: step) {
                if done { return true }
                if await self.broker.connectionState().isConnected {
                    _ = await self.waitWithoutAdvancing { done }
                    return done
                }
                return false
            }
            return (done, elapsed, task)
        }

        func end() async {
            #expect(await gateway.wireFaults == [])
            await store.shutdown()
            logTask.cancel()
            await broker.disconnect()
            await gateway.shutDown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// Scenario with a clearly identified morning cancelled order and a working open order.
    private static func scenarioWithMorningCancelledAndWorking() throws -> (scenario: WireScenario, morningPermId: Int64, workingPermId: Int64) {
        var scenario = WireScenarioBuilder.paperDay()
        let aapl = try #require(scenario.instrument("AAPL"))
        let morningPermId: Int64 = 777_001
        let morningAt = scenario.moment.addingTimeInterval(-3 * 3_600)
        let morningOrder = WireMessage("Order", [
            "clientId": 0,
            "orderId": 0,
            "permId": Int(morningPermId),
            "account": scenario.accountId,
            "action": "BUY",
            "orderType": "LMT",
            "totalQuantity": Decimal(25),
            "lmtPrice": 210.0,
            "tif": "DAY"
        ])
        var bookedMorning = WireBookedOrder(
            permId: morningPermId,
            clientId: nil,
            orderId: nil,
            conId: aapl.id,
            contract: aapl.contract(),
            order: morningOrder,
            status: "Cancelled"
        )
        bookedMorning.completedAt = morningAt
        bookedMorning.completedStatus = "Cancelled by Trader"
        scenario.finishedOrders.append(bookedMorning)
        let workingPermId = try #require(scenario.workingOrders.first?.permId)
        return (scenario, morningPermId, workingPermId)
    }

    // MARK: - 1. Start with silent finished orders (P1)

    @Test("P1: a start with silent reqCompletedOrders connects within 2 s, knowsFinishedOrders stays false, polls without duplicates and stops once answered")
    func startWithSilentFinishedOrders() async throws {
        let desk = try await Desk()
        await desk.gateway.holdBackFinishedOrders(true)

        let start = desk.clock.now
        let (done, elapsed, connecting) = await desk.connectWithin(2.5, awaitingRequest: "CompletedOrdersRequest")
        guard done, desk.store.connectionState.isConnected else {
            Issue.record("Start did not connect within 2.5 s of the clock (done=\(done), elapsed=\(elapsed) s)")
            await desk.end()
            await connecting.value
            return
        }
        await connecting.value

        #expect(elapsed <= 2.21, "Start must connect within 2 s of the clock, took \(elapsed) s")
        #expect(desk.clock.now.timeIntervalSince(start) <= 2.21)
        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.liveAccount != nil)
        #expect(desk.store.livePositions.count == 8)
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == false)
        #expect(!desk.store.areFinishedOrdersKnown)

        // While the first question is still in flight (before answerSeconds = 60 s), polling must NOT send a second concurrent question.
        _ = await desk.stepClock(upTo: 10, step: 0.5)
        let duringFirst = await desk.gateway.requests(named: "CompletedOrdersRequest").count
        #expect(duringFirst == 1, "Never two CompletedOrdersRequest in flight at the same moment; saw \(duringFirst)")

        // Release hold without answering the first dropped request so the first question times out at 60 s and polling retries once.
        await desk.gateway.holdBackFinishedOrders(false, answerWaiting: false)
        _ = await desk.stepClock(upTo: 60, step: 1.0) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)
        #expect(desk.store.areFinishedOrdersKnown)
        let afterAnswered = await desk.gateway.requests(named: "CompletedOrdersRequest").count
        #expect(afterAnswered == 2, "Expected one retry after timeout; saw \(afterAnswered)")

        // Once answered, polling must stop asking for finished orders.
        _ = await desk.stepClock(upTo: 15, step: 1.0)
        let afterMorePolls = await desk.gateway.requests(named: "CompletedOrdersRequest").count
        #expect(afterMorePolls == afterAnswered, "Must stop asking once answered; saw \(afterMorePolls)")
        await desk.end()
    }

    // MARK: - 2. 1100 then 1102 with silent finished orders (P1)

    @Test("P1: 1100 then 1102 with silent reqCompletedOrders recovers within 2 s, unfreezes Portfolio, and tells recovery once")
    func outage1100Then1102WithSilentFinishedOrders() async throws {
        let desk = try await Desk()
        let (done, _, connecting) = await desk.connectWithin(2.0)
        try #require(done)
        await connecting.value
        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)

        // 1100: lose IBKR servers behind standing Gateway socket.
        await desk.gateway.loseServer()
        _ = await desk.stepClock(upTo: 1) { !desk.store.connectionState.isConnected }
        #expect(!desk.store.connectionState.isConnected)
        #expect(await desk.store.portfolioViewModel().isFrozen)

        // From here on, Gateway stops answering reqCompletedOrders (like the real 0.0.4 incident).
        await desk.gateway.holdBackFinishedOrders(true)
        let logStart = await desk.log.count
        let restoredAt = desk.clock.now
        await desk.gateway.restoreServer(keepingData: true)
        _ = await desk.waitWithoutAdvancing {
            await desk.gateway.requests(named: "CompletedOrdersRequest").count >= 2
                && desk.clock.hasSleeper(dueIn: .seconds(2))
        }

        let elapsed = await desk.stepClock(upTo: 2.5) {
            if desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil { return true }
            if await desk.broker.connectionState().isConnected {
                _ = await desk.waitWithoutAdvancing {
                    desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil
                }
                return desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil
            }
            return false
        }
        #expect(elapsed <= 2.21, "1102 recovery must finish within 2 s of the clock, took \(elapsed) s")
        #expect(desk.clock.now.timeIntervalSince(restoredAt) <= 2.21)
        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == false)
        let portfolio = await desk.store.portfolioViewModel()
        #expect(!portfolio.isFrozen, "Positions must not stay frozen after 1102 recovery")
        let recoveries = await desk.log.since(logStart).filter { if case .outageRecovered = $0 { true } else { false } }
        #expect(recoveries.count == 1, "Recovery must be told once; saw \(recoveries.count)")

        // Releasing later populates finished orders without duplicating recovery.
        await desk.gateway.holdBackFinishedOrders(false)
        _ = await desk.stepClock(upTo: 2) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)
        let recoveriesAfter = await desk.log.since(logStart).filter { if case .outageRecovered = $0 { true } else { false } }
        #expect(recoveriesAfter.count == 1)
        await desk.end()
    }

    // MARK: - 3. Late finished list: no false news (P1)

    @Test("P1: late finished list produces no message/sound for a morning cancelled order, and exactly one for a known open order cancelled meanwhile")
    func lateFinishedListNoFalseNews() async throws {
        let (scenario, morningPermId, workingPermId) = try Self.scenarioWithMorningCancelledAndWorking()
        let desk = try await Desk(scenario: scenario)
        await desk.gateway.delayFinishedOrders(by: 5)

        let (done, elapsed, connecting) = await desk.connectWithin(2.5, awaitingRequest: "CompletedOrdersRequest")
        guard done, desk.store.connectionState.isConnected else {
            Issue.record("Start did not connect within 2.5 s (done=\(done), elapsed=\(elapsed) s)")
            await desk.end()
            await connecting.value
            return
        }
        await connecting.value
        #expect(elapsed <= 2.21)
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == false)

        let openOrder = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(workingPermId) })
        let morningId = "perm-\(morningPermId)"
        let logStart = await desk.log.count

        // First verify a morning cancelled order alone makes zero messages, zero events, and zero sounds.
        let morningOnlyDesk = try await Desk(scenario: scenario)
        await morningOnlyDesk.gateway.delayFinishedOrders(by: 5)
        let (mDone, _, mConn) = await morningOnlyDesk.connectWithin(2.5, awaitingRequest: "CompletedOrdersRequest")
        try #require(mDone)
        await mConn.value
        let mLogStart = await morningOnlyDesk.log.count
        let mSoundsBefore = morningOnlyDesk.sounds.playedCues.count
        _ = await morningOnlyDesk.stepClock(upTo: 6.0, step: 0.25) { morningOnlyDesk.store.gatewayInfo?.knowsFinishedOrders == true }
        // On a busy Mac the answer is due but still on its way: the clock stands while it arrives.
        _ = await morningOnlyDesk.waitWithoutAdvancing { morningOnlyDesk.store.gatewayInfo?.knowsFinishedOrders == true }
        #expect(morningOnlyDesk.store.gatewayInfo?.knowsFinishedOrders == true)
        #expect(morningOnlyDesk.store.liveCompletedOrders.contains { $0.order.id == morningId })
        let mEvents = await morningOnlyDesk.log.since(mLogStart)
        #expect(!mEvents.contains { if case .orderCancelled = $0 { true } else if case .orderRejected = $0 { true } else { false } })
        // The sample account holds an option that expires in 14 days: on a busy Mac its two notices come only now, and they are right.
        let mNotes = morningOnlyDesk.store.notificationEntries.filter { !$0.id.hasPrefix("risk-") }
        let mRiskNotes = morningOnlyDesk.store.notificationEntries.count - mNotes.count
        #expect(mNotes.isEmpty, "notes=\(mNotes.map { "\($0.id):\($0.item.title)" })")
        #expect(morningOnlyDesk.sounds.playedCues.count - mSoundsBefore <= mRiskNotes, "Morning cancelled order must play no sound")
        await morningOnlyDesk.end()

        // Now cancel the known open order from outside before the delayed finished list arrives.
        await desk.gateway.cancelFromOutside(permId: workingPermId)
        _ = await desk.stepClock(upTo: 6.0, step: 0.25) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)

        // Wait a little more to ensure no duplicate message fires.
        _ = await desk.stepClock(upTo: 3, step: 0.5)

        let events = await desk.log.since(logStart)
        let cancelledIds = events.compactMap { event -> String? in
            if case .orderCancelled(_, let id, _, _) = event { id } else { nil }
        }
        let rejectedIds = events.compactMap { event -> String? in
            if case .orderRejected(_, let id, _, _) = event { id } else { nil }
        }
        #expect(!cancelledIds.contains(morningId), "Morning cancelled order must not emit .orderCancelled: \(cancelledIds)")
        #expect(!rejectedIds.contains(morningId), "Morning cancelled order must not emit .orderRejected: \(rejectedIds)")
        #expect(cancelledIds.filter { $0 == openOrder.id }.count == 1, "Known open order cancelled meanwhile must emit .orderCancelled once: \(cancelledIds)")

        // In the store: morning order is in completed list with zero notifications; known open order has exactly one notification.
        #expect(desk.store.liveCompletedOrders.contains { $0.order.id == morningId })
        let morningNotes = desk.store.notificationEntries.filter { $0.id.contains(morningId) || $0.item.title.contains(morningId) }
        #expect(morningNotes.isEmpty, "Morning cancelled order must create no notification: \(morningNotes.map(\.item.title))")
        let openOrderNotes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(openOrder.id)-") }
        #expect(
            openOrderNotes.count == 1,
            "Known open order (\(openOrder.id)) cancelled meanwhile must create exactly one notification; all notes=\(desk.store.notificationEntries.map { "\($0.id):\($0.item.title)" })"
        )
        await desk.end()
    }

    // MARK: - 4. Ten presses of Connect during load (P3)

    @Test("P3: ten presses of Connect during load after session opens leave the connection alone (1 connection, 1 StartApi)")
    func tenPressesOfConnectDuringLoad() async throws {
        let desk = try await Desk()
        await desk.gateway.holdBackOrders(true)

        var firstDone = false
        let first = Task { @MainActor in
            await desk.store.connect()
            firstDone = true
        }
        // Wait until the Gateway session is open (ManagedAccounts + NextValidId arrived, PositionsRequest sent) while load waits on orders.
        _ = await desk.stepClock(upTo: 1.0, step: 0.05) {
            await desk.gateway.requests(named: "PositionsRequest").count >= 1
        }
        #expect(!desk.store.connectionState.isConnected, "Still loading")
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 1)

        // Press Connect ten times across Settings button, banner button, and direct connect.
        var extraTasks: [Task<Void, Never>] = []
        for i in 0..<10 {
            let t = Task { @MainActor in
                if i % 3 == 0 {
                    await desk.store.connectToTypedAddress()
                } else if i % 3 == 1 {
                    await desk.store.reconnectNow()
                } else {
                    await desk.store.connect()
                }
            }
            extraTasks.append(t)
            await desk.drain(15)
        }

        await desk.gateway.holdBackOrders(false)
        _ = await desk.stepClock(upTo: 2.0) { firstDone && desk.store.connectionState.isConnected }
        if !desk.store.connectionState.isConnected {
            await desk.end()
            for t in extraTasks { await t.value }
            await first.value
            Issue.record("Load did not finish after releasing open orders")
            return
        }
        for t in extraTasks { await t.value }
        await first.value

        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.livePositions.count == 8)
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 1, "Must keep the one standing session and send StartApi once")
        #expect(await desk.gateway.connectedClients == [Self.clientId])
        await desk.end()
    }

    // MARK: - 5. Connect during load with another port typed (P3)

    @Test("P3: Connect during load with another port typed ends the first connection and stands on the new one")
    func connectDuringLoadWithAnotherPortTyped() async throws {
        let scenario1 = WireScenarioBuilder.paperDay()
        var scenario2 = WireScenarioBuilder.paperDay()
        scenario2.account.money["NetLiquidation"] = 777_000
        let clock = TestClock(now: scenario1.moment)
        let gateway1 = MockGateway(scenario1, clock: clock, timing: .immediate, limits: .none)
        let gateway2 = MockGateway(scenario2, clock: clock, timing: .immediate, limits: .none)
        await gateway1.holdBackOrders(true)

        let desk = try await Desk(
            scenario: scenario1,
            clock: clock,
            transportTo: { place in
                place.port == SilentFinishedOrdersA237Tests.otherPort
                    ? try await gateway2.openTransport()
                    : try await gateway1.openTransport()
            }
        )
        let first = Task { await desk.store.connect() }
        _ = await desk.stepClock(upTo: 1.0, step: 0.05) {
            await gateway1.requests(named: "PositionsRequest").count >= 1
        }
        #expect(await gateway1.connectedClients == [Self.clientId])
        #expect(!desk.store.connectionState.isConnected)

        // Type another port in Settings and press Connect.
        _ = await desk.store.changeGateway(.port(Self.otherPort))
        var secondDone = false
        let second = Task { @MainActor in
            await desk.store.connectToTypedAddress()
            secondDone = true
        }
        _ = await desk.stepClock(upTo: 2.0) { secondDone && desk.store.connectionState.isConnected }
        if !secondDone {
            await desk.end()
            await gateway1.shutDown()
            await gateway2.shutDown()
            await second.value
            await first.value
            Issue.record("Switching port during load did not connect within 2 s")
            return
        }
        await second.value
        await first.value

        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.gatewayPlaceInUse?.port == Self.otherPort)
        #expect(desk.store.liveAccount?.netLiquidation == 777_000)
        #expect(await gateway1.connectedClients.isEmpty, "The first connection must have ended")
        #expect(await gateway2.connectedClients == [Self.clientId], "The new connection must stand")

        #expect(await gateway1.wireFaults == [])
        #expect(await gateway2.wireFaults == [])
        await desk.end()
        await gateway1.shutDown()
        await gateway2.shutDown()
    }

    @Test("P3: Connect while no session stands yet (silent handshake) still begins anew")
    func connectWithoutSessionStillRestarts() async throws {
        let desk = try await Desk()
        await desk.gateway.setWelcome(.silent)

        let first = Task { await desk.store.connect() }
        _ = await desk.stepClock(upTo: 0.5, step: 0.05) {
            await desk.gateway.requests(named: "StartApiRequest").count == 1
        }
        #expect(await desk.client.state == .connecting)

        await desk.gateway.setWelcome(.usual)
        var secondDone = false
        let second = Task { @MainActor in
            await desk.store.reconnectNow()
            secondDone = true
        }
        _ = await desk.stepClock(upTo: 2.0) { secondDone && desk.store.connectionState.isConnected }
        guard secondDone else {
            await desk.end()
            await second.value
            await first.value
            Issue.record("Restarting a session-less attempt did not finish")
            return
        }
        await second.value
        await first.value

        #expect(desk.store.connectionState.isConnected)
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 2, "Must have restarted the session-less attempt")
        await desk.end()
    }

    @Test("P3: Connect during load with another client number typed ends the first connection and stands with the new client number")
    func connectDuringLoadWithAnotherClientIdTyped() async throws {
        let desk = try await Desk()
        await desk.gateway.holdBackOrders(true)

        let first = Task { await desk.store.connect() }
        _ = await desk.stepClock(upTo: 1.0, step: 0.05) {
            await desk.gateway.requests(named: "PositionsRequest").count >= 1
        }
        #expect(await desk.gateway.connectedClients == [Self.clientId])

        let newClientId = Self.clientId + 1
        _ = await desk.store.changeGateway(.clientId(newClientId))
        var secondDone = false
        let second = Task { @MainActor in
            await desk.store.connectToTypedAddress()
            secondDone = true
        }
        // The orders are let go only when the press has reached the gateway: otherwise the first connection can be ready before it.
        _ = await desk.stepClock(upTo: 1.0, step: 0.05) { await desk.gateway.connectedClients == [newClientId] }
        await desk.gateway.holdBackOrders(false)
        _ = await desk.stepClock(upTo: 2.0) { secondDone && desk.store.connectionState.isConnected }
        await second.value
        await first.value

        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.gatewayPlaceInUse?.clientId == newClientId)
        #expect(await desk.gateway.connectedClients == [newClientId])
        await desk.end()
    }

    // MARK: - 6. Silent fills & silent finished list with a lost answer (P2)

    @Test("P2: silent fills are bounded by loadSeconds, takeOverConnection does not hang, and late fills are counted and told")
    func silentFillsBoundedAndLateFillsCounted() async throws {
        let desk = try await Desk(configureBroker: {
            $0.loadSeconds = 10
            $0.answerSeconds = 60
        })
        await desk.gateway.delayFills(by: 18)

        let start = desk.clock.now
        let (done, elapsed, connecting) = await desk.connectWithin(15, step: 0.5, awaitingRequest: "ExecutionRequest")
        guard done, desk.store.connectionState.isConnected else {
            Issue.record("Silent fills held up start beyond 15 s (done=\(done), elapsed=\(elapsed) s)")
            await desk.end()
            await connecting.value
            return
        }
        await connecting.value

        #expect(elapsed <= 11.0, "Silent fills must be bounded by loadSeconds (10 s), not answerSeconds (60 s); took \(elapsed) s")
        #expect(desk.clock.now.timeIntervalSince(start) <= 11.0)
        #expect(desk.store.connectionState.isConnected)
        #expect(desk.store.liveAccount != nil)

        // Advance past 18 s so the delayed morning fills arrive late.
        let fillNotesBefore = desk.store.notificationEntries.filter { $0.item.kind == .fill }.count
        _ = await desk.stepClock(upTo: 12, step: 0.5) { !desk.store.liveExecutions.isEmpty }
        let brokerFills = await desk.broker.executions(of: .sample)
        let execReqs = await desk.gateway.requests(named: "ExecutionRequest").count
        #expect(
            !desk.store.liveExecutions.isEmpty,
            "Late fills from before start must still be counted in liveExecutions (brokerFills=\(brokerFills.count), execReqs=\(execReqs), elapsedSinceStart=\(desk.clock.now.timeIntervalSince(start)))"
        )
        let fillNotesAfterMorning = desk.store.notificationEntries.filter { $0.item.kind == .fill }.count
        #expect(fillNotesAfterMorning == fillNotesBefore, "Late morning fills must not produce false fill notifications")

        // A new fill placed after start is counted and told as before.
        await desk.gateway.delayFills(by: 0)
        _ = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "MKT", quantity: 10))
        _ = await desk.stepClock(upTo: 3, step: 0.25) {
            desk.store.notificationEntries.filter { $0.item.kind == .fill }.count > fillNotesAfterMorning
        }
        #expect(desk.store.notificationEntries.filter { $0.item.kind == .fill }.count == fillNotesAfterMorning + 1)
        await desk.end()
    }

    @Test("P2: silent finished list with a lost answer of a sent order keeps the order in doubt and settles it once the lists arrive", arguments: [true, false])
    func silentFinishedListWithLostAnswerStaysInDoubt(_ arrives: Bool) async throws {
        let desk = try await Desk(autoReconnect: false, configureBroker: {
            $0.answerSeconds = 60
        })
        let (done, _, connecting) = await desk.connectWithin(2.0)
        try #require(done)
        await connecting.value

        // Place an order whose answer is lost when the socket drops.
        await desk.gateway.interruptNext("PlaceOrderRequest", arrives ? .hangUpUnheard : .hangUp)
        let error = await #expect(throws: BrokerError.self) {
            _ = try await desk.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 200
            ))
        }
        guard case .answerUnknown(let orderId, false, _)? = error else {
            Issue.record("Expected answerUnknown, got \(String(describing: error))")
            await desk.end()
            return
        }
        _ = await desk.stepClock(upTo: 1) { !desk.store.connectionState.isConnected }

        // Reconnect while reqCompletedOrders is silent.
        await desk.gateway.holdBackFinishedOrders(true)
        let logStart = await desk.log.count
        var reconnected = false
        let reconnecting = Task {
            try await desk.broker.connect()
            reconnected = true
        }
        let elapsed = await desk.stepClock(upTo: 3.0) {
            guard reconnected else { return false }
            return await desk.broker.connectionState().isConnected
        }
        guard reconnected else {
            Issue.record("Reconnect with lost answer and silent finished list stalled beyond 3.0 s (elapsed=\(elapsed) s)")
            await desk.end()
            _ = try? await reconnecting.value
            return
        }
        try await reconnecting.value

        #expect(elapsed <= 2.5, "Reconnect with lost answer and silent finished list must not wait 60 s; took \(elapsed) s")
        #expect(await desk.broker.connectionState().isConnected)

        // Advance several polls while finished orders stay silent: NOTHING false may be said.
        _ = await desk.stepClock(upTo: 6.0, step: 0.5)
        let premature = await desk.log.since(logStart).filter {
            if case .sentOrderResolved(_, orderId, _, _, _) = $0 { true } else { false }
        }
        #expect(premature.isEmpty, "Must never resolve a lost order before all three lists were really read")

        // Now deliver the finished-orders list: the order must be settled accurately.
        await desk.gateway.holdBackFinishedOrders(false)
        _ = await desk.stepClock(upTo: 3.0, step: 0.2) {
            await desk.log.since(logStart).contains { if case .sentOrderResolved(_, orderId, false, _, _) = $0 { true } else { false } }
        }
        let resolved = await desk.log.since(logStart).compactMap { event -> (Bool, Order?)? in
            if case .sentOrderResolved(_, orderId, false, let hasArrived, let order) = event { (hasArrived, order) } else { nil }
        }
        #expect(resolved.count == 1)
        #expect(resolved.first?.0 == arrives)
        #expect(resolved.first?.1?.limitPrice == (arrives ? 200 : nil))
        await desk.end()
    }

    // MARK: - 7. Answered in time: unchanged order of events

    @Test("P1/P2: when reqCompletedOrders answers in time, startup event order is unchanged and polling does not re-ask")
    func answeredInTimeUnchanged() async throws {
        let desk = try await Desk()
        let (done, _, connecting) = await desk.connectWithin(2.0)
        try #require(done)
        await connecting.value

        let events = await desk.log.all
        let names = events.compactMap { event -> String? in
            switch event {
            case .connectionChanged(.connected): "connected"
            case .gatewayInfoUpdated(let info) where info.knowsFinishedOrders: "gatewayInfo(knowsFinished)"
            case .accountUpdated: "account"
            case .positionsUpdated: "positions"
            case .ordersSnapshot: "orders"
            case .unshownOrdersUpdated: "unshown"
            default: nil
            }
        }
        let fromConnect = Array(names.drop { $0 != "connected" })
        #expect(fromConnect.prefix(6) == ["connected", "gatewayInfo(knowsFinished)", "account", "positions", "orders", "unshown"], "\(fromConnect)")
        let countAtStart = await desk.gateway.requests(named: "CompletedOrdersRequest").count
        _ = await desk.stepClock(upTo: 8, step: 0.5)
        #expect(await desk.gateway.requests(named: "CompletedOrdersRequest").count == countAtStart)
        await desk.end()
    }

    @Test("P1: a late finished-orders answer belonging to an earlier connection or another account does no harm")
    func lateFinishedListForEarlierLoadOrAccountDoesNoHarm() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let second = AccountNumber(written: "DU0000002")
        scenario.cashAccounts = [(number: second.text, cash: 50_000)]
        let desk = try await Desk(scenario: scenario)
        await desk.gateway.delayFinishedOrders(by: 5)

        let (done, _, connecting) = await desk.connectWithin(2.5)
        try #require(done)
        await connecting.value
        #expect(desk.store.connectionState.accountId == .sample)
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == false)

        // Switch to the second account on the same connection while the first load's reqCompletedOrders is still in flight.
        await desk.gateway.delayFinishedOrders(by: 0)
        var switched = false
        let switching = Task { @MainActor in
            await desk.store.changeAccount(to: second)
            switched = true
        }
        _ = await desk.stepClock(upTo: 3.0) { switched }
        await switching.value
        #expect(await desk.broker.connectionState().accountId == second)
        #expect(desk.store.shownAccount == second)

        // Advance past the 5 s delay of the first account's request so its late response arrives and completes.
        _ = await desk.stepClock(upTo: 4.0, step: 0.25) { await desk.broker.gatewayInfo().knowsFinishedOrders }
        #expect(await desk.broker.connectionState().accountId == second)
        #expect(desk.store.shownAccount == second)
        #expect(await desk.broker.gatewayInfo().knowsFinishedOrders == true)
        #expect(await desk.broker.completedOrders(of: second).isEmpty, "Orders of the first account must not leak into the second account")
        await desk.end()
    }

    @Test("P1: a late finished-orders answer from an earlier connection does no harm to the new connection")
    func lateFinishedListFromEarlierConnectionDoesNoHarm() async throws {
        let desk = try await Desk()
        await desk.gateway.delayFinishedOrders(by: 5)

        let (done, _, connecting) = await desk.connectWithin(2.5, awaitingRequest: "CompletedOrdersRequest")
        try #require(done)
        await connecting.value
        #expect(desk.store.gatewayInfo?.knowsFinishedOrders == false)

        // End connection 1 while its delayed reqCompletedOrders is still pending, then open connection 2 cleanly.
        await desk.broker.disconnect()
        _ = await desk.waitWithoutAdvancing { await desk.gateway.connectedClients.isEmpty }
        await desk.gateway.delayFinishedOrders(by: 0)
        var secondConnected = false
        let reconnectTask = Task {
            try await desk.broker.connect()
            secondConnected = true
        }
        _ = await desk.stepClock(upTo: 5.0, step: 0.1) { secondConnected }
        try await reconnectTask.value
        #expect(await desk.broker.connectionState().isConnected)
        #expect(await desk.broker.gatewayInfo().knowsFinishedOrders == true)

        // Advance past the 5 s delay from connection 1: no fault, no duplicate end events, state remains healthy.
        let logStart = await desk.log.count
        _ = await desk.stepClock(upTo: 6.0, step: 0.5)
        let stray = await desk.log.since(logStart).filter {
            if case .orderCancelled = $0 { true } else if case .orderRejected = $0 { true } else { false }
        }
        #expect(stray.isEmpty)
        #expect(await desk.broker.connectionState().isConnected)
        await desk.end()
    }

    @Test("P3: pressing Connect during 1102 recovery while finished orders are silent leaves the standing connection alone")
    func connectDuring1102RecoveryLeavesSessionAlone() async throws {
        let desk = try await Desk()
        let (done, _, connecting) = await desk.connectWithin(2.0)
        try #require(done)
        await connecting.value
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 1)

        await desk.gateway.loseServer()
        _ = await desk.waitWithoutAdvancing { !desk.store.connectionState.isConnected }
        await desk.gateway.holdBackFinishedOrders(true)
        await desk.gateway.restoreServer(keepingData: true)
        _ = await desk.waitWithoutAdvancing {
            await desk.gateway.requests(named: "CompletedOrdersRequest").count >= 2
                && desk.clock.hasSleeper(dueIn: .seconds(2))
        }

        // Press Connect across Settings and banner buttons while recovery is waiting on silent finished orders.
        await desk.store.connectToTypedAddress()
        await desk.store.reconnectNow()
        await desk.store.connect()
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 1, "Must keep the one standing Gateway session")

        let elapsed = await desk.stepClock(upTo: 2.5) {
            if desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil { return true }
            if await desk.broker.connectionState().isConnected {
                _ = await desk.waitWithoutAdvancing {
                    desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil
                }
                return desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil
            }
            return false
        }
        #expect(elapsed <= 2.21)
        #expect(desk.store.connectionState.isConnected)
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 1)
        await desk.end()
    }

    // MARK: - 8. P4: Four connection moments agree everywhere

    private struct ConnectionSurfaceSnapshot {
        let bannerTitles: [String]
        let settingsRows: [(id: String, label: String, value: String, connectedText: String?, help: String?)]
        let settingsShowsConnected: Bool
        let bellNoticeTitle: String?
        let bellNoticeText: String?
        let bellConnectionEntryTitle: String?
        let portfolioIsFrozen: Bool
        let portfolioFrozenText: String?
        let aaplLastCell: String?
        let netLiqText: String
    }

    private func inspectSurfaces(_ store: KeelStore) async -> ConnectionSurfaceSnapshot {
        store.openSettings(pane: .connection)
        let settingsVM = SettingsViewModel(store: store)
        let allRows: [SettingsRow] = settingsVM.sections.flatMap { section -> [SettingsRow] in
            if case .rows(let rows) = section.content { rows } else { [] }
        }
        var rowSummaries: [(id: String, label: String, value: String, connectedText: String?, help: String?)] = []
        var showsConnected = false
        for row in allRows {
            switch row.control {
            case .connection(let conn):
                if conn.connectedText != nil { showsConnected = true }
                rowSummaries.append((row.id, row.label, conn.login?.numbers ?? "", conn.connectedText, row.help))
            case .info(let text):
                if row.id == "data.farms", text == store.localizer.string("settings.data.farms.connected") { showsConnected = true }
                rowSummaries.append((row.id, row.label, text, nil, row.help))
            case .field(let state):
                rowSummaries.append((row.id, row.label, state.text, nil, row.help))
            case .toggle(let toggle):
                rowSummaries.append((row.id, row.label, toggle.isOn ? "On" : "Off", nil, row.help))
            default:
                rowSummaries.append((row.id, row.label, "", nil, row.help))
            }
        }
        let portfolio = await store.portfolioViewModel()
        let aaplRow = portfolio.positionsTab.rows.first { $0.underlyingSymbol == "AAPL" && $0.kind == .position }
        let aaplLast = aaplRow?.cells.first { $0.columnKey == "last" }?.text
        let bellEntry = store.notificationEntries.first { $0.item.kind == .connection }?.item.title
        return ConnectionSurfaceSnapshot(
            bannerTitles: store.connectionBanners.map(\.title),
            settingsRows: rowSummaries,
            settingsShowsConnected: showsConnected,
            bellNoticeTitle: store.notice?.title,
            bellNoticeText: store.notice?.text,
            bellConnectionEntryTitle: bellEntry,
            portfolioIsFrozen: portfolio.isFrozen,
            portfolioFrozenText: portfolio.frozenText,
            aaplLastCell: aaplLast,
            netLiqText: portfolio.accountHeader.tiles.first?.formattedValue ?? ""
        )
    }

    @Test("P4: moments (a) after 1100, (b) after 1102 while finished orders are silent, (c) start while silent, (d) after all is there all agree")
    func fourConnectionMomentsAgreeEverywhere() async throws {
        // Moment (c): start while finished orders are silent.
        let startDesk = try await Desk()
        await startDesk.gateway.holdBackFinishedOrders(true)
        var startDone = false
        let startTask = Task { @MainActor in
            await startDesk.store.connect()
            startDone = true
        }
        _ = await startDesk.waitWithoutAdvancing {
            await startDesk.gateway.requests(named: "CompletedOrdersRequest").count >= 1
        }
        let momentCWaiting = await inspectSurfaces(startDesk.store)
        #expect(!momentCWaiting.settingsShowsConnected, "Settings must not show Connected during silent start load")
        #expect(momentCWaiting.portfolioIsFrozen)
        #expect(momentCWaiting.bannerTitles.contains("Not connected."))
        #expect(momentCWaiting.bellNoticeTitle == "Connecting")
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.host" }?.value == Self.host)
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.port" }?.value == String(Self.port))
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.signedIn" }?.label == "Connecting\u{2026}")
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.reconnect" }?.value == "On")
        #expect(momentCWaiting.settingsRows.first { $0.id == "market.viewOnly" }?.value == "Off")
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.client" }?.value == String(Self.clientId))
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.version" } == nil)
        #expect(momentCWaiting.settingsRows.first { $0.id == "gateway.readOnly" } == nil)
        #expect(momentCWaiting.settingsRows.first { $0.id == "data.farms" }?.value == "Not connected")

        _ = await startDesk.stepClock(upTo: 2.5) { startDone && startDesk.store.connectionState.isConnected }
        guard startDone, startDesk.store.connectionState.isConnected else {
            Issue.record("Moment (c) start did not finish within 2.5 s")
            await startDesk.end()
            await startTask.value
            return
        }
        await startTask.value
        let momentCConnected = await inspectSurfaces(startDesk.store)
        #expect(momentCConnected.settingsShowsConnected)
        #expect(!momentCConnected.portfolioIsFrozen)
        #expect(momentCConnected.bannerTitles.isEmpty)
        #expect(momentCConnected.bellNoticeTitle == nil)
        #expect(momentCConnected.settingsRows.first { $0.id == "gateway.signedIn" }?.connectedText == "Connected")
        #expect(momentCConnected.settingsRows.first { $0.id == "gateway.version" }?.value == "228")
        #expect(momentCConnected.settingsRows.first { $0.id == "gateway.readOnly" }?.value == "Off")
        #expect(momentCConnected.settingsRows.first { $0.id == "data.farms" }?.value == "Connected")
        await startDesk.end()

        // Moments (a), (b), (d): connected -> 1100 -> 1102 with silent finished orders -> recovered & list arrives.
        // Drop the short option so an option-assignment notice cannot preempt the connection capsule in `store.notice`.
        var stockScenario = WireScenarioBuilder.paperDay()
        stockScenario.positions.removeAll { $0.conId == 767_929_910 }
        let desk = try await Desk(scenario: stockScenario)
        let (done, _, connectTask) = await desk.connectWithin(2.0)
        try #require(done)
        await connectTask.value
        desk.store.updateMarketNeeds()
        _ = await desk.stepClock(upTo: 0.5, step: 0.05)
        await desk.gateway.trade("AAPL", price: 225.00, size: 100)
        _ = await desk.stepClock(upTo: 0.5, step: 0.1)
        let beforeOutage = await inspectSurfaces(desk.store)
        #expect(!beforeOutage.portfolioIsFrozen)
        #expect(beforeOutage.settingsShowsConnected)

        // (a) After 1100
        await desk.gateway.loseServer()
        _ = await desk.waitWithoutAdvancing { !desk.store.connectionState.isConnected }
        let momentA = await inspectSurfaces(desk.store)
        #expect(momentA.portfolioIsFrozen, "Portfolio must be frozen after 1100")
        #expect(!momentA.settingsShowsConnected, "Settings must not show Connected after 1100")
        #expect(momentA.bannerTitles.contains { $0.hasPrefix("No connection to IBKR\u{2019}s servers since") }, "\(momentA.bannerTitles)")
        #expect(momentA.settingsRows.first { $0.id == "gateway.signedIn" }?.label.hasPrefix("No connection to IBKR\u{2019}s servers since") == true)
        #expect(momentA.settingsRows.first { $0.id == "gateway.version" }?.value == "228")
        #expect(momentA.settingsRows.first { $0.id == "gateway.readOnly" }?.value == "Off")
        #expect(momentA.settingsRows.first { $0.id == "data.farms" }?.value == "Broken (2103, 2105)")
        #expect(momentA.bellNoticeTitle == "Not connected")
        #expect(momentA.bellNoticeText == "IBKR is away \u{00B7} it comes back", "\(String(describing: momentA.bellNoticeText))")
        #expect(momentA.bellConnectionEntryTitle == "IBKR connection lost")

        // (b) After 1102 while finished orders are silent (during the <= 2 s recovery window)
        await desk.gateway.holdBackFinishedOrders(true)
        await desk.gateway.restoreServer(keepingData: true)
        _ = await desk.waitWithoutAdvancing {
            await desk.gateway.requests(named: "CompletedOrdersRequest").count >= 2
        }
        // A trade arrives on the Gateway while recovery is waiting on silent finished orders (below the 238 sell limit).
        let aaplPriceBeforeMove = desk.store.livePositions.first { $0.contract.symbol == "AAPL" }?.marketPrice
        let dayPnLBeforeMove = desk.store.liveAccountPnL?.dayPnL
        await desk.gateway.trade("AAPL", price: 228.00, size: 200)
        _ = await desk.stepClock(upTo: 0.3, step: 0.1)
        let momentB = await inspectSurfaces(desk.store)
        #expect(momentB.portfolioIsFrozen, "Portfolio is still frozen during moment (b)")
        #expect(!momentB.settingsShowsConnected, "Settings must not show Connected while Portfolio is frozen")
        #expect(momentB.settingsRows.first { $0.id == "gateway.signedIn" }?.label.hasPrefix("No connection to IBKR\u{2019}s servers since") == true)
        #expect(momentB.settingsRows.first { $0.id == "gateway.version" }?.value == "228")
        #expect(momentB.settingsRows.first { $0.id == "gateway.readOnly" }?.value == "Off")
        #expect(momentB.settingsRows.first { $0.id == "data.farms" }?.value == "Broken (2103, 2105)")
        #expect(momentB.bellNoticeTitle == "Not connected", "Bell must not say Connected again before Portfolio is live")
        #expect(momentB.bellNoticeText == "IBKR is away \u{00B7} it comes back", "\(String(describing: momentB.bellNoticeText))")
        #expect(momentB.bellConnectionEntryTitle == "IBKR connection lost")
        #expect(momentB.aaplLastCell == beforeOutage.aaplLastCell,
                "Displayed Last price must not move while Portfolio is frozen: \(String(describing: momentB.aaplLastCell)) vs \(String(describing: beforeOutage.aaplLastCell))")
        #expect(momentB.netLiqText == beforeOutage.netLiqText,
                "Displayed Net Liquidation must not move while Portfolio is frozen: \(momentB.netLiqText) vs \(beforeOutage.netLiqText)")
        #expect(desk.store.livePositions.first { $0.contract.symbol == "AAPL" }?.marketPrice == aaplPriceBeforeMove,
                "Amounts must not move while Portfolio is frozen and disconnected")
        #expect(desk.store.liveAccountPnL?.dayPnL == dayPnLBeforeMove,
                "Account P&L must not move while Portfolio is frozen and disconnected")

        // (d) Recovery finishes (<= 2 s) and then finished orders arrive.
        _ = await desk.stepClock(upTo: 2.2) { desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil }
        await desk.gateway.holdBackFinishedOrders(false)
        _ = await desk.stepClock(upTo: 1.0) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        let momentD = await inspectSurfaces(desk.store)
        #expect(!momentD.portfolioIsFrozen, "Portfolio must be live at moment (d)")
        #expect(momentD.settingsShowsConnected, "Settings must show Connected at moment (d)")
        #expect(momentD.settingsRows.first { $0.id == "gateway.signedIn" }?.connectedText == "Connected")
        #expect(momentD.settingsRows.first { $0.id == "gateway.version" }?.value == "228")
        #expect(momentD.settingsRows.first { $0.id == "gateway.readOnly" }?.value == "Off")
        #expect(momentD.settingsRows.first { $0.id == "data.farms" }?.value == "Connected")
        #expect(momentD.bannerTitles.contains { $0.hasPrefix("Reconnected at") }, "\(momentD.bannerTitles)")
        #expect(momentD.bellNoticeTitle == "Connected again", "\(String(describing: momentD.bellNoticeTitle))")
        #expect(momentD.bellConnectionEntryTitle?.hasPrefix("IBKR connection lost for") == true, "\(String(describing: momentD.bellConnectionEntryTitle))")
        #expect(momentD.aaplLastCell == "228.00", "Displayed Last price must update once Portfolio is live again: \(String(describing: momentD.aaplLastCell))")
        #expect(desk.store.livePositions.first { $0.contract.symbol == "AAPL" }?.marketPrice == 228.00,
                "Amounts must reflect the latest market move once Portfolio is live again")
        await desk.end()
    }

    // MARK: - 9. A240 probe turned into real expectations

    enum WhileAway: String, CaseIterable { case filled, partlyFilledThenCancelled, cancelled }

    @Test("A240: what ended while IBKR was away is never told wrongly before or after the finished orders arrive", arguments: WhileAway.allCases, [false, true])
    func whatEndedWhileAwayIsNeverToldWrongly(_ what: WhileAway, _ areFillsSilent: Bool) async throws {
        let (scenario, _, workingPermId) = try Self.scenarioWithMorningCancelledAndWorking()
        let desk = try await Desk(scenario: scenario)
        let (done, _, connecting) = await desk.connectWithin(2.0)
        try #require(done)
        await connecting.value
        let open = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(workingPermId) })
        await desk.gateway.loseServer()
        _ = await desk.stepClock(upTo: 1) { !desk.store.connectionState.isConnected }
        let price = open.limitPrice ?? open.auxPrice ?? 100
        let fillPrice = Double(truncating: price as NSNumber)
        switch what {
        case .filled:
            await desk.gateway.fill(permId: workingPermId, price: fillPrice)
        case .partlyFilledThenCancelled:
            await desk.gateway.fill(permId: workingPermId, shares: 1, price: fillPrice)
            await desk.gateway.cancelFromOutside(permId: workingPermId)
        case .cancelled:
            await desk.gateway.cancelFromOutside(permId: workingPermId)
        }
        await desk.gateway.holdBackFinishedOrders(true)
        if areFillsSilent { await desk.gateway.holdBackFills(true) }
        let mark = await desk.log.count
        let soundsBefore = desk.sounds.playedCues.count
        await desk.gateway.restoreServer(keepingData: true)

        // Must leave liveOpenOrders well before 60 s (two open-order sweeps + 10 s unseenEndSeconds; when fills are silent
        // recovery itself waits up to loadSeconds = 15 s for fills, so allow 35 s, still far below 60 s).
        let maxSilentWait = areFillsSilent ? 35.0 : 20.0
        _ = await desk.stepClock(upTo: maxSilentWait, step: 0.5) {
            desk.store.connectionState.isConnected && !desk.store.liveOpenOrders.contains { $0.id == open.id }
        }
        #expect(desk.store.connectionState.isConnected)
        #expect(!desk.store.liveOpenOrders.contains { $0.id == open.id }, "\(what) silentFills=\(areFillsSilent) must leave working orders before 60 s")
        // Advance past 60 s to prove the 60 s finished-orders timeout adds no false second message.
        _ = await desk.stepClock(upTo: 50, step: 1.0)

        let silentEvents = await desk.log.since(mark)
        let silentCancels = silentEvents.filter {
            if case .orderCancelled(_, let id, _, _) = $0 { id == open.id } else { false }
        }
        let silentRejects = silentEvents.filter {
            if case .orderRejected(_, let id, _, _) = $0 { id == open.id } else { false }
        }
        #expect(silentRejects.isEmpty)
        let endedSilent = try #require(desk.store.liveCompletedOrders.first { $0.order.id == open.id })
        let orderNotesSilent = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(open.id)-") }

        switch (what, areFillsSilent) {
        case (.filled, false):
            #expect(silentCancels.isEmpty, "Filled order with known fills must never emit .orderCancelled")
            #expect(endedSilent.outcome == .filled && !endedSilent.isEndedUnseen)
            #expect(endedSilent.order.filledQuantity == open.totalQuantity)
            #expect(endedSilent.order.averageFillPrice == fillPrice)
            #expect(endedSilent.statusText.hasPrefix("Filled Size:"))
            #expect(orderNotesSilent.isEmpty, "Filled order must create no cancel/unseen notification: \(orderNotesSilent.map(\.item.title))")
        case (.filled, true):
            // Position closed when the stop filled, so it is no missing stop: told as `.endedUnseen` ("No longer works"), never "cancelled".
            #expect(silentCancels.count == 1)
            #expect(endedSilent.outcome == .cancelled && endedSilent.isEndedUnseen)
            #expect(endedSilent.order.filledQuantity == 0)
            #expect(orderNotesSilent.count == 1)
            #expect(orderNotesSilent.first?.item.order?.news == .endedUnseen)
            #expect(orderNotesSilent.first?.item.title.contains("no longer works") == true)
            #expect(orderNotesSilent.first?.item.title.lowercased().contains("cancelled") == false)
            #expect(orderNotesSilent.first?.item.body.contains("do not tell how") == true)
            #expect(desk.store.toldNotices.contains { $0.title == "No longer works" })
            #expect(!desk.store.toldNotices.contains { $0.title == "Cancelled" })
        case (.partlyFilledThenCancelled, false):
            // Protective stop for held NVDA left 599 shares without a stop: told as `.leftWithoutStop` with 1 filled, never "cancelled".
            #expect(silentCancels.count == 1)
            #expect(endedSilent.outcome == .cancelled && endedSilent.isEndedUnseen)
            #expect(endedSilent.order.filledQuantity == 1, "Unseen partial fill must keep filled quantity 1, not 0")
            #expect(endedSilent.order.averageFillPrice == fillPrice)
            #expect(orderNotesSilent.count == 1)
            #expect(orderNotesSilent.first?.item.order?.news == .leftWithoutStop)
            #expect(orderNotesSilent.first?.item.title == "NVDA has no stop")
            #expect(orderNotesSilent.first?.item.order?.detail == "The position has no stop.")
            #expect(orderNotesSilent.first?.item.body.contains("Cancelled") == false)
            #expect(orderNotesSilent.first?.item.body.contains("1 of 600 had filled.") == true)
            #expect(orderNotesSilent.first?.item.body.contains("The position has no stop.") == true)
            #expect(!desk.store.toldNotices.contains { $0.title == "Cancelled" })
        case (.partlyFilledThenCancelled, true), (.cancelled, false), (.cancelled, true):
            // Protective stop for held NVDA ended unseen while position stands: told once as `.leftWithoutStop`, never guessing "cancelled".
            #expect(silentCancels.count == 1)
            #expect(endedSilent.outcome == .cancelled && endedSilent.isEndedUnseen)
            #expect(endedSilent.order.filledQuantity == 0)
            #expect(orderNotesSilent.count == 1)
            #expect(orderNotesSilent.first?.item.order?.news == .leftWithoutStop)
            #expect(orderNotesSilent.first?.item.title == "NVDA has no stop")
            #expect(orderNotesSilent.first?.item.order?.detail == "The position has no stop.")
            #expect(orderNotesSilent.first?.item.body.contains("Cancelled") == false)
            #expect(orderNotesSilent.first?.item.body.contains("The position has no stop.") == true)
            #expect(!desk.store.toldNotices.contains { $0.title == "Cancelled" })
        }

        // Now deliver both finished orders and fills late: row takes real outcome/reason, no second order-end message, no extra cancel sound.
        let notesCountBeforeRelease = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(open.id)-") }.count
        let cancelsBeforeRelease = silentCancels.count
        let orderSoundsBeforeRelease = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count
        #expect(desk.sounds.playedCues.count >= soundsBefore)

        await desk.gateway.holdBackFinishedOrders(false)
        await desk.gateway.holdBackFills(false)
        _ = await desk.stepClock(upTo: 15, step: 0.5) {
            desk.store.gatewayInfo?.knowsFinishedOrders == true
                && desk.store.liveCompletedOrders.first { $0.order.id == open.id }?.isEndedUnseen == false
        }

        let endedAfter = try #require(desk.store.liveCompletedOrders.first { $0.order.id == open.id })
        #expect(!endedAfter.isEndedUnseen)
        switch what {
        case .filled:
            #expect(endedAfter.outcome == .filled)
            #expect(endedAfter.order.filledQuantity == open.totalQuantity)
            #expect(endedAfter.order.averageFillPrice == fillPrice)
        case .partlyFilledThenCancelled:
            #expect(endedAfter.outcome == .cancelled)
            #expect(endedAfter.order.filledQuantity == 1)
            #expect(endedAfter.statusText == "Cancelled by Trader")
        case .cancelled:
            #expect(endedAfter.outcome == .cancelled)
            #expect(endedAfter.order.filledQuantity == 0)
            #expect(endedAfter.statusText == "Cancelled by Trader")
        }

        let eventsAfter = await desk.log.since(mark)
        let cancelsAfter = eventsAfter.filter {
            if case .orderCancelled(_, let id, _, _) = $0 { id == open.id } else { false }
        }
        #expect(cancelsAfter.count == cancelsBeforeRelease, "Late finished orders must emit no second .orderCancelled")
        let notesCountAfterRelease = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(open.id)-") }.count
        #expect(notesCountAfterRelease == notesCountBeforeRelease, "Late finished orders must create no second order-end notification")
        let orderSoundsAfterRelease = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count
        #expect(orderSoundsAfterRelease == orderSoundsBeforeRelease, "Late finished orders must play no extra order/reject sound")
        await desk.end()
    }
}
