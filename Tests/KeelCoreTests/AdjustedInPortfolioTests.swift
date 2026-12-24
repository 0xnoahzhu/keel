import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport

/// `PRF-chain-5`: a contract that stands for something else than 100 shares is marked where it is held.
@Suite("A113: an adjusted option among the positions")
@MainActor
struct AdjustedInPortfolioTests {
    @Test("Its row is marked, and that of the standard contract beside it is not")
    func isMarked() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a113")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(broker: broker, clock: clock, diskStore: DiskStore(rootDirectory: root), effects: .silent(), firstStart: .empty)
        func held(_ id: String, _ tradingClass: String, _ conId: Int) throws -> Position {
            try Position(
                id: id, accountId: OtherMarketBroker.accountId,
                contract: .option(underlying: "KLYR", expiry: "20270618", strike: 100, right: .call, conId: conId, tradingClass: tradingClass),
                quantity: 1, averagePrice: 2, marketPrice: 2.15
            )
        }
        await broker.setPositions([try held("plain", "KLYR", 5_100), try held("changed", "KLYR1", 5_101)])
        store.market.configuration.symbolPauseSeconds = 0
        try await store.start()
        await store.market.settled()
        let rows = await store.portfolioViewModel().positionsTab.rows.filter { $0.kind == .position }
        #expect(rows.count == 2)
        #expect(rows.filter(\.isAdjusted).map(\.positionId) == ["changed"])

        // Its preview says so on the first page and reckons no break-even; that of the other one has it.
        func breakeven(_ panel: PeekPanelViewModel) -> String? {
            guard case .text(let value, _, _, _, _)? = panel.detailGroups.flatMap(\.rows).first(where: { $0.id == "de-be" })?.kind else { return nil }
            return value
        }
        for (id, isAdjusted) in [("changed", true), ("plain", false)] {
            store.setSelection(.position(id: id))
            store.openPeek()
            let panel = await store.settledPeekPanel()
            #expect(panel.head.sentence.hasSuffix("adjusted, stands for 100 shares") == isAdjusted, "\(panel.head.sentence)")
            #expect(breakeven(panel) == (isAdjusted ? KeelFormat.emDash : "102.00"), "\(breakeven(panel) ?? "none")")
        }
        await store.shutdown()
    }
}
