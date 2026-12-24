import Foundation
import KeelDomain
import KeelGateway
import KeelIB
import KeelRehearsalKit
import KeelWire
import Testing
@testable import KeelMock

/// `PLAN.md` `A82`: how the messages arrive, counted on the other side of a real socket and by a real clock.
@Suite("A82: the pace over a real socket", .timeLimit(.minutes(2)))
struct PaceOverTheSocketTests {
    @Test("Two hundred questions at once: no more than 45 arrive within any second, all of them arrive, and nothing is refused")
    func withinASecond() async throws {
        let gateway = MockGateway(WireScenarioBuilder.paperDay(), clock: SystemClock(), limits: MockGateway.Limits())
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let port = listener.port
        let client = IBClient(transportFactory: { SocketTransport(host: SocketListener.host, port: port, clock: SystemClock()) })
        try await client.connect()
        try await withThrowingTaskGroup { group in
            for _ in 0..<200 { group.addTask { try await client.send(.reqIds(IBIdsRequest(numIds: 1))) } }
            try await group.waitForAll()
        }
        await gateway.waitForRequest("IdsRequest", count: 200)
        #expect(await gateway.mostMessagesInASecond <= 45)
        #expect(await gateway.brokenRules == [])
        await client.disconnect()
        await listener.end()
        await gateway.shutDown()
    }
}
