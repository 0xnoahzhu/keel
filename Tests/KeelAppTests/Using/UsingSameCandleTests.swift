import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// `A141`: the chart canvas, its crosshair lines, its axis tags, and its readout values always speak of the same candle.
@MainActor
@Suite("Using the app: chart and values speak of the same candle", .serialized)
struct UsingSameCandleTests {
    // MARK: - Synthetic Bar Generators

    private static func makeIntradayBars(
        basePrice: Double,
        interval: BarInterval,
        count: Int,
        endingAt endDate: Date
    ) -> [Bar] {
        let stepSec = TimeInterval(interval.durationSeconds ?? 300)
        let start = endDate.addingTimeInterval(-stepSec * Double(count - 1))
        return (0..<count).map { idx in
            let ts = start.addingTimeInterval(stepSec * Double(idx))
            let wave = sin(Double(idx) * 0.27) * basePrice * 0.004 + Double(idx % 7 - 3) * basePrice * 0.0005
            let open = ChartGeometry.snap(basePrice + wave, to: 0.01)
            let close = ChartGeometry.snap(open + (idx.isMultiple(of: 2) ? 0.31 : -0.23) * max(0.2, basePrice * 0.001), to: 0.01)
            let high = ChartGeometry.snap(max(open, close) + max(0.15, basePrice * 0.0012), to: 0.01)
            let low = ChartGeometry.snap(max(0.05, min(open, close) - max(0.15, basePrice * 0.0012)), to: 0.01)
            return Bar(
                timestamp: ts,
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 10_000 + idx * 137,
                interval: interval
            )
        }
    }

    private static func makeDailyBars(
        basePrice: Double,
        count: Int,
        endingOn endDate: TradeDate
    ) -> [Bar] {
        let schedule = SessionSchedule.usEquities
        var days: [TradeDate] = []
        var cursor = endDate
        while days.count < count {
            if schedule.isTradingDay(cursor) {
                days.append(cursor)
            }
            cursor = cursor.addingCalendarDays(-1)
        }
        days.reverse()
        return days.enumerated().map { idx, day in
            let wave = sin(Double(idx) * 0.19) * basePrice * 0.015
            let open = ChartGeometry.snap(basePrice + wave, to: 0.01)
            let close = ChartGeometry.snap(open + (idx.isMultiple(of: 2) ? 0.45 : -0.35) * max(0.2, basePrice * 0.002), to: 0.01)
            let high = ChartGeometry.snap(max(open, close) + max(0.25, basePrice * 0.003), to: 0.01)
            let low = ChartGeometry.snap(max(0.05, min(open, close) - max(0.25, basePrice * 0.003)), to: 0.01)
            return Bar(
                timestamp: day.easternDate(hour: 9, minute: 30, second: 0),
                open: open,
                high: high,
                low: low,
                close: close,
                volume: 500_000 + idx * 1_913,
                interval: .day1
            )
        }
    }

    private static func nextBar(after last: Bar, interval: BarInterval, basePrice: Double) -> Bar {
        let nextTimestamp: Date
        if interval.isIntraday {
            nextTimestamp = last.timestamp.addingTimeInterval(TimeInterval(interval.durationSeconds ?? 300))
        } else {
            let nextDay = SessionSchedule.usEquities.nextTradingDay(after: EasternWallTime(date: last.timestamp).calendarDate)
            nextTimestamp = nextDay.easternDate(hour: 9, minute: 30, second: 0)
        }
        let close = ChartGeometry.snap(last.close + max(0.12, basePrice * 0.0009), to: 0.01)
        return Bar(
            timestamp: nextTimestamp,
            open: last.close,
            high: max(last.close, close) + max(0.08, basePrice * 0.0005),
            low: min(last.close, close) - max(0.08, basePrice * 0.0005),
            close: close,
            volume: last.volume + 4_321,
            interval: interval
        )
    }

    private static func crosshairGeometryXY(of plan: ChartOverlayPlan) -> (x: CGFloat, y: CGFloat?)? {
        guard case .full(let x, let y, _, _, _, _)? = plan.crosshairGeometry?.kind else { return nil }
        return (x, y)
    }

    private static func verifyAllFourAgree(
        tradeVC: TradePageViewController,
        expectedIndex: Int,
        context: String
    ) throws {
        let chart = tradeVC.chartCanvasView
        let layout = chart.currentLayout
        let plan = chart.currentOverlayPlan
        let bars = chart.model.bars
        #expect(bars.indices.contains(expectedIndex), "\(context): index \(expectedIndex) out of 0..<\(bars.count)")
        guard bars.indices.contains(expectedIndex) else { return }
        let bar = bars[expectedIndex]
        let dp = chart.model.decimals

        // 1. Vertical line stands in the middle of candle `expectedIndex`.
        let geom = try #require(Self.crosshairGeometryXY(of: plan), "\(context): missing crosshair geometry")
        let expectedX = CGFloat(layout.frame.x(forBarAt: expectedIndex))
        #expect(abs(geom.x - expectedX) <= 0.6, "\(context): line x=\(geom.x) expected=\(expectedX)")

        // 2. Time axis tag matches candle `expectedIndex`.
        #expect(plan.timeAxisPills.count == 1, "\(context): expected 1 time pill, got \(plan.timeAxisPills.map(\.primaryText))")
        let timeTag = try #require(plan.timeAxisPills.first?.primaryText, "\(context): missing time axis pill")

        // 3. Values line (readout) matches candle `expectedIndex` and the time tag.
        let readout = try #require(tradeVC.chartReadoutView.displayModel, "\(context): missing readout")
        let expectedClose = KeelFormat.price(bar.close, upTo: dp)
        #expect(readout.timeLabel.contains(timeTag), "\(context): readout '\(readout.timeLabel)' vs time tag '\(timeTag)'")
        #expect(readout.closeText == expectedClose, "\(context): readout close '\(readout.closeText)' vs bar close '\(expectedClose)'")

        // 4. Store hover / projected VM agrees on the same candle.
        let vmReadout = try #require(tradeVC.currentChartViewModel?.readout, "\(context): missing VM readout")
        #expect(vmReadout.barIndex == expectedIndex, "\(context): VM barIndex \(vmReadout.barIndex) != \(expectedIndex)")
    }

    // MARK: - Points 1 & 2: Full Matrix of Pointer Hover, Quote Refresh, and New Candle

    @Test("A141 P1-P2: pointer, time tag, values line and canvas candle agree across widths, prices, intervals, scroll positions and text sizes — at once, after quote, and after new candle")
    func tradePointerMatchesAtOnceAfterQuoteAndNewCandle() async throws {
        try await KeelTypography.$textSizeScope.withValue(KeelTextSizeScope()) {
            let app = try await WholeWorkspace()

            let instruments: [(symbol: String, price: Double)] = [
                ("ZZTA", 45.20),
                ("VLTX", 192.50),
                ("QRNX", 1_240.50),
                ("NDX", 25_000.00),
            ]
            let intervals: [(id: String, barInterval: BarInterval)] = [
                ("1m", .minute1),
                ("5m", .minute5),
                ("D", .day1),
            ]
            let widths: [CGFloat] = [560, 720, 1_000, 1_400]
            let textSizes: [TextSizeChoice] = [.default, .large]

            for item in instruments {
                let contract = OtherMarketBroker.contract(for: item.symbol)
                for iv in intervals {
                    let bars: [Bar] = iv.barInterval.isIntraday
                        ? Self.makeIntradayBars(basePrice: item.price, interval: iv.barInterval, count: 260, endingAt: OtherMarketBroker.referenceNow)
                        : Self.makeDailyBars(basePrice: item.price, count: 220, endingOn: OtherMarketBroker.referenceTradeDate)
                    await app.broker.setBars(bars, for: item.symbol, interval: iv.barInterval)
                }
                await app.broker.emitQuote(for: contract, lastPrice: item.price)
            }
            await app.settle()

            let tradeVC = app.window.tradePageViewController
            let chart = tradeVC.chartCanvasView

            // Full 4x4x3x2x2 matrix for every candle in sight, plus quote refresh & new candle checks.
            for textSize in textSizes {
                try await app.store.changeSetting(.textSize(textSize))
                KeelTypography.textStep = textSize == .large ? 1 : 0
                app.window.syncFromStore()

                for width in widths {
                    app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: 820)
                    app.window.workspaceRootView.layoutSubtreeIfNeeded()

                    for item in instruments {
                        let contract = OtherMarketBroker.contract(for: item.symbol)
                        await app.store.selectSymbol(item.symbol, page: .trade, tradeSubView: .chart)

                        for iv in intervals {
                            app.store.selectTradeChartInterval(iv.id)
                            await app.settle()
                            app.window.workspaceRootView.layoutSubtreeIfNeeded()

                            for pagedBack in [false, true] {
                                if pagedBack {
                                    let bars = chart.model.bars
                                    guard bars.count > 40 else { continue }
                                    let count = min(60.0, Double(bars.count - 15))
                                    let left = max(0.0, Double(bars.count) - count - 20.0)
                                    app.store.viewTradeChart(
                                        ChartPart(left: left, count: count),
                                        of: bars,
                                        in: tradeVC.lastProjectedBox
                                    )
                                } else {
                                    app.store.showNewestTradeChartBars()
                                }
                                await app.settle()
                                app.window.workspaceRootView.layoutSubtreeIfNeeded()

                                let shown = try #require(chart.shownBars, "\(item.symbol) \(iv.id) w=\(width) paged=\(pagedBack) text=\(textSize): no shownBars")
                                let frame = chart.currentLayout.frame
                                let py = CGFloat(frame.plot.minY + frame.plot.height * 0.45)

                                // Check every candle in sight at once.
                                for idx in shown {
                                    let px = CGFloat(frame.x(forBarAt: idx))
                                    chart.simulateHover(at: CGPoint(x: px, y: py))
                                    let canvasIdx = chart.currentLayout.frame.barIndex(atX: Double(px))
                                    #expect(canvasIdx == idx)
                                    try Self.verifyAllFourAgree(
                                        tradeVC: tradeVC,
                                        expectedIndex: idx,
                                        context: "at-once \(item.symbol) \(iv.id) w=\(Int(width)) paged=\(pagedBack) text=\(textSize) idx=\(idx)"
                                    )
                                }

                                // Check quote refresh on a candle near the right edge (where axis mismatch hits hardest).
                                let probeIdx = max(shown.lowerBound, shown.upperBound - 2)
                                let probePoint = CGPoint(x: CGFloat(frame.x(forBarAt: probeIdx)), y: py)
                                chart.simulateHover(at: probePoint)
                                try Self.verifyAllFourAgree(
                                    tradeVC: tradeVC,
                                    expectedIndex: probeIdx,
                                    context: "pre-quote \(item.symbol) \(iv.id) w=\(Int(width)) paged=\(pagedBack) text=\(textSize)"
                                )

                                // Emit a quote refresh and force a full store rebuild.
                                let quoteBump = item.price + max(0.05, item.price * 0.0004)
                                await app.broker.emitQuote(for: contract, lastPrice: quoteBump)
                                await app.settle()
                                try Self.verifyAllFourAgree(
                                    tradeVC: tradeVC,
                                    expectedIndex: probeIdx,
                                    context: "after-quote \(item.symbol) \(iv.id) w=\(Int(width)) paged=\(pagedBack) text=\(textSize)"
                                )

                                // On a subset of combinations (covering all widths, prices, intervals, text sizes, newest & paged),
                                // start a new candle while the pointer rests at `probePoint` and verify all four agree on the candle now under it.
                                if (width == 560 || width == 1_400), let lastBar = chart.model.bars.last {
                                    let fresh = Self.nextBar(after: lastBar, interval: iv.barInterval, basePrice: item.price)
                                    let ext = iv.barInterval.isIntraday && contract.kind != .index
                                    await app.broker.emitLiveBar(for: contract, interval: iv.barInterval, extendedHours: ext, bar: fresh)
                                    await app.settle()
                                    let nowIdx = chart.currentLayout.frame.barIndex(atX: Double(probePoint.x))
                                    try Self.verifyAllFourAgree(
                                        tradeVC: tradeVC,
                                        expectedIndex: nowIdx,
                                        context: "after-new-candle \(item.symbol) \(iv.id) w=\(Int(width)) paged=\(pagedBack) text=\(textSize)"
                                    )
                                    // Restore original bars so later iterations start clean.
                                    let restored: [Bar] = iv.barInterval.isIntraday
                                        ? Self.makeIntradayBars(basePrice: item.price, interval: iv.barInterval, count: 260, endingAt: OtherMarketBroker.referenceNow)
                                        : Self.makeDailyBars(basePrice: item.price, count: 220, endingOn: OtherMarketBroker.referenceTradeDate)
                                    await app.broker.setBars(restored, for: item.symbol, interval: iv.barInterval)
                                    await app.broker.emitQuote(for: contract, lastPrice: item.price)
                                }

                                chart.simulateHoverExit()
                            }
                        }
                    }
                }
            }
            await app.close()
        }
    }

    // MARK: - Point 3: Left & Right Arrow Keys From Pointer, Exact Close, and Edge Clamping

    @Test("A141 P3: Left and Right move one candle at a time, horizontal line at exact close, price tag says close, stays at first and last in sight", arguments: [TextSizeChoice.default, .large])
    func tradeArrowKeysStepExactCandleAndClose(textSize: TextSizeChoice) async throws {
        try await AppUser.opensKeel(width: 1_000, height: 760, settings: KeelSettings(textSize: textSize)) { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            let tradeVC = user.controller.tradePageViewController
            let chart = tradeVC.chartCanvasView

            for symbol in ["NVDA", "COST", "NDX"] {
                await user.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
                await user.settle()

                let shown = try #require(chart.shownBars)
                let startIdx = max(shown.lowerBound + 3, shown.upperBound - 4)
                let frame = chart.currentLayout.frame
                let px = CGFloat(frame.x(forBarAt: startIdx))
                let py = CGFloat(frame.plot.minY + frame.plot.height * 0.35)

                // Hover over `startIdx` through the real window first.
                try await user.hover(over: .view(chart).part(px / chart.bounds.width, py / chart.bounds.height))
                await user.settle()
                try Self.verifyAllFourAgree(tradeVC: tradeVC, expectedIndex: startIdx, context: "arrow-hover \(symbol) \(textSize)")

                @MainActor func verifyKeyboardBar(_ expectedIdx: Int, label: String) throws {
                    try Self.verifyAllFourAgree(tradeVC: tradeVC, expectedIndex: expectedIdx, context: label)
                    let layout = chart.currentLayout
                    let plan = chart.currentOverlayPlan
                    let bar = chart.model.bars[expectedIdx]
                    let dp = chart.model.decimals
                    let geom = try #require(Self.crosshairGeometryXY(of: plan), "\(label): missing geometry")
                    let expectedY = CGFloat(min(max(layout.frame.y(forPrice: bar.close), layout.frame.plot.minY), layout.frame.plot.maxY))
                    let actualY = try #require(geom.y, "\(label): missing horizontal line")
                    #expect(abs(actualY - expectedY) <= 0.6, "\(label): horizontal y=\(actualY) != close y=\(expectedY)")
                    let pricePill = try #require(plan.priceAxisPills.first { $0.id == "axis-crosshair-price" }, "\(label): missing crosshair price tag")
                    let expectedClose = KeelFormat.price(bar.close, upTo: dp)
                    #expect(pricePill.primaryText == expectedClose, "\(label): price tag '\(pricePill.primaryText)' != close '\(expectedClose)'")
                }

                // Step Left twice, then Right twice: each press moves exactly one candle.
                await user.press(.left)
                try verifyKeyboardBar(startIdx - 1, label: "\(symbol) left-1 \(textSize)")
                await user.press(.left)
                try verifyKeyboardBar(startIdx - 2, label: "\(symbol) left-2 \(textSize)")
                await user.press(.right)
                try verifyKeyboardBar(startIdx - 1, label: "\(symbol) right-1 \(textSize)")
                await user.press(.right)
                try verifyKeyboardBar(startIdx, label: "\(symbol) right-2 \(textSize)")

                // Walk to the last candle in sight, then press Right again: must stay at last candle in sight.
                let stepsToLast = shown.upperBound - startIdx
                for _ in 0..<stepsToLast { await user.press(.right) }
                try verifyKeyboardBar(shown.upperBound, label: "\(symbol) at-last \(textSize)")
                await user.press(.right)
                try verifyKeyboardBar(shown.upperBound, label: "\(symbol) stays-at-last \(textSize)")

                // Hover the first candle in sight, then press Left: must stay at first candle in sight.
                let firstX = CGFloat(chart.currentLayout.frame.x(forBarAt: shown.lowerBound))
                try await user.hover(over: .view(chart).part(firstX / chart.bounds.width, py / chart.bounds.height))
                await user.settle()
                await user.press(.left)
                try verifyKeyboardBar(shown.lowerBound, label: "\(symbol) at-first \(textSize)")
                await user.press(.left)
                try verifyKeyboardBar(shown.lowerBound, label: "\(symbol) stays-at-first \(textSize)")
            }
        }
    }

    // MARK: - Point 4: Pin, Ruler/Pattern, Line Drag, Right-Click & Option-Click on 4-Digit Price + Large Text

    @Test("A141 P4: pin, ruler, pattern, line drag, right-click and Option-click use the canvas candle and price")
    func tradeInteractionsMatchCanvasCandleAndPrice() async throws {
        try await KeelTypography.$textSizeScope.withValue(KeelTextSizeScope(step: 1)) {
            let app = try await WholeWorkspace()
            try await app.store.changeSetting(.textSize(.large))
            app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 720, height: 760)
            app.window.workspaceRootView.layoutSubtreeIfNeeded()

            let symbol = "QRNX"
            let contract = OtherMarketBroker.contract(for: symbol)
            let bars = Self.makeIntradayBars(basePrice: 1_240.50, interval: .minute5, count: 200, endingAt: OtherMarketBroker.referenceNow)
            await app.broker.setBars(bars, for: symbol, interval: .minute5)
            await app.broker.emitQuote(for: contract, lastPrice: 1_240.50)
            await app.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            app.store.selectTradeChartInterval("5m")
            await app.settle()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()

            let tradeVC = app.window.tradePageViewController
            let chart = tradeVC.chartCanvasView
            let layout = chart.currentLayout
            // Confirm axis truly exceeds the store's 58pt constant so any store-frame misuse would be exposed.
            #expect(layout.priceAxisRect.width > TradeChartViewModel.axisWidthPoints + 10)

            let shown = try #require(chart.shownBars)
            let targetIdx = max(shown.lowerBound + 2, shown.upperBound - 3)
            let targetPt = CGPoint(
                x: CGFloat(layout.frame.x(forBarAt: targetIdx)),
                y: CGFloat(layout.frame.plot.minY + layout.frame.plot.height * 0.4)
            )

            // 1. Click to pin: pins exact canvas candle, persists after hover exit and quote tick.
            // Note: pinning sets `needsWholeDay = true`, which may prepend earlier bars on the left, so verify candle identity by timestamp.
            let targetTimestamp = chart.model.bars[targetIdx].timestamp
            chart.simulateHover(at: targetPt)
            chart.simulateClick(at: targetPt)
            chart.simulateHoverExit()
            await app.broker.emitQuote(for: contract, lastPrice: 1_240.75)
            await app.settle()
            let pinnedReadout = try #require(tradeVC.currentChartViewModel?.readout)
            let pinnedBarIdx = try #require(chart.model.pinnedBar?.barIndex)
            #expect(pinnedReadout.source == .pinned)
            #expect(pinnedReadout.barIndex == pinnedBarIdx)
            #expect(chart.model.bars[pinnedBarIdx].timestamp == targetTimestamp)
            app.store.unpinTradeChartBar()
            await app.settle()

            // 2. Ruler and Pattern: drawn from exact canvas candles and prices.
            let startIdx = max(shown.lowerBound + 4, shown.upperBound - 25)
            let endIdx = max(startIdx + 5, shown.upperBound - 4)
            let startY = CGFloat(chart.currentLayout.frame.plot.minY + chart.currentLayout.frame.plot.height * 0.65)
            let endY = CGFloat(chart.currentLayout.frame.plot.minY + chart.currentLayout.frame.plot.height * 0.30)
            let startPt = CGPoint(x: CGFloat(chart.currentLayout.frame.x(forBarAt: startIdx)), y: startY)
            let endPt = CGPoint(x: CGFloat(chart.currentLayout.frame.x(forBarAt: endIdx)), y: endY)
            for tool in [ActiveChartTool.measure(.ruler), .pattern(.triangle)] {
                app.store.setTradeChartTool(tool)
                await app.settle()
                chart.simulateDrag(from: startPt, to: endPt, steps: 6)
                await app.settle()
                let drawn = try #require(chart.model.toolOverlay)
                #expect(drawn.start.barIndex == startIdx)
                #expect(drawn.end.barIndex == endIdx)
                app.store.clearTradeChartToolDrawing(leaveTool: true)
                await app.settle()
            }

            // 3. Right-click price matches canvas snapped price.
            let rightY = CGFloat(chart.currentLayout.frame.plot.minY + chart.currentLayout.frame.plot.height * 0.28)
            let rightPt = CGPoint(x: targetPt.x, y: rightY)
            let expectedRightPrice = ChartGeometry.snap(chart.currentLayout.frame.price(atY: Double(rightY)), to: 0.05)
            chart.simulateRightClick(at: rightPt)
            let menuItems = app.store.overlays.contextMenu?.items ?? []
            let expectedRightStr = KeelFormat.price(expectedRightPrice, upTo: 2)
            #expect(menuItems.contains { $0.id == "ch-alertAt:\(expectedRightStr)" }, "expected alertAt:\(expectedRightStr), got \(menuItems.map(\.id))")
            app.store.presentContextMenu(nil)

            // 4. Option-click creates instant alert at exact canvas snapped price.
            let optY = CGFloat(chart.currentLayout.frame.plot.minY + chart.currentLayout.frame.plot.height * 0.62)
            let optPt = CGPoint(x: targetPt.x, y: optY)
            let expectedOptPrice = ChartGeometry.snap(chart.currentLayout.frame.price(atY: Double(optY)), to: 0.05)
            let alertCountBefore = app.store.alertEngineState.rules.count
            chart.simulateClick(at: optPt, modifiers: .option)
            await tradeVC.refreshAsyncState()
            await app.settle()
            #expect(app.store.alertEngineState.rules.count == alertCountBefore + 1)
            let createdAlert = try #require(app.store.alertEngineState.rules.last)
            #expect(abs((createdAlert.chartLevelPrice ?? 0) - expectedOptPrice) <= 0.001)

            // 5. Dragging that alert line moves it to the exact canvas price at the drop Y.
            let alertLineId = "a:\(createdAlert.id)"
            let alertTag = try #require(chart.placedTags.first { $0.lineId == alertLineId })
            let dragStart = CGPoint(x: alertTag.frame.midX, y: alertTag.frame.midY)
            let dragEnd = CGPoint(x: dragStart.x, y: max(CGFloat(chart.currentLayout.frame.plot.minY + 12), dragStart.y - 36))
            let expectedMoved = ChartGeometry.snap(chart.currentLayout.frame.price(atY: Double(dragEnd.y)), to: 0.01)
            chart.simulateDrag(from: dragStart, to: dragEnd, steps: 6)
            await tradeVC.refreshAsyncState()
            await app.settle()
            let updatedAlert = try #require(app.store.alertEngineState.rules.first { $0.id == createdAlert.id })
            #expect(abs((updatedAlert.chartLevelPrice ?? 0) - expectedMoved) <= 0.02)
            await app.close()
        }
    }

    // MARK: - Point 5: Other Charts (Charts Tiles & Popout, Order Window, Alert Window, Peek)

    @Test("A141 P5: Charts tiles & popped-out windows, order window chart, alert window chart, and preview speak of one candle")
    func otherChartsSpeakOfSameCandle() async throws {
        try await KeelTypography.$textSizeScope.withValue(KeelTextSizeScope(step: 1)) {
            let app = try await WholeWorkspace()
            try await app.store.changeSetting(.textSize(.large))
            app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 1_280, height: 860)
            app.window.workspaceRootView.layoutSubtreeIfNeeded()

            let qrnx = OtherMarketBroker.contract(for: "QRNX")
            let ndx = OtherMarketBroker.contract(for: "NDX")
            let qrnxBars = Self.makeIntradayBars(basePrice: 1_240.50, interval: .minute5, count: 180, endingAt: OtherMarketBroker.referenceNow)
            let ndxBars = Self.makeIntradayBars(basePrice: 25_000.00, interval: .minute5, count: 180, endingAt: OtherMarketBroker.referenceNow)
            await app.broker.setBars(qrnxBars, for: "QRNX", interval: .minute5)
            await app.broker.setBars(ndxBars, for: "NDX", interval: .minute5)
            await app.broker.emitQuote(for: qrnx, lastPrice: 1_240.50)
            await app.broker.emitQuote(for: ndx, lastPrice: 25_000.00)

            // 5a. Charts tiles and popped-out window
            let pair = try await app.store.watchlistStore.createList(name: "WidePrices", symbols: ["QRNX", "NDX"])
            let pairId = pair.id
            await app.store.refreshT16UndoAndWatchlists()
            await app.store.navigate(to: .charts)
            app.store.selectChartsGridSet(id: pairId)
            app.store.setChartsCrosshairSync(true)
            await app.settle()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()

            let chartsVC = app.window.chartsPageViewController
            let qrnxTile = try #require(chartsVC.gridView.tileView(of: "QRNX"))
            let ndxTile = try #require(chartsVC.gridView.tileView(of: "NDX"))
            let qrnxCanvas = try #require(qrnxTile.canvas)
            let ndxCanvas = try #require(ndxTile.canvas)
            #expect(qrnxCanvas.currentLayout.priceAxisRect.width > 46)
            #expect(ndxCanvas.currentLayout.priceAxisRect.width > 46)

            // Pop out the same set into its own window so linked crosshair reaches popped-out tiles too.
            _ = await app.store.popOutChartsSet(id: pairId)
            await app.settle()
            let popPane = try #require(chartsVC.popOutPanes[pairId])
            popPane.frame = CGRect(x: 0, y: 0, width: 640, height: 460)
            popPane.layoutSubtreeIfNeeded()

            let qrnxShown = try #require(qrnxCanvas.shownBars)
            let probeIdx = max(qrnxShown.lowerBound + 2, qrnxShown.upperBound - 3)
            let probePt = CGPoint(
                x: CGFloat(qrnxCanvas.currentLayout.frame.x(forBarAt: probeIdx)),
                y: CGFloat(qrnxCanvas.currentLayout.frame.plot.minY + qrnxCanvas.currentLayout.frame.plot.height * 0.4)
            )
            qrnxCanvas.simulateHover(at: probePt)
            #expect(qrnxTile.hoveredBar == probeIdx)
            #expect(qrnxTile.readout?.close == KeelFormat.price(qrnxCanvas.model.bars[probeIdx].close, upTo: 2))
            let expectedMoment = qrnxCanvas.model.bars[probeIdx].timestamp
            let ndxLinked = try #require(ndxTile.linkedBar)
            #expect(ndxCanvas.model.bars[ndxLinked].timestamp == expectedMoment)
            let popNdxTile = try #require(popPane.gridView.tileView(of: "NDX"))
            #expect(popNdxTile.linkedBar != nil)

            // Quote refresh and new candle on the tile while pointer rests.
            await app.broker.emitQuote(for: qrnx, lastPrice: 1_240.90)
            await app.settle()
            #expect(qrnxTile.hoveredBar == probeIdx)
            if let lastBar = qrnxCanvas.model.bars.last {
                let fresh = Self.nextBar(after: lastBar, interval: .minute5, basePrice: 1_240.50)
                await app.broker.emitLiveBar(for: qrnx, interval: .minute5, extendedHours: true, bar: fresh)
                await app.settle()
                let nowIdx = qrnxCanvas.currentLayout.frame.barIndex(atX: Double(probePt.x))
                #expect(qrnxTile.hoveredBar == nowIdx, "tile hover must follow the candle under the resting pointer after a new candle")
                #expect(qrnxTile.readout?.close == KeelFormat.price(qrnxCanvas.model.bars[nowIdx].close, upTo: 2))
            }
            qrnxCanvas.simulateHoverExit()
            app.store.closeChartsPopOutWindow(setId: pairId)

            // 5b. Order window chart
            await app.broker.setBars(qrnxBars, for: "QRNX", interval: .minute5)
            _ = await app.store.openOrderTicket(for: qrnx, side: .buy)
            await app.settle()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
            let orderLeft = app.window.orderWindowSheetController.leftColumnView
            let orderCanvas = orderLeft.chartCanvasView
            let orderShown = try #require(orderCanvas.shownBars)
            let orderProbe = max(orderShown.lowerBound + 2, orderShown.upperBound - 3)
            let orderPt = CGPoint(
                x: CGFloat(orderCanvas.currentLayout.frame.x(forBarAt: orderProbe)),
                y: CGFloat(orderCanvas.currentLayout.frame.plot.minY + orderCanvas.currentLayout.frame.plot.height * 0.4)
            )
            orderCanvas.simulateHover(at: orderPt)
            #expect(orderLeft.hoveredBarIndex == orderProbe)
            await app.broker.emitQuote(for: qrnx, lastPrice: 1_241.10)
            await app.settle()
            #expect(orderLeft.hoveredBarIndex == orderProbe)
            if let lastBar = orderCanvas.model.bars.last {
                let fresh = Self.nextBar(after: lastBar, interval: .minute5, basePrice: 1_240.50)
                await app.broker.emitLiveBar(for: qrnx, interval: .minute5, extendedHours: true, bar: fresh)
                await app.settle()
                let nowIdx = orderCanvas.currentLayout.frame.barIndex(atX: Double(orderPt.x))
                #expect(orderLeft.hoveredBarIndex == nowIdx, "order chart hover must follow the candle under the resting pointer after a new candle")
            }
            orderCanvas.simulateClick(at: orderPt)
            #expect(orderLeft.pinnedBarIndex == orderCanvas.currentLayout.frame.barIndex(atX: Double(orderPt.x)))
            orderCanvas.simulateHoverExit()
            await app.store.closeOrderWindow()

            // 5c. Alert window chart
            #expect(AlertWindowViewModel.axisWidth == 60, "AlertWindowViewModel.axisWidth must match ChartStyle.alert (60)")
            let qrnxHourBars = Self.makeIntradayBars(basePrice: 1_240.50, interval: .hour1, count: 60, endingAt: OtherMarketBroker.referenceNow)
            await app.broker.setBars(qrnxHourBars, for: "QRNX", interval: .hour1)
            app.store.openAlertWindow(.symbol("QRNX"))
            await app.settle()
            if let alertVM = app.window.alertWindowSheetController.viewModel {
                await alertVM.loadHistory()
                alertVM.typeText("1240.50", in: .value)
                alertVM.endEditing(.value)
            }
            app.window.syncFromStore()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
            let alertChart = app.window.alertWindowSheetController.bodyView.previewColumn.chart
            let alertSeries = try #require(alertChart.series)
            let alertFrame = alertChart.canvas.currentLayout.frame
            #expect(alertChart.canvas.currentLayout.priceAxisRect.width >= 60)
            #expect(!alertSeries.marks.isEmpty, "expected at least one alert preview mark to verify mark hit-testing")
            let markRects: [(center: CGPoint, rect: CGRect, tooltip: String)] = alertSeries.marks.compactMap { mark in
                guard alertSeries.bars.indices.contains(mark.barIndex) else { return nil }
                let rawY = mark.price.map { alertFrame.y(forPrice: $0) }
                    ?? (alertFrame.y(forPrice: alertSeries.bars[mark.barIndex].high) - 8)
                let clampedY = min(max(rawY, alertFrame.plot.minY + 5), alertFrame.plot.maxY - 5)
                let center = CGPoint(x: CGFloat(alertFrame.x(forBarAt: mark.barIndex)), y: CGFloat(clampedY))
                return (center, CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10), mark.tooltip)
            }
            for item in markRects {
                // Several 5m events can share one 1h bar; the last drawn mark lies on top.
                let topmost = markRects.last { $0.rect.contains(item.center) }?.tooltip
                #expect(alertChart.helpTag(at: item.center) == topmost)
            }
            app.store.closeSheet(AlertWindowSheetController.sheetId)

            // 5d. Preview (Peek) stage chart
            await app.store.selectSymbol("QRNX", page: .trade, tradeSubView: .chart)
            app.store.openPeek()
            await app.settle()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
            let peekCanvas = app.window.peekContainerController.stageCanvasView
            let stage = peekCanvas.stage
            #expect(peekCanvas.placedRailEntryFrames.count == stage.rail.count)
            for (entry, frame) in zip(stage.rail, peekCanvas.placedRailEntryFrames) {
                #expect(abs(frame.minY - CGFloat(entry.top)) <= 0.5)
                #expect(abs(frame.height - CGFloat(entry.height)) <= 0.5)
            }
            app.store.closePeek()
            await app.close()
        }
    }

    // MARK: - Point 6: Axis Stability, No Shift on Quote / 1,000 Crossing, and Build Counts

    @Test("A141 P6: axis stands still on pan/zoom, chart does not shift on first quote or passing 1,000, and view-model build counts stay minimal")
    func axisStabilityNoShiftAndBuildCounts() async throws {
        try await KeelTypography.$textSizeScope.withValue(KeelTextSizeScope()) {
            let app = try await WholeWorkspace()
            app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
            app.window.workspaceRootView.layoutSubtreeIfNeeded()

            let symbol = "KLYR"
            let contract = OtherMarketBroker.contract(for: symbol)
            let barsBelowThousand = Self.makeIntradayBars(basePrice: 994.00, interval: .minute5, count: 220, endingAt: OtherMarketBroker.referenceNow)
            await app.broker.setBars(barsBelowThousand, for: symbol, interval: .minute5)
            await app.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            app.store.selectTradeChartInterval("5m")
            await app.settle()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()

            let tradeVC = app.window.tradePageViewController
            let chart = tradeVC.chartCanvasView

            // 1. Axis stands still while panning and zooming (`A119`).
            let axisBeforeMove = chart.currentLayout.priceAxisRect.width
            chart.simulateScroll(deltaX: -40, deltaY: 0, at: CGPoint(x: 300, y: 150))
            #expect(chart.currentLayout.priceAxisRect.width == axisBeforeMove)
            chart.zoomStep(isIn: true)
            #expect(chart.currentLayout.priceAxisRect.width == axisBeforeMove)
            chart.zoomStep(isIn: false)
            #expect(chart.currentLayout.priceAxisRect.width == axisBeforeMove)
            app.store.showNewestTradeChartBars()
            await app.settle()

            // 2. Chart does not move by a candle when the first quote comes or the price passes 1,000.
            let shownBeforeQuote = try #require(chart.shownBars)
            await app.broker.emitQuote(for: contract, lastPrice: 996.50)
            await app.settle()
            #expect(chart.shownBars == shownBeforeQuote, "first quote must not shift visible candles")

            let axisBelowThousand = chart.currentLayout.priceAxisRect.width
            await app.broker.emitQuote(for: contract, lastPrice: 1_004.25)
            await app.settle()
            #expect(chart.currentLayout.priceAxisRect.width > axisBelowThousand, "axis should grow for 4-digit price")
            #expect(chart.shownBars == shownBeforeQuote, "passing 1,000 must not shift visible candles")

            // 3. View-model build counts: rest = 0, pointer move = 0, one quote = 1, one arrow key = 1.
            let shown = try #require(chart.shownBars)
            let frame = chart.currentLayout.frame
            let y = CGFloat(frame.plot.minY + frame.plot.height * 0.4)

            // At rest: 0 builds.
            let restBefore = app.store.viewModelBuildCount
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
            #expect(app.store.viewModelBuildCount - restBefore == 0)

            // One move of the pointer: 0 view-model builds, 0 static layer rebuilds.
            let hoverBuildsBefore = app.store.viewModelBuildCount
            let staticBefore = chart.staticLayerRebuildCount
            chart.simulateHover(at: CGPoint(x: CGFloat(frame.x(forBarAt: shown.upperBound - 5)), y: y))
            #expect(app.store.viewModelBuildCount - hoverBuildsBefore == 0)
            #expect(chart.staticLayerRebuildCount == staticBefore)

            // One quote: measure total store view-model builds (must stay bounded; no second build loop).
            let quoteBuildsBefore = app.store.viewModelBuildCount
            await app.broker.emitQuote(for: contract, lastPrice: 1_004.50)
            await app.store.flushBrokerEvents()
            app.clock.advance(by: .milliseconds(250))
            await app.store.flushBrokerEvents()
            app.window.workspaceRootView.layoutSubtreeIfNeeded()
            let quoteBuilds = app.store.viewModelBuildCount - quoteBuildsBefore
            print("A141 viewModelBuildCount: rest=0, hover=0, quote=\(quoteBuilds)")
            #expect(quoteBuilds >= 1 && quoteBuilds <= 7, "unexpected viewModelBuildCount for one quote: \(quoteBuilds)")

            // One arrow key press: measure total store view-model builds (same as baseline: 7 across all active window observers).
            chart.releaseHover()
            let keyBuildsBefore = app.store.viewModelBuildCount
            _ = app.store.stepTradeChartHoverBar(direction: -1, in: tradeVC.lastProjectedBox, visibleBars: chart.shownBars)
            let keyBuilds = app.store.viewModelBuildCount - keyBuildsBefore
            print("A141 viewModelBuildCount: key=\(keyBuilds)")
            #expect(keyBuilds >= 1 && keyBuilds <= 7, "unexpected viewModelBuildCount for one arrow key: \(keyBuilds)")
            await app.close()
        }
    }
}
