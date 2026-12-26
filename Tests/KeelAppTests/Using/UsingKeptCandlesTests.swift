import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Finished candles stay on this Mac (`PLAN.md` `A43`): seen by the person who opens Keel a second time.
@Suite("Using the app: kept candles")
@MainActor
struct UsingKeptCandlesTests {
    @Test("A chart seen yesterday is there again, moving the pointer tells nobody, and Settings clears what is kept")
    func seenAgain() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keel-kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var first: [Date] = []
        try await AppUser.opensKeel(folder: folder) { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            await user.store.market.settled()
            first = user.controller.tradePageViewController.chartCanvasView.model.bars.map(\.timestamp)
            #expect(first.count > 100)
            #expect(try await user.store.market.candles?.size() ?? 0 > 0)
        }
        try await AppUser.opensKeel(folder: folder) { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            let chart = user.controller.tradePageViewController.chartCanvasView
            await user.store.market.settled()
            await user.waits(.seconds(1))
            // Kept and new candles make one row without a hole or a doubled candle.
            #expect(chart.model.bars.map(\.timestamp) == first)

            // The pointer: the readout follows, and the store tells no other view.
            user.marketMoves = false
            try await user.hover(over: .view(chart).part(0.5, 0.5))
            let version = user.store.stateVersion
            let readout = user.controller.tradePageViewController.chartReadoutView.displayModel
            chart.simulateHover(at: CGPoint(x: chart.bounds.width * 0.3, y: chart.bounds.height * 0.4))
            #expect(user.store.stateVersion == version)
            #expect(user.controller.tradePageViewController.chartReadoutView.displayModel != readout)

            user.store.openSettings(pane: .dataBudget)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            // The kept candles stand below "Your Market Data": one scrolls down to them.
            @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
            let content = try #require(user.window.contentView)
            let clear = try #require(all(content).compactMap { $0 as? KeelButton }.first { $0.title == "Clear" })
            clear.scrollToVisible(clear.bounds)
            await user.settle()
            #expect(user.button("Clear")?.isEnabled == true)
            try await user.click("Clear")
            #expect(try await user.store.market.candles?.size() == 0)
            #expect(await user.waits { user.button("Clear")?.isEnabled == false })
            #expect(chart.model.bars.count == first.count)
        }
    }

    @Test("REH-T19: one swipe past the oldest candle moves the chart as soon as older ones have come, and the store knows where it is")
    func firstSwipeMoves() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            await user.store.market.settled()
            await user.waits(.seconds(1))
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(chart.currentLayout.frame.fromIndex == 0)
            let first = try #require(chart.model.bars.first?.timestamp), shown = chart.shownPart.count
            let step = chart.currentLayout.frame.step
            chart.simulateScroll(deltaX: step * 20, deltaY: 0, at: CGPoint(x: 300, y: 100))
            await user.store.market.settled()
            #expect(await user.waits { chart.model.bars[chart.currentLayout.frame.fromIndex].timestamp < first })
            await user.waits(.seconds(1))
            let place = try #require(chart.model.bars.firstIndex { $0.timestamp == first })
            let from = chart.currentLayout.frame.fromIndex
            #expect(from < place && from >= place - 21, "\(from), \(place)")
            #expect(abs(chart.shownPart.count - shown) < 0.01)
            #expect(user.store.tradeChartState.instance().viewedPart?.firstBar == chart.model.bars[from].timestamp)
        }
    }

    @Test("A chart that shows all it has gets older candles when the wheel goes on, sideways or by zooming out", arguments: [true, false])
    func olderCandlesFromTheLeftEnd(isSideways: Bool) async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            await user.store.market.settled()
            let chart = user.controller.tradePageViewController.chartCanvasView
            let first = try #require(chart.model.bars.first?.timestamp)
            #expect(chart.currentLayout.frame.fromIndex == 0)
            for _ in 0..<(isSideways ? 16 : 6) {
                chart.simulateScroll(deltaX: isSideways ? 3_000 : 0, deltaY: isSideways ? 0 : -30, at: CGPoint(x: 300, y: 100))
                await user.store.market.settled()
                await user.waits(.seconds(1))
            }
            #expect(try #require(chart.model.bars.first?.timestamp) < first.addingTimeInterval(isSideways ? -14 * 86_400 : -86_400))
            #expect(chart.model.bars[chart.currentLayout.frame.fromIndex].timestamp < first)
        }
    }
}
