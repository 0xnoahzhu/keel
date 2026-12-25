import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `A04` snapshot registry: the lower half of the Trade page, the Trade gallery and the Charts page
/// (`PLAN.md` "Working at the same time" item 4).
public enum ChartsSnapshots {
    public static let cases: [SnapshotCase] = tradeCases + chartsCases

    // MARK: - Trade: replay bar and details

    private static let tradeCases: [SnapshotCase] = [
        SnapshotCase(name: "trade-book-and-tape") { ctx in
            await openTrade(ctx, tab: .book)
        },
        SnapshotCase(name: "trade-news") { ctx in
            await openTrade(ctx, tab: .news)
        },
        SnapshotCase(name: "trade-news-reader") { ctx in
            await openTrade(ctx, tab: .news)
            if let first = ctx.windowController.tradePageViewController.detailViewController.viewModel.news.headlines.first {
                await ctx.windowController.tradePageViewController.detailViewController.openArticle(id: first.id)
            }
        },
        SnapshotCase(name: "trade-facts-and-hours") { ctx in
            await openTrade(ctx, tab: .facts)
        },
        SnapshotCase(name: "trade-activity") { ctx in
            await openTrade(ctx, tab: .activity)
        },
        SnapshotCase(name: "trade-hide-details") { ctx in
            await openTrade(ctx, tab: .book)
            await ctx.store.setTradeDetailsVisible(false)
        },
        SnapshotCase(name: "trade-replay") { ctx in
            await openTrade(ctx, tab: .book)
            _ = ctx.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
        },
        SnapshotCase(name: "trade-replay-collapsed") { ctx in
            await openTrade(ctx, tab: .book)
            await ctx.store.setReplayTimelineCollapsed(true)
        },
        SnapshotCase(name: "trade-replay-calendar") { ctx in
            await openTrade(ctx, tab: .book)
            ctx.windowController.tradePageViewController.replayTimelineBarView.toggleCalendar()
        },
        // A year back: candles, no figure of the account, and a calendar without a trade.
        SnapshotCase(name: "trade-replay-unknown-day") { ctx in
            await openTrade(ctx, tab: .book)
            let day = TradeDate(year: 2025, month: 12, day: 30)
            _ = ctx.store.enterReplay(
                dayOffset: day.calendarDays(from: ctx.store.replayEngine.liveTradeDate),
                relativeMinuteET: 850
            )
            await ctx.settle()
            ctx.windowController.tradePageViewController.replayTimelineBarView.toggleCalendar()
        },
        SnapshotCase(name: "trade-chart-waiting") { ctx in
            await openTrade(ctx, tab: .book)
            await ctx.settle()
            await ctx.store.setSimulatedConnection(up: false)
            await ctx.store.selectSymbol("COST", page: .trade, tradeSubView: .chart)
        },
        SnapshotCase(name: "trade-tape-paused") { ctx in
            await openTrade(ctx, tab: .book)
            await ctx.store.market.settled()
            ctx.windowController.tradePageViewController.detailViewController.bookAndTapeView.tapePane.onHoverChanged?(true)
            await ctx.store.stepSimulatedTick(count: 4)
        },
        SnapshotCase(name: "trade-news-providers") { ctx in
            await openTrade(ctx, tab: .news)
            let news = ctx.windowController.tradePageViewController.detailViewController.newsView
            news.onProviderMenu?(news.providerButton.frame)
        },
        SnapshotCase(name: "trade-gallery") { ctx in
            _ = await openGallery(ctx)
        },
        SnapshotCase(name: "trade-gallery-menu") { ctx in
            let tiles = await openGallery(ctx).tilesView
            if let second = tiles.tiles.dropFirst().first {
                let rect = tiles.frame(ofTile: 1)
                tiles.onMenu?(second.model, CGRect(x: rect.midX, y: rect.midY, width: 1, height: 1))
            }
        }
    ]

    // MARK: - Charts

    private static let chartsCases: [SnapshotCase] = [
        SnapshotCase(name: "charts-grid-4up") { ctx in
            await openCharts(ctx, setId: "semis")
        },
        SnapshotCase(name: "charts-grid-9up") { ctx in
            await openCharts(ctx, setId: "mine")
        },
        SnapshotCase(name: "charts-grid-lens") { ctx in
            let page = await openCharts(ctx, setId: "semis")
            _ = await ctx.store.toggleChartsLens()
            await settle(ctx)
            // The pointer rests in the first tile: the tile grows and its bar is marked in the others.
            page.gridView.pointerMoved(to: CGPoint(x: 200, y: 200))
            await settle(ctx)
            if let canvas = page.gridView.tileViews.first?.canvas {
                canvas.simulateHover(at: CGPoint(x: canvas.bounds.width * 0.33, y: canvas.bounds.height * 0.27))
            }
        },
        SnapshotCase(name: "charts-add-symbol") { ctx in
            await openCharts(ctx, setId: "semis")
            _ = await ctx.store.openChartsAddSymbolPopover()
            ctx.store.updateChartsAddSymbolQuery("am")
        },
        SnapshotCase(name: "charts-set-menu") { ctx in
            let page = await openCharts(ctx, setId: "semis")
            if let index = page.viewModel.visibleTabSets.firstIndex(where: { $0.setId == "semis" }) {
                page.setTabs.onMenu?("semis", page.setTabs.frame(ofTab: index))
            }
        },
        // A14: the sets that did not fit, the scanner lists among them.
        SnapshotCase(name: "charts-set-overflow-menu") { ctx in
            _ = await ctx.store.createWatchlistScanner(preset: .topPercentGainers)
            _ = await ctx.store.createWatchlistScanner(preset: .mostActive)
            _ = await ctx.store.selectWatchlist(id: "mine")
            let page = await openCharts(ctx, setId: "semis")
            if let rect = page.setTabs.overflowFrame { page.setTabs.onOverflow?(rect) }
        },
        SnapshotCase(name: "charts-sync-menu") { ctx in
            let page = await openCharts(ctx, setId: "semis")
            page.syncButton.onPress?(page.syncButton.bounds)
        },
        SnapshotCase(name: "charts-arrange-menu") { ctx in
            let page = await openCharts(ctx, setId: "mine")
            page.arrangeButton.onPress?(page.arrangeButton.bounds)
        },
        SnapshotCase(name: "charts-rename-set") { ctx in
            await openCharts(ctx, setId: "semis")
            await ctx.store.beginChartsSetRename(id: "semis")
        },
        SnapshotCase(name: "charts-replay") { ctx in
            await openCharts(ctx, setId: "semis")
            _ = ctx.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
        },
        SnapshotCase(name: "charts-tile-menu") { ctx in
            let page = await openCharts(ctx, setId: "mine")
            if let tile = page.gridView.tileViews.dropFirst().first {
                page.gridView.onMenu?(tile.content.tile, tile.frame.insetBy(dx: tile.frame.width * 0.4, dy: tile.frame.height * 0.4))
            }
        },
        // A68: the menu of the candles, with a bar that a click has pinned.
        SnapshotCase(name: "charts-chart-menu") { ctx in
            let page = await openCharts(ctx, setId: "semis")
            await settle(ctx)
            guard let tile = page.gridView.tileViews.first else { return }
            let point = CGPoint(x: tile.bounds.width * 0.4, y: tile.bounds.height * 0.4)
            tile.pinBar(at: point)
            tile.onChartMenu?(tile.content.tile, 182, CGRect(origin: point, size: CGSize(width: 1, height: 1)))
        },
        SnapshotCase(name: "charts-pop-out") { ctx in
            let page = await openCharts(ctx, setId: "semis")
            _ = await ctx.store.popOutChartsSet(id: "semis")
            await settle(ctx)
            showPopOut(ctx, page: page, setId: "semis")
        },
        SnapshotCase(name: "charts-frozen") { ctx in
            await openCharts(ctx, setId: "mine")
            await ctx.store.setSimulatedConnection(up: false)
        },
        SnapshotCase(name: "charts-frozen-candles") { ctx in
            await openCharts(ctx, setId: "semis")
            await ctx.store.setSimulatedConnection(up: false)
        },
        SnapshotCase(name: "charts-empty") { ctx in
            let page = await openCharts(ctx, setId: "etfs")
            for tile in page.viewModel.tiles {
                _ = await ctx.store.removeSymbolFromActiveChartsSet(tile.symbol)
            }
        }
    ]

    // MARK: - Steps shared by the cases

    @MainActor
    private static func settle(_ ctx: SnapshotContext) async {
        await ctx.settle()
    }

    @MainActor
    @discardableResult
    private static func openCharts(_ ctx: SnapshotContext, setId: String) async -> ChartsPageViewController {
        _ = await ctx.store.dispatchCommand(.charts)
        ctx.store.selectChartsGridSet(id: setId)
        await settle(ctx)
        return ctx.windowController.chartsPageViewController
    }

    @MainActor
    private static func openGallery(_ ctx: SnapshotContext) async -> TradeGalleryView {
        _ = await ctx.store.dispatchCommand(.trade)
        ctx.store.setDisplayMode(.gallery, for: .trade)
        await settle(ctx)
        return ctx.windowController.tradePageViewController.galleryView
    }

    /// A set in its own window, drawn over the page: a snapshot has only one surface.
    @MainActor
    private static func showPopOut(_ ctx: SnapshotContext, page: ChartsPageViewController, setId: String) {
        guard let pane = page.popOutPanes[setId],
              let place = page.viewModel.poppedOutWindows.first(where: { $0.setId == setId })?.frame else { return }
        let outer = SnapshotWindowFrameView(
            frame: CGRect(x: place.x, y: place.y, width: place.width, height: place.height).insetBy(dx: -1, dy: -1),
            theme: page.theme
        )
        ctx.windowController.workspaceRootView.addSubview(outer)
        pane.frame = outer.bounds.insetBy(dx: 1, dy: 1)
        outer.addSubview(pane)
        outer.addSubview(SnapshotWindowButtonsView(frame: WindowHeadChrome.threeButtonsFrame.offsetBy(dx: 1, dy: 1), theme: page.theme))
        page.syncFromStore()
    }

    @MainActor
    private static func openTrade(_ ctx: SnapshotContext, tab: TradeDetailTabId) async {
        _ = await ctx.store.dispatchCommand(.trade)
        ctx.store.selectTradeDetailTab(tab)
        await settle(ctx)
    }
}

/// The outline that the system gives a window: a picture has only the content view.
private final class SnapshotWindowFrameView: KeelFlippedView {
    private let theme: KeelTheme

    init(frame: CGRect, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.line.setFill()
        bounds.fill()
    }
}

private final class SnapshotWindowButtonsView: KeelFlippedView {
    private let theme: KeelTheme

    init(frame: CGRect, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        WindowHeadChrome.drawTrafficLights(at: .zero, theme: theme)
    }
}
