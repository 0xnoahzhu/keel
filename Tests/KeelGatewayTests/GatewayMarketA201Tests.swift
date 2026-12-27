import Foundation
import KeelDomain
import KeelRehearsalKit
import Testing
@testable import KeelGateway
@testable import KeelMock

/// The market behind a real program as `GatewayMarket` makes it, over a socket of this Mac with the mock behind it (`A201`).
@Suite("A201: GatewayMarket with TWS or IB Gateway", .serialized, .timeLimit(.minutes(3)))
struct GatewayMarketA201Tests {
    private static func connected(
        _ program: MockGateway.Program, _ work: (any KeelBroker & BrokerGatewayControl, Duration) async throws -> Void
    ) async throws {
        let gateway = MockGateway(WireScenarioBuilder.paperDay(), clock: SystemClock(), limits: .none)
        await gateway.setProgram(program)
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let run = try #require(Rehearsal(environment: ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port)"]))
        let broker = GatewayMarket.broker(
            place: GatewayPlace(host: Rehearsal.host, port: listener.port, clientId: 41), isReadOnly: true, isForced: true, autoReconnect: false,
            clock: SystemClock(), log: .silent, rehearsal: run
        )
        let start = ContinuousClock.now
        var failure: (any Error)?
        do {
            try await broker.connect()
            try await work(broker, ContinuousClock.now - start)
        } catch { failure = error }
        await broker.disconnect()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    @Test("The first ceiling of the lines is 95, as the budget means it; the one-time quotes stay at 30")
    func linesAtFirst() async throws {
        #expect(GatewayMarket.linesAtFirst == 95 && GatewayMarket.quotesAtOnceAtFirst == 30)
        try await Self.connected(.gateway) { broker, _ in
            #expect(await broker.gatewayInfo().budget.marketDataLinesLimit == 95)
        }
    }

    @Test("With TWS, which gives no settings of IB Gateway, the connection does not wait for them, and there is no daily restart")
    func twsDoesNotHoldTheConnection() async throws {
        try await Self.connected(.tws(listLines: 0)) { broker, took in
            #expect(took < .seconds(10), "The connection took \(took).")
            #expect(await broker.connectionState().isConnected)
            let info = await broker.gatewayInfo()
            #expect(info.nightlyRestartMinuteET == nil)
            #expect(info.budget.marketDataLinesLimit == 95)
        }
        try await Self.connected(.gateway) { broker, _ in
            let end = ContinuousClock.now + .seconds(20)
            while await broker.gatewayInfo().nightlyRestartMinuteET == nil, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
            #expect(await broker.gatewayInfo().nightlyRestartMinuteET != nil, "IB Gateway names its restart.")
        }
    }
}
