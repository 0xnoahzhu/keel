import Foundation
import KeelIB
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelMock

/// A104, `REH-V29`, and A118: a combination needs what it can lose, a covered call no more than its shares.
@Suite("A104: margins of combinations at the mock gateway", .timeLimit(.minutes(1)))
struct MarginsOfCombinationsTests {
    @Test("An iron condor needs its wider wing less what it brings in, a spread what is paid for it, a covered call what its shares need")
    func margins() async throws {
        let rig = await MockGatewayRig(WireScenarioBuilder.paperDay(), timing: .immediate)
        try await rig.client.connect()
        _ = try await rig.heard()
        func leg(_ strike: Double, _ right: String, _ action: String) async throws -> IBWireComboLeg {
            let contract = MockGatewayMarketTests.option("AAPL", "20270115", strike, right)
            return IBWireComboLeg(conId: try #require(try await rig.client.fetchContractDetails(contract).first?.contract.conId), ratio: 1, action: action)
        }
        func change(_ legs: [IBWireComboLeg], _ price: Double, _ quantity: Decimal = 1) async throws -> Double {
            let contract = IBWireContract(symbol: "AAPL", secType: "BAG", comboLegs: legs)
            return try #require(try await rig.client.previewOrder(contract: contract, order: MockGatewayOrderTests.limit("BUY", quantity, price)).orderState.initMarginChange)
        }
        /// What one of each costs between bid and ask, in dollars; below zero when it brings money in.
        func cost(_ legs: [IBWireComboLeg]) async throws -> Double {
            var sum = 0.0
            for leg in legs {
                let quote = try #require(await rig.gateway.market.instrument(Int(leg.conId), at: rig.clock.now)).quote
                sum += (leg.action == "BUY" ? 100 : -100) * quote.mark
            }
            return sum
        }
        let condor = try await [leg(200, "P", "BUY"), leg(210, "P", "SELL"), leg(240, "C", "SELL"), leg(250, "C", "BUY")]
        let credit = try await cost(condor)
        #expect(credit < 0)
        #expect(try await abs(change(condor, -2) - (1_000 + credit)) < 0.01, "ten dollars wide on each side, one of which can be lost")
        let bought = try await [leg(220, "C", "BUY"), leg(230, "C", "SELL")]
        #expect(try await abs(change(bought, 5) - cost(bought)) < 0.01)

        let shares = try await rig.client.previewOrder(contract: MockGatewayOrderTests.apple, order: MockGatewayOrderTests.limit("BUY", 100, 220))
        let own = try #require(shares.orderState.initMarginChange)
        let covered = try await change([IBWireComboLeg(conId: 265_598, ratio: 100, action: "BUY"), leg(240, "C", "SELL")], 200)
        #expect(abs(covered - own) < 1)
    }
}
