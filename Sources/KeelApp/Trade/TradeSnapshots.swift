import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// `A03` Watchlist Pane, Manage Lists, Popovers, Menus, and Core Graphics / `CALayer` Interactive Chart snapshot cases
/// (`PLAN.md` A03, `ANSWERS.md`, `reference/ui-shots/README.md`).
public enum TradeSnapshots {
    @MainActor
    private static func seedScannerLists(in store: KeelStore, selecting selectedId: String? = "mine") async {
        _ = await store.createWatchlistScanner(preset: .topPercentGainers)
        let mostActive = await store.createWatchlistScanner(preset: .mostActive)
        if let selectedId {
            _ = await store.selectWatchlist(id: selectedId)
        } else if let ma = mostActive {
            _ = await store.selectWatchlist(id: ma.id)
        }
    }

    @MainActor
    private static func syncAndLayout(_ ctx: SnapshotContext) async {
        await ctx.windowController.sidebarViewController.listPaneView.refreshAsyncState()
        await ctx.windowController.tradePageViewController.refreshAsyncState()
        ctx.windowController.syncFromStore()
        ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
        await ctx.settle()
    }

    public static let cases: [SnapshotCase] = [
        // 1. Sidebar Watchlist States (`ANSWERS.md`, `reference/ui-shots/sidebar-*`)
        SnapshotCase(name: "sidebar-list-sorted") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await ctx.store.cycleWatchlistSort(column: .changePercent)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-list-popover") { ctx in
            await seedScannerLists(in: ctx.store, selecting: "mine")
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            let anchorRect = ctx.windowController.sidebarViewController.listPaneView.titleAnchorInRoot(
                ctx.windowController.workspaceRootView
            )
            let anchor = OverlayAnchorRect(
                x: Double(anchorRect.minX),
                y: Double(anchorRect.minY),
                width: Double(anchorRect.width),
                height: Double(anchorRect.height)
            )
            await ctx.store.toggleWatchlistPickerPopover(anchor: anchor)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-list-menu") { ctx in
            await seedScannerLists(in: ctx.store, selecting: nil)
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            ctx.windowController.sidebarViewController.listPaneView.presentTitleContextMenu()
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-new-scanner-list") { ctx in
            await seedScannerLists(in: ctx.store, selecting: "mine")
            await syncAndLayout(ctx)
            let anchorRect = ctx.windowController.sidebarViewController.listPaneView.titleAnchorInRoot(
                ctx.windowController.workspaceRootView
            )
            let anchor = OverlayAnchorRect(
                x: Double(anchorRect.minX),
                y: Double(anchorRect.minY),
                width: Double(anchorRect.width),
                height: Double(anchorRect.height)
            )
            await ctx.store.toggleWatchlistPickerPopover(anchor: anchor)
            await syncAndLayout(ctx)
            ctx.windowController.watchlistPickerPopoverView?.presentScannerSubmenu()
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-list-scanner") { ctx in
            await seedScannerLists(in: ctx.store, selecting: nil)
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-add-symbol") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.openWatchlistAddSymbolField()
            await syncAndLayout(ctx)
            let anchorRect = ctx.windowController.sidebarViewController.listPaneView.addFieldAnchorInRoot(
                ctx.windowController.workspaceRootView
            )
            let anchor = OverlayAnchorRect(
                x: Double(anchorRect.minX),
                y: Double(anchorRect.minY),
                width: Double(anchorRect.width),
                height: Double(anchorRect.height)
            )
            ctx.store.updateWatchlistAddQuery("mic", anchor: anchor)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-row-menu") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            ctx.windowController.sidebarViewController.listPaneView.presentSymbolRowContextMenu(
                symbol: "AAPL",
                atPointInSelf: CGPoint(x: 84, y: 60 + 28 * 1.6)
            )
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-drag-symbol") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await ctx.store.beginWatchlistSymbolPress(atRowIndex: 5, startY: 5 * 28 + 14)
            await ctx.store.updateWatchlistReorderDrag(currentY: 2 * 28 + 14)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-drag-list") { ctx in
            await seedScannerLists(in: ctx.store, selecting: "mine")
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            let anchorRect = ctx.windowController.sidebarViewController.listPaneView.titleAnchorInRoot(
                ctx.windowController.workspaceRootView
            )
            let anchor = OverlayAnchorRect(
                x: Double(anchorRect.minX),
                y: Double(anchorRect.minY),
                width: Double(anchorRect.width),
                height: Double(anchorRect.height)
            )
            await ctx.store.toggleWatchlistPickerPopover(anchor: anchor)
            await ctx.store.beginWatchlistPickerRowPress(atVisibleIndex: 4, startY: 4 * 28 + 14)
            await ctx.store.updateWatchlistReorderDrag(currentY: 1 * 28 + 14)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "sidebar-drag-refused") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await ctx.store.cycleWatchlistSort(column: .changePercent)
            await ctx.store.setWatchlistRowsPointerHovered(true)
            await ctx.store.beginWatchlistSymbolPress(atRowIndex: 2, startY: 70)
            await ctx.store.updateWatchlistReorderDrag(currentY: 98)
            await syncAndLayout(ctx)
        },

        // 2. Trade Pane Watchlist, Manage Lists Sheet, & Interactive Chart States (`reference/ui-shots/trade-*`)
        SnapshotCase(name: "trade-list-in-its-pane") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.sidebar)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-manage-lists") { ctx in
            await seedScannerLists(in: ctx.store, selecting: "mine")
            ctx.store.openManageWatchlistsSheet()
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-candles") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-extended-vap") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.vap)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-regular-only") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.vap)
            ctx.store.setTradeChartExtendedHours(false)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-measure-pattern") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            let box = ctx.windowController.tradePageViewController.currentChartBox
            ctx.store.hoverTradeChart(x: box.width * 0.635, y: 34.0, in: box)
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-indicators") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            ctx.windowController.tradePageViewController.chartToolbarView.presentIndicatorsMenu()
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-patterns") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            ctx.windowController.tradePageViewController.chartToolbarView.presentPatternsMenu()
            await syncAndLayout(ctx)
        },

        // 3. Additional Notable A03 States (Interval Popover, Drawn Ruler & Pattern Overlays, Pinned Bar Readout)
        SnapshotCase(name: "trade-interval-popover") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            ctx.windowController.tradePageViewController.chartToolbarView.toggleIntervalPopover()
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-ruler-overlay") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            let canvas = ctx.windowController.tradePageViewController.chartCanvasView
            let bars = canvas.model.bars
            let startIdx = max(0, bars.count - 48)
            let endIdx = max(startIdx + 1, bars.count - 6)
            ctx.store.setTradeChartTool(.measure(.ruler))
            var inst = ctx.store.tradeChartState.instance()
            inst.toolDrawing = ChartToolDragState(
                tool: .measure(.ruler),
                start: KeelCore.ChartToolAnchor(barIndex: startIdx, price: bars[startIdx].low),
                end: KeelCore.ChartToolAnchor(barIndex: endIdx, price: bars[endIdx].high),
                isActivelyDragging: false
            )
            ctx.store.tradeChartState.instancesById[ChartInstanceState.mainInstanceId] = inst
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-pattern-overlay") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            let canvas = ctx.windowController.tradePageViewController.chartCanvasView
            let bars = canvas.model.bars
            let startIdx = max(0, bars.count - 44)
            let endIdx = max(startIdx + 8, bars.count - 4)
            ctx.store.setTradeChartTool(.pattern(.triangle))
            var inst = ctx.store.tradeChartState.instance()
            inst.toolDrawing = ChartToolDragState(
                tool: .pattern(.triangle),
                start: KeelCore.ChartToolAnchor(barIndex: startIdx, price: bars[startIdx].low),
                end: KeelCore.ChartToolAnchor(barIndex: endIdx, price: bars[endIdx].high),
                isActivelyDragging: false
            )
            ctx.store.tradeChartState.instancesById[ChartInstanceState.mainInstanceId] = inst
            await syncAndLayout(ctx)
        },
        SnapshotCase(name: "trade-chart-pinned-bar") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            await syncAndLayout(ctx)
            let box = ctx.windowController.tradePageViewController.currentChartBox
            _ = ctx.store.clickTradeChartToTogglePinBar(atX: box.width * 0.78, y: 100.0, in: box)
            await syncAndLayout(ctx)
        }
    ]
}
