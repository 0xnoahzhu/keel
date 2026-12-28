import AppKit
import Foundation
import Testing
import KeelDomain
import KeelCore
import KeelTestSupport
@testable import KeelUI

@Suite("KeelUI A12 — The Chart Canvas (6 Styles, Polarity Swap, Tag De-Collision, Interactions, and Incremental Tick Speed)", .serialized)
@MainActor
struct ChartCanvasTests {
    private var picturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures", isDirectory: true)
    }

    private struct CanonicalNVDADataset {
        let contract: Contract
        let quote: Quote
        let bars5m: [Bar]
        let bars15m: [Bar]
        let bars1h: [Bar]
        let volumeProfileBins: [VolumeProfileBin]
        let rootDirectory: URL
    }

    private func loadCanonicalNVDA() async throws -> CanonicalNVDADataset {
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore()
        try await store.start()
        // On a busy Mac the first prices arrive a moment after the store has started.
        for _ in 0..<2_000 where store.equityOrIndexQuote(forSymbol: "NVDA") == nil {
            try await Task.sleep(for: .milliseconds(5))
            await store.market.settled()
        }

        guard let contractId = store.equityAndIndexContractIdsBySymbol["NVDA"],
              let contract = store.contractsById[contractId],
              let quote = store.equityOrIndexQuote(forSymbol: "NVDA") else {
            Issue.record("Missing canonical NVDA contract or quote in test store")
            await store.shutdown()
            try? FileManager.default.removeItem(at: rootDir)
            throw CancellationError()
        }

        let bars5m = try await store.broker.bars(
            contract: contract,
            interval: .minute5,
            query: .mockDayOffset(0, untilMinuteET: 832),
            extendedHours: true,
            keepUpToDate: false
        )
        let bars15m = try await store.broker.bars(
            contract: contract,
            interval: .minute15,
            query: .mockDayOffset(0, untilMinuteET: 832),
            extendedHours: true,
            keepUpToDate: false
        )
        let halfHours = try await store.broker.bars(
            contract: contract,
            interval: .minute30,
            query: .latest(count: 130),
            extendedHours: true,
            keepUpToDate: false
        )
        let bars1h = Array(BarFolding.fold(halfHours, into: .hour1).suffix(60))
        let buckets = try await store.broker.volumeProfile(contract: contract, regularHoursOnly: false)
        let bins = buckets.map { VolumeProfileBin(price: $0.price, size: $0.size) }

        await store.shutdown()
        try? FileManager.default.removeItem(at: rootDir)

        return CanonicalNVDADataset(
            contract: contract,
            quote: quote,
            bars5m: bars5m,
            bars15m: bars15m,
            bars1h: bars1h,
            volumeProfileBins: bins,
            rootDirectory: rootDir
        )
    }

    private var englishSessionLabels: [SessionKind: String] {
        [
            .early: "Early",
            .overnight: "Overnight",
            .preMarket: "Pre-market",
            .regular: "Regular",
            .afterHours: "After-hours"
        ]
    }

    private func buildStyleConfiguration(
        style: ChartStyle,
        data: CanonicalNVDADataset
    ) -> (model: ChartCanvasModel, size: CGSize) {
        let lastPx = data.quote.last ?? data.bars5m.last?.close ?? 184.35
        let prevClose = data.quote.previousClose ?? 178.39
        let countdown = ChartGeometry.countdown(interval: .minute5, at: TestClock.canonicalNow)

        let canonicalLines: [ChartTaggedLine] = [
            ChartTaggedLine(
                id: "alert-190",
                price: 190.00,
                label: "Alert 190.00",
                tone: .alert,
                isDraggable: true,
                showsBellIcon: true
            ),
            ChartTaggedLine(
                id: "avg-cost",
                price: 176.20,
                label: "Avg 176.20 \u{00B7} 600",
                tone: .averageCost
            ),
            ChartTaggedLine(
                id: "sell-stop",
                price: 172.00,
                label: "Sell stop 172.00 \u{00D7} 600",
                tone: .sellOrder,
                isDraggable: true
            )
        ]

        switch style {
        case .full:
            let model = ChartCanvasModel(
                bars: data.bars5m,
                interval: .minute5,
                decimals: 2,
                priceStep: 0.01,
                seriesMode: .candles,
                candleFillStyle: .hollow,
                showsSessionBands: true,
                sessionLabels: englishSessionLabels,
                previousClose: prevClose,
                lastPrice: lastPx,
                countdownText: countdown,
                averages: [.ma(20), .ma(50)],
                showsVolume: true,
                volumeProfile: ChartVolumeProfileSpec(
                    bins: data.volumeProfileBins,
                    maxWidthFraction: 0.18,
                    caption: "Volume profile: last 5 days (IB)"
                ),
                lines: canonicalLines
            )
            return (model, CGSize(width: 1140, height: 340))

        case .tile:
            let recentStart = max(0, data.bars5m.count - 125)
            let visible: ClosedRange<Int>? = data.bars5m.isEmpty ? nil : (recentStart...(data.bars5m.count - 1))
            let model = ChartCanvasModel(
                bars: data.bars5m,
                interval: .minute5,
                decimals: 2,
                priceStep: 0.01,
                seriesMode: .candles,
                candleFillStyle: .hollow,
                showsSessionBands: true,
                sessionLabels: englishSessionLabels,
                previousClose: prevClose,
                lastPrice: lastPx,
                averages: [.ma(20), .ma(50)],
                showsVolume: true,
                lines: canonicalLines,
                visibleRange: visible
            )
            return (model, CGSize(width: 560, height: 340))

        case .stage:
            let stageLines: [ChartTaggedLine] = [
                ChartTaggedLine(
                    id: "alert-190",
                    price: 190.00,
                    label: "Alert above",
                    priceText: "190.00",
                    detailLine: "3.1% above",
                    tone: .alert,
                    tagPlacement: .leaderRail,
                    showsBellIcon: true
                ),
                ChartTaggedLine(
                    id: "avg-cost",
                    price: 176.20,
                    label: "Average cost",
                    priceText: "176.20",
                    detailLine: "4.4% below",
                    tone: .averageCost,
                    tagPlacement: .leaderRail
                ),
                ChartTaggedLine(
                    id: "sell-stop",
                    price: 172.00,
                    label: "Sell stop \u{00D7} 600",
                    priceText: "172.00",
                    detailLine: "6.7% below \u{00B7} held at IB",
                    consequenceLine: "\u{2212}2,520.00 against cost",
                    consequenceTone: .down,
                    tone: .sellOrder,
                    tagPlacement: .leaderRail
                )
            ]
            let model = ChartCanvasModel(
                bars: data.bars5m,
                interval: .minute5,
                decimals: 2,
                priceStep: 0.01,
                seriesMode: .line,
                showsSessionBands: true,
                sessionLabels: englishSessionLabels,
                previousClose: prevClose,
                lastPrice: lastPx,
                countdownText: "Regular \u{00B7} 1:52 PM",
                lastRailBadgeText: "Last",
                lines: stageLines
            )
            return (model, CGSize(width: 504, height: 232))

        case .order:
            let recentStart = max(0, data.bars5m.count - 90)
            let visible: ClosedRange<Int>? = data.bars5m.isEmpty ? nil : (recentStart...(data.bars5m.count - 1))
            let orderLines: [ChartTaggedLine] = [
                ChartTaggedLine(
                    id: "draft-target",
                    price: 191.74,
                    label: "Target 191.74 \u{00B7} +2.0 R",
                    tone: .draftTarget,
                    isDraggable: true
                ),
                ChartTaggedLine(
                    id: "alert-190",
                    price: 190.00,
                    label: "Alert 190.00",
                    tone: .alert,
                    isDraggable: true,
                    showsBellIcon: true
                ),
                ChartTaggedLine(
                    id: "draft-entry",
                    price: 184.36,
                    label: "Buy limit 184.36 \u{00B7} 100",
                    tone: .draftEntry,
                    isDraggable: true
                ),
                ChartTaggedLine(
                    id: "draft-stop",
                    price: 180.67,
                    label: "Stop 180.67 \u{00B7} \u{2212}$369",
                    tone: .draftStop,
                    isDraggable: true
                ),
                ChartTaggedLine(
                    id: "avg-cost",
                    price: 176.20,
                    label: "Avg 176.20 \u{00B7} 600",
                    tone: .averageCost
                ),
                ChartTaggedLine(
                    id: "sell-stop",
                    price: 172.00,
                    label: "Sell stop 172.00 \u{00D7} 600",
                    tone: .sellOrder,
                    isDraggable: true
                )
            ]
            let zones: [ChartShadedZone] = [
                ChartShadedZone(id: "reward", lowPrice: 184.36, highPrice: 191.74, tone: .gain, label: "+2.0 R"),
                ChartShadedZone(id: "risk", lowPrice: 180.67, highPrice: 184.36, tone: .loss, label: "\u{2212}$369")
            ]
            let model = ChartCanvasModel(
                bars: data.bars5m,
                interval: .minute5,
                decimals: 2,
                priceStep: 0.01,
                seriesMode: .candles,
                candleFillStyle: .hollow,
                showsSessionBands: true,
                sessionLabels: englishSessionLabels,
                previousClose: prevClose,
                lastPrice: lastPx,
                averages: [.ma(20), .ma(50)],
                showsVolume: true,
                lines: orderLines,
                shadedZones: zones,
                visibleRange: visible
            )
            return (model, CGSize(width: 424, height: 248))

        case .alert:
            let barCount = data.bars1h.count
            let soundIndex = max(0, barCount - 36)
            let quietIndex = max(0, min(barCount - 1, barCount - 9))
            var marks: [ChartMark] = []
            if data.bars1h.indices.contains(soundIndex) {
                marks.append(
                    ChartMark(
                        id: "sound-1",
                        barIndex: soundIndex,
                        price: data.bars1h[soundIndex].high,
                        kind: .alertPreview(willSound: true)
                    )
                )
            }
            if data.bars1h.indices.contains(quietIndex) {
                marks.append(
                    ChartMark(
                        id: "quiet-1",
                        barIndex: quietIndex,
                        price: data.bars1h[quietIndex].high,
                        kind: .alertPreview(willSound: false)
                    )
                )
            }
            let model = ChartCanvasModel(
                bars: data.bars1h,
                interval: .hour1,
                decimals: 2,
                priceStep: 0.01,
                seriesMode: .candles,
                candleFillStyle: .hollow,
                showsSessionBands: true,
                previousClose: prevClose,
                lastPrice: lastPx,
                showsVolume: true,
                subPane: ChartSubPaneSpec(
                    title: "RSI 14",
                    indicator: .rsi(period: 14, referenceLevels: [70.0]),
                    height: 92.0
                ),
                lines: [
                    ChartTaggedLine(
                        id: "alert-186",
                        price: 186.00,
                        label: "186.00",
                        priceText: "186.00",
                        tone: .alert,
                        tagPlacement: .priceAxis,
                        showsBellIcon: true
                    )
                ],
                marks: marks
            )
            return (model, CGSize(width: 476, height: 464))

        case .lock:
            let lastIdx = max(0, data.bars15m.count - 1)
            let model = ChartCanvasModel(
                bars: data.bars15m,
                interval: .minute15,
                decimals: 2,
                priceStep: 0.01,
                seriesMode: .candles,
                candleFillStyle: .hollow,
                showsSessionBands: false,
                previousClose: prevClose,
                lastPrice: lastPx,
                showsVolume: false,
                crosshair: .lockNow(barIndex: lastIdx, timeText: "01:52", periodText: "PM")
            )
            return (model, CGSize(width: 1412, height: 616))
        }
    }

    private func assertZeroNaN(in layout: ChartResolvedLayout, plan: ChartOverlayPlan) {
        let f = layout.frame
        #expect(f.minPrice.isFinite && f.maxPrice.isFinite)
        #expect(f.step.isFinite && f.barWidth.isFinite && f.baseY.isFinite)
        #expect(!ChartMath.hasAnyNonFinite(layout.priceAxisRect))
        #expect(!ChartMath.hasAnyNonFinite(layout.timeAxisRect))
        for tick in f.yTicks {
            #expect(tick.y.isFinite && tick.price.isFinite)
        }
        for tick in f.xTicks {
            #expect(tick.x.isFinite)
        }
        for tag in plan.placedTags {
            #expect(!ChartMath.hasAnyNonFinite(tag.frame), "Tag \(tag.id) has non-finite rect \(tag.frame)")
        }
    }

    private func assertNoOverlappingTags(_ tags: [ChartPlacedTag], context: String) {
        for i in 0..<tags.count {
            for j in (i + 1)..<tags.count {
                let a = tags[i]
                let b = tags[j]
                // Shrink by 0.25 pt epsilon only for exact floating-point edge grazing
                let ra = a.frame.insetBy(dx: 0.25, dy: 0.25)
                let rb = b.frame.insetBy(dx: 0.25, dy: 0.25)
                #expect(
                    !ra.intersects(rb),
                    "[\(context)] Tag '\(a.id)' (\(a.text), \(a.frame)) overlaps '\(b.id)' (\(b.text), \(b.frame))"
                )
            }
        }
    }

    @Test("Every ChartStyle (full, tile, stage, order, alert, lock) draws canonical NVDA in Light, Dark, and rise/fall swapped without NaN, non-blank, and with zero tag overlap into .build/pictures/chart-<style>-*.png")
    func allSixStylesRenderCanonicalNVDAInLightDarkAndSwappedWithoutNaNOrOverlap() async throws {
        let data = try await loadCanonicalNVDA()
        #expect(!data.bars5m.isEmpty)
        #expect(!data.bars15m.isEmpty)
        #expect(!data.bars1h.isEmpty)

        for style in ChartStyle.allCases {
            let (model, size) = buildStyleConfiguration(style: style, data: data)
            let canvas = ChartCanvasView(
                frame: CGRect(origin: .zero, size: size),
                model: model,
                style: style,
                theme: .default
            )

            // 1. Standard Light & Dark PNGs: `.build/pictures/chart-<style>-light.png` and `-dark.png`
            let rendered = try OffscreenRenderer.renderLightAndDark(
                view: canvas,
                size: size,
                scale: 2.0,
                to: picturesDirectory,
                name: "chart-\(style.rawValue)"
            )

            #expect(FileManager.default.fileExists(atPath: rendered.lightURL.path))
            #expect(FileManager.default.fileExists(atPath: rendered.darkURL.path))
            #expect(!rendered.lightMetrics.isBlank, "Style \(style.rawValue) light render must not be blank")
            #expect(!rendered.darkMetrics.isBlank, "Style \(style.rawValue) dark render must not be blank")
            #expect(
                rendered.lightMetrics.meanBrightness - rendered.darkMetrics.meanBrightness >= 35.0,
                "Style \(style.rawValue) light vs dark luminance separation too small"
            )

            let layout = canvas.currentLayout
            let plan = canvas.currentOverlayPlan
            assertZeroNaN(in: layout, plan: plan)
            assertNoOverlappingTags(plan.placedTags, context: "style=\(style.rawValue)")

            // 2. Rise and fall swapped (`ud-swap`), filled candles too
            var swappedModel = model
            swappedModel.candleFillStyle = .filled
            canvas.model = swappedModel
            canvas.theme = KeelTheme(riseAndFallSwapped: true)

            let stdDarkBitmap = try OffscreenRenderer.renderBitmap(
                view: ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: swappedModel, style: style, theme: .default),
                size: size,
                appearance: .darkAqua,
                scale: 2.0
            )
            let swappedRendered = try OffscreenRenderer.renderLightAndDark(
                view: canvas,
                size: size,
                scale: 2.0,
                to: picturesDirectory,
                name: "chart-\(style.rawValue)-swapped"
            )
            #expect(!swappedRendered.lightMetrics.isBlank)
            #expect(!swappedRendered.darkMetrics.isBlank)

            if style != .stage || swappedModel.seriesMode == .candles {
                let swappedDarkBitmap = try OffscreenRenderer.renderBitmap(
                    view: canvas,
                    size: size,
                    appearance: .darkAqua,
                    scale: 2.0
                )
                let diffPixels = countDifferingPixels(stdDarkBitmap, swappedDarkBitmap)
                #expect(diffPixels > 50, "Rise/fall swap must alter rendered candle/zone/pill colors for style \(style.rawValue)")
            }
        }

        // Also verify 0-bar, 1-bar, flat-price, BOLL, MACD, KDJ, Measure, and Pattern overlays render without NaN
        var showcase = buildStyleConfiguration(style: .full, data: data).model
        showcase.averages = [.ma(5), .ma(10), .ma(20), .ma(50), .ma(200)]
        showcase.bollinger = ChartBollingerSpec(period: 20, width: 2.0, display: .allBands)
        showcase.subPane = ChartSubPaneSpec(title: "MACD 12, 26, 9", indicator: .macd(fast: 12, slow: 26, signal: 9), height: 92.0)
        showcase.pinnedBar = ChartPinnedBar(barIndex: max(0, data.bars5m.count - 12), volumeBadgeText: "Vol 412.0K")
        if data.bars5m.count > 40 {
            let i0 = data.bars5m.count - 36
            let i1 = data.bars5m.count - 8
            showcase.toolOverlay = ChartToolOverlay(
                tool: .pattern(.elliottWave5),
                start: ChartToolAnchor(barIndex: i0, price: data.bars5m[i0].low),
                end: ChartToolAnchor(barIndex: i1, price: data.bars5m[i1].high),
                clearActionTitle: "Clear"
            )
        }
        let showcaseView = ChartCanvasView(
            frame: CGRect(x: 0, y: 0, width: 1140, height: 440),
            model: showcase,
            style: .full,
            theme: .default
        )
        let showcaseOut = try OffscreenRenderer.renderLightAndDark(
            view: showcaseView,
            size: CGSize(width: 1140, height: 440),
            scale: 2.0,
            to: picturesDirectory,
            name: "chart-full-indicators"
        )
        #expect(!showcaseOut.lightMetrics.isBlank && !showcaseOut.darkMetrics.isBlank)
        assertZeroNaN(in: showcaseView.currentLayout, plan: showcaseView.currentOverlayPlan)
        assertNoOverlappingTags(showcaseView.placedTags, context: "showcase-indicators")

        // Edge cases: 0 bars with empty state, 1 bar, and KDJ sub-pane
        let emptyCanvas = ChartCanvasView(
            frame: CGRect(x: 0, y: 0, width: 640, height: 300),
            model: ChartCanvasModel(
                bars: [],
                emptyState: ChartEmptyStateSpec(message: "No regular-hours bars yet.", actionTitle: "Show Extended Hours")
            ),
            style: .full
        )
        let emptyBmp = try OffscreenRenderer.renderBitmap(view: emptyCanvas, appearance: .darkAqua)
        #expect(!OffscreenRenderer.inspect(bitmap: emptyBmp).isBlank)
        assertZeroNaN(in: emptyCanvas.currentLayout, plan: emptyCanvas.currentOverlayPlan)

        if let oneBar = data.bars5m.last {
            let kdjCanvas = ChartCanvasView(
                frame: CGRect(x: 0, y: 0, width: 640, height: 320),
                model: ChartCanvasModel(
                    bars: [oneBar],
                    subPane: ChartSubPaneSpec(title: "KDJ 9, 3, 3", indicator: .kdj())
                ),
                style: .full
            )
            let oneBmp = try OffscreenRenderer.renderBitmap(view: kdjCanvas, appearance: .darkAqua)
            #expect(!OffscreenRenderer.inspect(bitmap: oneBmp).isBlank)
            assertZeroNaN(in: kdjCanvas.currentLayout, plan: kdjCanvas.currentOverlayPlan)
        }
    }

    @Test("Hover, click-to-pin + Esc unpin, line drag with price-step snapping + Esc revert, right-click & Option-click price, measure ruler, and scroll/pinch/pan closures report exact bars and prices")
    func interactionsReportExactBarsAndSnappedPricesThroughClosures() async throws {
        let data = try await loadCanonicalNVDA()
        let (baseModel, size) = buildStyleConfiguration(style: .full, data: data)
        var model = baseModel
        model.priceStep = 0.05 // Verify explicit 0.05 step snapping on line drags

        let canvas = ChartCanvasView(
            frame: CGRect(origin: .zero, size: size),
            model: model,
            style: .full
        )

        var lastHover: ChartHoverEvent?
        var pinEvents: [ChartPinEvent?] = []
        var dragChangedEvents: [ChartLineDragEvent] = []
        var dragEndedEvents: [ChartLineDragEvent] = []
        var lastRightClick: ChartContextPriceEvent?
        var lastOptionClick: ChartContextPriceEvent?
        var toolEvents: [ChartToolUpdateEvent?] = []
        var viewportEvents: [ChartViewportEvent] = []

        canvas.onHover = { lastHover = $0 }
        canvas.onPinBar = { pinEvents.append($0) }
        canvas.onLineDragChanged = { dragChangedEvents.append($0) }
        canvas.onLineDragEnded = { dragEndedEvents.append($0) }
        canvas.onRightClick = { lastRightClick = $0 }
        canvas.onOptionClick = { lastOptionClick = $0 }
        canvas.onToolUpdate = { toolEvents.append($0) }
        canvas.onViewportChange = { viewportEvents.append($0) }

        let frame = canvas.currentLayout.frame
        let targetBarIndex = max(frame.fromIndex + 5, frame.toIndex - 15)
        let targetPrice = 182.37
        let targetPoint = CGPoint(
            x: frame.x(forBarAt: targetBarIndex),
            y: frame.y(forPrice: targetPrice)
        )

        // 1. Hover reports exact bar & snapped price
        canvas.simulateHover(at: targetPoint)
        let hovered = try #require(lastHover)
        #expect(hovered.barIndex == targetBarIndex)
        #expect(hovered.bar == data.bars5m[targetBarIndex])
        #expect(abs(hovered.price - targetPrice) <= 0.02)
        #expect(abs(hovered.snappedPrice - 182.35) < 1e-6)

        // 2. Click pins the bar; Esc unpins it
        canvas.simulateClick(at: targetPoint)
        #expect(pinEvents.count == 1)
        let pinned = try #require(pinEvents[0])
        #expect(pinned.barIndex == targetBarIndex)
        #expect(pinned.bar == data.bars5m[targetBarIndex])

        let escapedPin = canvas.simulateEscape()
        #expect(escapedPin == true)
        #expect(pinEvents.count == 2)
        #expect(pinEvents[1] == nil)

        // 3. Dragging a line tag reports snapped prices and never overlaps sibling tags
        let alertTag = try #require(canvas.placedTags.first(where: { $0.lineId == "alert-190" }))
        let dragStart = CGPoint(x: alertTag.frame.midX, y: alertTag.frame.midY)
        let newTargetPrice = 183.13 // Should snap to 183.15 at priceStep 0.05
        let dy = CGFloat(frame.y(forPrice: newTargetPrice) - frame.y(forPrice: 190.00))
        let dragEnd = CGPoint(x: dragStart.x, y: dragStart.y + dy)

        canvas.simulateDrag(from: dragStart, to: dragEnd, steps: 5)
        #expect(!dragChangedEvents.isEmpty)
        let endedDrag = try #require(dragEndedEvents.last)
        #expect(endedDrag.lineId == "alert-190")
        #expect(endedDrag.originalPrice == 190.00)
        #expect(endedDrag.isCancelled == false)
        #expect(abs(endedDrag.price - 183.15) < 1e-6)

        // Test Esc cancelling an in-progress line drag
        canvas.simulateDrag(from: dragStart, to: dragEnd, steps: 3, releaseOnEnd: false)
        assertNoOverlappingTags(canvas.placedTags, context: "mid-line-drag")
        #expect(canvas.simulateEscape() == true)
        let cancelledDrag = try #require(dragEndedEvents.last)
        #expect(cancelledDrag.isCancelled == true)
        #expect(cancelledDrag.price == 190.00)

        // 4. Right-click and Option-click report exact bar and 0.05-snapped price
        canvas.simulateRightClick(at: targetPoint)
        let rightClicked = try #require(lastRightClick)
        #expect(rightClicked.barIndex == targetBarIndex)
        #expect(rightClicked.bar == data.bars5m[targetBarIndex])
        #expect(abs(rightClicked.snappedPrice - 182.35) < 1e-6)
        #expect(abs(rightClicked.alertSnappedPrice - 182.35) < 1e-6)

        canvas.simulateClick(at: targetPoint, modifiers: [.option])
        let optionClicked = try #require(lastOptionClick)
        #expect(optionClicked.barIndex == targetBarIndex)
        #expect(abs(optionClicked.alertSnappedPrice - 182.35) < 1e-6)

        // 5. Measuring ruler drag reports bar span & price delta, and Esc clears it
        var measureModel = model
        measureModel.activeTool = .measure(.ruler)
        canvas.model = measureModel
        let mStartIdx = max(frame.fromIndex + 4, frame.toIndex - 30)
        let mEndIdx = max(mStartIdx + 10, frame.toIndex - 10)
        let p0 = CGPoint(x: frame.x(forBarAt: mStartIdx), y: frame.y(forPrice: 180.00))
        let p1 = CGPoint(x: frame.x(forBarAt: mEndIdx), y: frame.y(forPrice: 185.00))
        canvas.simulateDrag(from: p0, to: p1, steps: 4)

        let completedTool = try #require(toolEvents.compactMap { $0 }.last)
        #expect(completedTool.isCompleted == true)
        let measurement = try #require(completedTool.measurement)
        #expect(measurement.barSpan == mEndIdx - mStartIdx)
        #expect(abs(measurement.priceChange - 5.0) < 0.1)

        #expect(canvas.simulateEscape() == true)
        #expect(toolEvents.last == .some(nil))

        // 6. Pinch/scroll zoom and drag pan report updated visible bar ranges
        canvas.model = model
        let initialCount = canvas.currentLayout.frame.visibleCount
        canvas.simulateMagnify(0.35, at: targetPoint)
        let zoomedRange = try #require(viewportEvents.last?.visibleRange)
        #expect(zoomedRange.count < initialCount)

        let midX = (frame.plot.minX + frame.plot.maxX) * 0.5
        let midY = (frame.plot.minY + frame.plot.maxY) * 0.5
        let panStart = CGPoint(x: midX, y: midY)
        let panEnd = CGPoint(x: midX + 120.0, y: midY)
        canvas.simulateDrag(from: panStart, to: panEnd, steps: 4)
        let pannedRange = try #require(viewportEvents.last?.visibleRange)
        #expect(pannedRange.lowerBound < zoomedRange.lowerBound)
    }

    @Test("Dense colliding price lines and axis tags never overlap across full, order, stage, and alert styles")
    func denseTagsNeverOverlapAcrossStyles() async throws {
        let data = try await loadCanonicalNVDA()
        let clusterPrices = [184.50, 184.45, 184.42, 184.40, 184.38, 184.35, 184.30]
        let clusteredLines: [ChartTaggedLine] = clusterPrices.enumerated().map { idx, px in
            ChartTaggedLine(
                id: "cluster-\(idx)",
                price: px,
                label: "Order \(idx) \u{00B7} \(KeelFormat.decimal(px, decimals: 2))",
                priceText: KeelFormat.decimal(px, decimals: 2),
                detailLine: "\(idx).0% away",
                tone: idx.isMultiple(of: 2) ? .buyOrder : .sellOrder,
                isDraggable: true,
                showsPendingDropButton: idx == 1
            )
        }

        for (style, size) in [
            (ChartStyle.full, CGSize(width: 960, height: 360)),
            (ChartStyle.order, CGSize(width: 424, height: 248)),
            (ChartStyle.stage, CGSize(width: 504, height: 232)),
            (ChartStyle.alert, CGSize(width: 476, height: 380))
        ] {
            let model = ChartCanvasModel(
                bars: data.bars5m,
                interval: .minute5,
                seriesMode: style == .stage ? .line : .candles,
                sessionLabels: englishSessionLabels,
                previousClose: 178.39,
                lastPrice: 184.39,
                countdownText: "2:15",
                lastRailBadgeText: "Last",
                lines: clusteredLines
            )
            let view = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: style)
            _ = try OffscreenRenderer.renderBitmap(view: view, size: size, appearance: .darkAqua)
            assertNoOverlappingTags(view.placedTags, context: "dense-\(style.rawValue)")
        }
    }

    @Test("A live tick reuses the static historical layer, invalidates only the last-bar and label region, changes zero historical candle pixels, and updates 16 tiles without delay")
    func liveTickChangesOnlyLastBarRegionAndUpdatesSixteenTilesFast() async throws {
        let data = try await loadCanonicalNVDA()

        // 1. Verify dirty-rect invalidation, static cache reuse, and pixel-level isolation on a full chart
        let (fullModel, fullSize) = buildStyleConfiguration(style: .full, data: data)
        let canvas = ChartCanvasView(
            frame: CGRect(origin: .zero, size: fullSize),
            model: fullModel,
            style: .full
        )

        let beforeBitmap = try OffscreenRenderer.renderBitmap(
            view: canvas,
            size: fullSize,
            appearance: .darkAqua,
            scale: 2.0
        )
        let initialStaticRebuilds = canvas.staticLayerRebuildCount
        #expect(initialStaticRebuilds == 1)

        // Apply a live tick inside the day's high/low range (`184.35 -> 184.72`, volume +12,000, countdown `2:59`)
        let oldLastY = try #require(canvas.currentOverlayPlan.lastPriceLineY)
        canvas.applyLiveTick(price: 184.72, volume: (data.bars5m.last?.volume ?? 800_000) + 12_000, countdownText: "2:59")
        let newLastY = try #require(canvas.currentOverlayPlan.lastPriceLineY)

        // Static historical layer cache must NOT have rebuilt, and `lastUpdateMode` must be `.incrementalTick`
        guard case .incrementalTick(let dirtyRects) = canvas.lastUpdateMode else {
            Issue.record("Expected incrementalTick update mode, got \(canvas.lastUpdateMode)")
            return
        }
        #expect(!dirtyRects.isEmpty)
        let totalArea = fullSize.width * fullSize.height
        let dirtyArea = dirtyRects.reduce(0.0) { $0 + ($1.width * $1.height) }
        #expect(
            dirtyArea < totalArea * 0.08,
            "Incremental tick dirty area (\(dirtyArea)) must be a small fraction of chart bounds (\(totalArea))"
        )

        // Render post-tick bitmap and verify static historical cache was reused (`staticLayerRebuildCount == 1`)
        let afterBitmap = try OffscreenRenderer.renderBitmap(
            view: canvas,
            size: fullSize,
            appearance: .darkAqua,
            scale: 2.0
        )
        #expect(canvas.staticLayerRebuildCount == initialStaticRebuilds)

        // Pixel-by-pixel check at 2x Retina:
        // Every historical pixel strictly left of `x(toIndex - 1) - 3 pt` (excluding the 2px horizontal dotted last-price hairline at oldLastY/newLastY) MUST be 100% identical!
        let frame = canvas.currentLayout.frame
        let historicalCutoffPt = frame.x(forBarAt: max(frame.fromIndex, frame.toIndex - 1)) - max(4.0, frame.barWidth)
        let historicalCutoffPx = Int((historicalCutoffPt * 2.0).rounded(.down))
        let oldLinePx = Int((Double(oldLastY) * 2.0).rounded())
        let newLinePx = Int((Double(newLastY) * 2.0).rounded())

        var unexpectedHistoricalPixelChanges = 0
        var lastBarAndLabelPixelChanges = 0

        let w = beforeBitmap.pixelsWide
        let h = beforeBitmap.pixelsHigh
        for py in 0..<h {
            let nearOldLine = abs(py - oldLinePx) <= 3
            let nearNewLine = abs(py - newLinePx) <= 3
            for px in 0..<w {
                if !pixelsEqual(beforeBitmap, afterBitmap, x: px, y: py) {
                    if px < historicalCutoffPx && !nearOldLine && !nearNewLine {
                        unexpectedHistoricalPixelChanges += 1
                    } else {
                        lastBarAndLabelPixelChanges += 1
                    }
                }
            }
        }

        #expect(
            unexpectedHistoricalPixelChanges == 0,
            "Zero historical candle/grid/MA pixels may change on a tick (found \(unexpectedHistoricalPixelChanges))"
        )
        #expect(lastBarAndLabelPixelChanges > 40, "The last bar and right-axis price/countdown label must visibly update")

        // Also check `.stage` where the last-price dotted line runs ONLY to the right of `nowX`:
        // 100% of pixels across the ENTIRE height left of `historicalCutoffPx` must be byte-for-byte identical!
        let (stageModel, stageSize) = buildStyleConfiguration(style: .stage, data: data)
        let stageCanvas = ChartCanvasView(frame: CGRect(origin: .zero, size: stageSize), model: stageModel, style: .stage)
        let stageBefore = try OffscreenRenderer.renderBitmap(view: stageCanvas, size: stageSize, appearance: .darkAqua, scale: 2.0)
        stageCanvas.applyLiveTick(price: 184.72, countdownText: "Regular \u{00B7} 1:52 PM")
        let stageAfter = try OffscreenRenderer.renderBitmap(view: stageCanvas, size: stageSize, appearance: .darkAqua, scale: 2.0)
        let stageFrame = stageCanvas.currentLayout.frame
        let stageCutoffPt = min(
            stageFrame.x(forBarAt: max(0, stageFrame.toIndex - 1)) - 2.0,
            stageFrame.x(forBarAt: stageFrame.toIndex) - 9.0
        )
        let stageCutoffPx = Int((stageCutoffPt * 2.0).rounded(.down))
        var stageLeftChanges = 0
        for py in 0..<stageBefore.pixelsHigh {
            for px in 0..<max(0, stageCutoffPx) {
                if !pixelsEqual(stageBefore, stageAfter, x: px, y: py) {
                    stageLeftChanges += 1
                }
            }
        }
        #expect(stageLeftChanges == 0, "Zero pixels left of the last bar segment may change on a stage tick")

        // 2. Benchmark 16 `.tile` charts ticking simultaneously (`PLAN.md` A12: "sixteen tiles update without a visible delay")
        let tileSize = CGSize(width: 270, height: 180)
        let (tileModel, _) = buildStyleConfiguration(style: .tile, data: data)
        let sixteenTiles: [ChartCanvasView] = (0..<16).map { _ in
            ChartCanvasView(
                frame: CGRect(origin: .zero, size: tileSize),
                model: tileModel,
                style: .tile
            )
        }
        // Prime static caches
        for tile in sixteenTiles {
            _ = try OffscreenRenderer.renderBitmap(view: tile, size: tileSize, appearance: .darkAqua, scale: 2.0)
        }

        // The time this thread worked: a busy machine must not decide the result.
        let startNanoseconds = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        for (idx, tile) in sixteenTiles.enumerated() {
            tile.applyLiveTick(price: 184.40 + Double(idx) * 0.02)
            if case .incrementalTick = tile.lastUpdateMode {
                // Expected fast path
            } else {
                Issue.record("Tile \(idx) fell back to full redraw on live tick")
            }
            #expect(tile.staticLayerRebuildCount == 1)
        }
        let elapsed = Duration.nanoseconds(Int64(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - startNanoseconds))
        #expect(elapsed < .milliseconds(100), "16-tile tick invalidation took too long: \(elapsed)")
    }

    // MARK: - Bitmap Pixel Helpers

    private func pixelsEqual(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, x: Int, y: Int) -> Bool {
        var pa: [Int] = [0, 0, 0, 0]
        var pb: [Int] = [0, 0, 0, 0]
        a.getPixel(&pa, atX: x, y: y)
        b.getPixel(&pb, atX: x, y: y)
        return pa[0] == pb[0] && pa[1] == pb[1] && pa[2] == pb[2] && pa[3] == pb[3]
    }

    private func countDifferingPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        let w = min(a.pixelsWide, b.pixelsWide)
        let h = min(a.pixelsHigh, b.pixelsHigh)
        var diff = 0
        for y in stride(from: 0, to: h, by: 2) {
            for x in stride(from: 0, to: w, by: 2) {
                if !pixelsEqual(a, b, x: x, y: y) {
                    diff += 1
                }
            }
        }
        return diff
    }

    // MARK: - The Stored Picture (N16)

    /// What changes in a chart that is on the screen, and what of it no key of the picture knew before A39.
    enum ChartChange: String, CaseIterable, CustomTestStringConvertible {
        case volumeOff, volumeOn, indicatorAdded, indicatorHigher, indicatorScale, largestVolume, macdOfLastBar, widerAxis, roomAtTheRight
        case averages, profileCaption, hollow, frozen, bands, range, tickInside

        var testDescription: String { rawValue }

        func change(_ model: inout ChartCanvasModel) {
            func withLastBar(close: Double? = nil, high: Double? = nil, volume: Int? = nil) {
                guard let bar = model.bars.last else { return }
                let end = close ?? bar.close
                model.bars[model.bars.count - 1] = Bar(
                    timestamp: bar.timestamp, open: bar.open, high: max(bar.high, high ?? end), low: min(bar.low, end), close: end,
                    volume: volume ?? bar.volume, tradeDayOffset: bar.tradeDayOffset
                )
                model.lastPrice = end
            }
            func line(_ scale: Double) -> ChartSubPaneIndicator {
                let values = model.bars.indices.map { Optional(sin(Double($0) / 5) * scale) }
                return .custom(lines: [ChartSubPaneSeries(id: "line", values: values)])
            }
            switch self {
            case .volumeOff: model.showsVolume = false
            case .volumeOn: model.showsVolume = true
            case .indicatorAdded: model.subPane = ChartSubPaneSpec(title: "RSI 14", indicator: .rsi())
            case .indicatorHigher: model.subPane?.height = 120
            case .indicatorScale: model.subPane = ChartSubPaneSpec(title: model.subPane?.title ?? "", indicator: line(9))
            case .largestVolume: withLastBar(volume: 9_000_000)
            case .macdOfLastBar: withLastBar(close: (model.bars.last?.close ?? 0) * 1.004)
            case .widerAxis: model.decimals = 4
            case .roomAtTheRight: model.gapRightBars = 14
            case .averages: model.averages = []
            case .profileCaption: model.volumeProfile = nil
            case .hollow: model.candleFillStyle = model.candleFillStyle == .hollow ? .filled : .hollow
            case .frozen: model.isFrozen.toggle()
            case .bands: model.showsSessionBands.toggle()
            case .range: model.visibleRange = 20...50
            case .tickInside: withLastBar(close: (model.bars.last?.close ?? 0) + 0.02)
            }
        }
    }

    private func chartOfOneHour(_ change: ChartChange) -> ChartCanvasModel {
        let end = Date(timeIntervalSince1970: 1_796_410_200)
        let bars = (0..<60).map { index in
            let middle = 184 + sin(Double(index) / 6) * 2
            return Bar(
                timestamp: end.addingTimeInterval(Double(index - 59) * 300), open: middle, high: middle + 0.4, low: middle - 0.4,
                close: middle + 0.1, volume: 100_000 + index * 1_000, tradeDayOffset: 0
            )
        }
        var model = ChartCanvasModel(bars: bars, interval: .minute5, decimals: 2, priceStep: 0.01, showsSessionBands: true, lastPrice: bars.last?.close)
        model.averages = [ChartAverageSpec(period: 20)]
        model.showsVolume = change != .volumeOn
        switch change {
        case .indicatorHigher, .indicatorScale, .macdOfLastBar:
            model.subPane = ChartSubPaneSpec(title: "MACD 12, 26, 9", indicator: .macd())
        case .profileCaption:
            model.volumeProfile = ChartVolumeProfileSpec(caption: "Volume at price")
        default: break
        }
        return model
    }

    @Test("N16: after any change the chart looks like a new chart of the same things", arguments: ChartChange.allCases, [ChartStyle.full, .tile])
    func pictureIsDrawnAgain(change: ChartChange, style: ChartStyle) throws {
        let size = CGSize(width: 520, height: 300)
        func picture(_ canvas: ChartCanvasView) throws -> NSBitmapImageRep {
            try OffscreenRenderer.renderBitmap(view: canvas, size: size, appearance: .darkAqua, scale: 1)
        }
        var model = chartOfOneHour(change)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: style)
        let before = try picture(canvas)
        change.change(&model)
        canvas.model = model
        let mode = canvas.lastUpdateMode
        let after = try picture(canvas)
        let fresh = try picture(ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: style))
        var wrong = 0, missed = 0
        for y in 0..<fresh.pixelsHigh {
            for x in 0..<fresh.pixelsWide {
                if !pixelsEqual(after, fresh, x: x, y: y) { wrong += 1 }
                // What a tick changes has to lie in the parts of the view that it asks to draw again.
                if case .incrementalTick(let rects) = mode, !pixelsEqual(before, fresh, x: x, y: y),
                   !rects.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: x, y: y)) }) { missed += 1 }
            }
        }
        #expect(wrong == 0, "\(wrong) points of the old picture are left")
        #expect(missed == 0, "\(missed) points change outside of what is drawn again")
    }

    @Test("A14: the price axis is as wide as its widest label; four digits need more than three", arguments: [ChartStyle.full, .tile, .order])
    func axisFitsFourDigitPrices(style: ChartStyle) {
        func layout(scale: Double) -> (axis: CGFloat, needed: CGFloat) {
            // 1:50 PM ET on Dec 4, 2026, and the 59 candles before it.
            let end = Date(timeIntervalSince1970: 1_796_410_200)
            let bars = (0..<60).map { index in
                let middle = (184 + sin(Double(index) / 6) * 2) * scale
                return Bar(
                    timestamp: end.addingTimeInterval(Double(index - 59) * 300), open: middle, high: middle + 0.4 * scale,
                    low: middle - 0.4 * scale, close: middle + 0.1 * scale, volume: 1_000, tradeDayOffset: 0
                )
            }
            let canvas = ChartCanvasView(
                model: ChartCanvasModel(bars: bars, interval: .minute5, decimals: 2, priceStep: 0.01, lastPrice: bars.last?.close),
                style: style
            )
            canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 340)
            let font = KeelTypography.systemFont(ofSize: 11, weight: .medium)
            let widest = bars.map(\.high).max() ?? 0
            return (
                canvas.currentLayout.priceAxisRect.width,
                KeelTypography.measureSingleLine(KeelFormat.decimal(widest, decimals: 2), font: font).width + 8
            )
        }
        let three = layout(scale: 1)
        let four = layout(scale: 34)
        #expect(three.axis >= three.needed)
        #expect(four.axis >= four.needed)
        #expect(four.axis >= three.axis)
    }

    @Test("The part of the chart the user scrolled to stays when older and newer bars join it; at the right edge the chart follows")
    func userViewportStays() {
        let size = CGSize(width: 900, height: 400)
        let start = Date(timeIntervalSince1970: 1_810_000_000)
        func bars(_ range: Range<Int>) -> [Bar] {
            range.map { index in
                let price = 50 + Double(index % 7)
                return Bar(
                    timestamp: start.addingTimeInterval(Double(index) * 300), open: price, high: price + 1, low: price - 1,
                    close: price + 0.5, volume: 100, interval: .minute5
                )
            }
        }
        func model(_ range: Range<Int>) -> ChartCanvasModel {
            let all = bars(range)
            return ChartCanvasModel(bars: all, interval: .minute5, visibleRange: 0...(all.count - 1))
        }
        func shown(_ canvas: ChartCanvasView) -> [Date] {
            let frame = canvas.currentLayout.frame
            return canvas.model.bars[frame.fromIndex...frame.toIndex].map(\.timestamp)
        }
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model(100..<200), style: .full, theme: .default)
        canvas.keepsUserViewport = true
        // Zoomed in on the left part.
        canvas.simulateMagnify(1.0, at: CGPoint(x: 40, y: 100))
        let chosen = shown(canvas)
        #expect(chosen.count < 100)
        #expect(chosen.last != canvas.model.bars.last?.timestamp)
        canvas.model = model(40..<200)
        #expect(shown(canvas) == chosen, "older bars came in front")
        canvas.model = model(40..<203)
        #expect(shown(canvas) == chosen, "newer bars came behind")

        canvas.resetViewport()
        canvas.model = model(40..<204)
        #expect(shown(canvas).count == 164, "after a reset the model says what is shown")

        canvas.simulateMagnify(1.0, at: CGPoint(x: canvas.currentLayout.frame.x(forBarAt: 163), y: 100))
        let count = shown(canvas).count
        #expect(shown(canvas).last == canvas.model.bars.last?.timestamp)
        canvas.model = model(40..<206)
        #expect(shown(canvas).count == count)
        #expect(shown(canvas).last == canvas.model.bars.last?.timestamp, "it goes along with the newest bar")
    }

    @Test("G07: a tool that is held stays on its candles when older ones join; on other candles it is let go")
    func heldToolStaysOnItsCandles() throws {
        func model(_ range: Range<Int>, _ interval: BarInterval = .minute5) -> ChartCanvasModel {
            let bars = range.map { index in
                let price = 50 + Double(index % 7)
                return Bar(
                    timestamp: Date(timeIntervalSince1970: 1_810_000_000 + Double(index * (interval.durationSeconds ?? 0))), open: price, high: price + 1,
                    low: price - 1, close: price + 0.5, volume: 100, interval: interval
                )
            }
            var model = ChartCanvasModel(bars: bars, interval: interval, visibleRange: 0...(bars.count - 1))
            model.activeTool = .measure(.ruler)
            return model
        }
        func held() throws -> (canvas: ChartCanvasView, end: CGPoint, times: [Date]) {
            let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 900, height: 400), model: model(100..<200), style: .full, theme: .default)
            canvas.keepsUserViewport = true
            canvas.simulateMagnify(1.0, at: CGPoint(x: 40, y: 100))
            let frame = canvas.currentLayout.frame
            let (from, to) = (frame.fromIndex + 5, frame.fromIndex + 20)
            let end = CGPoint(x: frame.x(forBarAt: to), y: 100)
            canvas.simulateDrag(from: CGPoint(x: frame.x(forBarAt: from), y: 200), to: end, releaseOnEnd: false)
            return (canvas, end, [from, to].map { canvas.model.bars[$0].timestamp })
        }
        func letGo(_ canvas: ChartCanvasView, at point: CGPoint) throws {
            canvas.mouseUp(with: try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0
            )))
        }

        let first = try held()
        var drawn: [Date]?
        first.canvas.onToolUpdate = { [canvas = first.canvas] event in
            guard let event, event.isCompleted else { return }
            drawn = [event.overlay.start, event.overlay.end].map { canvas.model.bars[$0.barIndex].timestamp }
        }
        first.canvas.model = model(40..<200)
        try letGo(first.canvas, at: first.end)
        #expect(drawn == first.times)

        let second = try held()
        var isCompleted = false
        second.canvas.onToolUpdate = { if $0?.isCompleted == true { isCompleted = true } }
        second.canvas.model = model(40..<200, .minute15)
        try letGo(second.canvas, at: second.end)
        #expect(!isCompleted)
    }

    @Test("A43: a move of the pointer draws its lines and the two axes and leaves the candles alone", arguments: [ChartStyle.full, .stage])
    func pointerLeavesTheChartAlone(style: ChartStyle) async throws {
        let data = try await loadCanonicalNVDA()
        let (model, size) = buildStyleConfiguration(style: style, data: data)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: style)
        func picture() throws -> NSBitmapImageRep {
            try OffscreenRenderer.renderBitmap(view: canvas, size: size, appearance: .darkAqua, scale: 1)
        }
        canvas.simulateHoverExit()
        let without = try picture()
        let rebuilt = canvas.staticLayerRebuildCount
        let plot = canvas.currentLayout.frame.plot
        let place = CGPoint(x: plot.x + plot.width * 0.4, y: plot.y + plot.height * 0.6)
        canvas.needsDisplay = false
        canvas.simulateHover(at: place)
        #expect(!canvas.needsDisplay)
        guard case .full(let x, let y?, _, _, _, _)? = canvas.currentOverlayPlan.crosshairGeometry?.kind else {
            Issue.record("no crosshair")
            return
        }
        let with = try picture()
        #expect(canvas.staticLayerRebuildCount == rebuilt)

        // Both lines are there, dashed, and nothing but them and the axes is another picture.
        let column = Int(ChartMath.pixelAligned(Double(x)) - 0.5), line = Int(ChartMath.pixelAligned(Double(y)) - 0.5)
        var onColumn = 0, onLine = 0, elsewhere = 0
        for py in 0..<with.pixelsHigh {
            for px in 0..<with.pixelsWide where !pixelsEqual(with, without, x: px, y: py) {
                if canvas.currentLayout.priceAxisRect.insetBy(dx: -4, dy: -4).contains(CGPoint(x: px, y: py))
                    || canvas.currentLayout.timeAxisRect.insetBy(dx: -4, dy: -4).contains(CGPoint(x: px, y: py)) { continue }
                if abs(px - column) <= 1 { onColumn += 1 } else if abs(py - line) <= 1 { onLine += 1 } else { elsewhere += 1 }
            }
        }
        #expect(onColumn > Int(plot.height * 0.3), "\(onColumn) points of the upright line")
        #expect(onLine > Int(plot.width * 0.3), "\(onLine) points of the level line")
        #expect(elsewhere == 0, "\(elsewhere) points beside the crosshair")

        canvas.simulateHover(at: CGPoint(x: place.x + 60, y: place.y - 40))
        #expect(!canvas.needsDisplay)
        canvas.simulateHoverExit()
        let gone = try picture()
        #expect(countDifferingPixels(gone, without) == 0)
    }

    @Test("A64: the pointer's price stands at the pointer and hides the word behind it; its time has the weekday; the last price stands on its line")
    func labelsOfTheAxes() async throws {
        let data = try await loadCanonicalNVDA()
        let (model, size) = buildStyleConfiguration(style: .full, data: data)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: .full)
        let frame = canvas.currentLayout.frame
        let last = try #require(canvas.placedTags.first { $0.id == "axis-last-price" })
        #expect(abs(last.frame.minY - (CGFloat(frame.y(forPrice: try #require(model.lastPrice))) - 9)) <= 1)

        let tick = try #require(frame.yTicks.first { $0.y > Double(last.frame.maxY) + 40 })
        let place = CGPoint(x: frame.x(forBarAt: frame.toIndex - 40), y: tick.y + 6)
        canvas.simulateHover(at: place)
        let price = try #require(canvas.placedTags.first { $0.id == "axis-crosshair-price" })
        #expect(abs(price.frame.midY - place.y) <= 0.5)
        #expect(!canvas.placedTags.contains { $0.category == .priceAxisTick && $0.text == tick.label })
        let time = try #require(canvas.placedTags.first { $0.id == "time-crosshair-pill" })
        #expect(time.frame.width >= 120 && time.frame.width < 170 && time.text.hasPrefix("Fri, Dec 4 \u{00B7} ") && time.text.contains("\u{2013}") && !time.text.hasSuffix("ET"), "\(time.text)")

        canvas.model = model.withDates(inLocale: "zh-Hans")
        canvas.simulateHover(at: place)
        let chinese = try #require(canvas.placedTags.first { $0.id == "time-crosshair-pill" })
        #expect(chinese.text.contains("12") && !chinese.text.contains("Dec") && !chinese.text.contains("Fri"), "\(chinese.text)")
    }

    @Test("A43: the same chart again draws nothing")
    func sameModelDrawsNothing() async throws {
        let data = try await loadCanonicalNVDA()
        let (model, size) = buildStyleConfiguration(style: .full, data: data)
        let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: .full)
        _ = try OffscreenRenderer.renderBitmap(view: canvas, size: size, appearance: .darkAqua, scale: 1)
        canvas.needsDisplay = false
        canvas.model = model
        #expect(!canvas.needsDisplay)
    }

    @Test("A75: the time to the close stands whole under the price, `78h 00m` on a weekend too", arguments: [ChartStyle.full, .tile])
    func longCountdownIsWhole(style: ChartStyle) async throws {
        let view = ChartCanvasView(
            frame: CGRect(x: 0, y: 0, width: 480, height: 300),
            model: ChartCanvasModel(
                bars: try await loadCanonicalNVDA().bars5m, interval: .day1, seriesMode: .candles, sessionLabels: englishSessionLabels,
                previousClose: 178.39, lastPrice: 184.39, countdownText: "78h 00m"
            ),
            style: style
        )
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        DrawnTextRecorder.start()
        view.cacheDisplay(in: view.bounds, to: picture)
        let text = try #require(DrawnTextRecorder.stop().first { $0.text == "78h 00m" })
        #expect(text.neededSize.width <= text.availableSize.width + 0.5)
    }
}
