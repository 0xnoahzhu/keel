import Foundation
import KeelIB
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelMock

/// A104, `REH-V29`: a combination needs what it can lose, a covered call no more than its shares.
@Suite("A104: margins of combinations at the mock gateway", .timeLimit(.minutes(1)))
struct MarginsOfCombinationsTests {
    @Test("An iron condor needs its wider wing, a spread that is paid for nothing, a covered call what its shares need")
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
        let condor = try await change([leg(200, "P", "BUY"), leg(210, "P", "SELL"), leg(240, "C", "SELL"), leg(250, "C", "BUY")], -2)
        #expect(condor == 1_000, "ten dollars wide on each side, one of which can be lost")
        #expect(try await change([leg(220, "C", "BUY"), leg(230, "C", "SELL")], 5) == 0)

        let shares = try await rig.client.previewOrder(contract: MockGatewayOrderTests.apple, order: MockGatewayOrderTests.limit("BUY", 100, 220))
        let own = try #require(shares.orderState.initMarginChange)
        let covered = try await change([IBWireComboLeg(conId: 265_598, ratio: 100, action: "BUY"), leg(240, "C", "SELL")], 200)
        #expect(abs(covered - own) < 1)
    }
}
