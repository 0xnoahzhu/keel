import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` `A119`: the chart moves with the fingers, through the real window.
@MainActor
@Suite("Using the moving chart", .serialized)
struct UsingTheMovingChartTests {
    private func canvas(_ user: AppUser) -> ChartCanvasView { user.controller.tradePageViewController.chartCanvasView }

    /// The chart of NVDA on Trade with about `count` candles in view, some way back from the newest one.
    private func shows(_ count: Double, _ user: AppUser) async throws -> ChartCanvasView {
        try await user.chooses("View", "Trade")
        try await user.click("5 minutes")
        await user.store.market.settled()
        await user.settle()
        let chart = canvas(user)
        for _ in 0..<4 where chart.model.bars.count < 1_300 {
            user.store.showOlderTradeChartBars(in: user.controller.tradePageViewController.lastProjectedBox)
            await user.store.market.settled()
            await user.waits(.seconds(1))
        }
        let part = ChartPart(left: Double(chart.model.bars.count) - count - 40.3, count: count)
        user.store.viewTradeChart(part, of: chart.model.bars, in: user.controller.tradePageViewController.lastProjectedBox)
        await user.settle()
        #expect(abs(chart.shownPart.count - count) < 1e-6)
        return chart
    }

    @Test("A hand on the chart of Trade: a candle goes with the pointer, and comes back with it", arguments: [15.0, 100, 500])
    func dragsAndScrolls(count: Double) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let chart = try await shows(count, user)
            let moment = chart.model.bars[chart.model.bars.count - 45].timestamp
            @MainActor func x() -> Double {
                chart.currentLayout.frame.x(forBarAt: chart.model.bars.firstIndex { $0.timestamp == moment } ?? 0)
            }
            let start = x()
            try await user.drag(.kind(ChartCanvasView.self).part(0.4, 0.4), by: CGVector(dx: 31, dy: 0), steps: 31)
            #expect(abs(x() - start - 31) < 0.01)
            // The store knows the place to the fraction: nothing jumps when the market moves.
            user.store.bumpVersion()
            await user.settle()
            #expect(abs(x() - start - 31) < 0.01)
            for _ in 0..<31 { try await user.scroll(over: .kind(ChartCanvasView.self).part(0.4, 0.4), right: 1) }
            #expect(abs(x() - start) < 0.01)
        }
    }

    @Test("The log has one line for a gesture, however many events it had, from where to where")
    func oneLineForAGesture() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-log-chart")
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root)
        try await AppUser.opensKeel(log: writer) { user in
            user.marketMoves = false
            let chart = try await shows(100, user)
            for _ in 0..<3 {
                for _ in 0..<25 { chart.scrollWheel(with: try wheel(over: chart)) }
                #expect(await user.waits { !chart.isUnderGesture })
                await user.settle()
            }
        }
        writer.end(why: "test")
        let places = LogReader(rootDirectory: root).lines().filter { $0.kind == .view && $0.event == "chartPart" }
        #expect(places.count == 4, "the place of the test, then one for each of three gestures")
        #expect(places.allSatisfy { $0["by"]?.text == "person" })
        for (before, next) in zip(places, places.dropFirst()) { #expect(before["to"] == next["from"] && next["from"] != next["to"]) }
    }

    private func wheel(over chart: ChartCanvasView) throws -> NSEvent {
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 3, wheel3: 0))
        wheel.flags = []
        // Over the candles, not where the real pointer lies on this Mac: that may be over the prices.
        let height = wheel.location.y + (try #require(NSEvent(cgEvent: wheel))).locationInWindow.y
        let place = chart.convert(CGPoint(x: chart.bounds.width * 0.4, y: chart.bounds.height * 0.4), to: nil)
        wheel.location = CGPoint(x: place.x, y: height - place.y)
        return try #require(NSEvent(cgEvent: wheel))
    }

    @Test("Prices set by hand and the button Auto; a double click gives the newest candles back")
    func pricesAndBack() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let chart = try await shows(100, user)
            let axis = chart.currentLayout.priceAxisRect
            try await user.drag(.kind(ChartCanvasView.self).part(axis.midX / chart.bounds.width, 0.3), by: CGVector(dx: 0, dy: 80))
            #expect(chart.shownPart.prices != nil)
            #expect(user.store.tradeChartState.instance().viewedPart?.pricesAreSet == true)
            try await user.click("Auto")
            #expect(chart.shownPart.prices == nil)
            try await user.doubleClick(.kind(ChartCanvasView.self).part(0.4, 0.4))
            await user.settle()
            #expect(user.store.tradeChartState.instance().viewedPart == nil)
            #expect(user.store.tradeChartState.instance().pinnedBar == nil)
            #expect(chart.currentLayout.frame.toIndex == chart.model.bars.count - 1)
        }
    }

    @Test("The values line and the pointer say the whole span")
    func spanAtThePointer() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let chart = try await shows(100, user)
            chart.simulateHover(at: CGPoint(x: 300, y: 100))
            let time = try #require(user.controller.tradePageViewController.chartReadoutView.displayModel?.timeLabel)
            #expect(time.contains("\u{2013}") && time.hasSuffix(" ET"), "\(time)")
            let tag = try #require(chart.currentOverlayPlan.placedTags.first { $0.text.contains("\u{2013}") })
            #expect(time.hasPrefix(tag.text))
        }
    }

    @Test("A press on a tile of Charts that moves drags its candles; one that does not pins the candle")
    func tile() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("3", .command)
            let tabs = user.controller.chartsPageViewController.setTabs
            if tabs.overflowLabel != nil, !tabs.tabs.contains(where: { $0.name == "Index ETFs" }) {
                try await user.click(.named(tabs.overflowToolTip, in: ChartsSetTabsView.self))
                try await user.click(.named("Index ETFs", in: KeelMenuView.self))
            } else {
                try await user.click(.named("Index ETFs", in: ChartsSetTabsView.self))
            }
            let tiles = user.controller.chartsPageViewController.gridView
            #expect(await user.waits { tiles.tileViews.first?.content.tile.bars.isEmpty == false })
            await user.settle()
            let spot = Spot.kind(ChartTileView.self, number: 1).part(0.4, 0.5)
            let canvas = try #require(user.controller.chartsPageViewController.gridView.tileViews.first?.canvas)
            let part = canvas.shownPart, step = canvas.currentLayout.frame.step
            // To the left: the newest candles leave room, and nothing older is needed.
            try await user.drag(spot, by: CGVector(dx: -42, dy: 0))
            #expect(abs(canvas.shownPart.left - part.left - 42 / step) < 0.01)
            #expect(canvas.model.pinnedBar == nil)
            try await user.click(spot)
            await user.settle()
            #expect(canvas.model.pinnedBar != nil)
        }
    }

    @Test("The chart of the order window goes back to older candles, asks for more, and begins with the newest one again next time")
    func orderWindow() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            @MainActor func chart() throws -> ChartCanvasView {
                try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView).chartCanvasView
            }
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.waits { try! chart().model.bars.count > 100 })
            let canvas = try chart()
            let start = canvas.shownPart, step = canvas.currentLayout.frame.step
            let newest = try #require(canvas.model.bars.last?.timestamp), before = canvas.model.bars.count
            @MainActor func atTheRight() -> Double { canvas.shownPart.right - Double(canvas.model.bars.lastIndex { $0.timestamp == newest } ?? 0) }
            let spot = Spot.kind(ChartCanvasView.self).part(0.2, 0.3)
            let right = atTheRight()
            try await user.drag(spot, by: CGVector(dx: 90, dy: 0))
            #expect(abs(right - atTheRight() - 90 / step) < 0.01, "the candles went with the pointer")
            for _ in 0..<12 { try await user.scroll(over: spot, right: -200) }
            #expect(await user.waits { canvas.model.bars.count > before }, "older ones joined")
            #expect(canvas.shownPart.right < Double(canvas.model.bars.count) - 100)

            // The pointer rests, and the chart under it goes: the values are those of the candle that stands there now.
            @MainActor func pointed() throws -> (said: Int?, shown: Int) {
                let place = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
                let point = CGPoint(x: canvas.bounds.width * 0.2, y: canvas.bounds.height * 0.3)
                let cross = ChartGeometry.crosshair(in: canvas.currentLayout.frame, px: Double(point.x), py: Double(point.y))
                return (place.hoveredBarIndex, cross.barIndex)
            }
            try await user.hover(over: spot)
            let old = try pointed()
            #expect(old.said == old.shown)
            try await user.doubleClick(spot)
            #expect(await user.waits { abs(right - atTheRight()) < 1e-6 }, "the newest candles are back")
            #expect(await user.waits { (try? pointed()).map { $0.said == $0.shown && $0.said != old.said } == true })

            for _ in 0..<3 { try await user.scroll(over: spot, right: -200) }
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            await user.settle()
            #expect(try pointed().said == nil, "a window that closed under the pointer keeps no old candle")

            try await user.click("Close")
            #expect(await user.waits { user.draft == nil })
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            await user.settle()
            let again = try chart()
            #expect(abs(again.shownPart.count - start.count) < 1e-6)
            #expect(again.currentLayout.frame.toIndex == again.model.bars.count - 1)
        }
    }
}
