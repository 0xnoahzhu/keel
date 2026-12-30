import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// Step A240: an order that ended while finished orders are silent is settled by known fills (P1),
/// told as no longer working instead of cancelled (P2), settled 10 s after two missing open-order lists (P3),
/// judged consistently by `WatchedStops` / `OrdersAtClosing` (P4), and handles foreign, combo, bracket/OCA,
/// changed, and lost-answer orders (P5).
@Suite("A240: unseen order ends while finished orders are silent", .timeLimit(.minutes(3)))
@MainActor
struct UnseenOrderEndsA240Tests {
    private nonisolated static let apple = try! Contract.stock("AAPL")
    private nonisolated static let nvda = try! Contract.stock("NVDA")
    private nonisolated static let host = "127.0.0.1"
    private nonisolated static let port = 4_002
    private nonisolated static let clientId = 7

    enum FinishedTiming: String, CaseIterable {
        case silentForever, silent5s, silent20s, silent70s
    }

    enum ReconnectMode: String, CaseIterable {
        case outage1102, outage1101, newConnection
    }

    @MainActor
    private final class Desk {
        let clock: TestClock
        let gateway: MockGateway
        let client: IBClient
        let broker: IBBroker
        let store: KeelStore
        let root: URL
        let ownsRoot: Bool
        let sounds: SilentSoundOutput
        let log = BrokerEventLog()
        private let logTask: Task<Void, Never>

        init(
            scenario: WireScenario = WireScenarioBuilder.paperDay(),
            gateway existingGateway: MockGateway? = nil,
            clock existingClock: TestClock? = nil,
            root existingRoot: URL? = nil,
            autoReconnect: Bool = true,
            configureBroker: (inout IBBrokerConfiguration) -> Void = { _ in }
        ) async throws {
            let clock = existingClock ?? TestClock(now: scenario.moment)
            let gateway = existingGateway ?? MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
            let place = GatewayPlace(host: UnseenOrderEndsA240Tests.host, port: UnseenOrderEndsA240Tests.port, clientId: UnseenOrderEndsA240Tests.clientId)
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
            brokerConfig.autoReconnect = autoReconnect
            configureBroker(&brokerConfig)
            let broker = IBBroker(client: client, configuration: brokerConfig)
            let sounds = SilentSoundOutput()
            var settings = KeelSettings()
            settings.autoReconnect = autoReconnect
            let choice = GatewayChoice(host: place.host, port: place.port, clientId: place.clientId, isReadOnly: false)
            let rootDir: URL
            let ownsRoot: Bool
            if let existingRoot {
                rootDir = existingRoot
                ownsRoot = false
            } else {
                rootDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a240")
                ownsRoot = true
            }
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
            self.ownsRoot = ownsRoot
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

        func connectWithin(_ maxSeconds: Double = 3.0) async -> Bool {
            var done = false
            let task = Task { @MainActor in
                await self.store.connect()
                done = true
            }
            _ = await stepClock(upTo: maxSeconds, step: 0.1) { done && self.store.connectionState.isConnected }
            if done { await task.value }
            return done && store.connectionState.isConnected
        }

        func goAway(_ mode: ReconnectMode) async {
            switch mode {
            case .outage1102, .outage1101:
                await gateway.loseServer()
            case .newConnection:
                await gateway.dropConnections()
            }
            _ = await stepClock(upTo: 1.0, step: 0.1) { !self.store.connectionState.isConnected }
        }

        func comeBack(_ mode: ReconnectMode, discardPushes: Bool = false) async {
            if discardPushes { await gateway.discardUntoldOrderUpdates() }
            switch mode {
            case .outage1102:
                await gateway.restoreServer(keepingData: true)
            case .outage1101:
                await gateway.restoreServer(keepingData: false)
            case .newConnection:
                // Reconnector retries after reconnectPauses[0] = 1 s automatically.
                break
            }
        }

        func applyFinishedTiming(_ timing: FinishedTiming) async {
            switch timing {
            case .silentForever:
                await gateway.holdBackFinishedOrders(true)
            case .silent5s:
                await gateway.delayFinishedOrders(by: 5)
            case .silent20s:
                await gateway.delayFinishedOrders(by: 20)
            case .silent70s:
                // Held back initially so first ask times out at 60 s; released manually at 70 s.
                await gateway.holdBackFinishedOrders(true)
            }
        }

        func shutdownKeepGateway() async {
            await store.shutdown()
            logTask.cancel()
            await broker.disconnect()
        }

        func end() async {
            #expect(await gateway.wireFaults == [])
            await store.shutdown()
            logTask.cancel()
            await broker.disconnect()
            await gateway.shutDown()
            if ownsRoot { try? FileManager.default.removeItem(at: root) }
        }
    }

    // MARK: - 1. P1 + P3 + P4: NVDA working stop filled completely across 1102, 1101, newConnection and 5 s / 20 s / 70 s / forever

    @Test("P1/P3/P4: NVDA working stop filled while away is settled as filled (never cancelled, no missing stop)", arguments: FinishedTiming.allCases, ReconnectMode.allCases)
    func workingStopFilledWhileAway(_ timing: FinishedTiming, _ mode: ReconnectMode) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        let stop = try #require(desk.store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder })
        let permId = Int64(try #require(stop.permId))
        #expect(stop.totalQuantity == 600)

        await desk.goAway(mode)
        await desk.gateway.fill(permId: permId, price: 172.00)
        await desk.applyFinishedTiming(timing)

        let mark = await desk.log.count
        let asksBeforeComeBack = await desk.gateway.requests(named: "CompletedOrdersRequest").count
        let orderSoundsBefore = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count
        await desk.comeBack(mode)

        // Recovery/reconnect completes promptly (<= 4 s including 1 s reconnect pause + 2 s finishedOrdersSeconds).
        _ = await desk.stepClock(upTo: 5.0, step: 0.25) { desk.store.connectionState.isConnected }
        #expect(desk.store.connectionState.isConnected)
        let connectedAt = desk.clock.now

        switch timing {
        case .silent5s:
            _ = await desk.stepClock(upTo: 8.0, step: 0.25) {
                desk.store.gatewayInfo?.knowsFinishedOrders == true && !desk.store.liveOpenOrders.contains { $0.id == stop.id }
            }
            #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)
        case .silent20s, .silent70s, .silentForever:
            // Wholly filled order leaves working orders on the first complete open-order list without waiting 10 s (A242 P2).
            _ = await desk.stepClock(upTo: 18.0, step: 0.5) { !desk.store.liveOpenOrders.contains { $0.id == stop.id } }
            let settledElapsed = desk.clock.now.timeIntervalSince(connectedAt)
            #expect(!desk.store.liveOpenOrders.contains { $0.id == stop.id }, "Stop must leave working orders on first list")
            #expect(settledElapsed <= 2.5, "Wholly filled stop must not wait 10 s after reconnect (A242 P2), got \(settledElapsed) s")
        }

        let ended = try #require(desk.store.liveCompletedOrders.first { $0.order.id == stop.id })
        #expect(ended.outcome == .filled && !ended.isEndedUnseen)
        #expect(ended.order.filledQuantity == 600)
        #expect(ended.order.averageFillPrice == 172.00)
        #expect(ended.statusText == "Filled Size: 600")

        // Let late finished orders arrive (at 20 s or 70 s) or pass 70 s for silentForever.
        if timing == .silent20s {
            let to25 = max(0.0, 25.0 - desk.clock.now.timeIntervalSince(connectedAt))
            _ = await desk.stepClock(upTo: to25, step: 0.5) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
            #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)
        } else if timing == .silent70s {
            let to70 = max(0.0, 70.0 - desk.clock.now.timeIntervalSince(connectedAt))
            _ = await desk.stepClock(upTo: to70, step: 1.0)
            #expect(await desk.gateway.requests(named: "CompletedOrdersRequest").count >= asksBeforeComeBack + 2)
            await desk.gateway.holdBackFinishedOrders(false)
            _ = await desk.stepClock(upTo: 5.0, step: 0.5) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
            #expect(desk.store.gatewayInfo?.knowsFinishedOrders == true)
        } else if timing == .silentForever {
            _ = await desk.stepClock(upTo: 65.0, step: 1.0)
        }

        let events = await desk.log.since(mark)
        #expect(!events.contains { if case .orderCancelled(_, let id, _, _) = $0 { id == stop.id } else { false } })
        #expect(!events.contains { if case .orderRejected(_, let id, _, _) = $0 { id == stop.id } else { false } })
        #expect(desk.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.isEmpty)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }.isEmpty)
        #expect(!desk.store.toldNotices.contains { $0.title == "Cancelled" || $0.title == "No longer works" })
        let orderSoundsAfter = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count
        #expect(orderSoundsAfter == orderSoundsBefore, "Filled stop must play no cancel/reject sound")
        #expect(desk.store.notificationEntries.contains { $0.item.kind == .fill && $0.item.title.contains("Sold 600 NVDA @ 172.00") })
        await desk.end()
    }

    // MARK: - 2. P2 + P3: non-stop order partly filled + cancelled: wording on note, capsule, bell, Peek preview, and Cancelled tab

    @Test("P2/P3: non-stop order partly filled then cancelled uses endedUnseen words across note, capsule, bell, and Peek; late finished orders update row silently", arguments: FinishedTiming.allCases, ReconnectMode.allCases)
    func nonStopOrderPartlyFilledThenCancelled(_ timing: FinishedTiming, _ mode: ReconnectMode) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        let order = try #require(desk.store.liveOpenOrders.first { $0.contract.symbol == "AAPL" && !$0.isProtectiveStopOrder })
        let permId = Int64(try #require(order.permId))
        let fillPrice = try #require(order.limitPrice)

        await desk.goAway(mode)
        await desk.gateway.fill(permId: permId, shares: 30, price: fillPrice)
        await desk.gateway.cancelFromOutside(permId: permId)
        await desk.applyFinishedTiming(timing)

        let mark = await desk.log.count
        let asksBeforeComeBack = await desk.gateway.requests(named: "CompletedOrdersRequest").count
        await desk.comeBack(mode)
        _ = await desk.stepClock(upTo: 5.0, step: 0.25) { desk.store.connectionState.isConnected }
        #expect(desk.store.connectionState.isConnected)
        let connectedAt = desk.clock.now

        if timing == .silent5s {
            _ = await desk.stepClock(upTo: 8.0, step: 0.25) {
                desk.store.gatewayInfo?.knowsFinishedOrders == true && !desk.store.liveOpenOrders.contains { $0.id == order.id }
            }
            let ended = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
            #expect(!ended.isEndedUnseen && ended.outcome == .cancelled && ended.statusText == "Cancelled by Trader")
            #expect(ended.order.filledQuantity == 30)
            let notes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }
            #expect(notes.count == 1 && notes.first?.item.order?.news == .cancelled)
            await desk.end()
            return
        }

        // 20 s, 70 s, forever: partly filled order keeps A240 rules — settles 10 s after 2nd missing sweep (NOT 60 s).
        _ = await desk.stepClock(upTo: 18.0, step: 0.5) { !desk.store.liveOpenOrders.contains { $0.id == order.id } }
        let settledElapsed = desk.clock.now.timeIntervalSince(connectedAt)
        #expect(!desk.store.liveOpenOrders.contains { $0.id == order.id })
        #expect(settledElapsed >= 10.0 && settledElapsed <= 16.0, "Partly filled order must settle ~12.5 s after connect, got \(settledElapsed) s")

        let endedSilent = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
        #expect(endedSilent.outcome == .cancelled && endedSilent.isEndedUnseen)
        #expect(endedSilent.order.filledQuantity == 30, "Filled quantity must match fills, not 0")
        #expect(endedSilent.order.averageFillPrice == fillPrice)

        // Check ALL 4 surfaces required by P2: note, capsule, bell, and Peek preview of the note, plus Cancelled tab (A220).
        let notesSilent = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }
        #expect(notesSilent.count == 1)
        let entry = try #require(notesSilent.first)
        #expect(entry.item.order?.news == .endedUnseen)
        #expect(entry.item.title.contains("no longer works") && !entry.item.title.lowercased().contains("cancelled"))
        #expect(entry.item.body.contains("30 of \(KeelFormat.quantity(order.totalQuantity)) had filled."))
        #expect(entry.item.body.contains("It ended while Keel was not connected, and IBKR\u{2019}s lists do not tell how."))
        #expect(desk.store.toldNotices.contains { $0.title == "No longer works" })
        #expect(!desk.store.toldNotices.contains { $0.title == "Cancelled" })

        // Bell popover & Notifications view model in English.
        let bellRowsEn = NotificationsViewModel(store: desk.store).popoverGroups.flatMap(\.rows)
        let bellRowEn = try #require(bellRowsEn.first { $0.id == entry.id })
        #expect(bellRowEn.title.contains("no longer works") && !bellRowEn.title.lowercased().contains("cancelled"))
        #expect(desk.store.engineText.body(of: entry.item).contains("do not tell how"))

        // Peek preview of the note in English and Simplified Chinese.
        let peekWordsEn = PeekNoticeWords(entry.item, engine: EngineText(localizer: .english, now: desk.clock.now))
        #expect(peekWordsEn.shortTitle == "Order has ended")
        #expect(peekWordsEn.markKey == "peek.notice.mark.endedUnseen")
        #expect(peekWordsEn.title.contains("no longer works") && !peekWordsEn.title.lowercased().contains("cancelled"))
        let peekWordsZh = PeekNoticeWords(entry.item, engine: EngineText(localizer: Localizer(language: .simplifiedChinese), now: desk.clock.now))
        // Simplified Chinese for "Order has ended" and "No longer works"
        #expect(peekWordsZh.shortTitle == "\u{8BA2}\u{5355}\u{5DF2}\u{7ED3}\u{675F}")
        #expect(peekWordsZh.title.contains("\u{4E0D}\u{518D}\u{6709}\u{6548}"))

        // Cancelled tab row stays as A220 decided ("Cancelled", never raw marker, with partial fill tally).
        let portfolio = await desk.store.portfolioViewModel()
        let row = try #require(portfolio.cancelledTab.rows.first { $0.orderId == order.id })
        #expect(row.reasonText.hasPrefix("Cancelled") && row.reasonText.contains("30 of"))
        #expect(!row.reasonText.contains(CompletedOrder.endedUnseenText))
        #expect(row.quantityText == "30 / \(KeelFormat.quantity(order.totalQuantity))")

        let cancelsBeforeLate = await desk.log.since(mark).count {
            if case .orderCancelled(_, let id, _, _) = $0 { id == order.id } else { false }
        }
        let soundsBeforeLate = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count

        if timing == .silent20s {
            _ = await desk.stepClock(upTo: 15.0, step: 0.5) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        } else if timing == .silent70s {
            let to70 = max(0.0, 70.0 - desk.clock.now.timeIntervalSince(connectedAt))
            _ = await desk.stepClock(upTo: to70, step: 1.0)
            #expect(await desk.gateway.requests(named: "CompletedOrdersRequest").count >= asksBeforeComeBack + 2)
            await desk.gateway.holdBackFinishedOrders(false)
            _ = await desk.stepClock(upTo: 5.0, step: 0.5) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        } else {
            _ = await desk.stepClock(upTo: 65.0, step: 1.0)
        }

        if timing != .silentForever {
            let endedLate = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
            #expect(!endedLate.isEndedUnseen && endedLate.outcome == .cancelled && endedLate.statusText == "Cancelled by Trader")
            #expect(endedLate.order.filledQuantity == 30)
        }
        let cancelsAfterLate = await desk.log.since(mark).count {
            if case .orderCancelled(_, let id, _, _) = $0 { id == order.id } else { false }
        }
        #expect(cancelsAfterLate == cancelsBeforeLate, "Late finished list must emit no second .orderCancelled")
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }.count == 1)
        #expect(desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count == soundsBeforeLate, "No extra sound when finished list arrives late")
        await desk.end()
    }

    // MARK: - 3. P1: Late fills arriving after unseen end while finished orders stay silent forever

    @Test("P1/P2: fills arriving after an order was ended unseen correct it to filled (or partial qty) without a second message", arguments: [true, false])
    func lateFillsCorrectUnseenEnd(_ isFullFill: Bool) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        let order = try #require(desk.store.liveOpenOrders.first { $0.contract.symbol == "AAPL" && !$0.isProtectiveStopOrder })
        let permId = Int64(try #require(order.permId))
        let fillPrice = try #require(order.limitPrice)

        await desk.goAway(.outage1102)
        if isFullFill {
            await desk.gateway.fill(permId: permId, price: fillPrice)
        } else {
            await desk.gateway.fill(permId: permId, shares: 40, price: fillPrice)
            await desk.gateway.cancelFromOutside(permId: permId)
        }
        await desk.gateway.holdBackFinishedOrders(true)
        await desk.gateway.holdBackFills(true)
        let mark = await desk.log.count
        await desk.comeBack(.outage1102)

        _ = await desk.stepClock(upTo: 35.0, step: 0.5) {
            desk.store.connectionState.isConnected && !desk.store.liveOpenOrders.contains { $0.id == order.id }
        }
        let unseen = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
        #expect(unseen.isEndedUnseen && unseen.order.filledQuantity == 0)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }.count == 1)
        let orderSoundsBeforeFills = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count

        // Release fills ONLY; reqCompletedOrders remains silent forever.
        await desk.gateway.holdBackFills(false)
        _ = await desk.stepClock(upTo: 5.0, step: 0.25) {
            let current = desk.store.liveCompletedOrders.first { $0.order.id == order.id }
            return isFullFill ? (current?.outcome == .filled) : (current?.order.filledQuantity == 40)
        }

        let corrected = try #require(desk.store.liveCompletedOrders.first { $0.order.id == order.id })
        if isFullFill {
            #expect(corrected.outcome == .filled && !corrected.isEndedUnseen)
            #expect(corrected.order.filledQuantity == order.totalQuantity)
            #expect(corrected.order.averageFillPrice == fillPrice)
            #expect(corrected.statusText.hasPrefix("Filled Size:"))
        } else {
            #expect(corrected.outcome == .cancelled && corrected.isEndedUnseen)
            #expect(corrected.order.filledQuantity == 40)
            #expect(corrected.order.averageFillPrice == fillPrice)
        }
        let cancels = await desk.log.since(mark).filter { if case .orderCancelled(_, let id, _, _) = $0 { id == order.id } else { false } }
        #expect(cancels.count == 1)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(order.id)-") }.count == 1)
        #expect(desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count == orderSoundsBeforeFills)
        await desk.end()
    }

    // MARK: - 4. P1: Duplicate fills, corrected fills, and multiple partial fills counted once

    @Test("P1: duplicate and corrected fills are counted once; weighted average price reflects corrections")
    func duplicateAndCorrectedFillsCountedOnce() async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        // Add two 600-share foreign orders: one gets duplicate+corrected partial fills (300 total -> P2),
        // the other gets two partial fills with correction summing to 600 (200 @ 172.00 + 400 @ 172.15 -> avg 172.10 -> P1).
        let partialPerm = try #require(await desk.gateway.addForeignOrder(orderId: 0, clientId: 0, "AAPL", "BUY", 600, "LMT", limit: 200))
        let fullPerm = try #require(await desk.gateway.addForeignOrder(orderId: 0, clientId: 0, "AAPL", "BUY", 600, "LMT", limit: 201))
        _ = await desk.stepClock(upTo: 4.0, step: 0.5) {
            desk.store.liveOpenOrders.contains { $0.permId == Int(partialPerm) }
                && desk.store.liveOpenOrders.contains { $0.permId == Int(fullPerm) }
        }
        let partialOrder = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(partialPerm) })
        let fullOrder = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(fullPerm) })

        await desk.goAway(.outage1102)
        // Partial: 300 filled, duplicated once, corrected to 200.50, then cancelled -> MUST count as 300 (not 600 or 900!).
        await desk.gateway.fill(permId: partialPerm, shares: 300, price: 200.00)
        await desk.gateway.duplicateLastFill(permId: partialPerm)
        await desk.gateway.correctFill(permId: partialPerm, price: 200.50)
        await desk.gateway.cancelFromOutside(permId: partialPerm)
        // Full: 200 @ 172.00 (duplicated) + 400 @ 172.30 (corrected to 172.15) -> 600 @ 172.10.
        await desk.gateway.fill(permId: fullPerm, shares: 200, price: 172.00)
        await desk.gateway.duplicateLastFill(permId: fullPerm)
        await desk.gateway.fill(permId: fullPerm, shares: 400, price: 172.30)
        await desk.gateway.correctFill(permId: fullPerm, price: 172.15)

        await desk.gateway.holdBackFinishedOrders(true)
        await desk.comeBack(.outage1102)
        _ = await desk.stepClock(upTo: 20.0, step: 0.5) {
            !desk.store.liveOpenOrders.contains { $0.id == partialOrder.id || $0.id == fullOrder.id }
        }

        let endedPartial = try #require(desk.store.liveCompletedOrders.first { $0.order.id == partialOrder.id })
        #expect(endedPartial.outcome == .cancelled && endedPartial.isEndedUnseen)
        #expect(endedPartial.order.filledQuantity == 300, "Duplicate/corrected fill must be counted once, got \(endedPartial.order.filledQuantity)")
        #expect(endedPartial.order.averageFillPrice == 200.50)

        let endedFull = try #require(desk.store.liveCompletedOrders.first { $0.order.id == fullOrder.id })
        #expect(endedFull.outcome == .filled && !endedFull.isEndedUnseen)
        #expect(endedFull.order.filledQuantity == 600)
        let avg = try #require(endedFull.order.averageFillPrice)
        #expect(abs(avg - 172.10) < 0.000_1, "Expected weighted avg 172.10, got \(avg)")
        #expect(endedFull.statusText == "Filled Size: 600")
        await desk.end()
    }

    // MARK: - 5. P4: Start with WatchedStops on disk while finished orders are silent

    @Test("P4: start after a stop filled while closed warns nothing even when finished orders and fills stay silent", arguments: [false, true])
    func startWatchedStopFilledWhileClosed(_ areFillsSilent: Bool) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a240-start-fill")
        defer { try? FileManager.default.removeItem(at: root) }
        let scenario = WireScenarioBuilder.paperDay()
        let clock = TestClock(now: scenario.moment)
        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)

        // Run 1: connect so watched-stops.json records NVDA stop.
        let run1 = try await Desk(scenario: scenario, gateway: gateway, clock: clock, root: root)
        try #require(await run1.connectWithin(3.0))
        _ = await run1.stepClock(upTo: 3.0, step: 0.25)
        let stop = try #require(run1.store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder })
        let permId = Int64(try #require(stop.permId))
        let disk = try DiskStore(rootDirectory: root)
        #expect(try await disk.watchedStops(of: .sample).contains { $0.order.permId == stop.permId })
        await run1.shutdownKeepGateway()

        // While Keel is closed: stop fills completely (NVDA position becomes 0).
        await gateway.fill(permId: permId, price: 172.00)
        await gateway.holdBackFinishedOrders(true)
        if areFillsSilent { await gateway.holdBackFills(true) }

        // Run 2: starts with silent finished orders.
        let run2 = try await Desk(scenario: scenario, gateway: gateway, clock: clock, root: root)
        try #require(await run2.connectWithin(20.0))
        _ = await run2.stepClock(upTo: 15.0, step: 0.5)
        #expect(run2.store.trading.hasJudgedWatchedStops == true)
        #expect(run2.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.isEmpty)
        #expect(try await disk.watchedStops(of: .sample).isEmpty)
        await run2.end()
    }

    @Test("P4: start after a stop was cancelled while closed does not stay silent forever when finished orders never come, and never guesses", arguments: FinishedTiming.allCases)
    func startWatchedStopCancelledWhileClosed(_ timing: FinishedTiming) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a240-start-cancel")
        defer { try? FileManager.default.removeItem(at: root) }
        let scenario = WireScenarioBuilder.paperDay()
        let clock = TestClock(now: scenario.moment)
        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)

        // Run 1 saves NVDA stop on disk.
        let run1 = try await Desk(scenario: scenario, gateway: gateway, clock: clock, root: root)
        try #require(await run1.connectWithin(3.0))
        _ = await run1.stepClock(upTo: 3.0, step: 0.25)
        let stop = try #require(run1.store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder })
        let permId = Int64(try #require(stop.permId))
        await run1.shutdownKeepGateway()

        // While Keel is closed: stop is cancelled (600 NVDA still held).
        await gateway.cancelFromOutside(permId: permId)

        let asksBeforeRun2 = await gateway.requests(named: "CompletedOrdersRequest").count
        let run2 = try await Desk(scenario: scenario, gateway: gateway, clock: clock, root: root)
        await run2.applyFinishedTiming(timing)
        try #require(await run2.connectWithin(4.0))
        let connectedAt = run2.clock.now

        switch timing {
        case .silent5s:
            _ = await run2.stepClock(upTo: 8.0, step: 0.25) {
                run2.store.gatewayInfo?.knowsFinishedOrders == true
                    && run2.store.notificationEntries.contains { $0.item.title == "NVDA has no stop" }
            }
            let warnings = run2.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }
            #expect(warnings.count == 1)
            #expect(warnings.first?.item.body.contains("Cancelled outside Keel.") == true)
        case .silent20s, .silent70s, .silentForever:
            // Must NOT warn early (at 5 s while waiting for finished orders), and MUST warn by 11 s without guessing "cancelled".
            _ = await run2.stepClock(upTo: 5.0, step: 0.5)
            #expect(run2.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.isEmpty)
            _ = await run2.stepClock(upTo: 7.0, step: 0.5) {
                run2.store.notificationEntries.contains { $0.item.title == "NVDA has no stop" }
            }
            let warnings = run2.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }
            #expect(warnings.count == 1, "Must not stay silent forever when finished orders never come")
            let body = try #require(warnings.first?.item.body)
            #expect(warnings.first?.item.order?.detail == "The position has no stop.")
            #expect(!body.contains("Cancelled") && !body.lowercased().contains("expired"), "Must not guess reason: \(body)")
            let soundsAfterWarning = run2.sounds.playedCues.filter { $0 == .reject || $0 == .order }.count

            // When finished orders arrive late (20 s or 70 s): still only 1 warning and 0 extra sounds.
            if timing == .silent20s {
                _ = await run2.stepClock(upTo: 15.0, step: 0.5) { run2.store.gatewayInfo?.knowsFinishedOrders == true }
            } else if timing == .silent70s {
                let to70 = max(0.0, 70.0 - run2.clock.now.timeIntervalSince(connectedAt))
                _ = await run2.stepClock(upTo: to70, step: 1.0)
                #expect(await gateway.requests(named: "CompletedOrdersRequest").count >= asksBeforeRun2 + 2)
                await gateway.holdBackFinishedOrders(false)
                _ = await run2.stepClock(upTo: 5.0, step: 0.5) { run2.store.gatewayInfo?.knowsFinishedOrders == true }
            } else {
                _ = await run2.stepClock(upTo: 65.0, step: 1.0)
            }
            #expect(run2.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.count == 1)
            #expect(run2.sounds.playedCues.filter { $0 == .reject || $0 == .order }.count == soundsAfterWarning)
        }
        await run2.end()
    }

    // MARK: - 6. P5: Orders of other programs (TWS clientId=0/orderId=0 and API clientId=99)

    @Test("P5: orders of other programs (including two TWS orders with clientId 0 and orderId 0) match fills by permId independently")
    func foreignOrdersOfOtherPrograms() async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        let twsFilledPerm = try #require(await desk.gateway.addForeignOrder(orderId: 0, clientId: 0, "AAPL", "BUY", 50, "LMT", limit: 210))
        let twsCancelledPerm = try #require(await desk.gateway.addForeignOrder(orderId: 0, clientId: 0, "AAPL", "BUY", 50, "LMT", limit: 205))
        let apiFilledPerm = try #require(await desk.gateway.addForeignOrder(orderId: 42, clientId: 99, "MSFT", "BUY", 25, "LMT", limit: 420))
        _ = await desk.stepClock(upTo: 4.0, step: 0.5) {
            [twsFilledPerm, twsCancelledPerm, apiFilledPerm].allSatisfy { p in
                desk.store.liveOpenOrders.contains { $0.permId == Int(p) }
            }
        }
        let twsFilled = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(twsFilledPerm) })
        let twsCancelled = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(twsCancelledPerm) })
        let apiFilled = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(apiFilledPerm) })

        await desk.goAway(.outage1102)
        await desk.gateway.fill(permId: twsFilledPerm, price: 210.00)
        await desk.gateway.cancelFromOutside(permId: twsCancelledPerm)
        await desk.gateway.fill(permId: apiFilledPerm, price: 420.00)
        await desk.gateway.holdBackFinishedOrders(true)
        await desk.comeBack(.outage1102)

        _ = await desk.stepClock(upTo: 20.0, step: 0.5) {
            [twsFilled.id, twsCancelled.id, apiFilled.id].allSatisfy { id in !desk.store.liveOpenOrders.contains { $0.id == id } }
        }
        let doneTwsFilled = try #require(desk.store.liveCompletedOrders.first { $0.order.id == twsFilled.id })
        let doneTwsCancelled = try #require(desk.store.liveCompletedOrders.first { $0.order.id == twsCancelled.id })
        let doneApiFilled = try #require(desk.store.liveCompletedOrders.first { $0.order.id == apiFilled.id })

        #expect(doneTwsFilled.outcome == .filled && !doneTwsFilled.isEndedUnseen && doneTwsFilled.order.filledQuantity == 50 && doneTwsFilled.order.averageFillPrice == 210.00)
        #expect(doneTwsCancelled.outcome == .cancelled && doneTwsCancelled.isEndedUnseen && doneTwsCancelled.order.filledQuantity == 0)
        #expect(doneApiFilled.outcome == .filled && !doneApiFilled.isEndedUnseen && doneApiFilled.order.filledQuantity == 25 && doneApiFilled.order.averageFillPrice == 420.00)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(twsFilled.id)-") || $0.id.hasPrefix("ord-end-\(apiFilled.id)-") }.isEmpty)
        let cancelNotes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(twsCancelled.id)-") }
        #expect(cancelNotes.count == 1 && cancelNotes.first?.item.order?.news == .endedUnseen)
        await desk.end()
    }

    // MARK: - 7. P5: Multi-leg combo (BAG) order

    @Test("P5: multi-leg combo order counts combo units (not sum of leg shares) for full fill (P1) and partial fill (P2)", arguments: [true, false])
    func multiLegComboOrder(_ isFullFill: Bool) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        let low = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 220, right: .call)
        let high = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 230, right: .call)
        let combo = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple,
            comboLegs: [
                try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: low),
                try ComboOrderLeg(conId: 0, ratio: 1, side: .sell, contract: high)
            ],
            side: .buy, orderType: "LMT", quantity: 5, limitPrice: 4.20
        ))
        _ = await desk.stepClock(upTo: 2.0, step: 0.25) {
            desk.store.liveOpenOrders.first { $0.id == combo.id }?.permId != nil
        }
        let open = try #require(desk.store.liveOpenOrders.first { $0.id == combo.id })
        let permId = Int64(try #require(open.permId))

        await desk.goAway(.newConnection)
        if isFullFill {
            await desk.gateway.fill(permId: permId, price: 4.20, venue: "CBOE")
        } else {
            // 2 of 5 contracts fill (2 leg fills of 2 each = 4 leg contracts, MUST count as 2 combo contracts, NOT 4 and NOT 5!).
            await desk.gateway.fill(permId: permId, shares: 2, price: 4.20, venue: "CBOE")
            await desk.gateway.cancelFromOutside(permId: permId)
        }
        await desk.gateway.holdBackFinishedOrders(true)
        let mark = await desk.log.count
        await desk.comeBack(.newConnection)

        _ = await desk.stepClock(upTo: 20.0, step: 0.5) {
            desk.store.connectionState.isConnected && !desk.store.liveOpenOrders.contains { $0.id == open.id }
        }
        let ended = try #require(desk.store.liveCompletedOrders.first { $0.order.id == open.id })
        if isFullFill {
            #expect(ended.outcome == .filled && !ended.isEndedUnseen)
            #expect(ended.order.filledQuantity == 5)
            #expect(ended.order.averageFillPrice == 4.20)
            #expect(ended.statusText == "Filled Size: 5")
            let cancels = await desk.log.since(mark).filter { if case .orderCancelled(_, let id, _, _) = $0 { id == open.id } else { false } }
            #expect(cancels.isEmpty)
        } else {
            #expect(ended.outcome == .cancelled && ended.isEndedUnseen)
            #expect(ended.order.filledQuantity == 2, "2-leg partial fill of 2 must count as 2 combo units, got \(ended.order.filledQuantity)")
            #expect(ended.order.averageFillPrice == 4.20)
            let notes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(open.id)-") }
            #expect(notes.count == 1 && notes.first?.item.order?.news == .endedUnseen)
            #expect(notes.first?.item.body.contains("2 of 5 had filled.") == true)
        }
        await desk.end()
    }

    // MARK: - 8. P5: Bracket with children and OCA siblings

    @Test("P5: OCA siblings (one filled, sibling cancelled by IBKR) get P1 for the first, P2 for the second, and sibling reason when finished orders arrive", arguments: [FinishedTiming.silentForever, .silent5s, .silent20s])
    func ocaSiblingsOneFilledOtherCancelled(_ timing: FinishedTiming) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        // Remove the default NVDA stop so our OCA target + stop pair owns the 600 NVDA position cleanly.
        scenario.workingOrders.removeAll { $0.contract.text("symbol") == "NVDA" }
        let desk = try await Desk(scenario: scenario)
        try #require(await desk.connectWithin(3.0))

        let targetPerm = try #require(await desk.gateway.addForeignOrder(orderId: 0, clientId: 0, "NVDA", "SELL", 600, "LMT", limit: 195, tif: "GTC", ocaGroup: "OCA-NVDA"))
        let stopPerm = try #require(await desk.gateway.addForeignOrder(orderId: 0, clientId: 0, "NVDA", "SELL", 600, "STP", stop: 172, tif: "GTC", ocaGroup: "OCA-NVDA"))
        _ = await desk.stepClock(upTo: 4.0, step: 0.5) {
            desk.store.liveOpenOrders.contains { $0.permId == Int(targetPerm) }
                && desk.store.liveOpenOrders.contains { $0.permId == Int(stopPerm) }
        }
        let target = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(targetPerm) })
        let stop = try #require(desk.store.liveOpenOrders.first { $0.permId == Int(stopPerm) })

        await desk.goAway(.outage1102)
        // Filling target automatically cancels the OCA sibling stop on IBKR and closes the 600 NVDA position.
        await desk.gateway.fill(permId: targetPerm, price: 195.00)
        await desk.applyFinishedTiming(timing)
        let mark = await desk.log.count
        await desk.comeBack(.outage1102)

        _ = await desk.stepClock(upTo: 20.0, step: 0.5) {
            desk.store.connectionState.isConnected
                && !desk.store.liveOpenOrders.contains { $0.id == target.id || $0.id == stop.id }
                && (timing != .silent5s || desk.store.gatewayInfo?.knowsFinishedOrders == true)
        }

        let endedTarget = try #require(desk.store.liveCompletedOrders.first { $0.order.id == target.id })
        let endedStop = try #require(desk.store.liveCompletedOrders.first { $0.order.id == stop.id })
        #expect(endedTarget.outcome == .filled && !endedTarget.isEndedUnseen && endedTarget.order.filledQuantity == 600 && endedTarget.order.averageFillPrice == 195.00)
        #expect(desk.store.notificationEntries.filter { $0.item.title == "NVDA has no stop" }.isEmpty)
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(target.id)-") }.isEmpty)

        if timing == .silent5s {
            #expect(!endedStop.isEndedUnseen && endedStop.statusText == "Cancelled by IBKR: the other side of the bracket filled")
            let stopNotes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }
            #expect(stopNotes.count == 1 && stopNotes.first?.item.order?.news == .cancelled)
        } else {
            #expect(endedStop.outcome == .cancelled && endedStop.isEndedUnseen && endedStop.order.filledQuantity == 0)
            let stopNotes = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }
            #expect(stopNotes.count == 1 && stopNotes.first?.item.order?.news == .endedUnseen)
            #expect(stopNotes.first?.item.title.contains("no longer works") == true)
            let soundsBeforeLate = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count

            if timing == .silent20s {
                _ = await desk.stepClock(upTo: 15.0, step: 0.5) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
                let upgradedStop = try #require(desk.store.liveCompletedOrders.first { $0.order.id == stop.id })
                #expect(!upgradedStop.isEndedUnseen && upgradedStop.statusText == "Cancelled by IBKR: the other side of the bracket filled")
                #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(stop.id)-") }.count == 1)
                #expect(desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count == soundsBeforeLate)
            }
        }
        let targetCancels = await desk.log.since(mark).filter { if case .orderCancelled(_, let id, _, _) = $0 { id == target.id } else { false } }
        #expect(targetCancels.isEmpty)
        await desk.end()
    }

    @Test("P5: bracket entry with children: entry filled keeps children working; entry cancelled ends all three as unseen without missing-stop alarm", arguments: [true, false])
    func bracketEntryWithChildren(_ entryFills: Bool) async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))
        let entry = try await desk.broker.placeOrder(BrokerOrderRequest(
            contract: Self.apple, side: .buy, orderType: "LMT", quantity: 50, limitPrice: 205,
            bracket: BrokerBracketAttachment(stopPrice: 195, stopLimitPrice: 194.50, targetPrice: 245)
        ))
        _ = await desk.stepClock(upTo: 2.0, step: 0.25) {
            desk.store.liveOpenOrders.filter { $0.contract.symbol == "AAPL" && $0.clientId == Self.clientId }.count == 3
        }
        let bracketOrders = desk.store.liveOpenOrders.filter { $0.contract.symbol == "AAPL" && $0.clientId == Self.clientId }
        let openEntry = try #require(bracketOrders.first { $0.id == entry.id })
        let children = bracketOrders.filter { $0.id != entry.id }
        #expect(children.count == 2)
        let entryPerm = Int64(try #require(openEntry.permId))

        await desk.goAway(.newConnection)
        if entryFills {
            await desk.gateway.fill(permId: entryPerm, price: 205.00)
        } else {
            await desk.gateway.cancelFromOutside(permId: entryPerm)
        }
        await desk.gateway.holdBackFinishedOrders(true)
        await desk.comeBack(.newConnection)

        _ = await desk.stepClock(upTo: 20.0, step: 0.5) {
            desk.store.connectionState.isConnected && !desk.store.liveOpenOrders.contains { $0.id == openEntry.id }
        }
        let endedEntry = try #require(desk.store.liveCompletedOrders.first { $0.order.id == openEntry.id })
        if entryFills {
            #expect(endedEntry.outcome == .filled && !endedEntry.isEndedUnseen && endedEntry.order.filledQuantity == 50)
            for child in children {
                #expect(desk.store.liveOpenOrders.contains { $0.id == child.id && $0.status.isWorking })
            }
        } else {
            #expect(endedEntry.outcome == .cancelled && endedEntry.isEndedUnseen)
            for child in children {
                let endedChild = try #require(desk.store.liveCompletedOrders.first { $0.order.id == child.id })
                #expect(endedChild.outcome == .cancelled && endedChild.isEndedUnseen)
            }
            #expect(desk.store.notificationEntries.filter { $0.item.title == "AAPL has no stop" }.isEmpty)
        }
        await desk.end()
    }

    // MARK: - 9. P5: Changed orders (modified before outage, or shrunk from outside while away)

    @Test("P5: changed order uses the new quantity for P1/P2; shrunk outside updates to filled when finished orders arrive later")
    func changedOrders() async throws {
        let desk = try await Desk()
        try #require(await desk.connectWithin(3.0))

        // Order A: placed for 100, changed to 200 before outage, filled 200 while away -> P1 (.filled 200).
        let orderA = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 200))
        _ = try await desk.broker.modifyOrder(id: orderA.id, patch: BrokerOrderPatch(quantity: 200))
        // Order B: placed for 100, changed to 200 before outage, filled 100 then cancelled while away -> P2 (100 of 200, NOT filled!).
        let orderB = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 199))
        _ = try await desk.broker.modifyOrder(id: orderB.id, patch: BrokerOrderPatch(quantity: 200))
        // Order C: placed for 200, shrunk outside to 100 and filled 100 while away -> P2 (100/200) until 20 s finished list updates to Filled 100.
        let orderC = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 200, limitPrice: 198))

        _ = await desk.stepClock(upTo: 2.0, step: 0.25) {
            [orderA.id, orderB.id, orderC.id].allSatisfy { id in desk.store.liveOpenOrders.first { $0.id == id }?.permId != nil }
        }
        let permA = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == orderA.id }?.permId))
        let permB = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == orderB.id }?.permId))
        let permC = Int64(try #require(desk.store.liveOpenOrders.first { $0.id == orderC.id }?.permId))

        await desk.goAway(.newConnection)
        await desk.gateway.fill(permId: permA, price: 200.00)
        await desk.gateway.fill(permId: permB, shares: 100, price: 199.00)
        await desk.gateway.cancelFromOutside(permId: permB)
        await desk.gateway.resizeFromOutside(permId: permC, quantity: 100)
        await desk.gateway.fill(permId: permC, price: 198.00)
        await desk.gateway.delayFinishedOrders(by: 20)
        await desk.comeBack(.newConnection)

        _ = await desk.stepClock(upTo: 18.0, step: 0.5) {
            desk.store.connectionState.isConnected
                && [orderA.id, orderB.id, orderC.id].allSatisfy { id in !desk.store.liveOpenOrders.contains { $0.id == id } }
        }
        let doneA = try #require(desk.store.liveCompletedOrders.first { $0.order.id == orderA.id })
        let doneB = try #require(desk.store.liveCompletedOrders.first { $0.order.id == orderB.id })
        let doneC = try #require(desk.store.liveCompletedOrders.first { $0.order.id == orderC.id })
        #expect(doneA.outcome == .filled && !doneA.isEndedUnseen && doneA.order.filledQuantity == 200)
        #expect(doneB.outcome == .cancelled && doneB.isEndedUnseen && doneB.order.filledQuantity == 100 && doneB.order.totalQuantity == 200)
        #expect(doneC.outcome == .cancelled && doneC.isEndedUnseen && doneC.order.filledQuantity == 100 && doneC.order.totalQuantity == 200)

        let notesCBefore = desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(orderC.id)-") }.count
        let soundsBefore = desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count

        // At 20 s finished orders arrive: Order C updates cleanly to Filled 100/100 with zero second messages or sounds.
        _ = await desk.stepClock(upTo: 15.0, step: 0.5) { desk.store.gatewayInfo?.knowsFinishedOrders == true }
        let upgradedC = try #require(desk.store.liveCompletedOrders.first { $0.order.id == orderC.id })
        #expect(upgradedC.outcome == .filled && !upgradedC.isEndedUnseen)
        #expect(upgradedC.order.totalQuantity == 100 && upgradedC.order.filledQuantity == 100)
        #expect(upgradedC.statusText == "Filled Size: 100")
        #expect(desk.store.notificationEntries.filter { $0.id.hasPrefix("ord-end-\(orderC.id)-") }.count == notesCBefore)
        #expect(desk.sounds.playedCues.filter { $0 == .order || $0 == .reject }.count == soundsBefore)
        await desk.end()
    }

    // MARK: - 10. P5: Lost answer stays in doubt past 10 s unseenEndSeconds (both new order and change)

    @Test("P5: order with a lost answer stays in doubt past 10 s while finished orders are silent, and settles once they arrive", arguments: [false, true])
    func lostAnswerStaysInDoubtPastUnseenSeconds(_ isChange: Bool) async throws {
        let desk = try await Desk(autoReconnect: false)
        try #require(await desk.connectWithin(3.0))

        let trackedId: String
        if isChange {
            let existing = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 200))
            trackedId = existing.id
            await desk.gateway.interruptNext("PlaceOrderRequest", .hangUp)
            let err = await #expect(throws: BrokerError.self) {
                _ = try await desk.broker.modifyOrder(id: existing.id, patch: BrokerOrderPatch(limitPrice: 199))
            }
            guard case .answerUnknown(existing.id, true, _)? = err else {
                Issue.record("Expected change answerUnknown, got \(String(describing: err))")
                await desk.end()
                return
            }
            // Cancel the order from outside while disconnected so it is missing from open orders on reconnect.
            if let permId = existing.permId { await desk.gateway.cancelFromOutside(permId: Int64(permId)) }
        } else {
            await desk.gateway.interruptNext("PlaceOrderRequest", .hangUp)
            let err = await #expect(throws: BrokerError.self) {
                _ = try await desk.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 200))
            }
            guard case .answerUnknown(let orderId, false, _)? = err else {
                Issue.record("Expected new-order answerUnknown, got \(String(describing: err))")
                await desk.end()
                return
            }
            trackedId = orderId
        }
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { !desk.store.connectionState.isConnected }

        await desk.gateway.holdBackFinishedOrders(true)
        let logMark = await desk.log.count
        var reconnected = false
        let reconnectTask = Task {
            try await desk.broker.connect()
            reconnected = true
        }
        _ = await desk.stepClock(upTo: 4.0, step: 0.1) { reconnected && desk.store.connectionState.isConnected }
        try await reconnectTask.value
        #expect(desk.store.connectionState.isConnected)

        // Advance 25 s (well past 2 sweeps + 10 s unseenEndSeconds!): MUST stay in doubt and NOT resolve or end unseen!
        _ = await desk.stepClock(upTo: 25.0, step: 0.5)
        let premature = await desk.log.since(logMark).filter { event in
            switch event {
            case .sentOrderResolved(_, trackedId, _, _, _): true
            case .orderCancelled(_, trackedId, _, _): true
            default: false
            }
        }
        #expect(premature.isEmpty, "Lost-answer order must stay in doubt until finished orders answer: \(premature)")
        #expect(!desk.store.liveCompletedOrders.contains { $0.order.id == trackedId })

        // Deliver finished orders: now it resolves cleanly.
        await desk.gateway.holdBackFinishedOrders(false)
        _ = await desk.stepClock(upTo: 5.0, step: 0.25) {
            await desk.log.since(logMark).contains {
                if case .sentOrderResolved(_, trackedId, isChange, _, _) = $0 { true } else { false }
            }
        }
        let resolved = await desk.log.since(logMark).filter {
            if case .sentOrderResolved(_, trackedId, isChange, _, _) = $0 { true } else { false }
        }
        #expect(resolved.count == 1)
        await desk.end()
    }
}
