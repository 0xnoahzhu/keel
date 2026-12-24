import Foundation
import KeelSimulate
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// A scan has fifty symbols and Charts shows sixteen of them. On the paper Gateway one of the sixteen stood still, because symbols
/// nobody saw held its line (2026-12-24).
@MainActor
@Suite("The tiles in sight keep their lines before the other symbols of their set")
struct TilesKeepTheirLinesTests {
    private static let symbols = [
        "AAPL", "AMD", "AMZN", "ARM", "AVGO", "BAC", "COST", "CRM", "DIS", "GOOGL", "INTC", "JPM", "LLY", "META", "MRVL", "MSFT",
        "MU", "NFLX", "ORCL", "PFE", "PLTR", "QCOM", "TSLA", "WMT"
    ]

    @Test("The sixteen tiles stand with the rows in sight, the rest of the set behind them, in every order", arguments: GridArrangeMode.allCases)
    func tilesBeforeTheRest(_ order: GridArrangeMode) async throws {
        let clock = TestClock()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-tiles")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(
            broker: SimulatedBroker(clock: clock), clock: clock, diskStore: try DiskStore(rootDirectory: root), effects: .silent(),
            firstStart: FirstStartContent(lists: [
                Watchlist(id: "few", name: "Few", symbols: ["SPY"]), Watchlist(id: "many", name: "Many", symbols: Self.symbols)
            ])
        )
        try await store.start()
        store.chartsGridState.arrangeMode = order
        await store.navigate(to: .charts)
        store.selectChartsGridSet(id: "many")
        await store.market.settled()

        let tiles = await store.chartsGridViewModel().tiles
        #expect(tiles.count == 16)
        store.setChartsTilesVisible(tiles, setId: "many")
        await store.market.settled()

        let shown = Set(tiles.map(\.symbol))
        for symbol in Self.symbols {
            let contract = try #require(store.brokerContract(forSymbol: symbol))
            let place = try #require(store.market.linePlan.places[contract.id], "\(symbol) is read")
            let held = store.effectivePositions.contains { $0.contract.symbol == symbol }
            if shown.contains(symbol) {
                #expect(place.tier <= .rows, "\(symbol) is a tile: \(place)")
            } else if !held {
                #expect(place.tier >= .outOfSight, "\(symbol) is no tile: \(place)")
            }
        }
        await store.shutdown()
    }
}
