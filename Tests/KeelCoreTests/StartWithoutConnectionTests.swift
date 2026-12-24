import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore

/// G04: Keel opens with what it has kept, whatever IB Gateway does, and fills when the connection comes.
@Suite("KeelCore G04 — a start without a connection")
@MainActor
struct StartWithoutConnectionTests {
    private typealias Fixture = TradingStoreFixture

    private func run(
        _ gateway: SimulatedBroker.GatewayMishap?, _ body: (KeelStore, SimulatedBroker, TestClock) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        await broker.meetConnections(with: gateway)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        await store.open()
        do { try await body(store, broker, clock) } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    /// Nothing that IBKR did not send.
    private func expectNoNumbers(_ store: KeelStore) {
        #expect(!store.connectionState.isConnected)
        #expect(store.liveAccount == nil && store.liveAccountPnL == nil && store.gatewayInfo == nil)
        #expect(store.livePositions.isEmpty && store.liveOpenOrders.isEmpty && store.liveExecutions.isEmpty)
        #expect(store.marketStrip.items.allSatisfy { !$0.formattedLast.contains(where: \.isNumber) })
        #expect(!store.tradeGate.isAllowed)
    }

    private func banner(_ store: KeelStore) -> (title: String, body: String, more: String, button: String)? {
        guard case .lost(_, _, let title, let body, let more, let button, _)? = store.connectionBanner else { return nil }
        return (title, body, more, button)
    }

    @Test("IB Gateway never answers: Keel is there, says so, and settings, lists, alerts, the lock and quitting work")
    func neverAnswers() async throws {
        try await run(.silent) { store, _, _ in
            let connecting = Task { await store.connect() }
            await Fixture.settle { store.firstConnectionDesk.isAsking }
            #expect(store.isStarted && store.firstConnection == .connecting)
            #expect(banner(store)?.title == "Not connected." && banner(store)?.body == "Keel is connecting to IB Gateway.")
            #expect(banner(store)?.button == "Connect")
            expectNoNumbers(store)
            #expect(!store.watchlists.isEmpty, "The lists are Keel's own.")
            #expect(store.toolbarStatus.account == nil, "Nobody has named an account.")

            try await store.changeSetting(.theme(.dark))
            #expect(store.settings.theme == .dark)
            _ = await store.lockWorkspace()
            #expect(store.isLocked)
            for digit in "123456" { _ = await store.handleKeyEvent(KeyInputEvent(key: .character(String(digit)))) }
            #expect(!store.isLocked)
            await store.shutdown()
            await connecting.value
            #expect(!store.isStarted && store.liveAccount == nil)
        }
    }

    @Test("IB Gateway answers after ten seconds: the window is there before, and everything fills without a restart")
    func answersLate() async throws {
        try await run(.slow(.seconds(10))) { store, _, clock in
            let connecting = Task { await store.connect() }
            await Fixture.settle { store.firstConnectionDesk.isAsking }
            for _ in 0..<200 { await Task.yield() }
            clock.advance(seconds: 9)
            for _ in 0..<200 { await Task.yield() }
            expectNoNumbers(store)
            clock.advance(seconds: 1.1)
            await connecting.value
            #expect(store.connectionState.isConnected && store.firstConnection == nil && store.connectionBanner == nil)
            #expect(store.shownAccount == CanonicalMarket.accountId && store.liveAccount != nil)
            #expect(store.livePositions.count == 8 && !store.liveOpenOrders.isEmpty && !store.alertEngineState.rules.isEmpty)
            await store.stepSimulatedTick()
            #expect(store.equityOrIndexQuote(forSymbol: "NVDA")?.last != nil)
        }
    }

    @Test("Nobody listens at the address: Keel says so, keeps trying, and fills as soon as IB Gateway is opened")
    func refusedAndThenThere() async throws {
        try await run(.refuses(.notConnected)) { store, broker, clock in
            await store.connect()
            #expect(store.firstConnection == .refused(.notConnected))
            #expect(banner(store)?.body == "IB Gateway does not answer." && banner(store)?.more == "Keel keeps trying.")
            expectNoNumbers(store)
            #expect(store.lastDisconnectedAt == nil, "Nothing was lost.")
            await broker.meetConnections(with: nil)
            for _ in 0..<200 { await Task.yield() }
            clock.advance(seconds: 5.1)
            await Fixture.settle { store.firstConnection == nil && store.liveAccount != nil }
            #expect(store.livePositions.count == 8 && store.connectionBanner == nil)
        }
    }

    @Test("An account kept in euros is refused with its reason, and Keel does not try it again by itself")
    func anotherCurrency() async throws {
        try await run(.refuses(.accountNotInDollars(currency: "EUR"))) { store, broker, clock in
            await store.connect()
            #expect(banner(store)?.body == "This account is kept in EUR. Keel works with accounts in US dollars only.")
            #expect(banner(store)?.more.isEmpty == true)
            await broker.meetConnections(with: nil)
            for _ in 0..<200 { await Task.yield() }
            clock.advance(seconds: 120)
            for _ in 0..<400 { await Task.yield() }
            expectNoNumbers(store)
            await store.reconnectNow()
            #expect(store.liveAccount != nil, "Connect tries again.")
        }
    }

    @Test("A reason that only the person can change ends the attempts; every other one is tried again (H01)", arguments: GatewayProblem.allCases)
    func reasonsOfAGateway(_ problem: GatewayProblem) async throws {
        try await run(.refuses(.gatewayProblem(problem))) { store, broker, clock in
            await store.connect()
            #expect(banner(store)?.more.isEmpty == problem.isFinal)
            await broker.meetConnections(with: nil)
            for _ in 0..<200 { await Task.yield() }
            clock.advance(seconds: 120)
            for _ in 0..<400 where store.liveAccount == nil { await Task.yield() }
            if problem.isFinal {
                expectNoNumbers(store)
                await store.reconnectNow()
            }
            for _ in 0..<2_000 where store.liveAccount == nil { try await Task.sleep(for: .milliseconds(2)) }
            #expect(store.liveAccount != nil, "It connects by itself, or when the person asks.")
        }
    }

    @Test("Connect while a connection hangs begins anew")
    func connectAgain() async throws {
        try await run(.silent) { store, broker, _ in
            let first = Task { await store.connect() }
            await Fixture.settle { store.firstConnectionDesk.isAsking }
            for _ in 0..<200 { await Task.yield() }
            await broker.meetConnections(with: nil)
            await store.reconnectNow()
            await first.value
            #expect(store.connectionState.isConnected && store.livePositions.count == 8 && store.firstConnection == nil)
        }
    }

    @Test("H02: tried again after 1, 2, 4, 8 and 15 seconds, then every 30")
    func pauses() async throws {
        try await run(.refuses(.gatewayProblem(.refused))) { store, _, clock in
            await store.connect()
            #expect(store.firstConnectionDesk.refusals == 1)
            for (count, pause) in [1.0, 2, 4, 8, 15, 30, 30, 30].enumerated() {
                for _ in 0..<200 { await Task.yield() }
                clock.advance(seconds: pause - 0.1)
                for _ in 0..<200 { await Task.yield() }
                #expect(store.firstConnectionDesk.refusals == count + 1, "not yet, \(pause)")
                clock.advance(seconds: 0.2)
                await Fixture.settle { store.firstConnectionDesk.refusals == count + 2 }
                #expect(store.firstConnectionDesk.refusals == count + 2, "after \(pause)")
            }
        }
    }

    @Test("H02: a reason that no attempt changes is said without a promise, and Connect tries at once", arguments: GatewayProblem.allCases.filter(\.isFinal))
    func finalProblems(_ problem: GatewayProblem) async throws {
        try await run(.refuses(.gatewayProblem(problem))) { store, broker, clock in
            await store.connect()
            #expect(banner(store)?.body == store.sentence(for: problem) && banner(store)?.more == "")
            for _ in 0..<200 { await Task.yield() }
            clock.advance(seconds: 600)
            for _ in 0..<200 { await Task.yield() }
            #expect(store.firstConnectionDesk.refusals == 0 && store.firstConnection == .refused(.gatewayProblem(problem)))
            await broker.meetConnections(with: nil)
            await store.reconnectNow()
            #expect(store.connectionState.isConnected && store.livePositions.count == 8)
        }
    }

    @Test("IB Gateway is open and has no connection to IBKR: no empty account is shown as one, and Keel fills when it has")
    func withoutServers() async throws {
        try await run(.withoutServers) { store, broker, clock in
            await store.connect()
            #expect(banner(store)?.body == "IB Gateway is open but has no connection to IBKR." && banner(store)?.more == "It comes back by itself.")
            expectNoNumbers(store)
            #expect(!store.isPortfolioKnown && store.shownAccount == nil)
            await broker.meetConnections(with: nil)
            for _ in 0..<200 { await Task.yield() }
            clock.advance(seconds: 5.1)
            await Fixture.settle { store.firstConnection == nil && store.liveAccount != nil }
            #expect(store.livePositions.count == 8 && store.connectionBanner == nil)
        }
    }

    @Test("While Keel takes over what the connection brings, Connect does nothing, and quitting ends it", arguments: [true, false])
    func duringTakeover(_ quits: Bool) async throws {
        try await run(nil) { store, _, _ in
            let connecting = Task { await store.connect() }
            for _ in 0..<100_000 where !store.firstConnectionDesk.isTakingOver { await Task.yield() }
            try #require(store.firstConnectionDesk.isTakingOver)
            let number = store.firstConnectionDesk.number
            if quits { await store.shutdown() } else { await store.connect() }
            await connecting.value
            #expect(store.isStarted == !quits)
            if !quits { #expect(store.firstConnectionDesk.number == number && store.livePositions.count == 8 && store.firstConnection == nil) }
        }
    }

    @Test("Where the person went before the connection came is where they stay; otherwise the first position is chosen")
    func place() async throws {
        try await run(.refuses(.notConnected)) { store, broker, _ in
            await store.connect()
            await store.navigate(to: .trade)
            await store.selectSymbol("MSFT")
            await broker.meetConnections(with: nil)
            await store.reconnectNow()
            #expect(store.navigation.page == .trade && store.navigation.activeSymbol == "MSFT")
        }
        try await run(nil) { store, _, _ in
            await store.connect()
            #expect({ if case .position? = store.selection { true } else { false } }())
        }
    }

    @Test("What was missed while Keel was closed still begins where the last connection ended, also after a run without one")
    func watchedUntil() async throws {
        try await run(.refuses(.notConnected)) { store, _, clock in
            let file = store.watchedFileURL
            await store.connect()
            clock.advance(seconds: 60)
            await store.shutdown()
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    // MARK: - Files

    private nonisolated static let files = ["config/settings.json", "data/watchlists.json", "data/notifications.json", "data/alerts.json", "data/lock-symbols.json", "config/unanswered-orders.json"]

    @Test("A file that is damaged, that macOS does not give, or that leads out of the folder never keeps Keel from starting, and a line names it",
          arguments: files, ["damaged", "locked", "outside"])
    func files(_ path: String, _ harm: String) async throws {
        let clock = TestClock()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g04")
        let elsewhere = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g04-elsewhere")
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        // The files are those of the Gateway already (H03): one of before the two markets would go to the simulated one.
        try await DiskStore(rootDirectory: root, clock: clock).noteMarketsAreApart()
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch harm {
        case "damaged": try Data("{ no file of Keel".utf8).write(to: url)
        case "locked":
            try Data("{}".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        default:
            let other = elsewhere.appendingPathComponent("file.json")
            try Data("{}".utf8).write(to: other)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: other)
        }
        let store = try KeelStore(
            broker: SimulatedBroker(clock: clock), clock: clock, diskStore: DiskStore(rootDirectory: root, clock: clock),
            firstStart: DemoContent.sampleDay
        )
        await store.open()
        await store.connect()
        #expect(store.liveAccount != nil && !store.watchlists.isEmpty)
        let line = store.notificationEntries.map(\.item).first { $0.id.hasPrefix("kept-files") }
        #expect(line?.body.contains(url.lastPathComponent) == true, "\(line?.body ?? "no line")")
        await store.shutdown()
    }

    @Test("A folder that cannot be written in is told with the words of macOS")
    func folder() async throws {
        let parent = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g04-shut")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
            try? FileManager.default.removeItem(at: parent)
        }
        try await DiskStore(rootDirectory: parent.appendingPathComponent("Keel")).proveUsable()
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent.appendingPathComponent("Keel").path).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path)
        await #expect(throws: StorageError.self) { try await DiskStore(rootDirectory: parent.appendingPathComponent("Other")).proveUsable() }
    }
}
