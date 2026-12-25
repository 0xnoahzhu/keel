import Foundation
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import Testing

/// A123: which figures leave Keel's requests when a column of the positions is shown or hidden, over the mock gateway.
@Suite("A123: what the columns of the positions ask for", .timeLimit(.minutes(2)))
@MainActor
struct PortfolioColumnTicksTests {
    private static let activity = "293", auction = "225", fund = "577"

    @Test("A shown column asks once, on the lines of the positions it applies to; hiding it asks for nothing")
    func shownAndHidden() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let apple = try #require(scenario.instrument("AAPL")?.id), spy = try #require(scenario.instrument("SPY")?.id)
        scenario.positions = [
            WirePosition(conId: apple, quantity: 100, averageCost: 200), WirePosition(conId: spy, quantity: 10, averageCost: 600)
        ]
        let rig = await BrokerRig(scenario)
        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        try await store.start()
        await store.navigate(to: .portfolio)
        @MainActor func lines(_ symbol: String, with tick: String) async -> Int {
            await rig.gateway.requests(named: "MarketDataRequest").filter {
                $0.group("contract")?.text("symbol") == symbol && $0.text("genericTickList").split(separator: ",").contains(Substring(tick))
            }.count
        }
        try await rig.until("both are held and have a price") {
            _ = await store.portfolioViewModel()
            return store.livePositions.count == 2 && store.market.quote(symbol: "AAPL").value?.last != nil && store.market.facts("SPY").isReady
        }
        for tick in [Self.activity, Self.auction, Self.fund] {
            let asked = [await lines("AAPL", with: tick), await lines("SPY", with: tick)]
            #expect(asked == [0, 0], "\(tick)")
        }

        await store.setPortfolioColumnVisible(.trades, isVisible: true)
        try await rig.until("the trades are asked for") {
            let asked = [await lines("AAPL", with: Self.activity), await lines("SPY", with: Self.activity)]
            return asked == [1, 1]
        }
        // The next columns of the same kind have what they need.
        await store.setPortfolioColumnVisible(.volume5Minutes, isVisible: true)
        await store.setPortfolioColumnVisible(.nav, isVisible: true)
        try await rig.until("the value of the fund is asked for") { await lines("SPY", with: Self.fund) >= 1 }
        #expect(await lines("AAPL", with: Self.fund) == 0, "A stock has no such value.")

        let before = await rig.gateway.requests(named: "MarketDataRequest").count
        for column in [PortfolioColumnId.trades, .volume5Minutes, .nav] { await store.setPortfolioColumnVisible(column, isVisible: false) }
        await store.market.settled()
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == before)
        await store.setPortfolioColumnVisible(.trades, isVisible: true)
        await store.market.settled()
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == before, "What a line brings already is not asked for again.")
        #expect(await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.count >= 2)

        await store.shutdown()
        await rig.gateway.shutDown()
        try? FileManager.default.removeItem(at: root)
    }
}
