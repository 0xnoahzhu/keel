import Foundation
import Testing
import KeelDomain
import KeelWire
import KeelMock
import KeelIB

/// Wire-level harness driving the server side of a `MockTransportPair` for `IBClient` tests.
private actor HarnessWirePeer {
    let connection: IBFrameConnection
    let serverVersion: IBServerVersion
    let connectionTime: String

    init(
        transport: MockTransport,
        serverVersion: IBServerVersion = .keelMaximum,
        connectionTime: String = "20261222 02:20:00 EST"
    ) {
        self.connection = IBFrameConnection(transport: transport, mode: .awaitingClientAPIMagic)
        self.serverVersion = serverVersion
        self.connectionTime = connectionTime
    }

    func acceptGreetingAndReadStartApi() async throws -> (greeting: IBClientHandshake, startApi: IBStartApiRequest) {
        let greeting = try await connection.readClientHandshake()
        try await connection.sendServerHandshakeBanner(
            serverVersion: serverVersion,
            connectionTime: connectionTime
        )
        guard let firstReq = try await connection.readRequest(serverVersion: serverVersion),
              case .startApi(let startReq) = firstReq
        else {
            Issue.record("Expected START_API immediately after server handshake banner")
            throw IBWireError.invalidMessageId(-1)
        }
        return (greeting, startReq)
    }

    func send(_ event: IBEvent) async throws {
        try await connection.sendEvent(event, serverVersion: serverVersion)
    }

    func nextRequest() async throws -> IBRequest? {
        try await connection.readRequest(serverVersion: serverVersion)
    }
}

/// Asynchronous collector recording inbound `IBRequest` frames received by `HarnessWirePeer`.
private actor RecordedRequestSink {
    private var requests: [IBRequest] = []
    private var countWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var nonHeartbeatWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func append(_ request: IBRequest) {
        requests.append(request)
        let current = requests.count
        var ready: [CheckedContinuation<Void, Never>] = []
        countWaiters.removeAll { waiter in
            if current >= waiter.target {
                ready.append(waiter.continuation)
                return true
            }
            return false
        }
        let currentNonHeartbeat = requests.reduce(0) { $0 + ($1 == .reqCurrentTime ? 0 : 1) }
        nonHeartbeatWaiters.removeAll { waiter in
            if currentNonHeartbeat >= waiter.target {
                ready.append(waiter.continuation)
                return true
            }
            return false
        }
        for cont in ready {
            cont.resume()
        }
    }

    func all() -> [IBRequest] {
        requests
    }

    func nonHeartbeatRequests() -> [IBRequest] {
        requests.filter { $0 != .reqCurrentTime }
    }

    func count() -> Int {
        requests.count
    }

    func clear() {
        requests.removeAll()
    }

    func waitForCount(_ target: Int) async {
        if requests.count >= target {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if requests.count >= target {
                continuation.resume()
            } else {
                countWaiters.append((target, continuation))
            }
        }
    }

    func waitForNonHeartbeatCount(_ target: Int) async {
        let initialCount = requests.reduce(0) { $0 + ($1 == .reqCurrentTime ? 0 : 1) }
        if initialCount >= target {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let current = requests.reduce(0) { $0 + ($1 == .reqCurrentTime ? 0 : 1) }
            if current >= target {
                continuation.resume()
            } else {
                nonHeartbeatWaiters.append((target, continuation))
            }
        }
    }
}

/// Asynchronous collector recording `IBClientEvent` emissions from `IBClient.events()`.
private actor ClientEventRecorder {
    private var events: [IBClientEvent] = []
    private var cursor: Int = 0
    private var predicateWaiters: [(predicate: @Sendable (IBClientEvent) -> Bool, continuation: CheckedContinuation<IBClientEvent, Never>)] = []

    func record(_ event: IBClientEvent) {
        events.append(event)
        if let firstIdx = predicateWaiters.firstIndex(where: { $0.predicate(event) }) {
            let matched = predicateWaiters.remove(at: firstIdx)
            cursor = events.count
            matched.continuation.resume(returning: event)
        }
    }

    func snapshot() -> [IBClientEvent] {
        events
    }

    func waitForEvent(matching predicate: @escaping @Sendable (IBClientEvent) -> Bool) async -> IBClientEvent {
        if cursor < events.count {
            for idx in cursor..<events.count {
                if predicate(events[idx]) {
                    let found = events[idx]
                    cursor = idx + 1
                    return found
                }
            }
            cursor = events.count
        }
        return await withCheckedContinuation { continuation in
            predicateWaiters.append((predicate, continuation))
        }
    }
}

@Suite("T11 — IBClient Session, Pacing, Line Budget, and Recovery")
struct IBClientSessionTests {
    // MARK: - Helpers

    private func startEventRecorder(for client: IBClient) -> (recorder: ClientEventRecorder, task: Task<Void, Never>) {
        let recorder = ClientEventRecorder()
        let stream = Task {
            let events = await client.events()
            for await event in events {
                await recorder.record(event)
            }
        }
        return (recorder, stream)
    }

    private func connectStandardSession(
        pair: MockTransportPair,
        client: IBClient,
        serverVersion: IBServerVersion = .keelMaximum,
        initialOrderId: Int32 = 50,
        accountsList: String = "DU0000000"
    ) async throws -> (peer: HarnessWirePeer, snapshot: IBSessionSnapshot) {
        let peer = HarnessWirePeer(transport: pair.server, serverVersion: serverVersion)
        let serverHandshakeTask = Task {
            let (_, startApi) = try await peer.acceptGreetingAndReadStartApi()
            try await peer.send(.nextValidId(IBNextValidIdEvent(orderId: initialOrderId)))
            try await peer.send(.managedAccounts(IBManagedAccountsEvent(accountsList: accountsList)))
            return startApi
        }
        let snapshot = try await client.connect()
        _ = try await serverHandshakeTask.value
        return (peer, snapshot)
    }

    // MARK: - 1. Handshake (`NextValidId` Gate, Out-of-Order `ManagedAccounts`, 2 s Fallback, `1_000_000_000` `reqIds`)

    @Test("Out-of-order ManagedAccounts after NextValidId, 2 s fallback, and 1_000_000_000 request IDs")
    func outOfOrderManagedAccountsAndFallback() async throws {
        // Case A: `NextValidId` arrives first, farm notices arrive in between, then `ManagedAccounts` arrives out of order.
        let clockA = TestClock()
        let pairA = MockTransportPair()
        let clientA = IBClient(
            transport: pairA.client,
            configuration: IBClientConfiguration(clientId: 7),
            clock: clockA
        )
        let peerA = HarnessWirePeer(transport: pairA.server, serverVersion: .earlySession)

        let connectTaskA = Task {
            try await clientA.connect()
        }

        let (greeting, startApi) = try await peerA.acceptGreetingAndReadStartApi()
        // Any version: a Gateway that is too old would hang up otherwise, without naming its own (`A84`).
        #expect(greeting.minVersion == .v100Envelope)
        #expect(greeting.maxVersion == .keelMaximum)
        #expect(startApi.clientId == 7)

        // Send `NextValidId` BEFORE `ManagedAccounts`, interspersed with farm notices.
        try await peerA.send(.nextValidId(IBNextValidIdEvent(orderId: 42)))
        try await peerA.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 2_104,
                    errorMsg: "Market data farm connection is OK:usfarm"
                )
            )
        )
        try await peerA.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 2_107,
                    errorMsg: "HMDS data farm connection is inactive but should be available upon demand.ushmds"
                )
            )
        )
        try await peerA.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 2_158,
                    errorMsg: "Sec-def data farm connection is OK:secdefil"
                )
            )
        )
        try await peerA.send(.managedAccounts(IBManagedAccountsEvent(accountsList: "DU0000000")))

        let snapA = try await connectTaskA.value
        #expect(snapA.serverVersion == .earlySession)
        #expect(snapA.managedAccounts == ["DU0000000"])
        #expect(snapA.primaryAccountId == "DU0000000")
        #expect(snapA.accountMode == .paper)
        #expect(snapA.nextValidOrderId == 42)
        #expect(snapA.usedManagedAccountsFallback == false)
        #expect(snapA.farms.count == 3)
        #expect(snapA.farms[0].name == "usfarm")
        #expect(snapA.farms[0].connectivity == .connected)
        #expect(snapA.farms[1].name == "ushmds")
        #expect(snapA.farms[1].connectivity == .inactive)
        #expect(snapA.farms[2].name == "secdefil")
        #expect(snapA.farms[2].connectivity == .connected)

        // Verify order IDs come from `NextValidId` while request IDs start at `1_000_000_000`.
        let ord1 = try await clientA.allocateOrderId()
        let ordBatch = try await clientA.allocateOrderIds(count: 2)
        let req1 = await clientA.allocateRequestId()
        let req2 = await clientA.allocateRequestId()
        #expect(ord1 == 42)
        #expect(ordBatch == [43, 44])
        #expect(req1 == 1_000_000_000)
        #expect(req2 == 1_000_000_001)

        await clientA.disconnect()

        // Case B: `ManagedAccounts` is omitted after `NextValidId` -> `connect()` waits 2.0 s, sends `REQ_MANAGED_ACCTS`, and
        // waits for the list: without one there is no session (`H01`).
        let clockB = TestClock()
        let pairB = MockTransportPair()
        let clientB = IBClient(
            transport: pairB.client,
            configuration: IBClientConfiguration(clientId: 9),
            clock: clockB
        )
        let (recorderB, recorderTaskB) = startEventRecorder(for: clientB)
        defer { recorderTaskB.cancel() }

        let peerB = HarnessWirePeer(transport: pairB.server, serverVersion: .updateConfig)
        let connectTaskB = Task {
            try await clientB.connect()
        }

        _ = try await peerB.acceptGreetingAndReadStartApi()
        try await peerB.send(.nextValidId(IBNextValidIdEvent(orderId: 90)))

        // Wait until both the 10 s handshake timeout and the 2 s ManagedAccounts fallback sleepers are parked on `TestClock`.
        await clockB.waitForSleepers(atLeast: 2)
        clockB.advance(seconds: 1.5)
        #expect((await clientB.state) == .connecting)

        // Reaching 2.0 s triggers the fallback and emits `REQ_MANAGED_ACCTS`.
        clockB.advance(seconds: 0.5)
        let fallbackReq = try await peerB.nextRequest()
        #expect(fallbackReq == .reqManagedAccts)
        #expect((await clientB.state) == .connecting)

        try await peerB.send(.managedAccounts(IBManagedAccountsEvent(accountsList: "DU0000000")))
        _ = await recorderB.waitForEvent { event in
            if case .managedAccountsUpdated(let accts) = event {
                return accts == ["DU0000000"]
            }
            return false
        }
        let snapB = try await connectTaskB.value
        #expect(snapB.usedManagedAccountsFallback == true)
        #expect(snapB.managedAccounts == ["DU0000000"])
        #expect(snapB.nextValidOrderId == 90)

        await clientB.disconnect()
    }

    // MARK: - 2. 30 s `reqCurrentTime` Heartbeat & Hung-Transport Timeout After 2 Missed Heartbeats

    @Test("Hung-transport timeout after 2 missed 30 s heartbeats on TestClock")
    func hungTransportTimeoutAfterTwoMissedHeartbeats() async throws {
        let clock = TestClock()
        let pair = MockTransportPair()
        let client = IBClient(transport: pair.client, clock: clock)
        let (recorder, recorderTask) = startEventRecorder(for: client)
        defer { recorderTask.cancel() }

        let (peer, _) = try await connectStandardSession(pair: pair, client: client)

        // Wait for the initial 30 s heartbeat sleeper.
        await clock.waitForSleepers(atLeast: 1)

        // Healthy cycle at t = 30 s: client sends `reqCurrentTime`, peer answers `currentTime`, missed count stays 0.
        clock.advance(seconds: 30.0)
        let hb1 = try await peer.nextRequest()
        #expect(hb1 == .reqCurrentTime)
        try await peer.send(.currentTime(IBCurrentTimeEvent(currentTime: 1_796_410_350)))

        // Wait until `currentTime` has been processed and the next 30 s sleep is parked.
        _ = await recorder.waitForEvent { event in
            if case .wireEvent(.currentTime(let ct)) = event {
                return ct.currentTime == 1_796_410_350
            }
            return false
        }
        await clock.waitForSleepers(atLeast: 1)
        #expect(await client.lastServerTimeEpochSeconds == 1_796_410_350)
        #expect(await client.missedHeartbeatCount == 0)

        // Hung transport begins: at t = 60 s, probe #1 goes out and peer stops answering.
        clock.advance(seconds: 30.0)
        let hungProbe1 = try await peer.nextRequest()
        #expect(hungProbe1 == .reqCurrentTime)
        await clock.waitForSleepers(atLeast: 1)

        // At t = 90 s: probe #1 was missed (missedHeartbeatCount == 1 < 2), probe #2 goes out, session is STILL connected!
        clock.advance(seconds: 30.0)
        let hungProbe2 = try await peer.nextRequest()
        #expect(hungProbe2 == .reqCurrentTime)
        await clock.waitForSleepers(atLeast: 1)
        #expect(await client.missedHeartbeatCount == 1)
        #expect((await client.state).isConnectedToGateway == true)

        // At t = 120 s: probe #2 was also missed (2 missed heartbeats!) -> client declares timeout and closes transport.
        clock.advance(seconds: 30.0)
        let timeoutEvent = await recorder.waitForEvent { event in
            if case .heartbeatTimedOut(let count, _) = event {
                return count == 2
            }
            return false
        }
        if case .heartbeatTimedOut(let missedCount, _) = timeoutEvent {
            #expect(missedCount == 2)
        }
        // The event leaves before the session is torn down.
        for _ in 0..<1000 {
            if await client.state == .disconnected(reason: .heartbeatTimedOut(missedCount: 2)), await pair.client.isConnected == false { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await client.state == .disconnected(reason: .heartbeatTimedOut(missedCount: 2)))
        #expect(await pair.client.isConnected == false)
    }

    // MARK: - 3. Historical Pacing (`61st` Queued Without `162`, `BID_ASK` 2×, `15 s` / `2 s` Rules, `1 s` Search)

    @Test("61st historical request queued without error 162, plus BID_ASK 2x, 15 s / 2 s rules, and 1 s search spacing")
    func historicalPacingAndSymbolSearchSpacing() async throws {
        // Use a high general rate ceiling so we isolate the 60-per-10-min historical limiter cleanly at t = 0.
        let clock = TestClock()
        let pair = MockTransportPair()
        var pacingConfig = IBPacingConfiguration()
        pacingConfig.initialMaxMessagesPerSecond = 200
        let config = IBClientConfiguration(pacing: pacingConfig)
        let client = IBClient(transport: pair.client, configuration: config, clock: clock)

        let (peer, _) = try await connectStandardSession(pair: pair, client: client)
        let sink = RecordedRequestSink()
        let readerLoop = Task {
            while !Task.isCancelled {
                guard let req = try await peer.nextRequest() else { break }
                await sink.append(req)
            }
        }
        defer { readerLoop.cancel() }

        // Fire 61 distinct requests for small bars at t = 0.
        var sendTasks: [Task<Void, any Error>] = []
        for idx in 1...61 {
            let reqId = await client.allocateRequestId()
            let contract = IBWireContract(conId: Int32(10_000 + idx), symbol: "SYM\(idx)", secType: "STK", exchange: "SMART", currency: "USD")
            let hist = IBHistoricalDataRequest(
                reqId: reqId,
                contract: contract,
                barSizeSetting: "30 secs",
                duration: "1 D",
                useRTH: true,
                whatToShow: "TRADES"
            )
            sendTasks.append(Task { try await client.send(.reqHistoricalData(hist)) })
        }

        // First 60 must arrive immediately on the wire; 61st must wait in the historical pacing queue (zero error 162!).
        await sink.waitForCount(60)
        // Wait for the 30 s heartbeat sleeper + the 600 s historical queue sleeper (2 sleepers).
        await clock.waitForSleepers(atLeast: 2)
        #expect(await sink.count() == 60)
        #expect(await client.pacing.queuedHistoricalRequestCount == 1)
        #expect(await client.pacing.historyWeightUsedInWindow() == 60)

        // Advance 599 s (just shy of 10 minutes; swallow periodic heartbeats by counting only historical requests).
        clock.advance(seconds: 599.0)
        await Task.yield()
        let histCountAt599 = (await sink.all()).filter {
            if case .reqHistoricalData = $0 { return true }
            return false
        }.count
        #expect(histCountAt599 == 60)

        // Advance the rest and what is forgiven on the way (total 600.25 s): 61st historical request releases cleanly!
        clock.advance(seconds: 1.5)
        for task in sendTasks {
            try await task.value
        }
        while true {
            let count = (await sink.all()).filter {
                if case .reqHistoricalData = $0 { return true }
                return false
            }.count
            if count == 61 { break }
            await Task.yield()
        }
        #expect(await client.pacing.queuedHistoricalRequestCount == 0)

        await client.disconnect()

        // Standalone `PacingScheduler` unit verification for `BID_ASK` 2× weight, 15 s identical cooldown, 2 s 6th-burst rule, and 1 s symbol search.
        let subClock = TestClock()
        let scheduler = PacingScheduler(clock: subClock)

        // (a) `BID_ASK` counts 2×: 30 `BID_ASK` requests consume 60 weight units; 31st blocks for 600 s.
        for idx in 1...30 {
            let req = IBRequest.reqHistoricalTicks(
                IBHistoricalTicksRequest(
                    reqId: Int32(idx),
                    contract: IBWireContract(conId: Int32(20_000 + idx), symbol: "S\(idx)"),
                    startDateTime: "20261222 09:30:00 US/Eastern",
                    numberOfTicks: 10,
                    whatToShow: "BID_ASK",
                    useRTH: true
                )
            )
            let desc = try #require(IBHistoricalPacingDescriptor(request: req))
            #expect(desc.weight == 2)
            try await scheduler.acquireHistoricalSlot(desc)
        }
        #expect(await scheduler.historyWeightUsedInWindow() == 60)

        let req31Desc = IBHistoricalPacingDescriptor(weight: 2, sameTargetKey: "S31|SMART|BID_ASK", identicalKey: "TICKS|31")
        let task31 = Task { try await scheduler.acquireHistoricalSlot(req31Desc) }
        await subClock.waitForSleepers(atLeast: 1)
        #expect(await scheduler.queuedHistoricalRequestCount == 1)
        subClock.advance(seconds: 600.5)
        try await task31.value
        #expect(await scheduler.queuedHistoricalRequestCount == 0)

        // (b) 15 s identical request rule: repeating the exact same descriptor blocks for 15 s.
        let dupTask = Task { try await scheduler.acquireHistoricalSlot(req31Desc) }
        await subClock.waitForSleepers(atLeast: 1)
        subClock.advance(seconds: 15.0)
        #expect(await scheduler.queuedHistoricalRequestCount == 1)
        subClock.advance(seconds: 0.5)
        try await dupTask.value
        #expect(await scheduler.queuedHistoricalRequestCount == 0)

        // (c) 2 s same-target burst rule: 5 distinct requests for `(NVDA, SMART, TRADES)` succeed immediately, 6th waits 2 s.
        for idx in 1...5 {
            try await scheduler.acquireHistoricalSlot(
                IBHistoricalPacingDescriptor(
                    weight: 1,
                    sameTargetKey: "NVDA|SMART|TRADES",
                    identicalKey: "BARS|NVDA|\(idx)"
                )
            )
        }
        let burst6Task = Task {
            try await scheduler.acquireHistoricalSlot(
                IBHistoricalPacingDescriptor(
                    weight: 1,
                    sameTargetKey: "NVDA|SMART|TRADES",
                    identicalKey: "BARS|NVDA|6"
                )
            )
        }
        await subClock.waitForSleepers(atLeast: 1)
        #expect(await scheduler.queuedHistoricalRequestCount == 1)
        subClock.advance(seconds: 2.5)
        try await burst6Task.value
        #expect(await scheduler.queuedHistoricalRequestCount == 0)

        // (d) 1 s symbol-search spacing: 1st search immediate, 2nd search waits 1.0 s.
        try await scheduler.acquireSymbolSearchSlot()
        let secondSearchTask = Task { try await scheduler.acquireSymbolSearchSlot() }
        await subClock.waitForSleepers(atLeast: 1)
        #expect(await scheduler.queuedSymbolSearchCount == 1)
        subClock.advance(seconds: 1.5)
        try await secondSearchTask.value
        #expect(await scheduler.queuedSymbolSearchCount == 0)
    }

    // MARK: - 4. Error `100` Rate Halving (`45 -> 22 -> 11 msg/s`)

    @Test("Error 100 halves general outbound rate from 45 msg/s to 22 msg/s and paces bursts")
    func error100HalvesOutboundMessageRate() async throws {
        let clock = TestClock()
        let pair = MockTransportPair()
        let client = IBClient(transport: pair.client, clock: clock)
        let (recorder, recorderTask) = startEventRecorder(for: client)
        defer { recorderTask.cancel() }

        let (peer, _) = try await connectStandardSession(pair: pair, client: client)
        #expect(await client.pacing.currentMaxMessagesPerSecond == 45)

        // Advance 1.0 s so the initial `StartApi` frame ages out of the general window.
        // On a busy computer that it has left is noted after the clock was moved, and then it would still take one of the 22 places.
        await clock.waitForSleepers(atLeast: 1)
        repeat {
            clock.advance(seconds: 1.5)
            try await Task.sleep(for: .milliseconds(1))
        } while await client.pacing.metrics().sentMessagesInLastSecond > 0

        // Inject IB error `100` from Gateway -> rate must halve `45 -> 22`.
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 100,
                    errorMsg: "Max rate of messages per second has been exceeded"
                )
            )
        )
        let halvedEvent = await recorder.waitForEvent { event in
            if case .messageRateHalved(let rate) = event {
                return rate == 22
            }
            return false
        }
        #expect(halvedEvent == .messageRateHalved(newMaxPerSecond: 22))
        #expect(await client.pacing.currentMaxMessagesPerSecond == 22)

        let sink = RecordedRequestSink()
        let readerTask = Task {
            while !Task.isCancelled {
                guard let req = try await peer.nextRequest() else { break }
                await sink.append(req)
            }
        }
        defer { readerTask.cancel() }

        // Submit 25 outbound `reqIds` messages at once: only 22 may cross the wire in this second, and 3 must queue!
        var burstTasks: [Task<Void, any Error>] = []
        for idx in 1...25 {
            burstTasks.append(Task { try await client.requestIds(count: Int32(idx)) })
        }

        await sink.waitForCount(22)
        // The heartbeat, the patience before the second question, and the pacing: with two of them the clock could move before the third sleeps.
        await clock.waitForSleepers(atLeast: 3)
        #expect(await sink.count() == 22)
        #expect(await client.pacing.queuedGeneralMessageCount == 3)

        // A second and what is forgiven on the way: the remaining 3 messages leave. On a busy machine one of the two sleepers may have
        // been that of the handshake, and the pause of the messages begins only now: it gets a second of its own.
        clock.advance(seconds: 1.5)
        while await client.pacing.queuedGeneralMessageCount > 0 {
            try await Task.sleep(for: .milliseconds(20))
            clock.advance(seconds: 0.2)
        }
        for task in burstTasks {
            try await task.value
        }
        await sink.waitForCount(25)
        #expect(await client.pacing.queuedGeneralMessageCount == 0)

        // A second error `100` halves `22 -> 11`.
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 100,
                    errorMsg: "Max rate of messages per second has been exceeded"
                )
            )
        )
        _ = await recorder.waitForEvent { event in
            if case .messageRateHalved(let rate) = event {
                return rate == 11
            }
            return false
        }
        #expect(await client.pacing.currentMaxMessagesPerSecond == 11)

        await client.disconnect()
    }

    // MARK: - 5. `MarketDataBudget` (`95/100` Ref-Counted Lines, `96th` Shedding Alert-Only First, Error `101`, Depth/Tape/Scanners)

    @Test("96th quote line sheds alert-only stream first, ref-counts shared conIds, handles error 101, and caps depth/tape/scanners")
    func marketDataBudgetRefCountingAnd96thLineAlertShedding() async throws {
        let clock = TestClock()
        let pair = MockTransportPair()
        var pacingConfig = IBPacingConfiguration()
        pacingConfig.initialMaxMessagesPerSecond = 500
        let client = IBClient(
            transport: pair.client,
            configuration: IBClientConfiguration(pacing: pacingConfig),
            clock: clock
        )
        let (recorder, recorderTask) = startEventRecorder(for: client)
        defer { recorderTask.cancel() }

        let (peer, _) = try await connectStandardSession(pair: pair, client: client)
        let sink = RecordedRequestSink()
        let readerTask = Task {
            while !Task.isCancelled {
                guard let req = try await peer.nextRequest() else { break }
                await sink.append(req)
            }
        }
        defer { readerTask.cancel() }

        // 1. Line #1: shared by BOTH `.alert` and `.foreground` -> must consume only 1 wire line and NOT be alert-only!
        let sharedTarget = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 50_001, symbol: "NVDA", secType: "STK", exchange: "SMART", currency: "USD"),
            contractId: "stock:NVDA"
        )
        let sharedFirst = try await client.subscribeMarketData(target: sharedTarget, role: .alert)
        let sharedSecond = try await client.subscribeMarketData(target: sharedTarget, role: .foreground)
        #expect(sharedFirst.reqId == sharedSecond.reqId)
        #expect(sharedSecond.totalReaderCount == 2)
        #expect(sharedSecond.isAlertOnly == false)

        // 2. Lines #2..#4: 3 pure `.alert`-only lines (`ALERT2`, `ALERT3`, `ALERT4`).
        var alertTargets: [IBSubscriptionTarget] = []
        var alertEntries: [IBQuoteLineEntry] = []
        for idx in 2...4 {
            let target = IBSubscriptionTarget(
                wireContract: IBWireContract(conId: Int32(50_000 + idx), symbol: "ALRT\(idx)"),
                contractId: "stock:ALRT\(idx)"
            )
            alertTargets.append(target)
            alertEntries.append(try await client.subscribeMarketData(target: target, role: .alert))
        }
        #expect(alertEntries[0].isAlertOnly == true)

        // 3. Lines #5..#95: 91 `.foreground` lines bringing active lines to the 95 soft ceiling.
        var foregroundTargets: [IBSubscriptionTarget] = []
        for idx in 5...95 {
            let target = IBSubscriptionTarget(
                wireContract: IBWireContract(conId: Int32(50_000 + idx), symbol: "FG\(idx)"),
                contractId: "stock:FG\(idx)"
            )
            foregroundTargets.append(target)
            _ = try await client.subscribeMarketData(target: target, role: .foreground)
        }

        await sink.waitForCount(95)
        let budgetAt95 = await client.currentDataBudget()
        #expect(budgetAt95.marketDataLinesUsed == 95)
        #expect(budgetAt95.marketDataLinesLimit == 95, "The ceiling that holds: whoever plans the lines reckons with it (A97).")

        // 4. Open the 96th quote line (`.foreground`): MUST shed the oldest `.alert`-only stream (`ALRT2`), NEVER `NVDA` or `FG*`!
        await sink.clear()
        let target96 = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 50_096, symbol: "AAPL"),
            contractId: "stock:AAPL"
        )
        let entry96 = try await client.subscribeMarketData(target: target96, role: .foreground)
        #expect(entry96.isActiveOnWire == true)

        await sink.waitForCount(2)
        let step96Requests = await sink.all()
        let expectedCancelledReqId = try #require(alertEntries[0].reqId)
        #expect(step96Requests[0] == .cancelMktData(IBCancelMarketDataRequest(reqId: expectedCancelledReqId)))
        if case .reqMktData(let opened96) = step96Requests[1] {
            #expect(opened96.contract.symbol == "AAPL")
            #expect(opened96.reqId >= 1_000_000_000)
        } else {
            Issue.record("Expected reqMktData for 96th line after shedding alert-only stream")
        }

        let budgetAfter96 = await client.currentDataBudget()
        #expect(budgetAfter96.marketDataLinesUsed == 95)
        #expect((await client.marketDataBudget).deferredAlertLines.map(\.target) == [alertTargets[0]])

        // 5. Simulate IB error `101` on `AAPL` (`entry96.reqId`) because TWS is sharing the 100-line login:
        //    must shed the next `.alert`-only line (`ALRT3`) and retry `AAPL`!
        await sink.clear()
        let failedReqId = try #require(entry96.reqId)
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: failedReqId,
                    errorCode: 101,
                    errorMsg: "Max number of tickers has been reached"
                )
            )
        )
        let secondAlertTarget = alertTargets[1]
        _ = await recorder.waitForEvent { event in
            if case .quoteLineShed(let shed) = event {
                return shed.reason == .gatewayMaxTickersError101 && shed.target == secondAlertTarget
            }
            return false
        }
        await sink.waitForCount(2)
        let error101Requests = await sink.all()
        let expectedSecondAlertId = try #require(alertEntries[1].reqId)
        #expect(error101Requests[0] == .cancelMktData(IBCancelMarketDataRequest(reqId: expectedSecondAlertId)))
        if case .reqMktData(let retriedReq) = error101Requests[1] {
            #expect(retriedReq.contract.symbol == "AAPL")
            #expect(retriedReq.reqId != failedReqId)
        } else {
            Issue.record("Expected retried reqMktData for AAPL after shedding second alert-only line on error 101")
        }

        // 6. Verify 3 depth lines, 5 tick-by-tick streams, and 10 scanner limits with LRU eviction.
        await sink.clear()
        for idx in 1...4 {
            let depthTarget = IBSubscriptionTarget(
                wireContract: IBWireContract(conId: Int32(60_000 + idx), symbol: "DP\(idx)"),
                contractId: "stock:DP\(idx)"
            )
            _ = try await client.subscribeMarketDepth(target: depthTarget, numRows: 10)
        }
        // 4 depth opens + 1 LRU eviction cancel = 5 wire messages, keeping active depth == 3.
        await sink.waitForCount(5)
        #expect((await client.currentDataBudget()).depthLinesUsed == 3)
        #expect((await client.currentDataBudget()).depthSubscribedSymbols == ["DP2", "DP3", "DP4"])

        await sink.clear()
        for idx in 1...6 {
            let tapeTarget = IBSubscriptionTarget(
                wireContract: IBWireContract(conId: Int32(70_000 + idx), symbol: "TP\(idx)"),
                contractId: "stock:TP\(idx)"
            )
            _ = try await client.subscribeTickByTick(target: tapeTarget)
        }
        // Six streams and the end of the three oldest: IB gave this login three (2026-12-24).
        await sink.waitForCount(9)
        #expect((await client.currentDataBudget()).tickByTickStreamsUsed == 3)

        await sink.clear()
        for idx in 1...11 {
            _ = try await client.subscribeScanner(
                IBScannerSubscription(numberOfRows: 80, instrument: "STK", locationCode: "STK.US.MAJOR", scanCode: "SCAN_\(idx)")
            )
        }
        await sink.waitForCount(12)
        let finalBudget = await client.currentDataBudget()
        #expect(finalBudget.scannersUsed == 10)
        #expect(finalBudget.scannerRowsLimit == 50)

        await client.disconnect()
    }

    // MARK: - 6. Recovery: Full Restore on `1101` vs Kept Subscriptions on `1102` (Plus Socket Reconnect)

    @Test("Full subscription restore on 1101 and socket reconnect vs kept subscriptions on 1102")
    func outageRestore1101VersusKept1102AndSocketReconnect() async throws {
        let clock = TestClock()
        let pair = MockTransportPair()
        var pacingConfig = IBPacingConfiguration()
        pacingConfig.initialMaxMessagesPerSecond = 200
        // The pause of the same tape has its own test (`A96`, `tapeAfterTheSocket`).
        pacingConfig.sameTapeSeconds = 0
        let client = IBClient(
            transport: pair.client,
            configuration: IBClientConfiguration(
                pacing: pacingConfig,
                refreshOrdersAndExecutionsOnRestore: true
            ),
            clock: clock
        )
        let (recorder, recorderTask) = startEventRecorder(for: client)
        defer { recorderTask.cancel() }

        let (peer, _) = try await connectStandardSession(pair: pair, client: client)
        let sink = RecordedRequestSink()
        let readerTask = Task {
            while !Task.isCancelled {
                guard let req = try await peer.nextRequest() else { break }
                await sink.append(req)
            }
        }
        defer { readerTask.cancel() }

        let nvdaTarget = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 80_001, symbol: "NVDA", secType: "STK", exchange: "SMART", currency: "USD"),
            contractId: "stock:NVDA"
        )
        try await client.setMarketDataType(.delayedFrozen)
        try await client.subscribePositions()
        _ = try await client.subscribePnL(account: "DU0000000")
        let initialQuote = try await client.subscribeMarketData(target: nvdaTarget, role: .foreground, genericTickList: "232,318")
        _ = try await client.subscribeMarketDepth(target: nvdaTarget, numRows: 10)
        _ = try await client.subscribeTickByTick(target: nvdaTarget, tickType: "AllLast")
        _ = try await client.subscribeLiveBars(
            streamKey: IBLiveBarStreamKey(target: nvdaTarget, barSizeSetting: "5 mins", duration: "1 D", useRTH: false)
        )
        _ = try await client.subscribeScanner(
            IBScannerSubscription(numberOfRows: 25, instrument: "STK", locationCode: "STK.US.MAJOR", scanCode: "MOST_ACTIVE")
        )

        await sink.waitForCount(8)
        // Park the initial 30 s heartbeat sleeper at `t = 0` so `12.0 s + 18.0 s == 30.0 s` deterministically exercises
        // a concurrent `reqCurrentTime` heartbeat alongside `1101` subscription replay.
        await clock.waitForSleepers(atLeast: 1)
        await sink.clear()

        // --- Outage 1: `1100` -> `1102` (data maintained by IB Gateway) ---
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 1_100,
                    errorMsg: "Connectivity between IBKR and Trader Workstation has been lost."
                )
            )
        )
        _ = await recorder.waitForEvent { event in
            if case .connectivityLost(let code, _, _) = event { return code == 1_100 }
            return false
        }
        #expect((await client.state).isUpstreamHealthy == false)

        clock.advance(seconds: 12.0)
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 1_102,
                    errorMsg: "Connectivity between IBKR and Trader Workstation has been restored - data maintained."
                )
            )
        )
        let restored1102 = await recorder.waitForEvent { event in
            if case .connectivityRestored(let summary, _) = event {
                return summary.subscriptionsPreservedByGateway == true
            }
            return false
        }
        if case .connectivityRestored(let summary, let replayed) = restored1102 {
            #expect(summary.downDurationSeconds == 12)
            #expect(summary.subscriptionsPreservedByGateway == true)
            #expect(replayed.isEmpty)
        }
        // Zero re-subscription traffic sent on `1102`, and original quote `reqId` stays unchanged!
        #expect(await sink.count() == 0)
        #expect((await client.marketDataBudget).quoteEntry(for: nvdaTarget)?.reqId == initialQuote.reqId)

        // --- Outage 2: `1100` -> `1101` (data lost -> full subscription restore!) ---
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 1_100,
                    errorMsg: "Connectivity between IBKR and Trader Workstation has been lost."
                )
            )
        )
        _ = await recorder.waitForEvent { event in
            if case .sessionStateChanged(.upstreamOutage) = event { return true }
            return false
        }

        clock.advance(seconds: 18.0)
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 1_101,
                    errorMsg: "Connectivity between IBKR and Trader Workstation has been restored - data lost."
                )
            )
        )
        let restored1101 = await recorder.waitForEvent { event in
            if case .connectivityRestored(let summary, _) = event {
                return summary.subscriptionsPreservedByGateway == false
            }
            return false
        }
        if case .connectivityRestored(let summary, let replayed) = restored1101 {
            #expect(summary.downDurationSeconds == 18)
            #expect(summary.subscriptionsPreservedByGateway == false)
            // The profit line of before ends first: 1101 loses market data only. Then 8 standing/market-data subscriptions +
            // `reqAllOpenOrders` + `reqExecutions` = 10 replayed requests.
            #expect(replayed.count == 11)
            #expect(replayed.contains { if case .cancelPnL = $0 { true } else { false } })
        }
        // Note: `12.0 s + 18.0 s == 30.0 s`, which also fires the 30 s `reqCurrentTime` heartbeat probe when the
        // initial heartbeat sleeper parked at `t = 0`; wait for all 11 non-heartbeat requests.
        await sink.waitForNonHeartbeatCount(11)
        let replayedWire = await sink.nonHeartbeatRequests()
        #expect(replayedWire.count == 11)
        #expect(replayedWire.contains { if case .reqMarketDataType(let r) = $0 { return r.marketDataType == 4 }; return false })
        #expect(replayedWire.contains(.reqPositions))
        #expect(replayedWire.contains { if case .reqPnL = $0 { return true }; return false })
        #expect(replayedWire.contains { if case .reqMktData = $0 { return true }; return false })
        #expect(replayedWire.contains { if case .reqMktDepth = $0 { return true }; return false })
        #expect(replayedWire.contains { if case .reqTickByTickData = $0 { return true }; return false })
        #expect(replayedWire.contains { if case .reqHistoricalData(let r) = $0 { return r.keepUpToDate }; return false })
        #expect(replayedWire.contains { if case .reqScannerSubscription = $0 { return true }; return false })
        #expect(replayedWire.contains(.reqAllOpenOrders))
        #expect(replayedWire.contains { if case .reqExecutions = $0 { return true }; return false })

        // Fresh `reqId` assigned on `1101` so stale pre-outage errors cannot clobber the restored line.
        let restoredQuoteId = try #require((await client.marketDataBudget).quoteEntry(for: nvdaTarget)?.reqId)
        #expect(restoredQuoteId > (initialQuote.reqId ?? 0))

        // --- Outage 3: Hard socket drop + `reconnect(using:)` replays handshake and all active subscriptions ---
        readerTask.cancel()
        await pair.server.close()
        _ = await recorder.waitForEvent { event in
            if case .sessionStateChanged(.disconnected) = event { return true }
            return false
        }

        let pair2 = MockTransportPair()
        let peer2 = HarnessWirePeer(transport: pair2.server, serverVersion: .earlySession)
        let sink2 = RecordedRequestSink()
        let reconnectServerTask = Task {
            _ = try await peer2.acceptGreetingAndReadStartApi()
            try await peer2.send(.nextValidId(IBNextValidIdEvent(orderId: 88)))
            try await peer2.send(.managedAccounts(IBManagedAccountsEvent(accountsList: "DU0000000")))
            while !Task.isCancelled {
                guard let req = try await peer2.nextRequest() else { break }
                await sink2.append(req)
            }
        }
        defer { reconnectServerTask.cancel() }

        let reconnectedSnap = try await client.reconnect(using: pair2.client)
        #expect(reconnectedSnap.nextValidOrderId == 88)
        // All but the candles at once. Those were asked for in this very moment over the connection before, and the Gateway behind the
        // new socket refuses the same question within 15 seconds: they follow then, and nobody waits for them.
        func hasCandles() async -> Bool {
            await sink2.nonHeartbeatRequests().contains { if case .reqHistoricalData = $0 { true } else { false } }
        }
        await sink2.waitForNonHeartbeatCount(9)
        #expect((await sink2.nonHeartbeatRequests()).count == 9)
        #expect(await hasCandles() == false)
        // Wait specifically for PacingScheduler's 15.5 s historical cooldown sleeper, not any arbitrary sleeper count.
        await clock.waitForSleeper(dueIn: .milliseconds(15_500), tolerance: .milliseconds(50))
        clock.advance(seconds: 15.5)
        await sink2.waitForNonHeartbeatCount(10)
        #expect((await sink2.nonHeartbeatRequests()).count == 10)
        #expect(await hasCandles())

        await client.disconnect()
    }

    // MARK: - 7. Error Classifier, `-1` No-Quote & Fractional Decimals, Two-Step Previews + `201`, `165`/`2152`, & `SCHEDULE`

    @Test("Error classifier, -1 no-quote & decimals, two-step preview + 201, 165 empty scanner, 2152 note, and SCHEDULE resolution")
    func errorClassifierPreviewNoQuoteAndScheduleFallback() async throws {
        // 1. Direct `IBErrorClassifier` coverage of all required codes.
        let ro321 = IBErrorClassifier.classify(code: 321, message: "Error validating request.-'bW' : cause - API interface is currently in Read-Only mode.")
        #expect(ro321.category == .readOnlyAPI)
        #expect(ro321.toBrokerError() == .readOnlyAPI(code: 321, message: ro321.message))

        let val321 = IBErrorClassifier.classify(code: 321, message: "Error validating request: generic tick 104 not supported")
        #expect(val321.category == .requestValidationError)

        let err354 = IBErrorClassifier.classify(id: 1_000_000_010, code: 354, message: "Requested market data is not subscribed.")
        #expect(err354.category == .marketDataNotSubscribed(delayedEnabled: true))
        #expect(err354.shouldFallbackToDelayedMarketData == true)

        let err10168 = IBErrorClassifier.classify(id: 1_000_000_011, code: 10_168, message: "Requested market data is not subscribed. Delayed market data is not enabled.")
        #expect(err10168.category == .marketDataNotSubscribed(delayedEnabled: false))
        #expect(err10168.shouldFallbackToDelayedMarketData == true)

        let note10167 = IBErrorClassifier.classify(id: 1_000_000_012, code: 10_167, message: "Requested market data is not subscribed. Displaying delayed market data.")
        #expect(note10167.category == .displayingDelayedMarketData)
        #expect(note10167.isNonFailingNotice == true)

        let pause10197 = IBErrorClassifier.classify(code: 10_197, message: "No market data during competing live session")
        #expect(pause10197.category == .competingLiveSession)

        let broken2110 = IBErrorClassifier.classify(code: 2_110, message: "Connectivity between Trader Workstation and server is broken. It will be restored automatically.")
        #expect(broken2110.category == .connectivityBrokenOnConnect)

        let early10378 = IBErrorClassifier.classify(id: 55, code: 10_378, message: "EARLY order is not supported.")
        #expect(early10378.category == .notTradedAroundTheClock)
        #expect(early10378.toBrokerError() == .notTradedAroundTheClock(code: 10_378))

        let combo360 = IBErrorClassifier.classify(id: 56, code: 360, message: "No what-if check support for this combo order.")
        #expect(combo360.category == .comboWhatIfUnsupported)
        #expect(combo360.toBrokerError() == .comboWhatIfUnsupported(code: 360, message: "No what-if check support for this combo order."))

        let farm2103 = IBErrorClassifier.classify(code: 2_103, message: "Market data farm connection is broken:usopt")
        #expect(farm2103.farmStatus == BrokerDataFarmStatus(name: "usopt", connectivity: .broken, statusCode: 2_103, detail: farm2103.message))

        // 2. End-to-end wire session checks for `-1` no-quote, fractional decimals, `2152`, `165`, two-step preview + `201`, and `SCHEDULE`.
        let clock = TestClock()
        let pair = MockTransportPair()
        var pacingConfig = IBPacingConfiguration()
        pacingConfig.initialMaxMessagesPerSecond = 200
        let client = IBClient(
            transport: pair.client,
            configuration: IBClientConfiguration(pacing: pacingConfig),
            clock: clock
        )
        let (recorder, recorderTask) = startEventRecorder(for: client)
        defer { recorderTask.cancel() }

        let (peer, _) = try await connectStandardSession(pair: pair, client: client, initialOrderId: 70)

        // (a) Quote accumulator: fractional `Decimal` sizes/volumes and `-1` with `size == 0` clearing stale bid/ask to "no quote".
        let earlyAAPL = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "EARLY", currency: "USD"),
            contractId: "stock:AAPL"
        )
        let quoteLine = try await client.subscribeMarketData(target: earlyAAPL, role: .foreground)
        _ = try await peer.nextRequest() // consume `reqMktData`
        let qReqId = try #require(quoteLine.reqId)

        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: qReqId, tickType: IBTickType.bid.rawValue, rawPrice: 243.10, size: Decimal(string: "12.5"))))
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: qReqId, tickType: IBTickType.last.rawValue, rawPrice: 243.15, size: Decimal(string: "1.25"))))
        try await peer.send(.tickSize(IBTickSizeEvent(reqId: qReqId, tickType: IBTickType.volume.rawValue, size: Decimal(string: "93378.555271"))))

        _ = await recorder.waitForEvent { event in
            if case .quoteSnapshotUpdated(_, _, let snap) = event {
                return snap.volume == Decimal(string: "93378.555271")
            }
            return false
        }
        let liveSnap = try #require(await client.quoteSnapshot(for: earlyAAPL))
        #expect(liveSnap.bid == 243.10)
        #expect(liveSnap.bidSize == Decimal(string: "12.5"))
        #expect(liveSnap.last == 243.15)
        #expect(liveSnap.volume == Decimal(string: "93378.555271"))

        // Outside the Early hour: bid and ask arrive as `-1.00` with `size == 0` -> clears `bid` and `ask` to `nil` ("no quote")!
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: qReqId, tickType: IBTickType.bid.rawValue, rawPrice: -1.0, size: 0)))
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: qReqId, tickType: IBTickType.ask.rawValue, rawPrice: -1.0, size: 0)))
        _ = await recorder.waitForEvent { event in
            if case .quoteSnapshotUpdated(_, _, let snap) = event {
                return snap.bidIsNoQuote && snap.askIsNoQuote
            }
            return false
        }
        let clearedSnap = try #require(await client.quoteSnapshot(for: earlyAAPL))
        #expect(clearedSnap.bid == nil)
        #expect(clearedSnap.bidSize == nil)
        #expect(clearedSnap.ask == nil)
        #expect(clearedSnap.askSize == nil)
        #expect(clearedSnap.last == 243.15)

        // (b) Depth `2152` note & `10197` competing session pause.
        let spyTarget = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 75_673_3, symbol: "SPY", secType: "STK", exchange: "SMART", currency: "USD"),
            contractId: "etf:SPY"
        )
        let depthEntry = try #require(try await client.subscribeMarketDepth(target: spyTarget, numRows: 10))
        _ = try await peer.nextRequest() // consume `reqMktDepth`
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: depthEntry.reqId,
                    errorCode: 2_152,
                    errorMsg: "Exchanges - Depth: IEX; Top: BYX; PEARL; Need additional market data permissions - Depth: NYSE; ARCA; NASDAQ; "
                )
            )
        )
        let noteEvent = await recorder.waitForEvent { event in
            if case .depthUnsubscribedExchangesNoted = event { return true }
            return false
        }
        if case .depthUnsubscribedExchangesNoted(_, _, let exchanges, _) = noteEvent {
            #expect(exchanges == ["NYSE", "ARCA", "NASDAQ"])
        }
        #expect(await client.depthUnsubscribedExchanges(for: spyTarget) == ["NYSE", "ARCA", "NASDAQ"])
        #expect((await client.currentDataBudget()).depthLinesUsed == 1)

        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 10_197,
                    errorMsg: "No market data during competing live session"
                )
            )
        )
        _ = await recorder.waitForEvent { event in
            if case .competingSessionPaused = event { return true }
            return false
        }
        #expect((await client.currentDataBudget()).isPausedByCompetingSession == true)

        // (c) Error `165` ("no items retrieved") resolves `runScannerSnapshot` to an empty array `[]` (NOT an error!).
        let scannerTask = Task {
            try await client.runScannerSnapshot(
                IBScannerSubscription(numberOfRows: 20, instrument: "STK", locationCode: "STK.US.MAJOR", scanCode: "TOP_OPEN_PERC_GAIN")
            )
        }
        guard let scanReq = try await peer.nextRequest(),
              case .reqScannerSubscription(let scanSubReq) = scanReq
        else {
            Issue.record("Expected reqScannerSubscription")
            return
        }
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: scanSubReq.reqId,
                    errorCode: 165,
                    errorMsg: "Historical Market Data Service query message:no items retrieved"
                )
            )
        )
        let emptyRows = try await scannerTask.value
        #expect(emptyRows.isEmpty)
        _ = try await peer.nextRequest() // consume automatic `cancelScannerSubscription`

        // (d) Two-step what-if preview joining `warningText`, margins, `suggestedSize`, and trailing `201`!
        let aaplWire = IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
        let bigOrder = IBWireOrder(
            action: "BUY",
            totalQuantity: 5_000,
            orderType: "LMT",
            lmtPrice: 245.00,
            tif: "DAY"
        )
        let previewTask = Task {
            try await client.previewOrder(contract: aaplWire, order: bigOrder)
        }
        guard let placedPreview = try await peer.nextRequest(),
              case .placeOrder(let placeReq) = placedPreview
        else {
            Issue.record("Expected what-if placeOrder")
            return
        }
        #expect(placeReq.order.whatIf == true)

        // Step 1: warning-only `openOrder` with commission `0` and no margins.
        try await peer.send(
            .openOrder(
                IBOpenOrderEvent(
                    orderId: placeReq.orderId,
                    contract: aaplWire,
                    order: placeReq.order,
                    orderState: IBWireOrderState(
                        status: "PreSubmitted",
                        commissionAndFees: 0,
                        warningText: "If your order is not immediately executable, our systems may hold it until regular hours."
                    )
                )
            )
        )

        // Step 2: margin-bearing `openOrder` with `suggestedSize: 120`, followed by error `201`!
        try await peer.send(
            .openOrder(
                IBOpenOrderEvent(
                    orderId: placeReq.orderId,
                    contract: aaplWire,
                    order: placeReq.order,
                    orderState: IBWireOrderState(
                        status: "PreSubmitted",
                        initMarginBefore: 40_000,
                        maintMarginBefore: 35_000,
                        equityWithLoanBefore: 120_000,
                        initMarginChange: 300_000,
                        maintMarginChange: 250_000,
                        equityWithLoanChange: -25,
                        initMarginAfter: 340_000,
                        maintMarginAfter: 285_000,
                        equityWithLoanAfter: 119_975,
                        minCommissionAndFees: 12.0,
                        maxCommissionAndFees: 25.0,
                        commissionAndFeesCurrency: "USD",
                        suggestedSize: Decimal(120)
                    )
                )
            )
        )
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: placeReq.orderId,
                    errorCode: 201,
                    errorMsg: "YOUR ORDER IS NOT ACCEPTED. IN ORDER TO OBTAIN THE DESIRED POSITION YOUR EQUITY WITH LOAN VALUE MUST EXCEED THE INITIAL MARGIN."
                )
            )
        )

        let preview = try await previewTask.value
        #expect(preview.receivedTwoStepMarginUpdate == true)
        #expect(preview.orderState.initMarginAfter == 340_000)
        #expect(preview.suggestedSize == Decimal(120))
        #expect(preview.trailingRejection201?.code == 201)
        #expect(preview.warnings.count == 2)
        #expect(preview.warnings[0].contains("not immediately executable"))
        #expect(preview.warnings[1].contains("YOUR ORDER IS NOT ACCEPTED"))

        // (e) `resolveContractSchedule` with full-day `liquidHours` (`20261227:2100-20261228:2000`):
        //     must query `whatToShow == "SCHEDULE"` and prefer its regular close (`13:00` = `780`) over `HoursParser`'s `16:00` inference!
        let domainAAPL = try Contract(conId: 265_598, symbol: "AAPL", kind: .stock)
        let detailsWithFullSpan = IBWireContractDetails(
            timeZoneId: "US/Eastern",
            tradingHours: "20261221:2100-20261222:2000;20261227:2100-20261228:2000",
            liquidHours: "20261222:0930-20261222:1600;20261227:2100-20261228:2000"
        )

        let resolveTask = Task {
            await client.resolveContractSchedule(
                for: domainAAPL,
                details: detailsWithFullSpan,
                wireContract: aaplWire
            )
        }
        guard let schedWireReq = try await peer.nextRequest(),
              case .reqHistoricalData(let histSchedReq) = schedWireReq
        else {
            Issue.record("Expected reqHistoricalData(whatToShow: SCHEDULE)")
            return
        }
        #expect(histSchedReq.whatToShow == "SCHEDULE")
        #expect(histSchedReq.useRTH == true)

        try await peer.send(
            .historicalSchedule(
                IBHistoricalScheduleEvent(
                    reqId: histSchedReq.reqId,
                    startDateTime: "20261222-00:00:00",
                    endDateTime: "20261228-23:59:59",
                    timeZone: "US/Eastern",
                    sessions: [
                        IBHistoricalSession(
                            startDateTime: "20261222-09:30:00",
                            endDateTime: "20261222-16:00:00",
                            refDate: "20261222"
                        ),
                        IBHistoricalSession(
                            startDateTime: "20261228-09:30:00",
                            endDateTime: "20261228-13:00:00",
                            refDate: "20261228"
                        )
                    ]
                )
            )
        )

        let (preferredSchedule, queriedSchedule) = await resolveTask.value
        #expect(queriedSchedule == true)
        let monDec28 = TradeDate(year: 2026, month: 12, day: 28)
        #expect(preferredSchedule.regularOpenMinute(on: monDec28) == 570)
        #expect(preferredSchedule.regularCloseMinute(on: monDec28) == 780)
        #expect(preferredSchedule.isHalfDay(monDec28) == true)

        // And when `SCHEDULE` is refused (`162`), `HoursParser`'s inference (`960` = `4:00 PM`) stays as fallback!
        let fallbackResolveTask = Task {
            await client.resolveContractSchedule(
                for: domainAAPL,
                details: detailsWithFullSpan,
                wireContract: IBWireContract(conId: 999_001, symbol: "MSFT", secType: "STK", exchange: "SMART", currency: "USD")
            )
        }
        guard let fallbackSchedReq = try await peer.nextRequest(),
              case .reqHistoricalData(let fallbackHistReq) = fallbackSchedReq
        else {
            Issue.record("Expected second SCHEDULE query")
            return
        }
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: fallbackHistReq.reqId,
                    errorCode: 162,
                    errorMsg: "Historical Market Data Service error message:HMDS query returned no data"
                )
            )
        )
        let (fallbackSchedule, queriedFallback) = await fallbackResolveTask.value
        #expect(queriedFallback == true)
        #expect(fallbackSchedule.regularCloseMinute(on: monDec28) == 960)

        await client.disconnect()
    }

    // MARK: - 8. Version Gate, Config Read-Only, Contract Details, 1 s Search Normalization, 2110 Outage, 10378/360 Previews & Alert Promotion

    @Test("Version floor rejection, Config read-only, contract details, BRK.B search pacing, 2110 outage, 10378/360 previews, and deferred alert promotion")
    func versionFloorConfigSearchOutage2110PreviewRefusalsAndAlertPromotion() async throws {
        // 1. Server advertising `sv 193` below Keel's `221` floor is rejected cleanly and closes transport.
        let oldPair = MockTransportPair()
        let oldPeer = IBFrameConnection(transport: oldPair.server, mode: .awaitingClientAPIMagic)
        let oldServerTask = Task {
            _ = try await oldPeer.readClientHandshake()
            try await oldPeer.sendServerHandshakeBanner(
                serverVersion: .cmeTaggingFieldsInOpenOrder, // sv 193
                connectionTime: "20261222 02:20:00 EST"
            )
        }
        let strictClient = IBClient(transport: oldPair.client, clock: TestClock())
        await #expect(throws: IBClientError.unsupportedServerVersion(
            actual: .cmeTaggingFieldsInOpenOrder,
            supportedRange: .keelMinimum ... .keelMaximum
        )) {
            try await strictClient.connect()
        }
        _ = try await oldServerTask.value
        #expect(await oldPair.client.isConnected == false)

        // 2. Live session with `softMarketDataLinesLimit = 2` to verify deferred alert auto-promotion on unsubscribe.
        let clock = TestClock()
        let pair = MockTransportPair()
        var budgetCfg = IBMarketDataBudgetConfiguration()
        budgetCfg.softMarketDataLinesLimit = 2
        budgetCfg.hardMarketDataLinesLimit = 3
        let client = IBClient(
            transport: pair.client,
            configuration: IBClientConfiguration(budget: budgetCfg),
            clock: clock
        )
        let (recorder, recorderTask) = startEventRecorder(for: client)
        defer { recorderTask.cancel() }

        let (peer, _) = try await connectStandardSession(pair: pair, client: client, initialOrderId: 120)

        // (a) `fetchConfig` reading `readOnlyApi: true` updates session state.
        let configTask = Task { try await client.fetchConfig() }
        guard let cfgWire = try await peer.nextRequest(),
              case .reqConfig(let cfgReq) = cfgWire
        else {
            Issue.record("Expected reqConfig")
            return
        }
        try await peer.send(
            .configResponse(
                IBConfigResponseEvent(
                    reqId: cfgReq.reqId,
                    lockAndExit: IBLockAndExitConfig(autoLogoffTime: "11:45", autoLogoffPeriod: "PM", autoLogoffType: "restart"),
                    api: IBApiConfig(settings: IBApiSettingsConfig(readOnlyApi: true))
                )
            )
        )
        let cfgResp = try await configTask.value
        #expect(cfgResp.lockAndExit?.isAutoRestart == true)
        #expect((await client.state.session?.isReadOnlyAPI) == true)

        // (b) `fetchContractDetails` collects multiple rows until `contractDataEnd`.
        let tslaWire = IBWireContract(symbol: "TSLA", secType: "OPT", lastTradeDateOrContractMonth: "20270115", right: "C", exchange: "SMART", currency: "USD")
        let cdTask = Task { try await client.fetchContractDetails(tslaWire) }
        guard let cdWire = try await peer.nextRequest(),
              case .reqContractData(let cdReq) = cdWire
        else {
            Issue.record("Expected reqContractData")
            return
        }
        try await peer.send(.contractData(IBContractDataEvent(reqId: cdReq.reqId, contract: IBWireContract(conId: 90_101, symbol: "TSLA", secType: "OPT", strike: 340, right: "C"), contractDetails: IBWireContractDetails(minTick: Decimal(string: "0.01")))))
        try await peer.send(.contractData(IBContractDataEvent(reqId: cdReq.reqId, contract: IBWireContract(conId: 90_102, symbol: "TSLA", secType: "OPT", strike: 350, right: "C"), contractDetails: IBWireContractDetails(minTick: Decimal(string: "0.01")))))
        try await peer.send(.contractDataEnd(IBContractDataEndEvent(reqId: cdReq.reqId)))
        let cdRows = try await cdTask.value
        #expect(cdRows.count == 2)
        #expect(cdRows.map { $0.contract.conId } == [90_101, 90_102])

        // (c) `searchSymbols("BRK.B")` normalizes share-class punctuation to `"BRK B"` and spaces consecutive searches by 1.0 s.
        let search1Task = Task { try await client.searchSymbols(pattern: "BRK.B") }
        guard let s1Wire = try await peer.nextRequest(),
              case .reqMatchingSymbols(let s1Req) = s1Wire
        else {
            Issue.record("Expected first reqMatchingSymbols")
            return
        }
        #expect(s1Req.pattern == "BRK B")

        // Launch a second search at the exact same `TestClock` instant (`t = 0`): it must park behind the 1.0 s spacing window.
        let search2Task = Task { try await client.searchSymbols(pattern: "NVDA") }

        try await peer.send(
            .symbolSamples(
                IBSymbolSamplesEvent(
                    reqId: s1Req.reqId,
                    contractDescriptions: [
                        IBWireContractDescription(
                            contract: IBWireContract(conId: 720_636_91, symbol: "BRK B", secType: "STK", primaryExch: "NYSE", currency: "USD", description: "BERKSHIRE HATHAWAY INC-CL B"),
                            derivativeSecTypes: ["OPT"]
                        )
                    ]
                )
            )
        )
        let s1Matches = try await search1Task.value
        #expect(s1Matches.first?.contract.symbol == "BRK B")

        // Second search is parked behind the 1.0 s symbol-search spacing window (+ 1 heartbeat sleeper = 2 sleepers).
        await clock.waitForSleepers(atLeast: 2)
        #expect(await client.pacing.queuedSymbolSearchCount == 1)
        clock.advance(seconds: 1.5)
        guard let s2Wire = try await peer.nextRequest(),
              case .reqMatchingSymbols(let s2Req) = s2Wire
        else {
            Issue.record("Expected second reqMatchingSymbols after 1.0 s")
            return
        }
        #expect(s2Req.pattern == "NVDA")
        try await peer.send(.symbolSamples(IBSymbolSamplesEvent(reqId: s2Req.reqId, contractDescriptions: [])))
        _ = try await search2Task.value

        // (d) `2110` on connect transitions session into `.upstreamOutage` just like `1100`.
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 2_110,
                    errorMsg: "Connectivity between Trader Workstation and server is broken. It will be restored automatically."
                )
            )
        )
        _ = await recorder.waitForEvent { event in
            if case .connectivityLost(let code, _, _) = event { return code == 2_110 }
            return false
        }
        #expect((await client.state).isUpstreamHealthy == false)
        try await peer.send(
            .errorMessage(
                IBErrorMessageEvent(
                    id: -1,
                    errorCode: 1_102,
                    errorMsg: "Connectivity between IBKR and Trader Workstation has been restored - data maintained."
                )
            )
        )
        _ = await recorder.waitForEvent { event in
            if case .connectivityRestored = event { return true }
            return false
        }
        #expect((await client.state).isUpstreamHealthy == true)

        // (e) `previewOrder` refusals `10378` (24/7) and `360` (`BAG` combo what-if).
        let alwaysPreviewTask = Task {
            try await client.previewOrder(
                contract: IBWireContract(conId: 265_598, symbol: "AAPL"),
                order: IBWireOrder(action: "BUY", totalQuantity: 10, orderType: "LMT", lmtPrice: 240.0, tif: "DAY", includeEarly: true)
            )
        }
        guard let p1Wire = try await peer.nextRequest(),
              case .placeOrder(let p1Req) = p1Wire
        else {
            Issue.record("Expected placeOrder for 10378 preview")
            return
        }
        try await peer.send(.errorMessage(IBErrorMessageEvent(id: p1Req.orderId, errorCode: 10_378, errorMsg: "EARLY order is not supported.")))
        do {
            _ = try await alwaysPreviewTask.value
            Issue.record("Expected 10378 error")
        } catch let err as IBClientError {
            if case .classifiedGatewayError(let classified) = err {
                #expect(classified.category == .notTradedAroundTheClock)
                #expect(classified.toBrokerError() == .notTradedAroundTheClock(code: 10_378))
            } else {
                Issue.record("Unexpected IBClientError: \(err)")
            }
        }

        let comboPreviewTask = Task {
            try await client.previewOrder(
                contract: IBWireContract(
                    symbol: "AAPL",
                    secType: "BAG",
                    exchange: "SMART",
                    currency: "USD",
                    comboLegs: [
                        IBWireComboLeg(conId: 91_001, ratio: 1, action: "BUY"),
                        IBWireComboLeg(conId: 91_002, ratio: 1, action: "SELL")
                    ]
                ),
                order: IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 2.50, tif: "DAY")
            )
        }
        guard let p2Wire = try await peer.nextRequest(),
              case .placeOrder(let p2Req) = p2Wire
        else {
            Issue.record("Expected placeOrder for 360 preview")
            return
        }
        try await peer.send(.errorMessage(IBErrorMessageEvent(id: p2Req.orderId, errorCode: 360, errorMsg: "No what-if check support for this combo order.")))
        do {
            _ = try await comboPreviewTask.value
            Issue.record("Expected 360 error")
        } catch let err as IBClientError {
            if case .classifiedGatewayError(let classified) = err {
                #expect(classified.category == .comboWhatIfUnsupported)
            } else {
                Issue.record("Unexpected IBClientError: \(err)")
            }
        }

        // (f) Deferred `.alert` stream automatically promoted back onto the wire when a `.foreground` line unsubscribes!
        let alertT = IBSubscriptionTarget(wireContract: IBWireContract(conId: 95_001, symbol: "AMD"), contractId: "stock:AMD")
        let fg1 = IBSubscriptionTarget(wireContract: IBWireContract(conId: 95_002, symbol: "MSFT"), contractId: "stock:MSFT")
        let fg2 = IBSubscriptionTarget(wireContract: IBWireContract(conId: 95_003, symbol: "AVGO"), contractId: "stock:AVGO")

        _ = try await client.subscribeMarketData(target: alertT, role: .alert)
        _ = try await peer.nextRequest() // reqMktData AMD
        _ = try await client.subscribeMarketData(target: fg1, role: .foreground)
        _ = try await peer.nextRequest() // reqMktData MSFT

        // Soft ceiling is 2: subscribing `AVGO` (.foreground) sheds `AMD` (.alert) and opens `AVGO`.
        _ = try await client.subscribeMarketData(target: fg2, role: .foreground)
        let shedCancel = try await peer.nextRequest()
        let avgoOpen = try await peer.nextRequest()
        if case .cancelMktData = shedCancel {} else { Issue.record("Expected cancelMktData for shed AMD alert") }
        if case .reqMktData(let r) = avgoOpen { #expect(r.contract.symbol == "AVGO") } else { Issue.record("Expected reqMktData for AVGO") }
        #expect((await client.marketDataBudget).deferredAlertLines.count == 1)

        // Unsubscribing `MSFT` (.foreground) frees a slot below 2 -> automatically promotes `AMD` (.alert) back onto the wire!
        try await client.unsubscribeMarketData(target: fg1, role: .foreground)
        let msftCancel = try await peer.nextRequest()
        let amdPromoted = try await peer.nextRequest()
        if case .cancelMktData = msftCancel {} else { Issue.record("Expected cancelMktData for MSFT") }
        if case .reqMktData(let r) = amdPromoted {
            #expect(r.contract.symbol == "AMD")
        } else {
            Issue.record("Expected automatic reqMktData promotion for deferred AMD alert")
        }
        #expect((await client.marketDataBudget).deferredAlertLines.isEmpty)

        await client.disconnect()
    }
}
