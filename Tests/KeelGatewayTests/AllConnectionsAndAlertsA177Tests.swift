import Foundation
import Synchronization
import Testing
import KeelDomain
import KeelGateway
import KeelIB
import KeelMock
import KeelRehearsalKit
import KeelSimulate
import KeelTestSupport
@testable import KeelApp
@testable import KeelCore
@testable import KeelStorage

/// Deterministic async gate: holds the start right before `broker.eventFeed()` until the test opens it, with zero sleeping.
private final class ConnectionGate: Sendable {
    private struct State {
        var reached = false
        var opened = false
        var reachedWaiters: [CheckedContinuation<Void, Never>] = []
        var openWaiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())

    func arriveAndWait() async {
        await withCheckedContinuation { cont in
            let wake: [CheckedContinuation<Void, Never>] = state.withLock { s in
                s.reached = true
                let w = s.reachedWaiters
                s.reachedWaiters = []
                if s.opened { cont.resume() } else { s.openWaiters.append(cont) }
                return w
            }
            for w in wake { w.resume() }
        }
    }

    func waitUntilReached() async {
        await withCheckedContinuation { cont in
            let now = state.withLock { s -> Bool in
                if s.reached { return true }
                s.reachedWaiters.append(cont)
                return false
            }
            if now { cont.resume() }
        }
    }

    func open() {
        let waiters: [CheckedContinuation<Void, Never>] = state.withLock { s in
            s.opened = true
            let w = s.openWaiters
            s.openWaiters = []
            return w
        }
        for w in waiters { w.resume() }
    }
}

private actor QuoteArrivalSpy {
    private var quotedIds: Set<String> = []
    private var waiters: [(predicate: @Sendable (Set<String>) -> Bool, cont: CheckedContinuation<Void, Never>)] = []

    func record(_ event: BrokerEvent) {
        guard case .quoteUpdated(let id, let q) = event, q.hasPrice || q.previousClose != nil else { return }
        quotedIds.insert(id)
        let current = quotedIds
        var remaining: [(predicate: @Sendable (Set<String>) -> Bool, cont: CheckedContinuation<Void, Never>)] = []
        for waiter in waiters {
            if waiter.predicate(current) { waiter.cont.resume() } else { remaining.append(waiter) }
        }
        waiters = remaining
    }

    func wait(until predicate: @escaping @Sendable (Set<String>) -> Bool) async {
        if predicate(quotedIds) { return }
        await withCheckedContinuation { cont in
            waiters.append((predicate, cont))
        }
    }
}

@Suite("A177 Parts 2 & 3 — Alert crossing semantics and all ways to a connection on both brokers", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct AllConnectionsAndAlertsA177Tests {
    // MARK: - Helpers

    private static func weekendScenario(accountId: String = "DU7654321") -> WireScenario {
        let saturday = TradeDate(year: 2026, month: 12, day: 12).easternDate(minuteOfDay: 11 * 60)
        var scenario = WireScenarioBuilder.rehearsalDay(at: saturday, clientId: 41)
        scenario.accountId = accountId
        return scenario
    }

    private static func seedGatewayFolder(
        root: URL,
        scenario: WireScenario,
        clock: any KeelClock,
        alerts: [AlertRule] = []
    ) async throws -> (nvda: Contract, aapl: Contract, spx: Contract) {
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await disk.keepMarketsApart()
        var cached: [CachedContractRecord] = []
        let symbols = ["NVDA", "AAPL", "MSFT", "META", "SPY", "QQQ", "AMD", "TSM"]
        for sym in symbols {
            guard let inst = scenario.instrument(sym) else { continue }
            let kind: AssetKind = ["SPY", "QQQ", "IWM"].contains(sym) ? .etf : .stock
            let c = try Contract(conId: inst.id, symbol: inst.symbol, name: inst.name, kind: kind)
            cached.append(CachedContractRecord(contract: c, timeZoneId: "US/Eastern", cachedAt: clock.now))
        }
        for builtIn in Contract.builtInIndices {
            if let inst = scenario.instrument(builtIn.symbol) {
                let c = try Contract.index(
                    builtIn.symbol, conId: inst.id, name: inst.name, exchange: builtIn.exchange, proxyETFSymbol: builtIn.proxyETFSymbol
                )
                cached.append(CachedContractRecord(contract: c, timeZoneId: "US/Eastern", cachedAt: clock.now))
            }
        }
        try await disk.cacheContracts(cached)
        let wl = WatchlistSet(id: "a177-wl", name: "Core", symbols: symbols)
        try await disk.writeJSON(WatchlistWorkspaceSnapshot(lists: [wl], selectedListId: wl.id), to: disk.watchlistsFileURL)
        if !alerts.isEmpty {
            try await disk.saveAlerts(alerts, for: nil)
        }
        let nvdaInst = try #require(scenario.instrument("NVDA"))
        let aaplInst = try #require(scenario.instrument("AAPL"))
        let spxInst = try #require(scenario.instrument("SPX"))
        return (
            try Contract.stock("NVDA", conId: nvdaInst.id, name: nvdaInst.name),
            try Contract.stock("AAPL", conId: aaplInst.id, name: aaplInst.name),
            try Contract.index("SPX", conId: spxInst.id, name: spxInst.name, exchange: "CBOE", proxyETFSymbol: "SPY")
        )
    }

    private static func makeGatewayStore(
        root: URL,
        port: Int,
        clock: any KeelClock,
        autoReconnect: Bool = true,
        sound: SilentSoundOutput = SilentSoundOutput(),
        notifier: SilentUserNotifier = SilentUserNotifier()
    ) throws -> (store: KeelStore, broker: any KeelBroker & BrokerGatewayControl) {
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        let place = GatewayPlace(host: SocketListener.host, port: port, clientId: 41)
        let broker = GatewayMarket.broker(
            place: place, isReadOnly: true, isForced: false, autoReconnect: autoReconnect, clock: clock, log: .silent
        )
        let choice = GatewayChoice(host: SocketListener.host, port: port, clientId: 41, isReadOnly: true)
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent(sound: sound, notifier: notifier),
            gateway: GatewayRun(choice: choice, control: broker, isForced: false)
        )
        return (store, broker)
    }

    private static func waitUntil(
        _ what: String,
        seconds: Double = 30,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ predicate: @MainActor () async -> Bool
    ) async {
        let end = ContinuousClock.now + .seconds(seconds)
        while await !predicate() {
            if ContinuousClock.now >= end {
                Issue.record("Timed out waiting for: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    private static func hasLostBanner(_ store: KeelStore) -> Bool {
        store.connectionBanners.contains { if case .lost = $0 { true } else { false } }
    }

    private static func triggerResetKeel(_ store: KeelStore) async throws {
        _ = try await store.lockManager.setInitialPIN("123456", lockImmediately: false)
        #expect(await store.lockWorkspace())
        let lockVM = LockScreenViewModel(store: store)
        await lockVM.openReset()
        await lockVM.typeResetText("RESET")
        #expect(await lockVM.confirmReset())
    }

    // MARK: - Added #4: A price that is made up for is no new crossing

    @Test("Added #4 (SimulatedBroker, gated): repeated quote never sounds alerts above or below; next real tick over level sounds once")
    func simulatedRepeatedPriceIsNoCrossingThenRealTickSoundsOnce() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-alert-sim")
        defer { try? FileManager.default.removeItem(at: root) }

        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let sound = SilentSoundOutput()
        let notifier = SilentUserNotifier()
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await disk.keepMarketsApart()

        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        // Canonical AAPL starting price on TestClock is 221.26; place alerts just above (+0.50), just below (-0.50), and already crossed before start.
        let initialPrice = 221.26
        await broker.setPriceOverride(initialPrice, for: aapl)

        let aboveRule = try AlertRule(
            id: "a177-above",
            subject: .symbol(aapl),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(initialPrice + 0.50)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        let belowRule = try AlertRule(
            id: "a177-below",
            subject: .symbol(aapl),
            condition: AlertCondition(kind: .fallsBelow, parameters: [.value: .number(initialPrice - 0.50)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        let alreadyPastRule = try AlertRule(
            id: "a177-already-past",
            subject: .symbol(aapl),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(initialPrice - 0.50)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        try await disk.saveAlerts([aboveRule, belowRule, alreadyPastRule], for: nil)

        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent(sound: sound, notifier: notifier)
        )
        await store.open()
        await store.market.settled()
        await store.market.linesAnswered()

        let gate = ConnectionGate()
        store.beforeListeningHook = { await gate.arriveAndWait() }
        let connecting = Task { await store.connect() }
        await gate.waitUntilReached()

        // Even if price crossed above and came back BEFORE Keel listened, it must not sound when Keel attaches.
        await broker.setPriceOverride(initialPrice + 1.00, for: aapl)
        await broker.stepTick()
        await broker.setPriceOverride(initialPrice, for: aapl)
        await broker.stepTick()

        let alertNotifsBefore = store.notificationEntries.filter { $0.item.kind == .priceAlert }.count

        gate.open()
        await connecting.value
        await store.flushBrokerEvents()
        await store.market.settled()

        #expect(store.quote(for: aapl)?.last == initialPrice)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty, "Repeated price must never play an alert sound: \(sound.playedCues)")
        #expect(notifier.postedRequests.isEmpty)
        #expect(store.notificationEntries.filter { $0.item.kind == .priceAlert }.count == alertNotifsBefore)
        #expect(store.notificationEntries.filter { $0.item.kind == .priceAlert && $0.item.isUnread }.isEmpty)
        for id in [aboveRule.id, belowRule.id, alreadyPastRule.id] {
            let rule = try #require(store.alertEngineState.rules.first { $0.id == id })
            #expect(rule.sounds.isEmpty, "Rule \(id) sounded on repeated price")
            #expect(rule.marks.isEmpty, "Rule \(id) recorded crossing mark on repeated price")
            #expect(rule.isEnabled && rule.offReason == nil)
        }

        // Next real tick above upper level -> aboveRule sounds ONCE; alreadyPastRule does NOT sound.
        await broker.setPriceOverride(initialPrice + 1.00, for: aapl)
        await broker.stepTick()
        await store.flushBrokerEvents()

        let aboveAfter = try #require(store.alertEngineState.rules.first { $0.id == aboveRule.id })
        let pastAfter = try #require(store.alertEngineState.rules.first { $0.id == alreadyPastRule.id })
        #expect(aboveAfter.sounds.count == 1)
        #expect(pastAfter.sounds.isEmpty)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.count == 1)

        // Next real tick below lower level -> belowRule sounds ONCE.
        await broker.setPriceOverride(initialPrice - 1.00, for: aapl)
        await broker.stepTick()
        await store.flushBrokerEvents()

        let belowAfter = try #require(store.alertEngineState.rules.first { $0.id == belowRule.id })
        #expect(belowAfter.sounds.count == 1)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.count == 2)

        // Attaching another subscriber on the broker never causes any alert to sound again.
        let extra = broker.eventFeed()
        _ = extra
        await store.flushBrokerEvents()
        #expect(sound.playedCues.filter { $0 == .priceAlert }.count == 2)

        await store.shutdown()
    }

    @Test("Added #4 (IBBroker over loopback MockGateway, gated): repeated quote never sounds alerts above or below; next real tick sounds once")
    func realPathRepeatedPriceIsNoCrossingThenRealTickSoundsOnce() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-alert-ib")
        defer { try? FileManager.default.removeItem(at: root) }

        var scenario = WireScenarioBuilder.paperDay()
        scenario.accountId = "DU7654321"
        scenario.positions = []
        let clock = SampleDayClock(startDate: scenario.moment)
        let aaplInst = try #require(scenario.instrument("AAPL"))
        let initialPrice = aaplInst.quote.last
        let aaplContract = try Contract.stock("AAPL", conId: aaplInst.id, name: aaplInst.name)

        let aboveRule = try AlertRule(
            id: "a177-ib-above",
            subject: .symbol(aaplContract),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(initialPrice + 0.50)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        let belowRule = try AlertRule(
            id: "a177-ib-below",
            subject: .symbol(aaplContract),
            condition: AlertCondition(kind: .fallsBelow, parameters: [.value: .number(initialPrice - 0.50)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        let alreadyPastRule = try AlertRule(
            id: "a177-ib-past",
            subject: .symbol(aaplContract),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(initialPrice - 0.50)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        _ = try await Self.seedGatewayFolder(root: root, scenario: scenario, clock: clock, alerts: [aboveRule, belowRule, alreadyPastRule])

        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let sound = SilentSoundOutput()
        let notifier = SilentUserNotifier()
        let (store, broker) = try Self.makeGatewayStore(root: root, port: listener.port, clock: clock, sound: sound, notifier: notifier)

        let spy = QuoteArrivalSpy()
        let spyStream = broker.events()
        let spyTask = Task { for await ev in spyStream { await spy.record(ev) } }
        defer { spyTask.cancel() }

        await store.open()
        await store.market.linesAnswered()

        let gate = ConnectionGate()
        store.beforeListeningHook = { await gate.arriveAndWait() }
        let connecting = Task { await store.connect() }
        await gate.waitUntilReached()
        await spy.wait { $0.contains(aaplContract.id) }

        let unreadBefore = store.notificationBadge.unreadCount
        let notifBefore = store.notificationEntries.count

        gate.open()
        await connecting.value
        await store.flushBrokerEvents()
        await store.market.settled()

        #expect(store.quote(for: aaplContract)?.last == initialPrice)
        #expect(sound.playedCues.isEmpty)
        #expect(notifier.postedRequests.isEmpty)
        #expect(store.notificationBadge.unreadCount == unreadBefore)
        #expect(store.notificationEntries.count == notifBefore)
        for id in [aboveRule.id, belowRule.id, alreadyPastRule.id] {
            let rule = try #require(store.alertEngineState.rules.first { $0.id == id })
            #expect(rule.sounds.isEmpty && rule.marks.isEmpty && rule.isEnabled && rule.offReason == nil)
        }

        // Next real tick above upper level -> aboveRule sounds ONCE.
        await gateway.trade("AAPL", price: initialPrice + 1.00)
        await Self.waitUntil("aboveRule sounded once") {
            store.alertEngineState.rules.first { $0.id == aboveRule.id }?.sounds.count == 1
                && sound.playedCues.filter { $0 == .priceAlert }.count == 1
        }
        #expect(store.alertEngineState.rules.first { $0.id == alreadyPastRule.id }?.sounds.isEmpty == true)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.count == 1)

        // Next real tick below lower level -> belowRule sounds ONCE.
        await gateway.trade("AAPL", price: initialPrice - 1.00)
        await Self.waitUntil("belowRule sounded once") {
            store.alertEngineState.rules.first { $0.id == belowRule.id }?.sounds.count == 1
                && sound.playedCues.filter { $0 == .priceAlert }.count == 2
        }
        #expect(sound.playedCues.filter { $0 == .priceAlert }.count == 2)

        await store.shutdown()
        await listener.end()
        await gateway.shutDown()
    }

    // MARK: - Section 3 (SimulatedBroker): All ways to a connection with gate

    @Test("Section 3 (SimulatedBroker, gated): no Gateway at start, 1102 kept, 1101 lost, nightly restart, another login, Reset Keel, two starts")
    func simulatedAllConnectionPathsWithGate() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-sim-all")
        defer { try? FileManager.default.removeItem(at: root) }

        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let sound = SilentSoundOutput()
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        let aapl = try #require(CanonicalMarket.contract(for: "AAPL"))
        let watchRule = try AlertRule(
            id: "a177-sim-watch",
            subject: .symbol(aapl),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(250.0)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        try await disk.saveAlerts([watchRule], for: nil)

        // 1. Start without a Gateway, which comes later (gated).
        await broker.meetConnections(with: .refuses(.gatewayProblem(.refused)))
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent(sound: sound),
            firstStart: DemoContent.sampleDay
        )
        await store.open()
        await store.connect()
        #expect(store.firstConnection == .refused(.gatewayProblem(.refused)))

        await broker.meetConnections(with: nil)
        await store.market.linesAnswered()
        let gate1 = ConnectionGate()
        store.beforeListeningHook = { await gate1.arriveAndWait() }
        let conn1 = Task { await store.connect() }
        await gate1.waitUntilReached()
        gate1.open()
        await conn1.value
        await store.flushBrokerEvents()
        await store.market.settled()

        let nvda = try #require(store.knownContract(forSymbol: "NVDA"))
        let spx = try #require(store.knownContract(forSymbol: "SPX"))
        #expect(store.connectionState.isConnected)
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: aapl)?.last != nil && store.quote(for: nvda)?.last != nil && store.quote(for: spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 2. Connection lost and back with lines kept (1102).
        await broker.setConnectionUp(false)
        await store.flushBrokerEvents()
        #expect(!store.connectionState.isConnected)
        await broker.setConnectionUp(true)
        await store.flushBrokerEvents()
        #expect(store.connectionState.isConnected)
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: aapl)?.last != nil && store.quote(for: nvda)?.last != nil && store.quote(for: spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 3. Connection lost and back with lines lost (1101: explicit disconnect + fresh connect + 1101 recovery).
        let lost1101At = clock.now
        await broker.disconnect()
        await store.flushBrokerEvents()
        try await broker.connect()
        await broker.say([
            .outageRecovered(BrokerOutageRecoverySummary(
                lostAt: lost1101At,
                restoredAt: clock.now,
                retryAttempts: 1,
                backfilledBarsCount: 0,
                missedFillsCount: 0,
                subscriptionsPreservedByGateway: false
            ))
        ])
        await store.flushBrokerEvents()
        #expect(store.connectionState.isConnected)
        #expect(store.lastOutageRecovery?.subscriptionsPreservedByGateway == false)
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: aapl)?.last != nil && store.quote(for: nvda)?.last != nil && store.quote(for: spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 4. Nightly restart.
        let restartAt = clock.now
        await broker.setConnectionUp(false)
        await store.flushBrokerEvents()
        await broker.setConnectionUp(true)
        await broker.say([.nightlyRestart(restartedAt: restartAt, reconnectedAt: clock.now.addingTimeInterval(20))])
        await store.flushBrokerEvents()
        #expect(store.connectionState.isConnected)
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: aapl)?.last != nil && store.quote(for: nvda)?.last != nil && store.quote(for: spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 5. Another login.
        let secondAccount = AccountNumber("DU0000100")
        await broker.signIn(to: [secondAccount])
        await store.flushBrokerEvents()
        #expect(store.shownAccount == secondAccount)
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: aapl)?.last != nil && store.quote(for: nvda)?.last != nil && store.quote(for: spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 6. Reset Keel and connect again (gated).
        try await Self.triggerResetKeel(store)
        #expect(!store.connectionState.isConnected)
        let gateReset = ConnectionGate()
        store.beforeListeningHook = { await gateReset.arriveAndWait() }
        let resetConn = Task { await store.reconnectNow() }
        await gateReset.waitUntilReached()
        gateReset.open()
        await resetConn.value
        await store.flushBrokerEvents()
        await store.market.settled()
        #expect(store.connectionState.isConnected)
        #expect(!Self.hasLostBanner(store))
        let aaplAfterReset = try #require(store.knownContract(forSymbol: "AAPL"))
        let nvdaAfterReset = try #require(store.knownContract(forSymbol: "NVDA"))
        let spxAfterReset = try #require(store.knownContract(forSymbol: "SPX"))
        #expect(store.quote(for: aaplAfterReset)?.last != nil && store.quote(for: nvdaAfterReset)?.last != nil && store.quote(for: spxAfterReset)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        await store.shutdown()

        // 7. Second start on the same folder (gated).
        let clock2 = TestClock()
        let broker2 = SimulatedBroker(clock: clock2)
        let sound2 = SilentSoundOutput()
        let store2 = try KeelStore(
            broker: broker2,
            clock: clock2,
            diskStore: try DiskStore(rootDirectory: root, clock: clock2),
            effects: .silent(sound: sound2),
            firstStart: DemoContent.sampleDay
        )
        await store2.open()
        await store2.market.settled()
        await store2.market.linesAnswered()
        let gate2 = ConnectionGate()
        store2.beforeListeningHook = { await gate2.arriveAndWait() }
        let conn2 = Task { await store2.connect() }
        await gate2.waitUntilReached()
        gate2.open()
        await conn2.value
        await store2.flushBrokerEvents()
        await store2.market.settled()
        #expect(store2.connectionState.isConnected)
        #expect(!Self.hasLostBanner(store2))
        let aapl2 = try #require(store2.knownContract(forSymbol: "AAPL"))
        #expect(store2.quote(for: aapl2)?.last != nil)
        #expect(sound2.playedCues.filter { $0 == .priceAlert }.isEmpty)
        await store2.shutdown()
    }

    // MARK: - Section 3 (IBBroker over loopback MockGateway): All ways to a connection with gate

    @Test("Section 3a (IBBroker loopback, gated): start without a Gateway that comes later, 1102 kept, 1101 lost, nightly restart, another login")
    func realPathOutagesRestartAndAnotherLoginWithGate() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-ib-all")
        defer { try? FileManager.default.removeItem(at: root) }

        let scenario = Self.weekendScenario(accountId: "DU7654321")
        let clock = SampleDayClock(startDate: scenario.moment)
        let aaplInst = try #require(scenario.instrument("AAPL"))
        let aaplContract = try Contract.stock("AAPL", conId: aaplInst.id, name: aaplInst.name)
        let watchRule = try AlertRule(
            id: "a177-ib-watch",
            subject: .symbol(aaplContract),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(aaplInst.quote.last + 20.0)]),
            repeatRule: .onlyOnce,
            hours: .allSessions,
            isEnabled: true
        )
        let seeded = try await Self.seedGatewayFolder(root: root, scenario: scenario, clock: clock, alerts: [watchRule])

        // 1. Start without a Gateway (unbound port), then bring the Gateway up and connect through the gate.
        let closedPort = try await SocketListener.freePort()
        let sound = SilentSoundOutput()
        let (store, broker) = try Self.makeGatewayStore(root: root, port: closedPort, clock: clock, autoReconnect: true, sound: sound)
        await store.open()
        await store.connect()
        #expect(store.firstConnection == .refused(.gatewayProblem(.refused)))

        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let spy = QuoteArrivalSpy()
        let spyStream = broker.events()
        let spyTask = Task { for await ev in spyStream { await spy.record(ev) } }
        defer { spyTask.cancel() }

        await store.changeGateway(.port(listener.port))
        await store.market.linesAnswered()
        let gate = ConnectionGate()
        store.beforeListeningHook = { await gate.arriveAndWait() }
        let connectTask = Task { await store.connectToTypedAddress() }
        await gate.waitUntilReached()
        await spy.wait { $0.contains(seeded.nvda.id) && $0.contains(seeded.aapl.id) && $0.contains(seeded.spx.id) }
        gate.open()
        await connectTask.value
        await store.flushBrokerEvents()
        await store.market.settled()

        #expect(store.connectionState.isConnected)
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: seeded.nvda)?.last != nil && store.quote(for: seeded.aapl)?.last != nil && store.quote(for: seeded.spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 2. Connection lost and back with lines kept (1102).
        await gateway.loseServer()
        await Self.waitUntil("outage 1100") { !store.connectionState.isConnected }
        await gateway.restoreServer(keepingData: true)
        await Self.waitUntil("recovered 1102") { store.connectionState.isConnected && store.lastOutageRecovery != nil }
        await store.flushBrokerEvents()
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: seeded.nvda)?.last != nil && store.quote(for: seeded.aapl)?.last != nil && store.quote(for: seeded.spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 3. Connection lost and back with lines lost (1101).
        await gateway.loseServer()
        await Self.waitUntil("outage for 1101") { !store.connectionState.isConnected }
        await gateway.restoreServer(keepingData: false)
        await Self.waitUntil("recovered 1101") { store.connectionState.isConnected && store.lastOutageRecovery?.subscriptionsPreservedByGateway == false }
        await store.flushBrokerEvents()
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: seeded.nvda)?.last != nil && store.quote(for: seeded.aapl)?.last != nil && store.quote(for: seeded.spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 4. Nightly restart (drops connections and reconnects automatically).
        await gateway.restart()
        await Self.waitUntil("dropped on restart") { !store.connectionState.isConnected }
        await Self.waitUntil("reconnected after restart") { store.connectionState.isConnected }
        await store.flushBrokerEvents()
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: seeded.nvda)?.last != nil && store.quote(for: seeded.aapl)?.last != nil && store.quote(for: seeded.spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // 5. Another login (Gateway switches to a second account DU7654322).
        let otherScenario = Self.weekendScenario(accountId: "DU7654322")
        await gateway.signIn(to: otherScenario)
        await Self.waitUntil("reconnected to other login") { store.connectionState.isConnected && store.shownAccount?.text == "DU7654322" }
        await store.flushBrokerEvents()
        await store.market.settled()
        #expect(!Self.hasLostBanner(store))
        #expect(store.quote(for: seeded.nvda)?.last != nil && store.quote(for: seeded.aapl)?.last != nil && store.quote(for: seeded.spx)?.last != nil)
        #expect(sound.playedCues.filter { $0 == .priceAlert }.isEmpty)

        await store.shutdown()
        await listener.end()
        await gateway.shutDown()
    }

    @Test("Section 3b (IBBroker loopback, gated): Reset Keel and connect again, and two starts on one folder")
    func realPathResetKeelAndTwoStartsWithGate() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-ib-reset-two")
        defer { try? FileManager.default.removeItem(at: root) }

        let scenario = Self.weekendScenario(accountId: "DU7654321")
        let clock = SampleDayClock(startDate: scenario.moment)
        let seeded = try await Self.seedGatewayFolder(root: root, scenario: scenario, clock: clock)

        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let sound1 = SilentSoundOutput()
        let (store1, broker1) = try Self.makeGatewayStore(root: root, port: listener.port, clock: clock, sound: sound1)

        // Start 1 (gated).
        let spy1 = QuoteArrivalSpy()
        let spyStream1 = broker1.events()
        let spyTask1 = Task { for await ev in spyStream1 { await spy1.record(ev) } }
        defer { spyTask1.cancel() }

        await store1.open()
        await store1.market.linesAnswered()
        let gate1 = ConnectionGate()
        store1.beforeListeningHook = { await gate1.arriveAndWait() }
        let conn1 = Task { await store1.connect() }
        await gate1.waitUntilReached()
        await spy1.wait { $0.contains(seeded.nvda.id) && $0.contains(seeded.aapl.id) && $0.contains(seeded.spx.id) }
        gate1.open()
        await conn1.value
        await store1.flushBrokerEvents()
        await store1.market.settled()

        #expect(store1.connectionState.isConnected && !Self.hasLostBanner(store1))
        #expect(store1.quote(for: seeded.nvda)?.last != nil && store1.quote(for: seeded.aapl)?.last != nil && store1.quote(for: seeded.spx)?.last != nil)

        // Reset Keel and connect again (gated).
        try await Self.triggerResetKeel(store1)
        #expect(!store1.connectionState.isConnected)
        #expect(store1.firstConnection == .withoutAddress)

        await store1.changeGateway(.host(SocketListener.host))
        await store1.changeGateway(.port(listener.port))
        await store1.changeGateway(.clientId(41))

        let gateReset = ConnectionGate()
        store1.beforeListeningHook = { await gateReset.arriveAndWait() }
        let connReset = Task { await store1.connectToTypedAddress() }
        await gateReset.waitUntilReached()
        gateReset.open()
        await connReset.value
        await store1.flushBrokerEvents()
        await store1.market.settled()

        await Self.waitUntil("prices after Reset Keel") {
            let nvda = store1.knownContract(forSymbol: "NVDA")
            let aapl = store1.knownContract(forSymbol: "AAPL")
            let spx = store1.knownContract(forSymbol: "SPX")
            return nvda.flatMap { store1.quote(for: $0)?.last } != nil
                && aapl.flatMap { store1.quote(for: $0)?.last } != nil
                && spx.flatMap { store1.quote(for: $0)?.last } != nil
        }
        #expect(!Self.hasLostBanner(store1))
        #expect(sound1.playedCues.filter { $0 == .priceAlert }.isEmpty)

        // Shutdown Start 1 cleanly; contracts.json & watchlists.json remain on disk for Start 2 on the same folder.
        await store1.shutdown()

        // Start 2 on the same folder (gated).
        let sound2 = SilentSoundOutput()
        let (store2, broker2) = try Self.makeGatewayStore(root: root, port: listener.port, clock: clock, sound: sound2)
        let spy2 = QuoteArrivalSpy()
        let spyStream2 = broker2.events()
        let spyTask2 = Task { for await ev in spyStream2 { await spy2.record(ev) } }
        defer { spyTask2.cancel() }

        await store2.open()
        await store2.market.linesAnswered()
        let gate2 = ConnectionGate()
        store2.beforeListeningHook = { await gate2.arriveAndWait() }
        let conn2 = Task { await store2.connect() }
        await gate2.waitUntilReached()
        await spy2.wait { $0.contains(seeded.spx.id) }
        gate2.open()
        await conn2.value
        await store2.flushBrokerEvents()
        await store2.market.settled()

        await Self.waitUntil("prices on Start 2") {
            let nvda = store2.knownContract(forSymbol: "NVDA")
            let aapl = store2.knownContract(forSymbol: "AAPL")
            let spx = store2.knownContract(forSymbol: "SPX")
            return nvda.flatMap { store2.quote(for: $0)?.last } != nil
                && aapl.flatMap { store2.quote(for: $0)?.last } != nil
                && spx.flatMap { store2.quote(for: $0)?.last } != nil
        }
        #expect(!Self.hasLostBanner(store2))
        #expect(sound2.playedCues.filter { $0 == .priceAlert }.isEmpty)

        await store2.shutdown()
        await listener.end()
        await gateway.shutDown()
    }
}
