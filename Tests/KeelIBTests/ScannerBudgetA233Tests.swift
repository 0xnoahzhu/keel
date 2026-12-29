import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelWire

/// A233 (finding 8): one-shot scanners (`runScannerSnapshot`, watchlist scanners, A92 earnings search)
/// account against `MarketDataBudget`'s scanner limit (10) while open, emit budget updates for
/// `Settings › Data Budget`, release slots on end/failure/cancel, and keep watchlist scans ahead of earnings searches.
@Suite("A233: one-shot scanner budget accounting", .timeLimit(.minutes(1)))
struct ScannerBudgetA233Tests {
    private actor WirePeer {
        let connection: IBFrameConnection
        let serverVersion: IBServerVersion = .keelMaximum

        init(transport: MockTransport) {
            self.connection = IBFrameConnection(transport: transport, mode: .awaitingClientAPIMagic)
        }

        func handshake(client: IBClient) async throws {
            let connectTask = Task { try await client.connect() }
            _ = try await connection.readClientHandshake()
            try await connection.sendServerHandshakeBanner(
                serverVersion: serverVersion,
                connectionTime: "20261222 02:20:00 EST"
            )
            _ = try await connection.readRequest(serverVersion: serverVersion) // START_API
            try await connection.sendEvent(.nextValidId(IBNextValidIdEvent(orderId: 100)), serverVersion: serverVersion)
            try await connection.sendEvent(.managedAccounts(IBManagedAccountsEvent(accountsList: "DU0000000")), serverVersion: serverVersion)
            _ = try await connectTask.value
        }

        func nextRequest() async throws -> IBRequest? {
            while let request = try await connection.readRequest(serverVersion: serverVersion) {
                if request == .reqCurrentTime { continue }
                return request
            }
            return nil
        }

        func send(_ event: IBEvent) async throws {
            try await connection.sendEvent(event, serverVersion: serverVersion)
        }
    }

    private actor BudgetRecorder {
        private(set) var counts: [Int] = []

        func record(_ count: Int) {
            counts.append(count)
        }
    }

    private static func makeClient(
        scannersLimit: Int = 10,
        requestAnswerSeconds: TimeInterval = 30
    ) -> (client: IBClient, peer: WirePeer, clock: TestClock) {
        let clock = TestClock()
        let pair = MockTransportPair()
        var pacing = IBPacingConfiguration()
        pacing.initialMaxMessagesPerSecond = 500
        var budget = IBMarketDataBudgetConfiguration()
        budget.scannersLimit = scannersLimit
        var config = IBClientConfiguration(pacing: pacing, budget: budget)
        config.heartbeatIntervalSeconds = 1_000_000
        config.requestAnswerSeconds = requestAnswerSeconds
        let client = IBClient(transport: pair.client, configuration: config, clock: clock)
        let peer = WirePeer(transport: pair.server)
        return (client, peer, clock)
    }

    private static func scan(_ code: String) -> IBScannerSubscription {
        IBScannerSubscription(numberOfRows: 10, instrument: "STK", locationCode: "STK.US.MAJOR", scanCode: code)
    }

    private static func sampleElements() -> [IBScannerDataElement] {
        [
            IBScannerDataElement(
                rank: 0,
                contract: IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD"),
                marketName: "NMS"
            )
        ]
    }

    @Test("runScannerSnapshot takes a MarketDataBudget scanner slot while open and releases it on answer, 165, error, and cancel")
    func oneShotScannerBudgetLifecycle() async throws {
        let (client, peer, _) = Self.makeClient(scannersLimit: 10)
        let recorder = BudgetRecorder()
        let events = await client.events()
        let eventTask = Task {
            for await event in events {
                if case .budgetUpdated(let budget) = event {
                    await recorder.record(budget.scannersUsed)
                }
            }
        }
        defer { eventTask.cancel() }

        try await peer.handshake(client: client)

        // 1. Successful scanner snapshot: occupies 1 slot while open, returns to 0 after cancel is sent.
        let okTask = Task { try await client.runScannerSnapshot(Self.scan("TOP_PERC_GAIN")) }
        guard case .reqScannerSubscription(let req1)? = try await peer.nextRequest() else {
            Issue.record("Expected reqScannerSubscription")
            return
        }
        #expect((await client.currentDataBudget()).scannersUsed == 1)
        try await peer.send(.scannerData(IBScannerDataEvent(reqId: req1.reqId, elements: Self.sampleElements())))
        guard case .cancelScannerSubscription(let cancel1)? = try await peer.nextRequest() else {
            Issue.record("Expected cancelScannerSubscription")
            return
        }
        #expect(cancel1.reqId == req1.reqId)
        let rows = try await okTask.value
        #expect(rows.count == 1)
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        // 2. Empty result via error 165: occupies 1 slot while open, returns to 0 after cancel.
        let emptyTask = Task { try await client.runScannerSnapshot(Self.scan("MOST_ACTIVE")) }
        guard case .reqScannerSubscription(let req2)? = try await peer.nextRequest() else {
            Issue.record("Expected reqScannerSubscription for 165 test")
            return
        }
        #expect((await client.currentDataBudget()).scannersUsed == 1)
        try await peer.send(.errorMessage(IBErrorMessageEvent(id: req2.reqId, errorCode: 165, errorMsg: "Historical Market Data Service query message:no items retrieved")))
        _ = try await peer.nextRequest() // cancelScannerSubscription
        #expect(try await emptyTask.value.isEmpty)
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        // 3. Gateway failure (error 162): releases slot on failure.
        let failTask = Task { try await client.runScannerSnapshot(Self.scan("DISABLED_SCAN")) }
        guard case .reqScannerSubscription(let req3)? = try await peer.nextRequest() else {
            Issue.record("Expected reqScannerSubscription for error 162 test")
            return
        }
        #expect((await client.currentDataBudget()).scannersUsed == 1)
        try await peer.send(.errorMessage(IBErrorMessageEvent(id: req3.reqId, errorCode: 162, errorMsg: "Scanner type is disabled")))
        await #expect(throws: (any Error).self) { _ = try await failTask.value }
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        // 4. Task cancellation while open: cancels scanner on gateway and releases slot.
        let cancelTask = Task { try await client.runScannerSnapshot(Self.scan("TOP_PERC_LOSE")) }
        guard case .reqScannerSubscription(let req4)? = try await peer.nextRequest() else {
            Issue.record("Expected reqScannerSubscription for cancellation test")
            return
        }
        #expect((await client.currentDataBudget()).scannersUsed == 1)
        cancelTask.cancel()
        guard case .cancelScannerSubscription(let cancel4)? = try await peer.nextRequest() else {
            Issue.record("Expected cancelScannerSubscription on task cancel")
            return
        }
        #expect(cancel4.reqId == req4.reqId)
        await #expect(throws: CancellationError.self) { _ = try await cancelTask.value }
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        // Budget events reported active scanner usage while scans were open.
        for _ in 0..<50 {
            if await recorder.counts.contains(1), await recorder.counts.last == 0 { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let recorded = await recorder.counts
        #expect(recorded.contains(1), "Expected budgetUpdated event with scannersUsed == 1, got \(recorded)")
        #expect(recorded.last == 0, "Expected final budgetUpdated with scannersUsed == 0, got \(recorded)")

        await client.disconnect()
    }

    @Test("Watchlist scanners and A92 earnings searches together never exceed the scanner limit")
    func watchlistAndEarningsRespectSharedScannerLimit() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let today = scenario.calendar.tradeDate(at: scenario.moment)
        for id in scenario.instruments.keys where scenario.instruments[id]?.kind == .stock {
            scenario.instruments[id]?.earningsAt = today.addingCalendarDays(25).easternDate(minuteOfDay: 0)
        }

        var limits = MockGateway.Limits.none
        limits.scanners = 4
        var budget = IBMarketDataBudgetConfiguration()
        budget.scannersLimit = 4

        let rig = try await BrokerRig.connected(scenario, limits: limits, budget: budget)
        let presets = ScannerPresetCode.allCases.map(\.rawValue)
        let stocks = scenario.instruments.values.filter { $0.kind == .stock }.map(\.symbol).sorted().prefix(4)
        #expect(presets.count >= 6 && stocks.count == 4)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for code in presets {
                group.addTask {
                    let rows = try await rig.broker.runScanner(code: code, limit: 10)
                    #expect(!rows.isEmpty, "Watchlist scan \(code) failed or was empty")
                }
            }
            for symbol in stocks {
                group.addTask {
                    let result = try await rig.broker.nextEarnings(of: try Contract.stock(symbol))
                    #expect(result?.day != nil, "Earnings search for \(symbol) failed")
                }
            }
            try await group.waitForAll()
        }

        var open = 0
        var peak = 0
        for request in await rig.gateway.requests {
            if request.message.name == "ScannerSubscriptionRequest" { open += 1 }
            if request.message.name == "CancelScannerSubscription" { open -= 1 }
            peak = max(peak, open)
        }
        #expect(peak > 0 && peak <= 4, "Peak concurrent scanners \(peak) exceeded limit 4")
        #expect(open == 0, "Expected all scanners to be cancelled, left \(open) open")
        #expect((await rig.broker.gatewayInfo()).budget.scannersUsed == 0)

        try await rig.until("Settings Data Budget observes active one-shot scanners and returns to 0") {
            let budgetEvents = await rig.log.all.compactMap { event -> Int? in
                if case .dataBudgetUpdated(let dataBudget) = event { return dataBudget.scannersUsed }
                return nil
            }
            return budgetEvents.contains(where: { $0 > 0 }) && budgetEvents.last == 0
        }
        await rig.end()
    }

    @Test("Person's own scans jump ahead of waiting earnings searches; cancelled waiters and standing scanners coordinate cleanly")
    func foregroundScansPreemptWaitingBackgroundScansAndShareLimitWithStanding() async throws {
        let (client, peer, _) = Self.makeClient(scannersLimit: 2)
        try await peer.handshake(client: client)

        // Fill 1 slot with a standing scanner and 1 slot with an open one-shot foreground scan (2/2 full).
        let standingSub = Self.scan("STANDING_1")
        _ = try await client.subscribeScanner(standingSub)
        guard case .reqScannerSubscription(let standingReq)? = try await peer.nextRequest() else {
            Issue.record("Expected standing reqScannerSubscription")
            return
        }
        #expect(standingReq.subscription.scanCode == "STANDING_1")

        let fg1 = Task { try await client.runScannerSnapshot(Self.scan("FG_1"), priority: .foreground) }
        guard case .reqScannerSubscription(let fg1Req)? = try await peer.nextRequest() else {
            Issue.record("Expected FG_1 reqScannerSubscription")
            return
        }
        #expect((await client.currentDataBudget()).scannersUsed == 2)

        // Enqueue two background (earnings) scans FIRST, then a foreground (watchlist) scan AFTER them.
        let bg1 = Task { try await client.runScannerSnapshot(Self.scan("EARNINGS_1"), priority: .background) }
        let bg2 = Task { try await client.runScannerSnapshot(Self.scan("EARNINGS_2"), priority: .background) }
        // Let both background tasks register in the actor queue before the foreground scan arrives.
        try? await Task.sleep(for: .milliseconds(20))
        let fg2 = Task { try await client.runScannerSnapshot(Self.scan("FG_2"), priority: .foreground) }
        try? await Task.sleep(for: .milliseconds(20))

        // Cancel bg2 while still waiting for a slot: must throw CancellationError without touching wire or leaking a slot.
        bg2.cancel()
        await #expect(throws: CancellationError.self) { _ = try await bg2.value }
        #expect((await client.currentDataBudget()).scannersUsed == 2)

        // Finish FG_1 -> the freed slot MUST go to FG_2 (foreground) ahead of EARNINGS_1 (background)!
        try await peer.send(.scannerData(IBScannerDataEvent(reqId: fg1Req.reqId, elements: Self.sampleElements())))
        guard case .cancelScannerSubscription(let cancelFg1)? = try await peer.nextRequest() else {
            Issue.record("Expected cancel for FG_1 before next scan starts")
            return
        }
        #expect(cancelFg1.reqId == fg1Req.reqId)
        _ = try await fg1.value

        guard case .reqScannerSubscription(let nextReq)? = try await peer.nextRequest() else {
            Issue.record("Expected next reqScannerSubscription after FG_1 released its slot")
            return
        }
        #expect(nextReq.subscription.scanCode == "FG_2", "Person's own scan must precede waiting earnings search, got \(nextReq.subscription.scanCode ?? "nil")")
        #expect((await client.currentDataBudget()).scannersUsed == 2)

        // Unsubscribe the standing scanner -> frees its slot for EARNINGS_1!
        try await client.unsubscribeScanner(standingSub)
        guard case .cancelScannerSubscription(let cancelStanding)? = try await peer.nextRequest() else {
            Issue.record("Expected cancel for STANDING_1")
            return
        }
        #expect(cancelStanding.reqId == standingReq.reqId)

        guard case .reqScannerSubscription(let bgReq)? = try await peer.nextRequest() else {
            Issue.record("Expected EARNINGS_1 to run once standing scanner released its slot")
            return
        }
        #expect(bgReq.subscription.scanCode == "EARNINGS_1")
        #expect((await client.currentDataBudget()).scannersUsed == 2)

        // Complete FG_2 and EARNINGS_1 -> budget returns to 0.
        try await peer.send(.scannerData(IBScannerDataEvent(reqId: nextReq.reqId, elements: Self.sampleElements())))
        _ = try await peer.nextRequest() // cancel FG_2
        _ = try await fg2.value
        #expect((await client.currentDataBudget()).scannersUsed == 1)

        try await peer.send(.scannerData(IBScannerDataEvent(reqId: bgReq.reqId, elements: Self.sampleElements())))
        _ = try await peer.nextRequest() // cancel EARNINGS_1
        _ = try await bg1.value
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        await client.disconnect()
    }

    @Test("Timeout and upstream 1100 outage release open and queued one-shot scanner slots")
    func timeoutAndOutageReleaseScannerSlots() async throws {
        let (client, peer, clock) = Self.makeClient(scannersLimit: 1, requestAnswerSeconds: 5)
        try await peer.handshake(client: client)

        // 1. Timeout releases the slot and lets the next waiter proceed.
        let timedOut = Task { try await client.runScannerSnapshot(Self.scan("SLOW_SCAN")) }
        guard case .reqScannerSubscription(let slowReq)? = try await peer.nextRequest() else {
            Issue.record("Expected SLOW_SCAN reqScannerSubscription")
            return
        }
        #expect((await client.currentDataBudget()).scannersUsed == 1)
        await clock.waitForSleeper(dueIn: .seconds(5))
        clock.advance(seconds: 6)
        guard case .cancelScannerSubscription(let cancelSlow)? = try await peer.nextRequest() else {
            Issue.record("Expected cancelScannerSubscription on timeout")
            return
        }
        #expect(cancelSlow.reqId == slowReq.reqId)
        await #expect(throws: IBClientError.answerTimedOut) { _ = try await timedOut.value }
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        // 2. Upstream outage (1100) fails both the open scanner and a queued waiter, returning used count to 0.
        let openScan = Task { try await client.runScannerSnapshot(Self.scan("OPEN_BEFORE_1100")) }
        guard case .reqScannerSubscription = try await peer.nextRequest() else {
            Issue.record("Expected OPEN_BEFORE_1100")
            return
        }
        let queuedScan = Task { try await client.runScannerSnapshot(Self.scan("QUEUED_BEFORE_1100"), priority: .background) }
        try? await Task.sleep(for: .milliseconds(20))
        #expect((await client.currentDataBudget()).scannersUsed == 1)

        try await peer.send(.errorMessage(IBErrorMessageEvent(id: -1, errorCode: 1_100, errorMsg: "Connectivity lost")))
        await #expect(throws: (any Error).self) { _ = try await openScan.value }
        await #expect(throws: (any Error).self) { _ = try await queuedScan.value }
        #expect((await client.currentDataBudget()).scannersUsed == 0)

        await client.disconnect()
    }

    @Test("Default 10-scanner limit holds when 8 watchlist scans and 4 earnings searches run together")
    func defaultTenLimitHoldsUnderCombinedLoad() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let today = scenario.calendar.tradeDate(at: scenario.moment)
        for id in scenario.instruments.keys where scenario.instruments[id]?.kind == .stock {
            scenario.instruments[id]?.earningsAt = today.addingCalendarDays(18).easternDate(minuteOfDay: 0)
        }

        var limits = MockGateway.Limits.none
        limits.scanners = 10
        let rig = try await BrokerRig.connected(scenario, limits: limits)
        let presets = ScannerPresetCode.allCases.map(\.rawValue)
        let stocks = scenario.instruments.values.filter { $0.kind == .stock }.map(\.symbol).sorted().prefix(4)

        try await withThrowingTaskGroup(of: Void.self) { group in
            for idx in 0..<8 {
                let code = presets[idx % presets.count]
                group.addTask {
                    let rows = try await rig.broker.runScanner(code: code, limit: 10)
                    #expect(!rows.isEmpty)
                }
            }
            for symbol in stocks {
                group.addTask {
                    let found = try await rig.broker.nextEarnings(of: try Contract.stock(symbol))
                    #expect(found?.day != nil)
                }
            }
            try await group.waitForAll()
        }

        var open = 0
        var peak = 0
        for request in await rig.gateway.requests {
            if request.message.name == "ScannerSubscriptionRequest" { open += 1 }
            if request.message.name == "CancelScannerSubscription" { open -= 1 }
            peak = max(peak, open)
        }
        #expect(peak > 0 && peak <= 10, "Peak concurrent scanners \(peak) exceeded default limit 10")
        #expect(open == 0)
        #expect((await rig.broker.gatewayInfo()).budget.scannersUsed == 0)
        await rig.end()
    }
}
