import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// MEM1: after closing a popped-out chart window or removing a chart tile, weak references to the controller, pane, tile,
/// and canvas must all become nil once the run loop turns.
@Suite("Using the app: charts leave memory after closing")
@MainActor
struct UsingChartTeardownTests {
    private func turnRunLoopOnce() {
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }

    private func drainRunLoop() async {
        for _ in 0..<6 {
            turnRunLoopOnce()
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(20))
        turnRunLoopOnce()
    }

    private func paint(_ view: NSView) {
        view.window?.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        guard view.bounds.width > 1, view.bounds.height > 1 else { return }
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
    }

    @Test("Popped-out chart window releases its window controller, pane, tile, and canvas")
    func poppedOutWindowTeardown() async throws {
        try await AppUser.opensKeel { user in
            await user.store.navigate(to: .charts)
            let custom = try await user.store.watchlistStore.createList(name: "PopOutTeardown", symbols: ["NVDA", "AAPL"])
            await user.store.refreshT16UndoAndWatchlists()
            user.store.selectChartsGridSet(id: custom.id)
            await user.settle()
            let setId = custom.id
            #expect(await user.store.popOutChartsSet(id: setId))
            await user.settle()

            weak var weakController: ChartPopoutWindowController?
            weak var weakPane: ChartPopoutContentView?
            weak var weakTile: ChartTileView?
            weak var weakCanvas: ChartCanvasView?

            do {
                let controller = try #require(user.controller.chartsPageViewController.popOutWindows[setId])
                let pane = try #require(user.controller.chartsPageViewController.popOutPanes[setId])
                paint(pane)
                let tile = try #require(pane.gridView.tileViews.first { $0.canvas != nil })
                let canvas = try #require(tile.canvas)
                paint(canvas)
                weakController = controller
                weakPane = pane
                weakTile = tile
                weakCanvas = canvas
            }

            user.store.closeChartsPopOutWindow(setId: setId)
            await user.settle()
            await drainRunLoop()

            #expect(weakController == nil, "pop-out ChartPopoutWindowController leaked")
            #expect(weakPane == nil, "pop-out ChartPopoutContentView leaked")
            #expect(weakTile == nil, "pop-out ChartTileView leaked")
            #expect(weakCanvas == nil, "pop-out ChartCanvasView leaked")
        }
    }

    @Test("Removed chart tile releases its tile view and canvas")
    func removedTileTeardown() async throws {
        try await AppUser.opensKeel { user in
            await user.store.navigate(to: .charts)
            let custom = try await user.store.watchlistStore.createList(name: "TeardownSet", symbols: ["NVDA", "AAPL"])
            await user.store.refreshT16UndoAndWatchlists()
            user.store.selectChartsGridSet(id: custom.id)
            await user.settle()

            weak var weakTile: ChartTileView?
            weak var weakCanvas: ChartCanvasView?

            do {
                let grid = user.controller.chartsPageViewController.gridView
                paint(grid)
                let tile = try #require(grid.tileView(of: "AAPL"))
                let canvas = try #require(tile.canvas)
                paint(canvas)
                weakTile = tile
                weakCanvas = canvas
            }

            #expect(await user.store.removeSymbolFromActiveChartsSet("AAPL"))
            await user.settle()
            await drainRunLoop()

            #expect(weakTile == nil, "removed ChartTileView leaked")
            #expect(weakCanvas == nil, "removed tile ChartCanvasView leaked")
        }
    }
}
