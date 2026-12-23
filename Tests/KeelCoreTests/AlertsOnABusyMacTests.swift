import Foundation
import Testing
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// While the main thread is busy, or the disk is, nobody reads the messages of the broker, and quotes that wait are joined to the
/// newest. What the price did meanwhile still counts for the alerts.
@Suite("KeelCore — Alerts While Nobody Has Time to Read")
@MainActor
struct AlertsOnABusyMacTests {

    /// These tests run on the main actor, as the reader of the store does: between two lines without `await` it reads nothing. The first
    /// price goes to the reader that waits for it, the others lie in the queue.
    private func sendWithoutAPause(_ prices: [Double], of contract: Contract, to broker: SimulatedBroker) {
        for price in prices {
            broker.publishForTests([.quoteUpdated(contractId: contract.id, quote: Quote(symbol: contract.symbol, last: price))])
        }
    }

    private func withAlert(
        above level: String, repeats: AlertRepeatRule,
        _ body: @MainActor (KeelStore, SimulatedBroker, TestClock, Contract, String) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await WorkspaceTestSupport.withStore(clock: clock, broker: broker) { store in
            let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
            window.typeText(level, in: .value)
            window.chooseRepeat(repeats)
            #expect(await window.save())
            let id = try #require(store.alertEngineState.rules.last?.id)
            try await body(store, broker, clock, nvda, id)
        }
    }

    private func sounds(of id: String, in store: KeelStore) -> [Double?] {
        store.alertEngineState.rules.first { $0.id == id }?.sounds.map(\.value) ?? []
    }

    @Test("A price that went back and rose again while nobody read sounds the second time")
    func soundsAgainAfterAnUnreadDip() async throws {
        try await withAlert(above: "186", repeats: .everyTime) { store, broker, clock, nvda, id in
            sendWithoutAPause([186.4], of: nvda, to: broker)
            for _ in 0..<200 where sounds(of: id, in: store).isEmpty { await store.flushBrokerEvents() }
            #expect(sounds(of: id, in: store).count == 1)

            clock.advance(by: .seconds(301))
            sendWithoutAPause([186.5, 184, 186.2], of: nvda, to: broker)
            for _ in 0..<20 { await store.flushBrokerEvents() }
            #expect(sounds(of: id, in: store).count == 2)
        }
    }

    @Test("A price that crossed the level and went back while nobody read sounds")
    func soundsOnAnUnreadSpike() async throws {
        try await withAlert(above: "186", repeats: .onlyOnce) { store, broker, _, nvda, id in
            sendWithoutAPause([185.2, 186.4, 185.1], of: nvda, to: broker)
            for _ in 0..<20 { await store.flushBrokerEvents() }
            #expect(sounds(of: id, in: store).count == 1)
        }
    }
}
