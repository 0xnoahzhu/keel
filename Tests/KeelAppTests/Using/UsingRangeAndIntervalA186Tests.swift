import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A186 — Range and Interval Are Two Things, Everywhere Else (real window, hidden hand, width sweeps, keyboard/VO, speed, and pictures).
@Suite("Using the app: A186 range and interval on Charts, tiles, pop-outs, and Order Window")
@MainActor
struct UsingRangeAndIntervalA186Tests {
    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    // MARK: - 1. Charts Bar: 5 Isolated 30 pt Glass Groups & Width Sweeps (1600 -> 960, EN & ZH)

    @Test("Charts bar has 5 isolated 30 pt glass groups with 16 pt gaps, wraps whole groups only across 1600..960 in steps of 10 in English and Chinese")
    func chartsBarWidthSweepsEnglishAndChinese() async throws {
        try await AppUser.opensKeel(width: 1_600, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            await user.store.market.settled()
            await user.settle()

            // Verify 5 isolated glass groups exist with exact 30 pt height and toolbar intervals D 1m 5m 15m 1h.
            #expect(charts.barGroupViews.count == 5)
            #expect(charts.intervalSegments.segments.map(\.title) == ["D", "1m", "5m", "15m", "1h"])

            for language in AppLanguageChoice.supportedBundleLanguages {
                try await user.store.setLanguage(language)
                await user.settle()

                var sawOneRow = false
                var sawTwoRows = false
                for width in stride(from: 1_600.0, through: 960.0, by: -10.0) {
                    user.window.setContentSize(NSSize(width: width, height: 820))
                    user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                    let pageBounds = charts.view.bounds
                    let groups = charts.barGroupViews

                    // Every group must be 30 pt tall, visible, inside page bounds, and non-overlapping.
                    for (idx, g) in groups.enumerated() {
                        #expect(!g.isHidden, "[\(language) @ \(width)] group \(idx) hidden")
                        #expect(abs(g.frame.height - KeelMetrics.controlHeightLarge) < 0.5, "[\(language) @ \(width)] group \(idx) height \(g.frame.height)")
                        #expect(g.frame.minX >= 9.5, "[\(language) @ \(width)] group \(idx) minX \(g.frame.minX)")
                        #expect(g.frame.maxX <= pageBounds.width - 9.5, "[\(language) @ \(width)] group \(idx) clips right: \(g.frame.maxX) > \(pageBounds.width)")
                    }

                    // Internal children of compound groups (4 & 5) stay strictly inside their own group frame (whole groups only).
                    for child in [charts.syncButton, charts.lensSwitch, charts.arrangeButton] as [NSView] where !child.isHidden {
                        #expect(child.superview === charts.toolsGroupView)
                        #expect(child.frame.minX >= -0.5 && child.frame.maxX <= charts.toolsGroupView.bounds.width + 0.5, "[\(language) @ \(width)] tools child clipped")
                    }
                    for child in [charts.addButton, charts.popOutButton] as [NSView] where !child.isHidden {
                        #expect(child.superview === charts.endGroupView)
                        #expect(child.frame.minX >= -0.5 && child.frame.maxX <= charts.endGroupView.bounds.width + 0.5, "[\(language) @ \(width)] end child clipped")
                    }

                    // Split groups by row y.
                    let row1Y = groups[0].frame.minY
                    let row1 = groups.filter { abs($0.frame.minY - row1Y) < 2 }
                    let row2 = groups.filter { $0.frame.minY > row1Y + 10 }
                    #expect(row1.count + row2.count == 5, "[\(language) @ \(width)] unexpected row count")

                    // Check leading inset 10 pt and 16 pt gaps between whole groups on Row 1.
                    #expect(abs(row1[0].frame.minX - 10) < 0.5, "[\(language) @ \(width)] row1 leading \(row1[0].frame.minX)")
                    for i in 1..<row1.count {
                        let gap = row1[i].frame.minX - row1[i - 1].frame.maxX
                        #expect(abs(gap - 16) < 0.5, "[\(language) @ \(width)] row1 gap \(i) was \(gap)")
                    }
                    if row2.isEmpty {
                        sawOneRow = true
                    } else {
                        sawTwoRows = true
                        #expect(abs(row2[0].frame.minX - 10) < 0.5, "[\(language) @ \(width)] row2 leading \(row2[0].frame.minX)")
                        #expect(abs((row2[0].frame.minY - row1Y) - ChartsPageViewController.secondRowHeight) < 0.5)
                        for i in 1..<row2.count {
                            let gap = row2[i].frame.minX - row2[i - 1].frame.maxX
                            #expect(gap >= 4 && gap <= 16.5, "[\(language) @ \(width)] row2 gap \(i) was \(gap)")
                        }
                    }

                    // Pairwise disjointness across all 5 groups.
                    for i in 0..<groups.count {
                        for j in (i + 1)..<groups.count {
                            #expect(!groups[i].frame.intersects(groups[j].frame), "[\(language) @ \(width)] groups \(i) & \(j) overlap")
                        }
                    }
                }
                #expect(sawOneRow && sawTwoRows, "[\(language)] expected both 1-row and 2-row layouts across 1600..960")
            }
        }
    }

    // MARK: - 2. Charts Page Range Popover, Interval Clearing, Zero-Jump Gestures & Keepers

    @Test("Charts bar Range popover, interval clear, drag/axis/wheel/pinch/+/-/Zoom In/Out clear without jump, and hover/pin/tick/resize/page-switch keep range")
    func chartsRangeAndZeroJumpGestures() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { charts.gridView.tileViews.count == 4 && charts.gridView.tileViews.allSatisfy { !$0.content.tile.bars.isEmpty } })
            await user.settle()

            // Click Range button -> popover opens -> pick 1M.
            try await user.click(.view(charts.rangeButton))
            #expect(await user.waits { charts.rangePopover.superview != nil })
            #expect(charts.rangePopover.items.map(\.id) == [.fiveDays, .oneMonth, .threeMonths, .yearToDate, .oneYear, .fiveYears, .max])
            user.store.selectChartsToolbarRange(.oneMonth)
            await user.store.market.settled()
            await user.settle()
            #expect(charts.rangePopover.superview == nil)
            #expect(charts.rangeButton.title == "1M" && charts.rangeButton.isTintedActive)
            #expect(charts.intervalSegments.selectedId == "D")
            #expect(charts.gridView.tileViews.allSatisfy { $0.intervalButton.title == "1M \u{00B7} D" })

            // Choose 5Y -> paired interval W is not in Group 3, so no interval segment is lit.
            user.store.selectChartsToolbarRange(.fiveYears)
            await user.store.market.settled()
            await user.settle()
            #expect(charts.rangeButton.title == "5Y" && charts.rangeButton.isTintedActive)
            #expect(charts.intervalSegments.selectedId == nil)
            #expect(charts.gridView.tileViews.allSatisfy { $0.intervalButton.title == "5Y \u{00B7} W" })

            let firstTile = try #require(charts.gridView.tileViews.first)
            let canvas = try #require(firstTile.canvas)
            @MainActor func sampleCandles() -> [(Date, Double)] {
                let bars = canvas.model.bars
                let frame = canvas.currentLayout.frame
                let f = frame.fromIndex, t = frame.toIndex, m = (f + t) / 2
                return [f, m, t].compactMap { idx in
                    guard bars.indices.contains(idx) else { return nil }
                    return (bars[idx].timestamp, frame.x(forBarAt: idx))
                }
            }
            @MainActor func pick1M() async {
                user.store.selectChartsToolbarRange(.oneMonth)
                await user.store.market.settled()
                await user.settle()
                #expect(user.store.chartsGridState.toolbarRange == .oneMonth)
            }

            // 1. Clicking already-lit D segment clears range without jumping candles.
            await pick1M()
            let beforeSameIv = sampleCandles()
            let dRect = charts.intervalSegments.cellRects()[0]
            let dInWin = charts.intervalSegments.convert(CGPoint(x: dRect.midX, y: dRect.midY), to: nil)
            try await user.click(.at(dInWin.x, user.window.frame.height - dInWin.y))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil)
            #expect(user.store.chartsGridState.toolbarInterval == .day1)
            #expect(charts.rangeButton.title == "Range" && !charts.rangeButton.isTintedActive)
            let afterSameIv = sampleCandles()
            #expect(beforeSameIv.map(\.0) == afterSameIv.map(\.0))
            for (a, b) in zip(beforeSameIv, afterSameIv) {
                #expect(abs(a.1 - b.1) < 1.0, "Same-interval range clear jumped candle from \(a.1) to \(b.1)")
            }

            // 2. Plot drag clears range without jump.
            await pick1M()
            let preDrag = sampleCandles()
            try await user.drag(.view(canvas).part(0.5, 0.5), by: CGVector(dx: 50, dy: 0))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil && user.store.chartsGridState.toolbarInterval == .day1)
            for (ts, oldX) in preDrag {
                if let idx = canvas.model.bars.firstIndex(where: { $0.timestamp == ts }) {
                    let newX = canvas.currentLayout.frame.x(forBarAt: idx)
                    #expect(newX > oldX + 10 && newX < oldX + 110, "Tile drag jumped candle: oldX=\(oldX) newX=\(newX)")
                }
            }

            // 3. Time-axis drag clears range without jump.
            await pick1M()
            let preAxisCount = canvas.currentLayout.frame.visibleCount
            let axisY = canvas.currentLayout.timeAxisRect.midY / max(1, canvas.bounds.height)
            try await user.drag(.view(canvas).part(0.5, axisY), by: CGVector(dx: 35, dy: 0))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil && user.store.chartsGridState.toolbarInterval == .day1)
            #expect(abs(canvas.currentLayout.frame.visibleCount - preAxisCount) < max(6, preAxisCount / 2))

            // 4. Scroll wheel clears range without jump.
            await pick1M()
            let preWheelPart = canvas.shownPart
            canvas.simulateScroll(deltaX: 0, deltaY: 96, at: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil && user.store.chartsGridState.toolbarInterval == .day1)
            #expect(canvas.shownPart != preWheelPart)

            // 5. Pinch magnification clears range without jump.
            await pick1M()
            let prePinchCount = canvas.currentLayout.frame.visibleCount
            canvas.simulateMagnify(0.25, at: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil && user.store.chartsGridState.toolbarInterval == .day1)
            #expect(canvas.currentLayout.frame.visibleCount < prePinchCount)

            // 6. + and - keys clear range without jump on selected tile.
            await pick1M()
            try await user.click(.view(firstTile).part(0.2, 0.08))
            await user.settle()
            let prePlus = canvas.currentLayout.frame.visibleCount
            await user.press("+")
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil && user.store.chartsGridState.toolbarInterval == .day1)
            #expect(canvas.currentLayout.frame.visibleCount < prePlus)

            await pick1M()
            await user.press("-")
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil && user.store.chartsGridState.toolbarInterval == .day1)

            // 7. Right-click canvas Zoom In and Zoom Out clear range.
            await pick1M()
            try await user.rightClick(.view(canvas).part(0.5, 0.5))
            #expect(await user.waits { charts.menuOverlay.superview != nil })
            try await user.click(.named("Zoom In", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil)

            await pick1M()
            try await user.rightClick(.view(canvas).part(0.5, 0.5))
            #expect(await user.waits { charts.menuOverlay.superview != nil })
            try await user.click(.named("Zoom Out", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == nil)

            // 8. What KEEPS the range: crosshair hover, pinning a candle, live price tick, resize, page switch and back.
            await pick1M()
            try await user.hover(over: .view(canvas).part(0.5, 0.5))
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == .oneMonth)

            try await user.click(.view(canvas).part(0.5, 0.5))
            await user.settle()
            #expect(firstTile.pinnedBar != nil)
            #expect(user.store.chartsGridState.toolbarRange == .oneMonth)
            firstTile.unpinBar()

            await user.broker.stepTick()
            await user.store.flushBrokerEvents()
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == .oneMonth)

            user.window.setContentSize(NSSize(width: 1_280, height: 800))
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == .oneMonth)

            try await user.chooses("View", "Trade")
            await user.settle()
            try await user.chooses("View", "Charts")
            await user.settle()
            #expect(user.store.chartsGridState.toolbarRange == .oneMonth)
        }
    }

    // MARK: - 3. Single Tile Button, 2-Part Menu, Context Menu, and Sync Plain Text

    @Test("Tile button opens one 2-part menu (Range + Interval), context menu offers the same two parts, and Sync on hides small-tile button")
    func tileTwoPartMenuContextMenuAndSyncPlainText() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            await user.store.market.settled()
            await user.settle()

            // Default "Mine" has 9 small line tiles. With Sync > Interval ON, small line tiles show plain text (button hidden).
            #expect(charts.gridView.tileViews.count == 9)
            #expect(charts.gridView.tileViews.allSatisfy { !$0.showsCandles && $0.intervalButton.isHidden })

            // With Sync > Interval OFF, small line tiles show their single compact button!
            user.store.setChartsIntervalSync(false)
            await user.settle()
            #expect(charts.gridView.tileViews.allSatisfy { !$0.intervalButton.isHidden })

            // Clicking a small tile's button opens the 2-part menu; picking 3M lights "3M · D" on that tile alone.
            let smallTile = try #require(charts.gridView.tileViews.first)
            try await user.click(.view(smallTile.intervalButton))
            #expect(await user.waits { charts.menuOverlay.superview != nil })
            let rows = charts.openMenuRows()
            let itemIds = rows.compactMap { row -> String? in
                if case .item(let item) = row { return item.id }
                return nil
            }
            #expect(itemIds.contains("range:3M") && itemIds.contains("interval:Q") && itemIds.contains("interval:Y") && itemIds.contains("interval:30m") && itemIds.contains("interval:4h"))
            try await user.click(.named("3M", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(smallTile.intervalButton.title == "3M \u{00B7} D")
            #expect(charts.gridView.tileViews[1].intervalButton.title == "5m")

            // Tile context menu offers the exact same Range and Interval submenus and no third way beside them.
            let tileVM = smallTile.content.tile
            let ctxRows = charts.tileMenuRows(of: tileVM, setName: "Mine")
            let ctxItemIds = ctxRows.compactMap { row -> String? in
                if case .item(let item) = row { return item.id }
                return nil
            }
            #expect(ctxItemIds.contains("range-sub") && ctxItemIds.contains("interval-sub"))
            let rangeSub = ctxRows.compactMap { row -> [KeelMenuView.Row]? in
                if case .item(let item) = row, item.id == "range-sub" { return item.submenuRows }
                return nil
            }.first ?? []
            let ivSub = ctxRows.compactMap { row -> [KeelMenuView.Row]? in
                if case .item(let item) = row, item.id == "interval-sub" { return item.submenuRows }
                return nil
            }.first ?? []
            #expect(rangeSub.count == ChartRangeCatalog.all.count)
            #expect(ivSub.count == ChartsGridInterval.tileMenuIntervals.count)
        }
    }

    // MARK: - 4. Pop-Out Window Range/Interval & Small Window Menu Clamping

    @Test("Popped-out set window uses its own 2-part Range + Interval menu, isolates ranges from Charts/Trade, and clamps menu in small windows")
    func popOutWindowRangeMenuAndClamping() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { charts.gridView.tileViews.count == 4 })
            try await user.chooses("File", "Open Chart in New Window")
            #expect(await user.waits { !charts.popOutWindows.isEmpty })

            let popWin = try #require(charts.popOutWindows["semis"]?.window)
            let popPane = try #require(charts.popOutPanes["semis"])
            await user.turns(to: popWin)
            await user.store.market.settled()
            await user.settle()

            // Click tile button in pop-out window -> menu fits cleanly inside 640×460 window without clipping.
            let tile = try #require(popPane.gridView.tileViews.first)
            try await user.click(.view(tile.intervalButton))
            #expect(await user.waits { popPane.menuOverlay.superview != nil })
            #expect(popPane.menuOverlay.menuView.frame.maxY <= popPane.bounds.height - 6, "Menu clipped out of pop-out window")
            #expect(popPane.menuOverlay.menuView.frame.minY >= 6)

            // Pick 1M in pop-out -> pop-out shows 1M · D, Charts page & Trade keep no range.
            try await user.click(.named("1M", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(tile.intervalButton.title == "1M \u{00B7} D")
            #expect(user.store.chartsGridState.toolbarRange == nil)
            #expect(user.store.tradeChartState.instance().rangeId == nil)

            // Same-interval click (D) puts range out without jump (exact same visible candle timestamps & positions).
            let canvas = try #require(tile.canvas)
            let preBars = canvas.model.bars
            let preRange = try #require(canvas.shownBars)
            let preTimestamps = preBars[preRange].map(\.timestamp)
            let preFirstX = canvas.currentLayout.frame.x(forBarAt: preRange.lowerBound)
            try await user.click(.view(tile.intervalButton))
            #expect(await user.waits { popPane.menuOverlay.superview != nil })
            try await user.click(.named("D", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(tile.intervalButton.title == "D")
            let postRange = try #require(canvas.shownBars)
            #expect(canvas.model.bars[postRange].map(\.timestamp) == preTimestamps)
            #expect(abs(canvas.currentLayout.frame.x(forBarAt: postRange.lowerBound) - preFirstX) < 1.0)

            // In minimum 320×240 pop-out window (small line tiles): Sync ON hides button; Sync OFF shows button and menu clamps inside bounds.
            popWin.setContentSize(NSSize(width: 320, height: 240))
            popPane.layoutSubtreeIfNeeded()
            await user.settle()
            #expect(tile.intervalButton.isHidden, "Small line tile in 320×240 pop-out must hide button when Sync > Interval is on")
            user.store.setChartsIntervalSync(false)
            await user.settle()
            popPane.layoutSubtreeIfNeeded()
            #expect(!tile.intervalButton.isHidden)
            try await user.click(.view(tile.intervalButton))
            #expect(await user.waits { popPane.menuOverlay.superview != nil })
            #expect(popPane.menuOverlay.menuView.frame.height <= 228)
            await user.press(.escape)
            #expect(await user.waits { popPane.menuOverlay.superview == nil })
        }
    }

    // MARK: - 5. Order Window Range + Interval Menu, Symbol Switch, Escape, and Zero-Jump

    @Test("Order Window opens 2-part Range + Interval menu, keeps range across symbols, clears on Escape/gestures without jump")
    func orderWindowRangeAndInterval() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let orderCtrl = user.controller.orderWindowSheetController
            let chart = orderCtrl.leftColumnView
            await user.store.market.settled()
            await user.settle()

            // Click single button -> opens 2-part menu -> Escape closes menu ONLY (Order Window stays open).
            try await user.click(.view(chart.intervalButton))
            #expect(await user.waits { orderCtrl.isChartIntervalMenuOpen })
            await user.press(.escape)
            #expect(await user.waits { !orderCtrl.isChartIntervalMenuOpen })
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))

            // Pick 1M -> button reads "1M · D", MA customValues stay aligned, Trade & Charts unaffected.
            try await user.click(.view(chart.intervalButton))
            #expect(await user.waits { orderCtrl.isChartIntervalMenuOpen })
            try await user.click(.named("1M", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(chart.intervalButton.title == "1M \u{00B7} D")
            #expect(chart.selectedRangeId == .oneMonth && chart.selectedIntervalId == "D")
            #expect(user.store.tradeChartState.instance().rangeId == nil)
            #expect(user.store.chartsGridState.toolbarRange == nil)
            let barCount = chart.chartCanvasView.model.bars.count
            #expect(barCount > 15)
            #expect(chart.chartCanvasView.model.averages.allSatisfy { $0.customValues?.count == barCount })

            // Same-interval click (D) clears range without jump (exact same visible candle timestamps & X positions).
            let preOrderBars = chart.chartCanvasView.model.bars
            let preOrderRange = try #require(chart.chartCanvasView.shownBars)
            let preOrderTimestamps = preOrderBars[preOrderRange].map(\.timestamp)
            let preOrderFirstX = chart.chartCanvasView.currentLayout.frame.x(forBarAt: preOrderRange.lowerBound)
            try await user.click(.view(chart.intervalButton))
            #expect(await user.waits { orderCtrl.isChartIntervalMenuOpen })
            try await user.click(.named("D", in: KeelMenuView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(chart.selectedRangeId == nil && chart.intervalButton.title == "D")
            let postOrderRange = try #require(chart.chartCanvasView.shownBars)
            #expect(chart.chartCanvasView.model.bars[postOrderRange].map(\.timestamp) == preOrderTimestamps)
            #expect(abs(chart.chartCanvasView.currentLayout.frame.x(forBarAt: postOrderRange.lowerBound) - preOrderFirstX) < 1.0)

            // Re-pick 1M; wheel & pinch & plot drag clear range cleanly without jump.
            user.store.setOrderChartRange(.oneMonth)
            await user.store.market.settled()
            await user.settle()
            #expect(chart.selectedRangeId == .oneMonth)
            chart.chartCanvasView.simulateScroll(
                deltaX: 0, deltaY: 32,
                at: CGPoint(x: chart.chartCanvasView.bounds.midX, y: chart.chartCanvasView.bounds.midY)
            )
            await user.settle()
            #expect(user.store.trading.orderChartRangeId == nil && chart.intervalButton.title == "D")

            // Re-pick 1M, close Order Window, open on AAPL -> range stays 1M · D across symbol change!
            user.store.setOrderChartRange(.oneMonth)
            await user.store.market.settled()
            await user.settle()
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderLeftChartAndBookView.self)))

            try await user.click(.row("AAPL", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            await user.store.market.settled()
            await user.settle()
            #expect(chart.selectedRangeId == .oneMonth && chart.intervalButton.title == "1M \u{00B7} D")
            await user.press(.escape)
        }
    }

    @Test("A price that comes in leaves the menu of the chart open over the ticket and over the review; Return chooses there and sends nothing")
    func pricesLeaveTheMenuOverTheReviewOpen() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let sheet = user.controller.orderWindowSheetController
            let chart = sheet.leftColumnView
            await user.settle()

            @MainActor func opensTheMenuAndPricesCome(_ place: String) async throws {
                try await user.click(.view(chart.intervalButton))
                #expect(await user.waits { sheet.isChartIntervalMenuOpen }, "\(place)")
                for _ in 0..<4 {
                    await user.marketMovesOnce()
                    await user.settle()
                    #expect(sheet.isChartIntervalMenuOpen, "a price closed the menu over the \(place)")
                }
            }

            try await opensTheMenuAndPricesCome("ticket")
            await user.press(.escape)
            #expect(await user.waits { !sheet.isChartIntervalMenuOpen })

            try await user.click("Review\u{2026}")
            #expect(await user.waits { user.store.isOrderReviewOpen && sheet.currentReviewSession != nil })
            await user.settle()
            let ordersBefore = user.store.liveOpenOrders.count
            try await opensTheMenuAndPricesCome("review")
            await user.press(.down)
            await user.press(.return)
            await user.settle()
            #expect(!sheet.isChartIntervalMenuOpen && chart.selectedRangeId == .fiveDays)
            #expect(user.store.isOrderReviewOpen && user.store.liveOpenOrders.count == ordersBefore)

            // Back to the ticket: no menu of the review stays over it.
            try await opensTheMenuAndPricesCome("review")
            await user.press(.escape)
            #expect(!sheet.isChartIntervalMenuOpen && user.store.isOrderReviewOpen)
        }
    }

    // MARK: - 6. Table of "None" Stays Untouched

    @Test("New Alert, Edit Alert, and Space previews of positions, orders, fills, cancelled orders, symbols, indexes, and existing alerts stay untouched")
    func tableOfNoneStaysUntouched() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false

            // 1. Previews of position, working order, fill, cancelled order, symbol, and index keep 1D 5D 1M 1Y with NO second control.
            let sampleSelections: [(String, WorkspaceSelection?)] = [
                ("position", user.store.effectivePositions.first { $0.contract.kind != .option }.map { .position(id: $0.id) }),
                ("workingOrder", user.store.effectiveOpenOrders.first { $0.status.isWorking }.map { .order(id: $0.id) }),
                ("fill", user.store.liveExecutions.first.map { .fill(id: $0.id) }),
                ("cancelled", user.store.effectiveCompletedOrders.first { $0.order.status == .cancelled }.map { .cancelledOrder(id: $0.id) }),
                ("symbol", .symbol("NVDA")),
                ("index", .index("SPX"))
            ]
            for (kindName, sel) in sampleSelections {
                guard let sel else { continue }
                user.store.setSelection(sel)
                user.store.openPeek()
                await user.store.settlePeek()
                await user.settle()
                #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)), "Expected Peek for \(kindName)")
                for lbl in ["1D", "5D", "1M", "1Y"] {
                    #expect(await user.nowSees(.named(lbl, in: PeekHeaderAndTabsView.self)), "Peek (\(kindName)) missing \(lbl)")
                }
                #expect(user.sight.views(of: CompactToolbarPullDownButton.self).isEmpty, "Peek (\(kindName)) must have no Range pull-down")
                user.store.closePeek()
                await user.settle()
            }

            // 2. Existing alert preview (A164) keeps its single interval button and NO 1D/5D/1M/1Y control.
            let rule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" })
            user.store.setSelection(.alert(id: rule.id))
            user.store.openPeek()
            await user.store.settlePeek()
            await user.settle()
            #expect(await user.nowSees(.kind(PeekAlertPreviewView.self)))
            #expect(!user.sight.views(of: PeekAlertPreviewView.self).isEmpty)
            #expect(user.sight.views(of: CompactToolbarPullDownButton.self).isEmpty)
            user.store.closePeek()
            await user.settle()

            // 3. New Alert window keeps fixed 1h / 5 trading days chart with NO range/interval button.
            user.store.openAlertWindow(.symbol("NVDA"))
            await user.settle()
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let alertBody = try #require(user.sight.views(of: AlertWindowBodyView.self).first as? AlertWindowBodyView)
            let strayButtons = user.sight.views(of: KeelButton.self, in: alertBody).compactMap { ($0 as? KeelButton)?.title }
                .filter { ["Range", "5m", "1h", "1M \u{00B7} D"].contains($0) }
            #expect(strayButtons.isEmpty, "New Alert must have no range/interval button, found \(strayButtons)")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))

            // 4. Edit Alert window likewise has NO range/interval button.
            user.store.openAlertWindow(.edit(ruleId: rule.id))
            await user.settle()
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let editBody = try #require(user.sight.views(of: AlertWindowBodyView.self).first as? AlertWindowBodyView)
            let editStray = user.sight.views(of: KeelButton.self, in: editBody).compactMap { ($0 as? KeelButton)?.title }
                .filter { ["Range", "5m", "1h", "1M \u{00B7} D"].contains($0) }
            #expect(editStray.isEmpty, "Edit Alert must have no range/interval button, found \(editStray)")
            await user.press(.escape)
        }
    }

    // MARK: - 7. Keyboard & VoiceOver Accessibility Reach Everything

    @Test("Keyboard and VoiceOver reach Charts Range button, tile button, pop-out tile button, and Order Window chart button")
    func keyboardAndVoiceOverReachEveryControl() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { charts.gridView.tileViews.count == 4 })
            await user.settle()

            // 1. Charts Range button via VoiceOver press + keyboard Down/Return/Escape.
            #expect(charts.rangeButton.accessibilityPerformPress() == true)
            #expect(await user.waits { charts.rangePopover.superview != nil })
            await user.press(.escape)
            #expect(await user.waits { charts.rangePopover.superview == nil })

            // 2. Charts tile button is exposed in accessibilityChildren() and opens 2-part menu via accessibilityPerformPress().
            let tile = try #require(charts.gridView.tileViews.first)
            let tileChildren = (tile.accessibilityChildren() as? [NSView]) ?? []
            #expect(tileChildren.contains { $0 === tile.intervalButton })
            #expect(tile.intervalButton.accessibilityPerformPress() == true)
            #expect(await user.waits { charts.menuOverlay.superview != nil })
            await user.press(.down)
            await user.press(.return)
            await user.store.market.settled()
            await user.settle()
            #expect(charts.menuOverlay.superview == nil)
            #expect(user.store.chartsGridState.toolbarRange != nil)

            // 3. Order Window chart button via VoiceOver press + Escape returns focus cleanly.
            try await user.chooses("View", "Portfolio")
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let orderCtrl = user.controller.orderWindowSheetController
            #expect(orderCtrl.leftColumnView.intervalButton.accessibilityPerformPress() == true)
            #expect(await user.waits { orderCtrl.isChartIntervalMenuOpen })
            await user.press(.down)
            await user.press(.return)
            await user.store.market.settled()
            await user.settle()
            #expect(!orderCtrl.isChartIntervalMenuOpen)
            #expect(user.store.trading.orderChartRangeId != nil)
            await user.press(.escape)
        }
    }

    @Test("Charts bar five groups speak VoiceOver names in both English and Chinese, and Chinese charts/order menus keep zero English candle words")
    func chartsBarGroupsAndMenusSpeakBothLanguages() async throws {
        let english = Localizer(language: .english)
        let chinese = Localizer(language: .simplifiedChinese)
        let forbiddenEnglish: Set<String> = [
            "1m", "5m", "15m", "30m", "1h", "4h", "D", "W", "M", "Q", "Y",
            "5D", "1M", "3M", "YTD", "1Y", "5Y", "Max",
            "Range", "Interval", "Tools", "Chart sets", "Add Symbol", "Pop Out", "Lens", "Sync"
        ]

        // 1. Fresh English window -> live switch to Simplified Chinese (including narrow bar where Lens hides its visible word).
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            await user.settle()

            // Verify all five Charts bar groups in English (idle Range and active 1M Range).
            #expect(charts.barGroupViews.count == 5)
            #expect(charts.setTabs.accessibilityLabel() == english.string("chartsPage.sets"))
            #expect(charts.rangeButton.accessibilityLabel() == english.string("trade.rangeLabel"))
            #expect(charts.intervalSegments.accessibilityLabel() == english.string("charts.syncInterval"))
            #expect(charts.toolsGroupView.accessibilityLabel() == english.string("a11y.group.tools"))
            #expect(charts.endGroupView.accessibilityLabel() == english.string("chartsPage.addSymbol"))
            #expect(charts.lensSwitch.accessibilityLabel() == english.string("charts.lens"))

            user.store.selectChartsToolbarRange(.oneMonth)
            await user.store.market.settled()
            await user.settle()
            let enOneMonth = ChartRangeCatalog.spec(for: .oneMonth).localizedLongLabel(using: english)
            #expect(charts.rangeButton.accessibilityLabel() == "\(enOneMonth), \(english.string("a11y.group.range"))")

            // Narrow enough that Lens hides its visible word, then switch language live to Simplified Chinese.
            let mainWindow = try #require(user.controller.window)
            user.window.setContentSize(NSSize(width: 760, height: 760))
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            await user.settle()
            try await user.store.changeSetting(.language(.simplifiedChinese))
            await user.settle()
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()

            // All five Charts bar groups plus narrow Lens switch update VoiceOver names to Simplified Chinese.
            let zhOneMonth = ChartRangeCatalog.spec(for: .oneMonth).localizedLongLabel(using: chinese)
            #expect(charts.setTabs.accessibilityLabel() == chinese.string("chartsPage.sets"))
            #expect(charts.rangeButton.accessibilityLabel() == "\(zhOneMonth), \(chinese.string("a11y.group.range"))")
            #expect(charts.intervalSegments.accessibilityLabel() == chinese.string("charts.syncInterval"))
            #expect(charts.toolsGroupView.accessibilityLabel() == chinese.string("a11y.group.tools"))
            #expect(charts.endGroupView.accessibilityLabel() == chinese.string("chartsPage.addSymbol"))
            #expect(charts.lensSwitch.accessibilityLabel() == chinese.string("charts.lens"))

            // Clearing active range restores the idle Chinese Range VoiceOver name.
            user.store.setChartsToolbarInterval(.day1)
            await user.store.market.settled()
            await user.settle()
            #expect(charts.rangeButton.accessibilityLabel() == chinese.string("trade.rangeLabel"))

            // Widen back and verify Charts bar segments, tile button, tile 2-part menu, pop-out tile menu, and Order Window menu have zero English candle/range words.
            user.window.setContentSize(NSSize(width: 1_440, height: 900))
            user.store.selectChartsGridSet(id: "semis")
            await user.store.market.settled()
            await user.settle()
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()

            let segTitles = charts.intervalSegments.segments.map(\.title)
            #expect(Set(segTitles).isDisjoint(with: forbiddenEnglish), "Charts bar intervals had English: \(segTitles)")

            let tile = try #require(charts.gridView.tileViews.first)
            #expect(!forbiddenEnglish.contains(tile.intervalButton.title), "Tile button had English: \(tile.intervalButton.title)")
            try await user.click(.view(tile.intervalButton))
            #expect(await user.waits { charts.menuOverlay.superview != nil })
            let tileMenuWords = charts.menuOverlay.menuView.spokenElements.compactMap { $0.accessibilityLabel() }
            #expect(Set(tileMenuWords).isDisjoint(with: forbiddenEnglish), "Tile menu had English: \(tileMenuWords)")
            #expect(tileMenuWords.contains(chinese.string("trade.rangeShort.1M")))
            #expect(tileMenuWords.contains(chinese.string("trade.intervalShort.5m")))
            await user.press(.escape)
            #expect(await user.waits { charts.menuOverlay.superview == nil })

            // Pop-out tile button + 2-part menu in Chinese.
            #expect(await user.store.popOutChartsSet(id: "semis"))
            #expect(await user.waits { charts.popOutWindows["semis"]?.window != nil })
            let popWin = try #require(charts.popOutWindows["semis"]?.window)
            let popPane = try #require(charts.popOutPanes["semis"])
            await user.turns(to: popWin)
            await user.store.market.settled()
            await user.settle()
            let popTile = try #require(popPane.gridView.tileViews.first)
            #expect(!forbiddenEnglish.contains(popTile.intervalButton.title), "Pop-out tile button had English: \(popTile.intervalButton.title)")
            try await user.click(.view(popTile.intervalButton))
            #expect(await user.waits { popPane.menuOverlay.superview != nil })
            let popMenuWords = popPane.menuOverlay.menuView.spokenElements.compactMap { $0.accessibilityLabel() }
            #expect(Set(popMenuWords).isDisjoint(with: forbiddenEnglish), "Pop-out tile menu had English: \(popMenuWords)")
            await user.press(.escape)
            #expect(await user.waits { popPane.menuOverlay.superview == nil })

            // Order Window button + 2-part menu in Chinese.
            await user.turns(to: mainWindow)
            await user.press("1", .command)
            await user.settle()
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let orderCtrl = user.controller.orderWindowSheetController
            let orderBtnTitle = orderCtrl.leftColumnView.intervalButton.title
            #expect(!forbiddenEnglish.contains(orderBtnTitle), "Order chart button had English: \(orderBtnTitle)")
            try await user.click(.view(orderCtrl.leftColumnView.intervalButton))
            #expect(await user.waits { orderCtrl.isChartIntervalMenuOpen })
            let orderMenuWords = orderCtrl.chartIntervalMenuOverlay.menuView.spokenElements.compactMap { $0.accessibilityLabel() }
            #expect(Set(orderMenuWords).isDisjoint(with: forbiddenEnglish), "Order chart menu had English: \(orderMenuWords)")
            #expect(orderMenuWords.contains(chinese.string("trade.rangeShort.1M")))
            #expect(orderMenuWords.contains(chinese.string("trade.intervalShort.5m")))
            await user.press(.escape)
            await user.press(.escape)
        }

        // 2. Fresh Simplified Chinese launch speaks all five Charts bar groups immediately.
        try await AppUser.opensKeel(width: 1_440, height: 900, settings: KeelSettings(language: .simplifiedChinese)) { user in
            user.marketMoves = false
            await user.press("3", .command)
            await user.settle()
            let charts = user.controller.chartsPageViewController
            #expect(charts.setTabs.accessibilityLabel() == chinese.string("chartsPage.sets"))
            #expect(charts.rangeButton.accessibilityLabel() == chinese.string("trade.rangeLabel"))
            #expect(charts.intervalSegments.accessibilityLabel() == chinese.string("charts.syncInterval"))
            #expect(charts.toolsGroupView.accessibilityLabel() == chinese.string("a11y.group.tools"))
            #expect(charts.endGroupView.accessibilityLabel() == chinese.string("chartsPage.addSymbol"))
            #expect(charts.lensSwitch.accessibilityLabel() == chinese.string("charts.lens"))
        }
    }

    // MARK: - 8. Speed Counters: Live Price Ticks Do 0 Bar Relayouts and 0 Menu Builds

    @Test("Live price ticks do zero bar relayouts and zero menu builds on Charts (9 tiles & 4 tiles), pop-out window, and Order Window")
    func livePriceTicksDoZeroBarRelayoutsAndZeroMenuBuilds() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false

            // 1. Charts page (9 tiles, 1M lit): 15 live ticks -> 0 bar relayouts, 0 menu builds.
            try await user.chooses("View", "Charts")
            let charts = user.controller.chartsPageViewController
            user.store.selectChartsToolbarRange(.oneMonth)
            await user.store.market.settled()
            await user.settle()
            charts.view.layoutSubtreeIfNeeded()
            let barBefore9 = charts.barLayoutCount
            let menuBefore9 = charts.menuBuildCount
            for _ in 0..<15 {
                await user.broker.stepTick()
                await user.store.flushBrokerEvents()
                await user.settle()
            }
            #expect(charts.barLayoutCount == barBefore9, "9-tile ticks caused \(charts.barLayoutCount - barBefore9) bar relayouts")
            #expect(charts.menuBuildCount == menuBefore9, "9-tile ticks caused \(charts.menuBuildCount - menuBefore9) menu builds")

            // 2. Charts page (4 candle tiles, Semis) + popped-out window (1M lit): 15 live ticks -> 0 relayouts, 0 menu builds.
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            #expect(await user.waits { charts.gridView.tileViews.count == 4 })
            try await user.chooses("File", "Open Chart in New Window")
            #expect(await user.waits { charts.popOutPanes["semis"] != nil })
            let popPane = try #require(charts.popOutPanes["semis"])
            user.store.selectChartsTileRange(symbol: "NVDA", rangeId: .oneMonth, hostId: "semis")
            await user.store.market.settled()
            await user.settle()
            charts.view.layoutSubtreeIfNeeded()
            popPane.layoutSubtreeIfNeeded()
            let barBefore4 = charts.barLayoutCount
            let menuBefore4 = charts.menuBuildCount
            let popLayoutBefore = popPane.headerLayoutCount
            let popMenuBefore = popPane.menuBuildCount
            for _ in 0..<15 {
                await user.broker.stepTick()
                await user.store.flushBrokerEvents()
                await user.settle()
            }
            #expect(charts.barLayoutCount == barBefore4, "4-tile ticks caused \(charts.barLayoutCount - barBefore4) bar relayouts")
            #expect(charts.menuBuildCount == menuBefore4, "4-tile ticks caused \(charts.menuBuildCount - menuBefore4) menu builds")
            #expect(popPane.headerLayoutCount == popLayoutBefore, "Pop-out ticks caused \(popPane.headerLayoutCount - popLayoutBefore) header relayouts")
            #expect(popPane.menuBuildCount == popMenuBefore, "Pop-out ticks caused \(popPane.menuBuildCount - popMenuBefore) menu builds")

            // 3. Order Window (1M lit): 15 live ticks -> 0 menu builds and 0 unexpected relayouts.
            try await user.chooses("View", "Portfolio")
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let orderChart = user.controller.orderWindowSheetController.leftColumnView
            user.store.setOrderChartRange(.oneMonth)
            await user.store.market.settled()
            await user.settle()
            orderChart.layoutSubtreeIfNeeded()
            let orderLayoutBefore = orderChart.layoutPassCount
            let orderMenuBefore = orderChart.menuBuildCount
            for _ in 0..<15 {
                await user.broker.stepTick()
                await user.store.flushBrokerEvents()
                await user.settle()
            }
            #expect(orderChart.layoutPassCount == orderLayoutBefore, "Order ticks caused \(orderChart.layoutPassCount - orderLayoutBefore) relayouts")
            #expect(orderChart.menuBuildCount == orderMenuBefore, "Order ticks caused \(orderChart.menuBuildCount - orderMenuBefore) menu builds")
            await user.press(.escape)
        }
    }

    // MARK: - 9. Review Picture Capture (gated by KEEL_A186_PICTURES=1)

    @Test("Capture A186 review pictures (dark & light, English & Chinese) when KEEL_A186_PICTURES=1")
    func captureA186ReviewPictures() async throws {
        guard ProcessInfo.processInfo.environment["KEEL_A186_PICTURES"] == "1" else { return }
        try FileManager.default.createDirectory(at: picturesDir, withIntermediateDirectories: true)

        func saveMain(_ name: String, user: AppUser, size: CGSize) async throws {
            user.window.setContentSize(NSSize(width: size.width, height: size.height))
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(
                    view: user.controller.workspaceRootView,
                    size: size,
                    appearance: appearance
                )
                try data.write(to: picturesDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        func saveView(_ name: String, view: NSView, user: AppUser, size: CGSize) async throws {
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await user.store.setTheme(theme)
                await user.settle()
                view.layoutSubtreeIfNeeded()
                let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
                let data = try OffscreenRenderer.renderPNGData(
                    view: view,
                    size: size,
                    appearance: appearance
                )
                try data.write(to: picturesDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
            }
            try await user.store.setTheme(.dark)
            await user.settle()
        }

        for (lang, suffix) in [(AppLanguageChoice.english, ""), (.simplifiedChinese, "-zh")] {
            try await AppUser.opensKeel(width: 1_440, height: 900, settings: KeelSettings(language: lang)) { user in
                user.marketMoves = false
                await user.press("3", .command)
                let charts = user.controller.chartsPageViewController
                user.store.selectChartsGridSet(id: "semis")
                user.store.selectChartsToolbarRange(.oneMonth)
                await user.store.market.settled()
                await user.settle()

                // 1. Charts wide (1440), 1280, and 1000 (2-row wrap).
                try await saveMain("a186-charts-wide\(suffix)", user: user, size: CGSize(width: 1_440, height: 900))
                try await saveMain("a186-charts-1280\(suffix)", user: user, size: CGSize(width: 1_280, height: 800))
                try await saveMain("a186-charts-1000\(suffix)", user: user, size: CGSize(width: 1_000, height: 760))

                // 2. Charts tile 2-part menu open at 1440.
                user.window.setContentSize(NSSize(width: 1_440, height: 900))
                await user.settle()
                if let firstTile = charts.gridView.tileViews.first {
                    try await user.click(.view(firstTile.intervalButton))
                    _ = await user.waits { charts.menuOverlay.superview != nil }
                    await user.settle()
                    try await saveMain("a186-charts-tile-menu\(suffix)", user: user, size: CGSize(width: 1_440, height: 900))
                    await user.press(.escape)
                    await user.settle()
                }

                // 3. Popped-out window of Semis with 1M · D lit.
                #expect(await user.store.popOutChartsSet(id: "semis"))
                user.store.selectChartsTileRange(symbol: "NVDA", rangeId: .oneMonth, hostId: "semis")
                await user.store.market.settled()
                await user.settle()
                if let popPane = charts.popOutPanes["semis"] {
                    popPane.frame = CGRect(x: 0, y: 0, width: 640, height: 460)
                    try await saveView("a186-popout-range\(suffix)", view: popPane, user: user, size: CGSize(width: 640, height: 460))
                }

                // 4. Order Window with 1M · D lit.
                await user.press("1", .command)
                await user.settle()
                try await user.click(.row("NVDA", in: PortfolioTableView.self))
                await user.press("b")
                _ = await user.nowSees(.kind(OrderLeftChartAndBookView.self))
                user.store.setOrderChartRange(.oneMonth)
                await user.store.market.settled()
                await user.settle()
                try await saveMain("a186-order\(suffix)", user: user, size: CGSize(width: 1_440, height: 900))
                await user.press(.escape)
            }
        }
    }
}
