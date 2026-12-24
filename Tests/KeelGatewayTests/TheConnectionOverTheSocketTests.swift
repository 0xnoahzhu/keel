import Foundation
import KeelDomain
import KeelGateway
import KeelMock
import KeelRehearsalKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelStorage

/// A94 over a socket of this Mac: a corrected port, what the login may see, the switch for a lost connection, and the reason of a missing price.
@Suite("A94: the connection over a socket", .serialized, .timeLimit(.minutes(4)))
@MainActor
struct TheConnectionOverTheSocketTests {
    private func comes(_ what: String, _ isTrue: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            guard ContinuousClock.now < end else {
                Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Keel opens at `port`, or at the one of the mock gateway.
    private func opens(at port: Int? = nil, _ work: (KeelStore, MockGateway, SocketListener) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a94-socket")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded
        )
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: port ?? listener.port, isReadOnly: true)
        )
        let words = ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port)", "KEEL_TEST_CLOCK": Rehearsal.word(for: start), "KEEL_READ_ONLY": "1"]
        let app = AppDelegate(
            isHeadless: true, customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log,
                    // A rehearsal knows one port only: with a wrong one it is the plain client, on two ports of this Mac that the test made.
                    rehearsal: port == nil ? Rehearsal(environment: words) : nil
                )
            },
            environment: words
        )
        await app.bootstrapWorkspace()
        var failure: (any Error)?
        do { try await work(try #require(app.store), gateway, listener) } catch { failure = error }
        await app.performGracefulQuit()
        life.cancel()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    @Test("Nobody listens at the port: once it is corrected, Connect takes the refusal away and the connection stands")
    func correctedPort() async throws {
        try await opens(at: try await SocketListener.freePort()) { store, _, listener in
            await comes("refused") { store.firstConnection == .refused(.gatewayProblem(.refused)) }
            await store.changeGateway(.port(listener.port))
            await store.connectToTypedAddress()
            #expect(store.firstConnectionSentence != store.sentence(for: .refused))
            await comes("connected") { store.connectionState.isConnected }
            await comes("the account") { store.shownAccount?.mode == .paper }
            #expect(!store.isConnectedToFormerAddress)
        }
    }

    @Test("Prices stream, another session takes them and gives them back: the permission and every reason follow; then the connection is lost with the switch off, and on again")
    func pausedAndLost() async throws {
        try await opens { store, gateway, _ in
            await comes("connected") { store.connectionState.isConnected }
            await store.selectSymbol("NVDA", page: .trade)
            await comes("prices stream") { store.gatewayInfo?.usEquitiesPermission == .streaming }
            let nvda = try #require(store.brokerContract(forSymbol: "NVDA"))
            await comes("a price") { store.quote(for: nvda)?.last != nil && store.priceReason(for: nvda) == nil }

            await gateway.compete(true)
            await comes("paused") {
                store.priceReason(for: nvda) == .takenByAnotherSession && store.gatewayInfo?.usEquitiesPermission == .competingSessionPaused
            }
            #expect(store.marketStrip.frozenText == store.localizer.words(.takenByAnotherSession))
            let kinds = store.connectionBanners.map { if case .viewOnly = $0 { "orders" } else if case .quotesPaused = $0 { "prices" } else { "other" } }
            #expect(kinds == ["orders", "prices"])
            await gateway.compete(false)
            await comes("prices again") { store.priceReason(for: nvda) == nil && store.connectionBanners.count == 1 }

            try await store.changeSetting(.autoReconnect(false))
            await comes("the switch has arrived") { store.gatewayInfo?.autoReconnect == false }
            await gateway.dropConnections()
            await comes("lost") { !store.connectionState.isConnected }
            guard case .lost(_, _, _, _, let after, _, _)? = store.connectionBanners.first else { Issue.record("no line"); return }
            #expect(after.isEmpty, "Nobody tries, and nobody says so.")
            try await Task.sleep(for: .seconds(4))
            #expect(!store.connectionState.isConnected)
            try await store.changeSetting(.autoReconnect(true))
            await comes("back") { store.connectionState.isConnected }
        }
    }
}
