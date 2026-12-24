import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A91 through the real window: a set in a window of its own, the timeline, and a price that has no candle yet.
@Suite("Using the charts after the audit", .serialized)
@MainActor
struct UsingChartsAfterTheAuditTests {
    @Test("A set in its own window: candles with read-out and lines, a pinned bar that Escape lets go, zoom, and an alert at a price")
    func candlesInAWindow() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            let page = user.controller.chartsPageViewController
            #expect(await user.waits { page.gridView.tileViews.count == 4 })
            try await user.chooses("File", "Open Chart in New Window")
            #expect(await user.waits { !page.popOutWindows.isEmpty })
            await user.turns(to: try #require(page.popOutWindows.values.first?.window))
            let pane = try #require(page.popOutPanes.values.first)
            #expect(pane.gridView.tileViews.count == 4)
            #expect(pane.gridView.tileViews.allSatisfy { $0.showsCandles })
            let tile = try #require(pane.gridView.tileView(of: "NVDA"))
            let canvas = try #require(tile.canvas)
            #expect(!canvas.model.lines.isEmpty, "average cost, orders and alerts")

            // The other tiles, and those of the page behind, mark the moment under the pointer.
            try await user.hover(over: .view(canvas).part(0.4, 0.4))
            #expect(await user.waits { tile.hoveredBar != nil })
            let other = try #require(pane.gridView.tileView(of: "TSM"))
            #expect(await user.waits { other.linkedBar != nil })
            #expect(page.gridView.tileView(of: "TSM")?.linkedBar != nil)

            try await user.click(.view(canvas).part(0.4, 0.4))
            #expect(await user.waits { tile.pinnedBar != nil })
            await user.press(.escape)
            #expect(await user.waits { tile.pinnedBar == nil }, "Escape")

            let shown = try #require(canvas.shownBars).count
            try await user.rightClick(.view(canvas).part(0.4, 0.4))
            try await user.click(.row("Zoom In"))
            #expect(await user.waits { (canvas.shownBars?.count ?? shown) < shown })

            @MainActor func alerts() -> Int { user.store.alertEngineState.rules.filter { $0.subject.underlyingSymbol == "NVDA" }.count }
            let before = alerts()
            try await user.rightClick(.view(canvas).part(0.4, 0.3))
            let row = try #require(user.sight.things().first { $0.name.hasPrefix("Alert at") }).name
            try await user.click(.row(row))
            #expect(await user.waits { alerts() == before + 1 })
        }
    }

    @Test("The timeline names its figure, and at the pointer it says the time, the day P&L and the highest and the lowest of the day")
    func timelineExplainsItself() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let bar = try #require(user.sight.views(of: ReplayTimelineBarView.self).first as? ReplayTimelineBarView)
            #expect(await user.waits { !bar.trackView.isHidden && bar.viewModel.isDayPnLKnown })
            #expect(bar.bounds.width >= 800 && !bar.pnlNameLabel.isHidden && bar.pnlNameLabel.text == "Day P&L")
            let track = bar.trackView.trackRect
            let now = try #require(bar.viewModel.futureRegionStartX)
            #expect(bar.trackView.markPositions.allSatisfy { $0.x <= track.minX + CGFloat(now) })

            // A place without a mark.
            let marks = bar.trackView.markPositions.map(\.x)
            let free = try #require(stride(from: track.minX + CGFloat(now) - 12, to: track.minX, by: -3).first { x in
                marks.allSatisfy { abs($0 - x) > 12 }
            })
            let y = track.midY / bar.trackView.bounds.height
            try await user.hover(over: .view(bar.trackView).part(free / bar.trackView.bounds.width, y))
            let text = try #require(bar.trackView.toolTip)
            #expect(text.contains(" ET, ") && text.contains("Day P&L ") && text.contains("Highest of the day ") && text.contains(", lowest "), "\(text)")

            try await user.hover(over: .view(bar.trackView).part((track.maxX - 8) / bar.trackView.bounds.width, y))
            #expect(bar.trackView.toolTip?.contains("P&L") == false, "nothing about the time after now")

            user.window.setFrame(CGRect(x: 40, y: 40, width: 1000, height: 650), display: false)
            await user.settle()
            #expect(bar.bounds.width >= 800 || bar.pnlNameLabel.isHidden)
        }
    }

    @Test("While the candles of today are missing, no chart draws the price of now into the last one, and Trade says that it waits")
    func priceWithoutACandle() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let chart = try #require(user.sight.views(of: ChartCanvasView.self).first as? ChartCanvasView)
            #expect(await user.waits { !chart.model.bars.isEmpty })
            #expect(chart.model.cornerNote?.contains("Waiting") != true)
            // Those of the evening before are all there is.
            let store = user.store
            let today = store.marketSchedule.tradeDate(at: user.clock.now)
            for key in store.market.barLeasesByKey.keys where key.contract.symbol == store.navigation.activeSymbol && key.interval.isIntraday {
                let bars = (store.market.bars(key).value ?? []).filter { store.marketSchedule.tradeDate(at: $0.timestamp) < today }
                guard !bars.isEmpty else { continue }
                store.market.seriesStore.storeInitialBars(bars, for: key, asOf: user.clock.now)
            }
            let shown = try #require(store.market.barLeasesByKey.keys.first {
                $0.contract.symbol == store.navigation.activeSymbol && $0.interval == chart.model.interval
            })
            let close = try #require(store.market.bars(shown).value?.last?.close)
            user.marketMoves = false
            store.market.notifyChanged()
            #expect(await user.waits { chart.model.cornerNote?.hasPrefix("Waiting for IB history") == true })
            #expect(chart.model.bars.last?.close == close)
            #expect(chart.model.lastPrice != close, "the price of now has its line")
            #expect(!user.sees(.named("Latest", in: ChartReadoutView.self)))
        }
    }

    @Test("In a replay of a past day the head of the book does not say that it is of then")
    func bookInAReplay() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            #expect(user.store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
            await user.settle()
            let book = try #require(user.sight.views(of: OrderBookPaneView.self).first)
            DrawnTextRecorder.start()
            _ = try OffscreenRenderer.renderBitmap(view: book, size: book.frame.size, appearance: .aqua, scale: 1)
            let drawn = DrawnTextRecorder.stop().map(\.text)
            #expect(!drawn.contains { $0.hasPrefix("As of") })
            #expect(drawn.contains(user.store.localizer.string("detail.bookNotRecordedReplay")))
        }
    }

    private final class TileSpace: KeelFlippedView {
        var message = ""
        override func draw(_ dirtyRect: NSRect) { EmptyTileMessage.draw(message, in: bounds, theme: .default) }
    }

    @Test("What a tile of a gallery says in the place of its curve is never cut off", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func messageOfATile(language: SupportedLanguage) throws {
        let localizer = Localizer(language: language)
        for key in ["phrase.waitingHistory", "market.historySilent"] {
            let space = TileSpace(frame: CGRect(x: 0, y: 0, width: 202, height: 60))
            space.message = localizer.string(key)
            DrawnTextRecorder.start()
            _ = try OffscreenRenderer.renderBitmap(view: space, size: space.frame.size, appearance: .aqua, scale: 1)
            let drawn = try #require(DrawnTextRecorder.stop().first)
            #expect(drawn.isWrapped && drawn.neededSize.height <= drawn.availableSize.height, "\(drawn.text)")
        }
    }

    @Test("Extended Hours looks different on and off, in light and in dark, and grey in a window that is not active")
    func extendedHoursShowsItsState() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            var theme = KeelTheme.default
            func pixels(_ isOn: Bool) throws -> Data {
                let button = CompactToolbarToggleButton(title: "Extended Hours", theme: theme)
                button.appearance = NSAppearance(named: appearance)
                button.isOn = isOn
                button.frame = CGRect(origin: .zero, size: button.intrinsicContentSize)
                let bitmap = try #require(button.bitmapImageRepForCachingDisplay(in: button.bounds))
                button.cacheDisplay(in: button.bounds, to: bitmap)
                return try #require(bitmap.tiffRepresentation)
            }
            let active = try pixels(true)
            #expect(try pixels(false) != active)
            theme.isWindowInactive = true
            #expect(try pixels(true) != active)
            #expect(try pixels(true) != pixels(false))
        }
    }

    @Test("The time in the head of a small tile is whole or absent, at every width and in both languages",
          arguments: [SupportedLanguage.english, .simplifiedChinese])
    func timeInASmallHead(language: SupportedLanguage) async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            let grid = user.controller.chartsPageViewController.gridView
            #expect(await user.waits { grid.tileViews.first?.content.tile.bars.isEmpty == false })
            var content = try #require(grid.tileViews.first).content
            let font = KeelTypography.systemFont(ofSize: 12, tabularDigits: true)
            var shown = 0
            for width in stride(from: 160.0, through: 400.0, by: 8) {
                content.tile = content.tile.inCell(width: width, height: 200)
                let tile = ChartTileView(content: content, localizer: Localizer(language: language), theme: .default)
                tile.frame = CGRect(x: 0, y: 0, width: width + 4, height: 204)
                tile.layoutSubtreeIfNeeded()
                guard let time = tile.compactHeadTime else { continue }
                shown += 1
                let close = try #require(tile.readout).close
                let needed = KeelTypography.measureSingleLine(time, font: font).width + KeelTypography.measureSingleLine(close, font: font).width
                #expect(tile.intervalButton.frame.maxX + needed + 6 < CGFloat(width) - 20, "at \(width)")
            }
            #expect(shown > 0 && shown < 31)
        }
    }
}

private extension ChartsGridTileViewModel {
    /// The same tile in a cell of another size.
    func inCell(width: Double, height: Double) -> ChartsGridTileViewModel {
        ChartsGridTileViewModel(
            hostId: hostId, tileIndex: tileIndex, symbol: symbol, name: name, isReadOnlyIndex: isReadOnlyIndex, isDelayed: isDelayed,
            isFrozen: isFrozen, frozenStatusText: frozenStatusText, frozenTooltip: frozenTooltip,
            cell: CellRect(index: 0, x: 0, y: 0, width: width, height: height, row: 0, col: 0),
            renderMode: .detailedCandles, isSelected: isSelected, isLensFocused: false, isLensPinned: false, interval: interval,
            isIntervalFixedBySync: isIntervalFixedBySync, intervalTooltip: intervalTooltip, lastText: lastText,
            changePercentText: changePercentText, tone: tone, colorRole: colorRole, canRemoveFromSet: canRemoveFromSet,
            removeTooltip: removeTooltip, bars: bars, frame: frame, readout: readout ?? ChartGeometry.readout(bars: bars, at: bars.count - 1),
            countdownOrStatusText: countdownOrStatusText, horizontalLevels: [], syncedCrosshair: nil, messageText: nil, closeBefore: closeBefore
        )
    }
}
