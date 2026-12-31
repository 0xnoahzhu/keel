import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// Step A242: a known order end from IBKR is told at the latest `finishedOrdersSeconds` (2 s) after it even when
/// `reqCompletedOrders` is silent or late (P1), and an order whose known fills cover its whole size leaves working
/// orders as filled on the first complete open-order list without it (P2).
@Suite("A242: known ends told promptly and filled orders leave working orders at once", .timeLimit(.minutes(4)))
@MainActor
struct KnownEndsAndFilledOrdersA242Tests {
    private nonisolated static let apple = try! Contract.stock("AAPL")
    private nonisolated static let nvda = try! Contract.stock("NVDA")
    private nonisolated static let host = "127.0.0.1"
    private nonisolated static let port = 4_002
    /// Keel connects as clientId 1 so foreign API client orders (e.g. clientId 7) and TWS orders (clientId 0) are truly foreign.
    private nonisolated static let clientId = 1

    enum FinishedTiming: String, CaseIterable {
        case answering, late20s, late70s, silentForever
    }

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
            clientId: Int = KnownEndsAndFilledOrdersA242Tests.clientId,
            configureBroker: (inout IBBrokerConfiguration) -> Void = { _ in }
        ) async throws {
            let clock = TestClock(now: scenario.moment)
            let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
            let place = GatewayPlace(host: KnownEndsAndFilledOrdersA242Tests.host, port: KnownEndsAndFilledOrdersA242Tests.port, clientId: clientId)
            var clientConfig = MockGatewayRig.wideOpen()
            clientConfig.clientId = Int32(place.clientId)
            clientConfig.isReadOnly = false
            clientConfig.heartbeatIntervalSeconds = 1_000_000
            clientConfig.handshakeTimeoutSeconds = 10
            clientConfig.requestAnswerSeconds = 60
            let client = IBClient(
                place: place,
                transportTo: { _ in try await gateway.openTransport() },
                configuration: clientConfig,
                clock: clock
            )
            var brokerConfig = IBBrokerConfiguration(host: place.host, port: place.port)
            brokerConfig.autoReconnect = true
            configureBroker(&brokerConfig)
            let broker = IBBroker(client: client, configuration: brokerConfig)
            let sounds = SilentSoundOutput()
            var settings = KeelSettings()
            settings.autoReconnect = true
            settings.notificationChannels[.order] = NotificationChannelFlags(inKeel: true, macOS: false, sound: true)
            let choice = GatewayChoice(host: place.host, port: place.port, clientId: place.clientId, isReadOnly: false)
            let rootDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a242")
            let (store, _) = try await KeelStore.makeIsolated(
                broker: broker,
                clock: clock,
                rootDirectory: rootDir,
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
            self.root = rootDir
            self.sounds = sounds
            await store.open()
        }

        func drain(_ rounds: Int = 20) async {
            for _ in 0..<rounds { await Task.yield() }
            try? await Task.sleep(for: .milliseconds(2))
            await store.flushBrokerEvents()
            for _ in 0..<10 { await Task.yield() }
        }

        @discardableResult
        func stepClock(upTo maxSeconds: Double, step: Double = 0.25, until stop: () async -> Bool = { false }) async -> Double {
            let start = clock.now
            await drain()
            while !(await stop()), clock.now.timeIntervalSince(start) < maxSeconds - 0.000_1 {
                let remaining = maxSeconds - clock.now.timeIntervalSince(start)
                clock.advance(seconds: min(step, remaining))
                await drain()
            }
            return clock.now.timeIntervalSince(start)
        }

        func connectWithin(_ maxSeconds: Double = 4.0) async -> Bool {
            var done = false
            let task = Task { @MainActor in
                await self.store.connect()
                done = true
            }
            _ = await stepClock(upTo: maxSeconds, step: 0.1) { done && self.store.connectionState.isConnected }
            if done { await task.value }
            return done && store.connectionState.isConnected
        }

        /// Only the way to a test: right after the connection the broker still opens its lines, which takes real time and none of the test
        /// clock, and the first question for the orders of others waits behind them.
        func waitUntilListed(_ permIds: [Int64]) async {
            _ = await stepClock(upTo: 10.0, step: 0.25) {
                if permIds.allSatisfy({ id in self.store.liveOpenOrders.contains { $0.permId == Int(id) } }) { return true }
                try? await Task.sleep(for: .milliseconds(50))
                return false
            }
        }

        func applyFinishedTiming(_ timing: FinishedTiming) async {
            switch timing {
            case .answering:
                await gateway.holdBackFinishedOrders(false)
                await gateway.delayFinishedOrders(by: 0)
            case .late20s:
                await gateway.holdBackFinishedOrders(false)
                await gateway.delayFinishedOrders(by: 20)
            case .late70s:
                await gateway.delayFinishedOrders(by: 0)
                await gateway.holdBackFinishedOrders(true)
            case .silentForever:
                await gateway.delayFinishedOrders(by: 0)
                await gateway.holdBackFinishedOrders(true)
            }
        }

        /// Advances the clock through a late finished-orders reply (20 s or 70 s) or 70 s of total silence.
        func waitForLateFinishedOrders(
            _ timing: FinishedTiming,
            since start: Date,
            untilUpdated: () async -> Bool = { false }
        ) async {
            switch timing {
            case .answering:
                _ = await stepClock(upTo: 3.0, step: 0.25)
            case .late20s:
                let to25 = max(0.0, 25.0 - clock.now.timeIntervalSince(start))
                _ = await stepClock(upTo: to25, step: 0.5, until: untilUpdated)
            case .late70s:
                let to70 = max(0.0, 70.0 - clock.now.timeIntervalSince(start))
                _ = await stepClock(upTo: to70, step: 1.0)
                await gateway.holdBackFinishedOrders(false)
                _ = await stepClock(upTo: 8.0, step: 0.5, until: untilUpdated)
            case .silentForever:
                let to70 = max(0.0, 70.0 - clock.now.timeIntervalSince(start))
                _ = await stepClock(upTo: to70, step: 1.0)
            }
        }

        var orderEndSoundsCount: Int {
            sounds.playedCues.filter { $0 == .order || $0 == .reject }.count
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

    // MARK: - Owner Case (a): Own DAY order cancelled, then same order placed as GTC 50 s later (healthy connection)

    @Test("Owner case (a): own DAY order cancelled on healthy connection tells word within 2 s, before same GTC order placed 50 s later; second order never touched", arguments: FinishedTiming.allCases, [true, false])
    func ownerCaseAOwnDayOrderCancelledThenGtc50sLater(_ timing: FinishedTiming, _ silentFromStart: Bool) async throws {
        let desk = try await Desk()
        if silentFromStart, timing != .answering {
            await desk.applyFinishedTiming(timing)
        }
        try #require(await desk.connectWithin(4.0))
        if !silentFromStart {
            await desk.applyFinishedTiming(timing)
        }

        let dayOrder = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 200, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.contains { $0.id == dayOrder.id } }
        #expect(desk.store.liveOpenOrders.contains { $0.id == dayOrder.id })

        let mark = await desk.log.count
        let soundsBefore = desk.orderEndSoundsCount
        let cancelStart = desk.clock.now
        try await desk.store.cancelOrder(id: dayOrder.id, in: .sample)
        await desk.drain()

        // Row leaves working orders at once.
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { !desk.store.liveOpenOrders.contains { $0.id == dayOrder.id } }
        #expect(!desk.store.liveOpenOrders.contains { $0.id == dayOrder.id }, "Row must leave working orders at once")

        // The word must arrive at the latest finishedOrdersSeconds (2 s) after the end, NEVER 60 s later.
        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(dayOrder.id)-") }
        }
        let wordElapsed = desk.clock.now.timeIntervalSince(cancelStart)
        let dayNotes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(dayOrder.id)-") }
        #expect(dayNotes.count == 1, "Word for cancelled DAY order must arrive within 2 s, got \(dayNotes.count) at \(wordElapsed) s")
        #expect(wordElapsed <= 2.5, "Expected <= 2.5 s, got \(wordElapsed) s")
        #expect(dayNotes.first?.item.order?.news == .cancelled)
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)

        // Advance to 50 s after the cancel, then place the exact same order again as GTC.
        let to50 = max(0.0, 50.0 - desk.clock.now.timeIntervalSince(cancelStart))
        _ = await desk.stepClock(upTo: to50, step: 1.0)
        // Word was already there before the second order is placed.
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(dayOrder.id)-") }.count == 1)

        let gtcOrder = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 200, tif: .gtc
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.contains { $0.id == gtcOrder.id } }
        #expect(desk.store.liveOpenOrders.contains { $0.id == gtcOrder.id && $0.tif == .gtc })

        let markAfterSecond = await desk.log.count
        let soundsBeforeLate = desk.orderEndSoundsCount
        // Step past 60 s timeout and past 70 s (releasing late finished orders when applicable).
        await desk.waitForLateFinishedOrders(timing, since: cancelStart) {
            desk.store.liveCompletedOrders.first { $0.order.id == dayOrder.id }?.statusText == "Cancelled by Trader"
        }

        // Second order is NEVER touched.
        #expect(desk.store.liveOpenOrders.contains { $0.id == gtcOrder.id && $0.status.isWorking && $0.tif == .gtc })
        #expect(!desk.store.liveCompletedOrders.contains { $0.order.id == gtcOrder.id })
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(gtcOrder.id)-") }.isEmpty)

        // Zero second words or sounds after the second order was placed (even at 60 s or when late finished orders answer).
        let lateCancels = await desk.log.since(markAfterSecond).filter {
            if case .orderCancelled = $0 { true } else { false }
        }
        #expect(lateCancels.isEmpty, "No late .orderCancelled may arrive after the second order is placed: \(lateCancels)")
        let totalDayCancels = await desk.log.since(mark).filter {
            if case .orderCancelled(_, dayOrder.id, _, _) = $0 { true } else { false }
        }
        #expect(totalDayCancels.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(dayOrder.id)-") }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsBeforeLate, "Late finished orders must play no second sound")
        if timing != .silentForever {
            let row = try #require(desk.store.liveCompletedOrders.first { $0.order.id == dayOrder.id })
            #expect(row.outcome == .cancelled && row.statusText == "Cancelled by Trader")
        }
        await desk.end()
    }

    // MARK: - Owner Case (b): Foreign order (orderId 815, clientId 7) filled whole, no outage

    @Test("Owner case (b): foreign order (orderId 815, clientId 7) filled whole leaves working orders on first open-order list without it, no outage", arguments: FinishedTiming.allCases)
    func ownerCaseBForeignOrder815Client7FilledWholeNoOutage(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        await desk.applyFinishedTiming(timing)
        try #require(await desk.connectWithin(4.0))

        let permId = try #require(await desk.gateway.addForeignOrder(
            orderId: 815, clientId: 7, "AAPL", "BUY", 100, "LMT", limit: 210, tif: "DAY"
        ))
        await desk.waitUntilListed([permId])
        let foreign = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(permId) })
        #expect(foreign.orderId == 815 && foreign.clientId == 7 && foreign.totalQuantity == 100)

        let mark = await desk.log.count
        let soundsBefore = desk.orderEndSoundsCount

        // Hold back open-order lists briefly so fills arrive BEFORE any open-order list without it.
        await desk.gateway.holdBackOrders(true)
        let fillStart = desk.clock.now
        await desk.gateway.fill(permId: permId, price: 210.00)
        _ = await desk.stepClock(upTo: 2.0, step: 0.25) {
            desk.store.liveExecutions.contains { $0.permId == Int(permId) && $0.quantity == 100 }
        }
        #expect(desk.store.liveExecutions.contains { $0.permId == Int(permId) && $0.quantity == 100 })

        // While fills cover it but NO open-order list has come yet: nothing false may be told.
        let beforeListEvents = await desk.log.since(mark)
        #expect(!beforeListEvents.contains { if case .orderCancelled(_, foreign.id, _, _) = $0 { true } else { false } })
        #expect(!beforeListEvents.contains { if case .orderRejected(_, foreign.id, _, _) = $0 { true } else { false } })
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(foreign.id)-") }.isEmpty)
        #expect(desk.orderEndSoundsCount == soundsBefore)

        // Now allow the VERY FIRST complete open-order list without it to arrive.
        let openAsksBefore = await desk.gateway.requests(named: "AllOpenOrdersRequest").count
        await desk.gateway.holdBackOrders(false)
        // Must end on that first complete list without waiting for a second list, for 10 s, or for finished orders.
        _ = await desk.stepClock(upTo: 3.5, step: 0.25) {
            !desk.store.liveOpenOrders.contains { $0.id == foreign.id }
        }
        let openAsksAfter = await desk.gateway.requests(named: "AllOpenOrdersRequest").count
        #expect(!desk.store.liveOpenOrders.contains { $0.id == foreign.id }, "Must leave working orders on first complete list without it")
        #expect(openAsksAfter - openAsksBefore <= 1, "Must not wait for a second open-order list (asked \(openAsksAfter - openAsksBefore) times)")

        let ended = try #require(desk.store.liveCompletedOrders.first { $0.order.id == foreign.id })
        #expect(ended.outcome == .filled && !ended.isEndedUnseen)
        #expect(ended.order.filledQuantity == 100 && ended.order.averageFillPrice == 210.00)
        #expect(ended.statusText == "Filled Size: 100")

        // Advance through late finished orders (20 s / 70 s) or 70 s silence: still zero cancel/reject events or sounds.
        await desk.waitForLateFinishedOrders(timing, since: fillStart) {
            desk.store.gatewayInfo?.knowsFinishedOrders == true
        }
        let allEvents = await desk.log.since(mark)
        #expect(!allEvents.contains { if case .orderCancelled(_, foreign.id, _, _) = $0 { true } else { false } })
        #expect(!allEvents.contains { if case .orderRejected(_, foreign.id, _, _) = $0 { true } else { false } })
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(foreign.id)-") }.isEmpty)
        #expect(desk.orderEndSoundsCount == soundsBefore)
        #expect(desk.store.notificationEntries.contains { $0.item.kind == .fill && $0.item.title.contains("Bought 100 AAPL @ 210.00") })
        await desk.end()
    }

    // MARK: - P2: Partial fill keeps A240 rules; multiple partial fills summing to whole size end on first list

    @Test("P2: partly filled foreign order keeps A240 rules (2 lists + 10 s); multi-fill whole order ends on first list", arguments: FinishedTiming.allCases)
    func partialFillKeepsA240AndMultiFillWholeEndsImmediately(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        await desk.applyFinishedTiming(timing)
        try #require(await desk.connectWithin(4.0))

        let partialPerm = try #require(await desk.gateway.addForeignOrder(
            orderId: 816, clientId: 7, "AAPL", "BUY", 100, "LMT", limit: 205, tif: "DAY"
        ))
        let multiPerm = try #require(await desk.gateway.addForeignOrder(
            orderId: 817, clientId: 7, "AAPL", "BUY", 100, "LMT", limit: 206, tif: "DAY"
        ))
        await desk.waitUntilListed([partialPerm, multiPerm])
        let partialOrder = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(partialPerm) })
        let multiOrder = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(multiPerm) })

        let start = desk.clock.now
        // Partial: 40 filled (plus duplicate + correction -> still 40 < 100), then cancelled outside.
        await desk.gateway.fill(permId: partialPerm, shares: 40, price: 205.00)
        await desk.gateway.duplicateLastFill(permId: partialPerm)
        await desk.gateway.correctFill(permId: partialPerm, price: 205.20)
        await desk.gateway.cancelFromOutside(permId: partialPerm)
        // Multi-fill whole: 40 @ 206.00 + 60 @ 206.50 = 100 @ 206.30.
        await desk.gateway.fill(permId: multiPerm, shares: 40, price: 206.00)
        await desk.gateway.fill(permId: multiPerm, shares: 60, price: 206.50)

        // Within the first open-order poll (<= 3.5 s): multiOrder MUST already be ended as filled!
        _ = await desk.stepClock(upTo: 3.5, step: 0.25) { !desk.store.liveOpenOrders.contains { $0.id == multiOrder.id } }
        #expect(!desk.store.liveOpenOrders.contains { $0.id == multiOrder.id })
        let endedMulti = try #require(desk.store.liveCompletedOrders.first { $0.order.id == multiOrder.id })
        #expect(endedMulti.outcome == .filled && !endedMulti.isEndedUnseen && endedMulti.order.filledQuantity == 100)
        let avg = try #require(endedMulti.order.averageFillPrice)
        #expect(abs(avg - 206.30) < 0.000_1)

        if timing == .answering {
            // When finished orders answer quickly, the partly filled cancelled order settles with IBKR's words.
            _ = await desk.stepClock(upTo: 3.0, step: 0.25) { !desk.store.liveOpenOrders.contains { $0.id == partialOrder.id } }
            let endedPartial = try #require(desk.store.liveCompletedOrders.first { $0.order.id == partialOrder.id })
            #expect(endedPartial.outcome == .cancelled && !endedPartial.isEndedUnseen && endedPartial.order.filledQuantity == 40)
            #expect(endedPartial.statusText == "Cancelled by Trader")
        } else {
            // When finished orders are silent/late: partly filled order MUST STILL stand after 1st sweep (keeps A240 2 lists + 10 s!).
            #expect(desk.store.liveOpenOrders.contains { $0.id == partialOrder.id }, "Partly filled order must not end on first list")
            _ = await desk.stepClock(upTo: 16.0, step: 0.5) { !desk.store.liveOpenOrders.contains { $0.id == partialOrder.id } }
            let partialElapsed = desk.clock.now.timeIntervalSince(start)
            #expect(!desk.store.liveOpenOrders.contains { $0.id == partialOrder.id })
            #expect(partialElapsed >= 12.0, "Partly filled order must keep A240 2-list + 10 s wait, got \(partialElapsed) s")
            let endedPartial = try #require(desk.store.liveCompletedOrders.first { $0.order.id == partialOrder.id })
            #expect(endedPartial.outcome == .cancelled && endedPartial.isEndedUnseen && endedPartial.order.filledQuantity == 40)
            let notesBeforeLate = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(partialOrder.id)-") }.count
            let soundsBeforeLate = desk.orderEndSoundsCount
            #expect(notesBeforeLate == 1)

            await desk.waitForLateFinishedOrders(timing, since: start) {
                desk.store.liveCompletedOrders.first { $0.order.id == partialOrder.id }?.statusText == "Cancelled by Trader"
            }
            if timing != .silentForever {
                let upgraded = try #require(desk.store.liveCompletedOrders.first { $0.order.id == partialOrder.id })
                #expect(!upgraded.isEndedUnseen && upgraded.statusText == "Cancelled by Trader" && upgraded.order.filledQuantity == 40)
            }
            #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(partialOrder.id)-") }.count == 1)
            #expect(desk.orderEndSoundsCount == soundsBeforeLate)
        }
        await desk.end()
    }

    // MARK: - P1: Cancel from TWS or by IBKR

    @Test("P1: own order cancelled from TWS or by IBKR tells word within 2 s and learns reason silently when finished orders answer late", arguments: FinishedTiming.allCases)
    func cancelFromTwsOrIBKR(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))
        await desk.applyFinishedTiming(timing)

        let order = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 50, limitPrice: 201, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.first { $0.id == order.id }?.permId != nil }
        let permId = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == order.id }?.permId))

        let start = desk.clock.now
        let soundsBefore = desk.orderEndSoundsCount
        await desk.gateway.cancelFromOutside(permId: permId)

        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(order.id)-") }
        }
        let elapsed = desk.clock.now.timeIntervalSince(start)
        #expect(elapsed <= 2.5, "Cancel from TWS/IBKR must tell word within 2 s, got \(elapsed) s")
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)

        let soundsAfterWord = desk.orderEndSoundsCount
        await desk.waitForLateFinishedOrders(timing, since: start) {
            desk.store.liveCompletedOrders.first { $0.order.id == order.id }?.statusText == "Cancelled by Trader"
        }
        if timing != .silentForever {
            let row = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
            #expect(row.statusText == "Cancelled by Trader")
        }
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsAfterWord)
        await desk.end()
    }

    // MARK: - P1: Refusal (Inactive with 201 reason after, and Inactive without 201)

    @Test("P1: Inactive refusal waits for reasonSeconds (2 s) for its reason and tells word at 2 s even when finished orders are silent", arguments: FinishedTiming.allCases, [true, false])
    func refusalInactiveWaitsForReasonNotFinishedOrders(_ timing: FinishedTiming, _ sendsReason201: Bool) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))
        await desk.applyFinishedTiming(timing)

        let order = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 25, limitPrice: 202, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.first { $0.id == order.id }?.permId != nil }
        let permId = try #require(desk.store.liveOpenOrders.first { $0.id == order.id }?.permId)

        let mark = await desk.log.count
        let soundsBefore = desk.orderEndSoundsCount
        let start = desk.clock.now
        // Prevent open-order poll from resurrecting this synthetic Inactive test order (not removed from gateway.book).
        await desk.gateway.holdBackOrders(true)
        // IBKR sends OrderStatus Inactive without reason first.
        await desk.gateway.say(WireMessage("OrderStatus", [
            "orderId": order.orderId, "status": "Inactive", "filled": Decimal(0), "remaining": Decimal(25),
            "avgFillPrice": 0.0, "permId": permId, "parentId": 0, "lastFillPrice": 0.0,
            "clientId": Self.clientId, "whyHeld": "", "mktCapPrice": 0.0
        ]))
        await desk.drain()
        #expect(!desk.store.liveOpenOrders.contains { $0.id == order.id })

        // At 0.5 s, still waiting for reason (even if reqCompletedOrders answered at 0.3 s).
        _ = await desk.stepClock(upTo: 0.5, step: 0.1)
        let earlyRejects = await desk.log.since(mark).filter { if case .orderRejected(_, order.id, _, _) = $0 { true } else { false } }
        #expect(earlyRejects.isEmpty, "Refusal must wait for its reason before publishing")

        if sendsReason201 {
            // 201 reason arrives at 0.5 s -> told right away with the exact reason.
            await desk.gateway.notify(201, "Order rejected - reason:Insufficient margin for this order.", id: order.orderId)
            _ = await desk.stepClock(upTo: 0.5, step: 0.1) {
                desk.store.notificationEntries.contains { $0.item.kind == .reject && $0.item.body.contains("Insufficient margin") }
            }
            let rejects = await desk.log.since(mark).filter { if case .orderRejected(_, order.id, _, _) = $0 { true } else { false } }
            #expect(rejects.count == 1)
            #expect(desk.store.notificationEntries.filter { $0.item.kind == .reject && $0.item.body.contains("Insufficient margin") }.count == 1)
        } else {
            // No 201 arrives: must wait up to reasonSeconds (2 s), NOT 62 s!
            _ = await desk.stepClock(upTo: 1.0, step: 0.25)
            let midRejects = await desk.log.since(mark).filter { if case .orderRejected(_, order.id, _, _) = $0 { true } else { false } }
            #expect(midRejects.isEmpty, "At 1.5 s must still be waiting for reasonSeconds (2 s)")

            _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
                desk.store.notificationEntries.contains { $0.item.kind == .reject }
            }
            let elapsed = desk.clock.now.timeIntervalSince(start)
            #expect(elapsed <= 2.5, "Inactive without reason must publish at reasonSeconds (2 s), got \(elapsed) s")
            let rejects = await desk.log.since(mark).filter { if case .orderRejected(_, order.id, _, _) = $0 { true } else { false } }
            #expect(rejects.count == 1)
        }
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)

        let soundsAfterWord = desk.orderEndSoundsCount
        await desk.waitForLateFinishedOrders(timing, since: start)
        let finalRejects = await desk.log.since(mark).filter { if case .orderRejected(_, order.id, _, _) = $0 { true } else { false } }
        #expect(finalRejects.count == 1)
        #expect(desk.orderEndSoundsCount == soundsAfterWord)
        await desk.end()
    }

    // MARK: - P1: Expiry

    @Test("P1: expiry uses expired words when finished orders answer in time, else tells word within 2 s and upgrades silently when late", arguments: FinishedTiming.allCases)
    func expiryPromptAndSilentLateReason(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))
        await desk.applyFinishedTiming(timing)

        let order = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 195, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.first { $0.id == order.id }?.permId != nil }
        let permId = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == order.id }?.permId))

        let mark = await desk.log.count
        let soundsBefore = desk.orderEndSoundsCount
        let start = desk.clock.now
        await desk.gateway.expire(permId: permId)

        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(order.id)-") }
        }
        let elapsed = desk.clock.now.timeIntervalSince(start)
        #expect(elapsed <= 2.5, "Expired order word must arrive within 2 s, got \(elapsed) s")
        let notes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }
        #expect(notes.count == 1)
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)
        if timing == .answering {
            #expect(notes.first?.item.order?.news == .expired)
            let row = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
            #expect(row.outcome == .expired && row.statusText == CompletedOrder.expiredWithItsDay)
        }

        let soundsAfterWord = desk.orderEndSoundsCount
        await desk.waitForLateFinishedOrders(timing, since: start) {
            desk.store.liveCompletedOrders.first { $0.order.id == order.id }?.outcome == .expired
        }
        if timing != .silentForever {
            let row = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
            #expect(row.outcome == .expired && row.statusText == CompletedOrder.expiredWithItsDay)
        }
        let cancelEvents = await desk.log.since(mark).filter { if case .orderCancelled(_, order.id, _, _) = $0 { true } else { false } }
        #expect(cancelEvents.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsAfterWord)
        await desk.end()
    }

    // MARK: - P1: Protective stop of a position

    @Test("P1: protective stop cancelled outside warns that position has no stop promptly (never a minute late)", arguments: FinishedTiming.allCases)
    func protectiveStopCancelledOutsideWarnsPromptly(_ timing: FinishedTiming) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        // Remove the default foreign NVDA stop so Keel places its own protective stop for the 600 NVDA position.
        scenario.workingOrders.removeAll { $0.contract.text("symbol") == "NVDA" }
        let desk = try await Desk(scenario: scenario)
        try #require(await desk.connectWithin(4.0))

        let stop = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.nvda, side: .sell, orderType: "STP", quantity: 600, auxPrice: 172, tif: .gtc
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.first { $0.id == stop.id }?.permId != nil }
        let permId = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == stop.id }?.permId))

        await desk.applyFinishedTiming(timing)
        let mark = await desk.log.count
        let soundsBefore = desk.orderEndSoundsCount
        let start = desk.clock.now
        await desk.gateway.cancelFromOutside(permId: permId)

        // End word arrives within 2 s, and after StopOfAFailedClose.secondsForThePosition (2 s) the missing-stop warning arrives (~4 s, NOT 62 s).
        _ = await desk.stepClock(upTo: 6.0, step: 0.25) {
            desk.store.notificationEntries.contains { $0.item.title == "NVDA has no stop" }
        }
        let elapsed = desk.clock.now.timeIntervalSince(start)
        let warnings = desk.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }
        #expect(warnings.count == 1, "NVDA has no stop warning must arrive promptly, not a minute late")
        #expect(elapsed <= 5.5, "Expected warning within ~4.5 s, got \(elapsed) s")
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)

        let soundsAfterWarning = desk.orderEndSoundsCount
        await desk.waitForLateFinishedOrders(timing, since: start) {
            desk.store.liveCompletedOrders.first { $0.order.id == stop.id }?.statusText == "Cancelled by Trader"
        }
        if timing != .silentForever {
            let row = try #require(desk.store.liveCompletedOrders.first { $0.order.id == stop.id })
            #expect(row.statusText == "Cancelled by Trader")
        }
        let cancelEvents = await desk.log.since(mark).filter { if case .orderCancelled(_, stop.id, _, _) = $0 { true } else { false } }
        #expect(cancelEvents.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsAfterWarning)
        await desk.end()
    }

    // MARK: - P1: Bracket parts and OCA sibling reason

    @Test("P1: cancelled bracket entry ends entry and both children within 2 s, with silent late update", arguments: FinishedTiming.allCases)
    func bracketCancelledPromptly(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))
        let entry = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 50, limitPrice: 205,
            bracket: BrokerBracketAttachment(stopPrice: 195, stopOrderType: "STP", targetPrice: 245)
        ))
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveOpenOrders.filter { $0.contract.symbol == "AAPL" && $0.clientId == Self.clientId }.count == 3
        }
        let parts = desk.store.liveOpenOrders.filter { $0.contract.symbol == "AAPL" && $0.clientId == Self.clientId }
        #expect(parts.count == 3)
        let partIds = Set(parts.map(\.id))

        await desk.applyFinishedTiming(timing)
        let mark = await desk.log.count
        let start = desk.clock.now
        try await desk.store.cancelOrder(id: entry.id, in: .sample)

        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            partIds.allSatisfy { id in desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(id)-") } }
        }
        let elapsed = desk.clock.now.timeIntervalSince(start)
        #expect(elapsed <= 2.5, "All 3 bracket parts must be told within 2 s, got \(elapsed) s")
        for id in partIds {
            #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(id)-") }.count == 1)
        }
        let soundsAfterWords = desk.orderEndSoundsCount

        await desk.waitForLateFinishedOrders(timing, since: start) {
            partIds.allSatisfy { id in desk.store.liveCompletedOrders.first { $0.order.id == id }?.statusText == "Cancelled by Trader" }
        }
        if timing != .silentForever {
            for id in partIds {
                #expect(desk.store.liveCompletedOrders.first { $0.order.id == id }?.statusText == "Cancelled by Trader")
            }
        }
        let cancelEvents = await desk.log.since(mark).filter { if case .orderCancelled(_, let id, _, _) = $0 { partIds.contains(id) } else { false } }
        #expect(cancelEvents.count == 3)
        #expect(desk.orderEndSoundsCount == soundsAfterWords)
        await desk.end()
    }

    @Test("P1: OCA sibling cancelled when target fills gets sibling reason promptly and never duplicates on late finished orders", arguments: FinishedTiming.allCases)
    func ocaSiblingReasonPromptly(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))
        let entry = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 205,
            bracket: BrokerBracketAttachment(stopPrice: 195, stopOrderType: "STP", targetPrice: 245)
        ))
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveOpenOrders.filter { $0.parentId == entry.orderId }.count == 2
        }
        let children = desk.store.liveOpenOrders.filter { $0.parentId == entry.orderId }
        let target = try #require(children.first { $0.orderType == "LMT" })
        let stop = try #require(children.first { $0.orderType == "STP" })

        // Fill entry so both OCA siblings (target and stop) become active.
        await desk.gateway.fill(orderId: entry.orderId, clientId: Self.clientId, price: 205.00)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveOpenOrders.contains { $0.id == stop.id && $0.whyHeld?.contains("child") != true }
        }

        await desk.applyFinishedTiming(timing)
        let mark = await desk.log.count
        let start = desk.clock.now
        await desk.gateway.fill(orderId: target.orderId, clientId: Self.clientId, price: 245.00)

        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(stop.id)-") }
        }
        let elapsed = desk.clock.now.timeIntervalSince(start)
        #expect(elapsed <= 2.5, "OCA sibling stop must be told within 2 s, got \(elapsed) s")
        let endedStop = try #require(desk.store.liveCompletedOrders.first { $0.order.id == stop.id })
        #expect(endedStop.outcome == .cancelled && endedStop.statusText == "Cancelled by IBKR: the other side of the bracket filled")
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.item.title == "AAPL has no stop" }.isEmpty)
        let soundsAfterWord = desk.orderEndSoundsCount

        await desk.waitForLateFinishedOrders(timing, since: start) {
            desk.store.gatewayInfo?.knowsFinishedOrders == true
        }
        let finalStop = try #require(desk.store.liveCompletedOrders.first { $0.order.id == stop.id })
        #expect(finalStop.statusText == "Cancelled by IBKR: the other side of the bracket filled")
        let stopCancels = await desk.log.since(mark).filter { if case .orderCancelled(_, stop.id, _, _) = $0 { true } else { false } }
        #expect(stopCancels.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsAfterWord)
        await desk.end()
    }

    // MARK: - P1: Second end while the question of the first is still open

    @Test("P1: a second order end while the first finished-orders request is still open is told within 2 s too", arguments: FinishedTiming.allCases)
    func secondEndWhileFirstQuestionIsOpen(_ timing: FinishedTiming) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))
        await desk.applyFinishedTiming(timing)

        let first = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 190, tif: .day
        ))
        let second = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 20, limitPrice: 191, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
            desk.store.liveOpenOrders.contains { $0.id == first.id } && desk.store.liveOpenOrders.contains { $0.id == second.id }
        }

        let mark = await desk.log.count
        let firstStart = desk.clock.now
        try await desk.store.cancelOrder(id: first.id, in: .sample)
        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(first.id)-") }
        }
        #expect(desk.clock.now.timeIntervalSince(firstStart) <= 2.5)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(first.id)-") }.count == 1)

        // Advance to 8 s (so for late20s / late70s / silentForever the first reqCompletedOrders is STILL in flight!).
        _ = await desk.stepClock(upTo: 5.5, step: 0.5)
        let secondStart = desk.clock.now
        try await desk.store.cancelOrder(id: second.id, in: .sample)
        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(second.id)-") }
        }
        let secondElapsed = desk.clock.now.timeIntervalSince(secondStart)
        #expect(secondElapsed <= 2.5, "Second end must be told within 2 s even while first question is open, got \(secondElapsed) s")
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(second.id)-") }.count == 1)
        let soundsAfterBoth = desk.orderEndSoundsCount

        await desk.waitForLateFinishedOrders(timing, since: firstStart) {
            desk.store.liveCompletedOrders.first { $0.order.id == first.id }?.statusText == "Cancelled by Trader"
                && desk.store.liveCompletedOrders.first { $0.order.id == second.id }?.statusText == "Cancelled by Trader"
        }
        if timing != .silentForever {
            #expect(desk.store.liveCompletedOrders.first { $0.order.id == first.id }?.statusText == "Cancelled by Trader")
            #expect(desk.store.liveCompletedOrders.first { $0.order.id == second.id }?.statusText == "Cancelled by Trader")
        }
        let cancels = await desk.log.since(mark).filter { if case .orderCancelled = $0 { true } else { false } }
        #expect(cancels.count == 2)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(first.id)-") }.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(second.id)-") }.count == 1)
        #expect(desk.orderEndSoundsCount == soundsAfterBoth)
        await desk.end()
    }

    // MARK: - P1: Cancel All

    @Test("P1: Cancel All tells every own order's end within 2 s even when finished orders are silent or late", arguments: FinishedTiming.allCases)
    func cancelAllPromptly(_ timing: FinishedTiming) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.workingOrders.removeAll()
        let desk = try await Desk(scenario: scenario)
        try #require(await desk.connectWithin(4.0))

        let o1 = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 190))
        let o2 = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 20, limitPrice: 191))
        let o3 = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 30, limitPrice: 192))
        let ids = Set([o1.id, o2.id, o3.id])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { ids.allSatisfy { id in desk.store.liveOpenOrders.contains { $0.id == id } } }

        await desk.applyFinishedTiming(timing)
        let mark = await desk.log.count
        let start = desk.clock.now
        try await desk.store.cancelAllOrders(in: .sample)

        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            ids.allSatisfy { id in desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(id)-") } }
        }
        let elapsed = desk.clock.now.timeIntervalSince(start)
        #expect(elapsed <= 2.5, "Cancel All own orders must be told within 2 s, got \(elapsed) s")
        #expect(desk.store.liveOpenOrders.isEmpty)
        for id in ids {
            #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(id)-") }.count == 1)
        }
        let soundsAfterAll = desk.orderEndSoundsCount

        await desk.waitForLateFinishedOrders(timing, since: start) {
            ids.allSatisfy { id in desk.store.liveCompletedOrders.first { $0.order.id == id }?.statusText == "Cancelled by Trader" }
        }
        if timing != .silentForever {
            for id in ids {
                #expect(desk.store.liveCompletedOrders.first { $0.order.id == id }?.statusText == "Cancelled by Trader")
            }
        }
        let cancels = await desk.log.since(mark).filter { if case .orderCancelled(_, let id, _, _) = $0 { ids.contains(id) } else { false } }
        #expect(cancels.count == 3)
        #expect(desk.orderEndSoundsCount == soundsAfterAll)
        await desk.end()
    }

    // MARK: - P1: Better words used when finished orders answer within finishedOrdersSeconds (e.g. 1 s), and 202 cancel reason preserved when silent

    @Test("P1: finished orders answering within 2 s (at 1 s) supply better words on first word; 202 cancel reason is kept even when finished orders stay silent")
    func betterWordsWithinWindowAnd202ReasonWhenSilent() async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(4.0))

        // 1. Finished orders delayed by 1.0 s (within finishedOrdersSeconds = 2.0 s): expiry gets expired words on the very first word.
        await desk.gateway.delayFinishedOrders(by: 1.0)
        let expiring = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 193, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.first { $0.id == expiring.id }?.permId != nil }
        let expPerm = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == expiring.id }?.permId))

        let expStart = desk.clock.now
        let soundsBeforeExp = desk.orderEndSoundsCount
        await desk.gateway.expire(permId: expPerm)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(expiring.id)-") }
        }
        #expect(desk.clock.now.timeIntervalSince(expStart) <= 1.8)
        let expNotes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(expiring.id)-") }
        #expect(expNotes.count == 1 && expNotes.first?.item.order?.news == .expired)
        let expRow = try #require(desk.store.liveCompletedOrders.first { $0.order.id == expiring.id })
        #expect(expRow.outcome == .expired && expRow.statusText == CompletedOrder.expiredWithItsDay)
        #expect(desk.orderEndSoundsCount == soundsBeforeExp + 1)

        // 2. Finished orders silent forever, IBKR sends Cancelled + 202 with a reason: word arrives within 2 s carrying IBKR's 202 reason.
        await desk.gateway.delayFinishedOrders(by: 0)
        await desk.gateway.holdBackFinishedOrders(true)
        let cancelledByIB = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 192, tif: .day
        ))
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveOpenOrders.first { $0.id == cancelledByIB.id }?.permId != nil }
        let ibPerm = try #require(desk.store.liveOpenOrders.first { $0.id == cancelledByIB.id }?.permId)

        let ibStart = desk.clock.now
        let soundsBeforeIB = desk.orderEndSoundsCount
        await desk.gateway.cancelFromOutside(permId: Int64(ibPerm))
        await desk.gateway.notify(202, "Order Canceled - reason:Canceled by system", id: cancelledByIB.orderId)
        _ = await desk.stepClock(upTo: 2.5, step: 0.1) {
            desk.store.notificationEntries.contains { $0.id.hasPrefix("ord-end-\(cancelledByIB.id)-") }
        }
        #expect(desk.clock.now.timeIntervalSince(ibStart) <= 2.5)
        let ibRow = try #require(desk.store.liveCompletedOrders.first { $0.order.id == cancelledByIB.id })
        #expect(ibRow.statusText == "Canceled by system")
        #expect(desk.orderEndSoundsCount == soundsBeforeIB + 1)
        await desk.end()
    }

    @Test("P1: refusal during placeOrder (Inactive then 201) still works immediately when finished orders are silent")
    func refusalDuringPlaceOrderWhenFinishedOrdersSilent() async throws {
        let desk = try await Desk()
        await desk.gateway.holdBackFinishedOrders(true)
        try #require(await desk.connectWithin(4.0))
        await desk.gateway.refuseNextOrder(code: 201, text: "Order rejected - reason:Short sale is not available.")

        let mark = await desk.log.count
        let soundsBefore = desk.orderEndSoundsCount
        let start = desk.clock.now
        let error = await #expect(throws: BrokerError.self) {
            _ = try await desk.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .sell, orderType: "LMT", quantity: 10, limitPrice: 235, tif: .day
            ))
        }
        guard case .orderRejected(201, let reason)? = error else {
            Issue.record("Expected orderRejected(201), got \(String(describing: error))")
            await desk.end()
            return
        }
        #expect(reason == "Short sale is not available")
        await desk.drain()
        #expect(desk.clock.now.timeIntervalSince(start) <= 1.0)
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)

        // Advance past 65 s: no duplicate rejection or sound.
        _ = await desk.stepClock(upTo: 65.0, step: 1.0)
        let rejects = await desk.log.since(mark).filter { if case .orderRejected = $0 { true } else { false } }
        #expect(rejects.count == 1)
        #expect(desk.orderEndSoundsCount == soundsBefore + 1)
        await desk.end()
    }
}
