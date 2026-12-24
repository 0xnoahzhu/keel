import Foundation
import KeelDomain
import KeelIB
import KeelMock
import KeelWire
import Testing

/// A94, point 8 (`REH-F1`, `REH-O26`): what nobody waits for any more leaves the queue, and is not sent when its turn would have come.
@Suite("A94: questions that are taken back at a limit", .timeLimit(.minutes(1)))
struct TakenBackAtTheLimitTests {
    private static func contract(_ symbol: String) -> IBWireContract {
        IBWireContract(symbol: symbol, secType: "STK", exchange: "SMART", currency: "USD")
    }

    private static func waits(_ condition: () async -> Bool) async {
        while await !condition(), !Task.isCancelled { await Task.yield() }
    }

    @Test("The ten minutes of the history are used up: the waiting question is taken back, and ten minutes later nothing is sent")
    func tenMinutesOfHistory() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing.maxLargerHistoryPer10Min = 3
        let rig = await MockGatewayRig(limits: .none, configuration: configuration)
        try await rig.client.connect()
        for symbol in ["AAPL", "NVDA", "AMD"] { _ = try await rig.client.fetchHistoricalSchedule(contract: Self.contract(symbol)) }
        let left = Task { try await rig.client.fetchHistoricalSchedule(contract: Self.contract("TSLA")) }
        await Self.waits { await rig.client.pacing.queuedHistoricalRequestCount == 1 }
        let wanted = Task { try await rig.client.fetchHistoricalSchedule(contract: Self.contract("KO")) }
        await Self.waits { await rig.client.pacing.queuedHistoricalRequestCount == 2 }
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").count == 3)

        left.cancel()
        await #expect(throws: CancellationError.self) { try await left.value }
        await Self.waits { await rig.client.pacing.queuedHistoricalRequestCount == 1 }

        rig.clock.advance(seconds: 601)
        _ = try await wanted.value
        rig.clock.advance(seconds: 601)
        // The answer to this one comes after everything that was sent before it.
        _ = try await rig.heard()
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").count == 4, "The three, and the one that somebody still waited for.")
        #expect(await rig.client.pacing.queuedHistoricalRequestCount == 0)
        await rig.end()
    }

    @Test("A chain is closed while its messages wait for the next second: none of those still in the queue leaves")
    func messagesOfAChain() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing.initialMaxMessagesPerSecond = 40
        let rig = await MockGatewayRig(limits: .none, configuration: configuration)
        try await rig.client.connect()
        rig.clock.advance(seconds: 3)
        let before = await rig.gateway.requests(named: "ContractDataRequest").count
        let chain = (0..<120).map { step in
            Task {
                try await rig.client.fetchContractDetails(IBWireContract(
                    symbol: "NVDA", secType: "OPT", lastTradeDateOrContractMonth: "20270115", strike: Double(100 + step), right: "C",
                    exchange: "SMART", currency: "USD"
                ))
            }
        }
        await Self.waits { await rig.client.pacing.queuedGeneralMessageCount >= 40 }
        chain.forEach { $0.cancel() }
        for question in chain { _ = await question.result }
        // Now many seconds pass, and everything that is still in the queue leaves.
        let seconds = Task {
            while !Task.isCancelled {
                rig.clock.advance(seconds: 2)
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        await Self.waits { await rig.client.pacing.queuedGeneralMessageCount == 0 }
        _ = try await rig.heard()
        seconds.cancel()
        let sent = await rig.gateway.requests(named: "ContractDataRequest").count - before
        #expect(sent <= 40, "Only those of the first second.")
        #expect(await rig.gateway.requests(named: "CancelContractData").count <= sent, "What never left is not ended either.")
        await rig.end()
    }
}
