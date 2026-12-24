import Foundation
import KeelDomain
import KeelGateway
import KeelIB
import KeelRehearsalKit
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelMock
@testable import KeelStorage

/// A Gateway that hangs, a real socket between it and the whole store, and a clock that the test moves (`PLAN.md` A99).
@Suite("A99: a hang over a socket", .serialized, .timeLimit(.minutes(3)))
@MainActor
struct HangOverTheSocketTests {
    @MainActor
    private final class Rig {
        let clock: TestClock
        let gateway: MockGateway
        let listener: SocketListener
        let store: KeelStore
        let root: URL

        init(rules: [AlertRule] = []) async throws {
            let scenario = WireScenarioBuilder.paperDay()
            clock = TestClock(now: scenario.moment)
            gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
            listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a99")
            let disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            let account = AccountNumber("DU0000000")
            try await disk.saveAlerts(rules, for: account)
            var session = IBClientConfiguration(clientId: 41, pacing: IBPacingConfiguration(
                initialMaxMessagesPerSecond: 100_000, maxHistoryWeightPer10Min: 100_000, identicalHistoryCooldownSeconds: 0,
                sameTargetHistoryWindowSeconds: 0, maxSameTargetHistoryRequestsPerWindow: 100_000, historicalViolationBackoffSeconds: 0,
                symbolSearchSpacingSeconds: 0
            ))
            // The messages of the start need no turn: the clock stands still between two steps.
            session.pacing.maxLargerHistoryPer10Min = 100_000
            session.pacing.maxLargerHistoryAtOnce = 100_000
            let (port, clock) = (listener.port, self.clock)
            let client = IBClient(
                transportFactory: { SocketTransport(host: SocketListener.host, port: port, clock: clock) }, configuration: session, clock: clock
            )
            let broker = IBBroker(client: client, configuration: IBBrokerConfiguration(host: SocketListener.host, port: port))
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            try await store.start()
            store.startAlertClock()
            try await until("connected") { store.connectionState.isConnected }
        }

        /// One second of the test clock, and enough real time for the messages of it.
        func pass(_ seconds: Int = 1) async {
            for _ in 0..<seconds {
                clock.advance(seconds: 1)
                for _ in 0..<5 {
                    try? await Task.sleep(for: .milliseconds(4))
                    await store.flushBrokerEvents()
                }
            }
        }

        func until(_ what: String, sourceLocation: SourceLocation = #_sourceLocation, _ isTrue: () async -> Bool) async throws {
            for _ in 0..<240 {
                if await isTrue() { return }
                await pass()
            }
            Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
            throw CancellationError()
        }

        var line: (title: String, body: String, more: String, button: String) {
            switch store.connectionBanner {
            case .lost(_, _, let title, let body, let more, let button, _)?: (title, body, more, button)
            case .restored(_, _, let title, let body, _)?: (title, body, "", "")
            default: ("", "", "", "")
            }
        }

        func end() async {
            await store.shutdown()
            await listener.end()
            #expect(await gateway.wireFaults == [])
            await gateway.shutDown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func above(_ level: Double) throws -> AlertRule {
        try AlertRule(
            id: "nvda", subject: .symbol(try Contract.stock("NVDA")),
            condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(level)]), hours: .allSessions,
            createdAt: Date(timeIntervalSince1970: 1_780_000_000)
        )
    }

    @Test("Hangs of 40 and 200 seconds: the line names the last message, and an alert that came true in the first minute is told", arguments: [40, 200])
    func hang(seconds: Int) async throws {
        let rig = try await Rig(rules: [try above(192)])
        await rig.gateway.trade("NVDA", price: 187)
        try await rig.until("the alert has seen a price") { rig.store.alertEngineState.rules[0].lastEvaluatedValue == 187 }
        // At the beginning of a minute, with a last word of the Gateway.
        while EasternWallTime(date: rig.clock.now).linearSecond % 60 != 5 { await rig.pass() }
        await rig.gateway.trade("NVDA", price: 187.1)
        try await rig.until("the last price") { rig.store.alertEngineState.rules[0].lastEvaluatedValue == 187.1 }
        let last = rig.clock.now
        await rig.gateway.hang()
        await rig.pass(8)
        #expect(rig.store.connectionState.isConnected, "Eight seconds are nothing.")
        #expect(rig.line.title.isEmpty)
        await rig.gateway.trade("NVDA", price: 195.15)
        await rig.pass(12)
        #expect(!rig.store.connectionState.isConnected)
        #expect(abs((rig.store.lastDisconnectedAt ?? .distantPast).timeIntervalSince(last)) <= 1)
        #expect(rig.line.title == "Not connected to IB Gateway since \(PhraseBook.easternClockLabel(for: rig.store.lastDisconnectedAt ?? .distantPast)).")
        await rig.gateway.trade("NVDA", price: 187)
        await rig.pass(seconds - 20)
        await rig.gateway.resume()
        try await rig.until("connected again") { rig.store.connectionState.isConnected && rig.store.lastOutageRecovery != nil }
        #expect(!rig.line.body.contains("Nothing was missed"), "\(rig.line.body)")
        try await rig.until("looked up") { rig.store.alertWatch.search == nil && rig.store.alertWatch.gap == nil }
        #expect(rig.line.body.hasSuffix("1 alert came true meanwhile."), "\(rig.line.body)")
        // Counted from the last message, which can have come up to a second after `last`.
        #expect(try #require(rig.store.lastOutageRecovery).downDurationSeconds >= seconds - 1)
        let entries = try await rig.store.notificationStore.allEntries(for: AccountNumber("DU0000000")).map(\.item)
        #expect(entries.filter { $0.body.contains("NVDA rose above 192.00") }.count == 1)
        await rig.end()
    }

    @Test("IBKR's servers away: said as that, without a button, no attempt is made, and it comes back by itself")
    func serversAway() async throws {
        let rig = try await Rig()
        await rig.pass(3)
        let sessions = await rig.gateway.requests(named: "StartApiRequest").count
        await rig.gateway.loseServer()
        try await rig.until("lost") { !rig.store.connectionState.isConnected }
        await rig.pass(2)
        #expect(rig.store.areServersAway)
        #expect(rig.line.title.hasPrefix("IB Gateway has had no connection to IBKR since ") && rig.line.more == "It comes back by itself." && rig.line.button.isEmpty)
        func entries() async throws -> [NotificationItem] {
            try await rig.store.notificationStore.allEntries(for: AccountNumber("DU0000000")).map(\.item).filter { $0.kind == .connection }
        }
        let told = try #require(try await entries().first)
        #expect(told.title == "IBKR connection lost" && told.actionGuidance == "It comes back by itself.")
        await rig.store.reconnectNow()
        await rig.pass(45)
        #expect(await rig.gateway.requests(named: "StartApiRequest").count == sessions, "The connection that stands is left alone.")
        await rig.gateway.restoreServer(keepingData: true)
        try await rig.until("back") { rig.store.connectionState.isConnected && rig.store.lastOutageRecovery != nil }
        #expect(rig.store.gatewayInfo?.problem == nil && rig.line.body.hasSuffix("Nothing was missed."), "\(rig.line.body)")
        #expect(try await entries().map { $0.title.hasPrefix("IBKR connection lost for 0:") } == [true])
        await rig.end()
    }

    @Test("Reconnect Now goes on counting")
    func ownTry() async throws {
        let rig = try await Rig()
        await rig.pass(3)
        await rig.gateway.failConnections(with: .connectionRefused("gateway.test"))
        await rig.gateway.dropConnections()
        func attempts() -> Int { if case .reconnecting(_, let attempt) = rig.store.connectionState { attempt } else { 0 } }
        try await rig.until("a few attempts") { attempts() >= 3 }
        let before = attempts()
        let own = Task { await rig.store.reconnectNow() }
        try await rig.until("the own try") { attempts() > before }
        await own.value
        #expect(attempts() >= before + 1)
        await rig.pass(40)
        #expect(attempts() > before + 1)
        await rig.gateway.failConnections(with: nil)
        try await rig.until("back") { rig.store.connectionState.isConnected }
        await rig.end()
    }
}
