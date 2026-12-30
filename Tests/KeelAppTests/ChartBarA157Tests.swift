import AppKit
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A157 — Trade chart bar four-group layout, readout clipping, and speed measurements.
@Suite("KeelApp A157 — Trade chart bar, readout, and speed", .serialized)
@MainActor
struct ChartBarA157Tests {
    private func visibleGlassBodies(in root: NSView) -> [KeelGlassBody] {
        guard !root.isHidden else { return [] }
        var found: [KeelGlassBody] = []
        if let body = root as? KeelGlassBody {
            found.append(body)
        }
        for sub in root.subviews {
            found.append(contentsOf: visibleGlassBodies(in: sub))
        }
        return found
    }

    @Test("Readout line leaves out items whole from the right across 1600..340 in EN and ZH with 6-digit prices and 9-digit volume")
    func readoutNeverDrawsAnyItemInPartAcrossWidthsAndLanguages() {
        let zhPrices = ["\u{5F00}", "\u{9AD8}", "\u{4F4E}", "\u{6536}"] // Open, High, Low, Close
        let configs: [(lang: String, priceLabels: [String], volLabel: String, timeLabel: String, tag: String)] = [
            ("en", ["O", "H", "L", "C"], "Vol", "Fri, Dec 4 \u{00B7} 1:50\u{2013}1:55 PM ET", "Latest"),
            ("zh", zhPrices, "\u{6210}\u{4EA4}\u{91CF}", "12\u{6708}4\u{65E5} \u{5468}\u{4E94} \u{00B7} 1:50\u{2013}1:55 PM ET", "\u{6700}\u{65B0}") // Volume, date, Latest
        ]

        for cfg in configs {
            let model = ChartReadoutDisplayModel(
                isPinned: false,
                tagText: cfg.tag,
                timeLabel: cfg.timeLabel,
                openText: "123,456.78",
                highText: "124,567.89",
                lowText: "122,345.67",
                closeText: "123,987.65",
                changeSummaryText: "\u{2212}1,234.56 (\u{2212}1.00%)",
                volumeText: "987,654,321",
                direction: -1,
                movingAverages: [
                    .init(period: 20, label: "MA 20", formattedValue: "123,400.12"),
                    .init(period: 50, label: "MA 50", formattedValue: "121,999.99")
                ]
            )
            let view = ChartReadoutView(displayModel: model, theme: .default)
            view.priceLabels = cfg.priceLabels
            view.volPrefixLabel = cfg.volLabel

            for width in stride(from: CGFloat(1_600), through: 340, by: -10) {
                view.frame = CGRect(x: 0, y: 0, width: width, height: ChartReadoutView.barHeight)
                DrawnTextRecorder.start()
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                }
                let drawn = DrawnTextRecorder.stop()
                for entry in drawn {
                    #expect(
                        entry.frame.maxX <= width - 8 + 1.0,
                        "[\(cfg.lang) w=\(Int(width))] '\(entry.text)' overflows right edge: frame=\(entry.frame) needed=\(entry.neededSize)"
                    )
                    #expect(
                        entry.neededSize.width <= entry.availableSize.width + 1.0,
                        "[\(cfg.lang) w=\(Int(width))] '\(entry.text)' drawn in part: needed=\(entry.neededSize.width) avail=\(entry.availableSize.width)"
                    )
                }
            }
        }
    }

    @Test("Trade chart bar has three separate glass bodies at 1440 with two equal 16 pt gaps and first group 10 pt from edge")
    func tradeBarHasThreeIsolatedGlassGroupsWith16PtGaps() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()

            let bar = user.controller.tradePageViewController.chartToolbarView
            bar.layoutSubtreeIfNeeded()
            let bodies = visibleGlassBodies(in: bar)
                .map { bar.convert($0.bounds, from: $0) }
                .sorted { $0.minX < $1.minX }
            #expect(bodies.count == 3, "Expected 3 separate glass bodies in Trade bar, got \(bodies.count): \(bodies)")
            if bodies.count == 3 {
                #expect(abs(bodies[0].minX - 10) <= 0.5, "First group minX=\(bodies[0].minX), expected 10")
                for i in 0..<2 {
                    let gap = bodies[i + 1].minX - bodies[i].maxX
                    #expect(abs(gap - 16) <= 0.5, "Gap \(i) = \(gap), expected 16")
                }
                for body in bodies {
                    #expect(abs(body.height - 24) <= 0.5, "Expected 24 pt height, got \(body.height)")
                }
            }
        }
    }

    // MARK: - Speed Harness (active only when `KEEL_A157_BENCH` is set)

    private static func flushWindow(_ window: NSWindow) {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
        CATransaction.flush()
    }

    @Test("Speed benchmark for Part 5 (Trade tick, Charts 9-tile tick, Pop-out window tick, Toolbar first draw)")
    func speedBenchmark() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A157_BENCH"], !outPath.isEmpty else {
            return
        }
        let clock = ContinuousClock()
        var lines: [String] = []

        // 1. Trade page: 15 ticks
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            await user.press("2", .command)
            await user.store.market.settled()
            await user.settle()
            Self.flushWindow(user.window)

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let base = user.store.quote(for: nvda)?.last ?? 184.40

            // Warm 1 tick
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: base + 0.01, bid: base, ask: base + 0.02, previousClose: 178.39, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            await user.settle()
            Self.flushWindow(user.window)

            var tradeDurations: [Double] = []
            for i in 1...15 {
                let px = base + Double(i) * 0.02
                let d = await clock.measure {
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 178.39, lastTradeTimestamp: user.clock.now))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    await user.settle()
                    Self.flushWindow(user.window)
                }
                tradeDurations.append(Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15)
            }
            let tradeMed = tradeDurations.sorted()[tradeDurations.count / 2]
            let tradeSum = tradeDurations.reduce(0, +)
            lines.append(String(format: "trade_tick_15_sum_ms=%.3f trade_tick_med_ms=%.3f", tradeSum, tradeMed))

            // 2. Charts page with 9 tiles ("mine" has 9 symbols)
            await user.press("3", .command)
            await user.store.market.settled()
            await user.settle()
            Self.flushWindow(user.window)
            let tileCount = user.controller.chartsPageViewController.gridView.tileViews.count

            var chartsDurations: [Double] = []
            for i in 1...15 {
                let px = base + 0.5 + Double(i) * 0.02
                let d = await clock.measure {
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 178.39, lastTradeTimestamp: user.clock.now))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    await user.settle()
                    Self.flushWindow(user.window)
                }
                chartsDurations.append(Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15)
            }
            let chartsMed = chartsDurations.sorted()[chartsDurations.count / 2]
            let chartsSum = chartsDurations.reduce(0, +)
            lines.append(String(format: "charts_%d_tick_15_sum_ms=%.3f charts_%d_tick_med_ms=%.3f", tileCount, chartsSum, tileCount, chartsMed))

            // 3. Pop-out chart window ("semis", 4 tiles) while Portfolio is shown
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.press("1", .command)
            await user.store.market.settled()
            await user.settle()
            let popCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let origPopWin = try #require(popCtrl.window)
            let popPane = try #require(user.controller.chartsPageViewController.popOutPanes["semis"])
            let hostWin = NSWindow(
                contentRect: CGRect(x: -20_000, y: -20_000, width: origPopWin.frame.width, height: origPopWin.frame.height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            WindowHeadChrome.attachEmptyUnifiedToolbar(to: hostWin, kind: "chart")
            hostWin.isReleasedWhenClosed = false
            hostWin.contentView = popPane
            AppUserStage.putOnStage(hostWin)
            defer {
                AppUserStage.takeOffStage(hostWin)
                hostWin.contentView = nil
                origPopWin.contentView = popPane
            }
            user.store.setChartsWindowSeen(true, setId: "semis")
            await user.settle()
            Self.flushWindow(hostWin)

            var popDurations: [Double] = []
            for i in 1...15 {
                let px = base + 1.0 + Double(i) * 0.02
                let d = await clock.measure {
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 178.39, lastTradeTimestamp: user.clock.now))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    user.controller.chartsPageViewController.syncFromStore()
                    Self.flushWindow(hostWin)
                }
                popDurations.append(Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15)
            }
            let popMed = popDurations.sorted()[popDurations.count / 2]
            let popSum = popDurations.reduce(0, +)
            lines.append(String(format: "popout_tick_15_sum_ms=%.3f popout_tick_med_ms=%.3f", popSum, popMed))

            // 4. First drawing of ChartToolbarView (20 fresh bars mounted in a defer:false window, median ms)
            await user.press("2", .command)
            await user.settle()
            let toolbarVM = await user.store.tradeChartViewModel().toolbar
            let barModel = ChartToolbarDisplayModel(toolbarVM)
            var firstDrawDurations: [Double] = []
            let barWin = NSWindow(
                contentRect: CGRect(x: -20_000, y: -20_000, width: 1_116, height: 60),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            barWin.isReleasedWhenClosed = false
            AppUserStage.putOnStage(barWin)
            defer { AppUserStage.takeOffStage(barWin) }
            for _ in 0..<20 {
                let d = clock.measure {
                    let freshBar = ChartToolbarView(store: user.store, theme: .default)
                    freshBar.frame = CGRect(x: 0, y: 0, width: 1_116, height: ChartToolbarView.barHeight)
                    freshBar.displayModel = barModel
                    barWin.contentView = freshBar
                    freshBar.layoutSubtreeIfNeeded()
                    freshBar.displayIfNeeded()
                    CATransaction.flush()
                    barWin.contentView = nil
                }
                firstDrawDurations.append(Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15)
            }
            let drawMed = firstDrawDurations.sorted()[firstDrawDurations.count / 2]
            lines.append(String(format: "toolbar_first_draw_med_ms=%.3f", drawMed))

            // 5. 1-glass vs 4-glass first drawing comparison (20 fresh containers each, median ms)
            @MainActor func measureGlassBodies(count: Int) -> Double {
                var times: [Double] = []
                for _ in 0..<20 {
                    let d = clock.measure {
                        let host = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 1_116, height: 34))
                        var x: CGFloat = 10
                        let widths: [CGFloat] = count == 1 ? [1_078] : [265, 395, 253, 117]
                        for w in widths {
                            let body = KeelGlassBody(cornerRadius: nil, tint: KeelTheme.default.glassBar, isInteractive: false, theme: .default)
                            body.frame = CGRect(x: x, y: 5, width: w, height: 24)
                            host.addSubview(body)
                            x += w + 16
                        }
                        barWin.contentView = host
                        host.layoutSubtreeIfNeeded()
                        host.displayIfNeeded()
                        CATransaction.flush()
                        barWin.contentView = nil
                    }
                    times.append(Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15)
                }
                return times.sorted()[times.count / 2]
            }
            let oneGlassMed = measureGlassBodies(count: 1)
            let fourGlassMed = measureGlassBodies(count: 4)
            lines.append(String(format: "glass_1_first_draw_med_ms=%.3f glass_4_first_draw_med_ms=%.3f", oneGlassMed, fourGlassMed))
        }

        let report = lines.joined(separator: "\n") + "\n"
        try Data(report.utf8).write(to: URL(fileURLWithPath: outPath))
    }

    // MARK: - Real Window Range, Zero-Jump Gestures, Keeping Range, and Replay

    @Test("Every range chosen by hand lights range + paired interval, warms MAs from first bar; drag/axis/wheel/pinch/+/-/Zoom clear range without jump; pin/tool/hover/symbol/resize/new-day/replay keep range")
    func eachRangeChosenByHandAndMovingClearsRangeWithoutJump() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()

            let page = user.controller.tradePageViewController
            let bar = page.chartToolbarView
            let canvas = page.chartCanvasView

            // 1. Choose every range by hand on the full bar and verify lit state, candle stretch, and MA warm-up.
            let expectedPairs: [(ChartRangeId, String, String)] = [
                (.fiveDays, "5 days, 30-minute candles", "30m"),
                (.oneMonth, "1 month, daily candles", "D"),
                (.threeMonths, "3 months, daily candles", "D"),
                (.yearToDate, "Year to date, daily candles", "D"),
                (.oneYear, "1 year, daily candles", "D"),
                (.fiveYears, "5 years, weekly candles", "W"),
                (.max, "All history, monthly candles", "M")
            ]
            for (rangeId, tip, expectedIv) in expectedPairs {
                try await user.click(.named(tip, in: ChartToolbarView.self))
                await user.store.market.settled()
                await user.settle()
                #expect(user.store.tradeChartState.instance().rangeId == rangeId, "Range \(rangeId) must be lit")
                #expect(user.store.tradeChartState.instance().intervalId == expectedIv, "Range \(rangeId) must pair with \(expectedIv)")
                #expect(!bar.rangeStripView.lens.isHidden, "Group 1 lens must be lit for \(rangeId)")
                #expect(!bar.pinnedStripView.lens.isHidden, "Group 2 lens must be lit for \(rangeId)")
                if rangeId == .fiveDays {
                    #expect(bar.pinnedStripView.isMoreSelected && bar.pinnedStripView.moreTitle == "30m")
                }
                let frame = canvas.currentLayout.frame
                #expect(frame.visibleCount >= 5, "Range \(rangeId) must draw candles")
                // MA curves start from the very first visible candle whenever history precedes the range start (5D, 1M, 3M, YTD, 1Y).
                if let ma = canvas.currentLayout.averages.first, !ma.values.isEmpty {
                    let firstVisible = frame.fromIndex
                    if firstVisible >= ma.spec.period, ma.values.indices.contains(firstVisible) {
                        #expect(ma.values[firstVisible] != nil, "MA \(ma.spec.period) should warm up from first visible candle on \(rangeId)")
                    }
                }
            }

            // 2. Clicking the lit interval while a range is lit puts ONLY the range out with zero jump.
            try await user.click(.named("1 year, daily candles", in: ChartToolbarView.self))
            await user.store.market.settled()
            await user.settle()
            @MainActor func threeCandleXs() -> [(Date, Double)] {
                let bars = canvas.model.bars
                let frame = canvas.currentLayout.frame
                let f = frame.fromIndex, t = frame.toIndex
                let m = (f + t) / 2
                return [f, m, t].compactMap { idx in
                    guard bars.indices.contains(idx) else { return nil }
                    return (bars[idx].timestamp, frame.x(forBarAt: idx))
                }
            }
            let beforeClickIv = threeCandleXs()
            try await user.click(.named("Day", in: ChartToolbarView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil)
            #expect(user.store.tradeChartState.instance().intervalId == "D")
            #expect(bar.rangeStripView.lens.isHidden)
            #expect(!bar.pinnedStripView.lens.isHidden)
            let afterClickIv = threeCandleXs()
            #expect(beforeClickIv.map(\.0) == afterClickIv.map(\.0))
            for (a, b) in zip(beforeClickIv, afterClickIv) {
                #expect(abs(a.1 - b.1) < 1.0, "Clicking lit interval jumped candle from \(a.1) to \(b.1)")
            }

            // 3. Helper to select 1Y, verify no jump on gesture, and confirm range goes out while D stays lit.
            @MainActor func reselect1Y() async throws {
                try await user.click(.named("1 year, daily candles", in: ChartToolbarView.self))
                await user.store.market.settled()
                await user.settle()
                #expect(user.store.tradeChartState.instance().rangeId == .oneYear)
            }

            // 3a. Drag candles (plot pan) clears range without jump and lets older candles load.
            try await reselect1Y()
            let preDrag = threeCandleXs()
            let barsBeforeDrag = canvas.model.bars.count
            try await user.drag(.view(canvas).part(0.5, 0.5), by: CGVector(dx: 60, dy: 0))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            // Check 3 candles shifted smoothly by the drag delta (~60 pt, no jump back to default viewport).
            for (ts, oldX) in preDrag {
                if let newIdx = canvas.model.bars.firstIndex(where: { $0.timestamp == ts }) {
                    let newX = canvas.currentLayout.frame.x(forBarAt: newIdx)
                    #expect(newX > oldX + 20 && newX < oldX + 120, "Pan jumped candle: oldX=\(oldX), newX=\(newX)")
                }
            }
            // Clicking the range after dragging restores the whole 1Y stretch.
            try await reselect1Y()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)
            let restored = threeCandleXs()
            #expect(restored.first?.0 == preDrag.first?.0 && restored.last?.0 == preDrag.last?.0)

            // Drag far right to reach left edge and verify older candles load once range clears.
            try await user.drag(.view(canvas).part(0.2, 0.5), by: CGVector(dx: 500, dy: 0))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil)
            #expect(canvas.model.bars.count >= barsBeforeDrag)

            // 3b. Drag time axis clears range without jump.
            try await reselect1Y()
            let preTimeAxis = canvas.currentLayout.frame.visibleCount
            let timeAxisY = (canvas.currentLayout.timeAxisRect.midY) / max(1, canvas.bounds.height)
            try await user.drag(.view(canvas).part(0.5, timeAxisY), by: CGVector(dx: 40, dy: 0))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            #expect(abs(canvas.currentLayout.frame.visibleCount - preTimeAxis) < preTimeAxis / 2)

            // 3c. Scroll wheel clears range without jump.
            try await reselect1Y()
            let preWheel = canvas.currentLayout.frame.visibleCount
            canvas.simulateScroll(deltaX: 0, deltaY: 40, at: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            #expect(canvas.currentLayout.frame.visibleCount != preWheel && abs(canvas.currentLayout.frame.visibleCount - preWheel) < preWheel / 2)

            // 3d. Pinch magnification clears range without jump.
            try await reselect1Y()
            let prePinch = canvas.currentLayout.frame.visibleCount
            canvas.simulateMagnify(0.2, at: CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            #expect(canvas.currentLayout.frame.visibleCount < prePinch)

            // 3e. + and - keys clear range without jump.
            try await reselect1Y()
            let prePlus = canvas.currentLayout.frame.visibleCount
            await user.press("+")
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            #expect(canvas.currentLayout.frame.visibleCount < prePlus && canvas.currentLayout.frame.visibleCount > prePlus / 2)

            try await reselect1Y()
            let preMinus = canvas.currentLayout.frame.visibleCount
            await user.press("-")
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")
            #expect(canvas.currentLayout.frame.visibleCount >= preMinus)

            // 3f. Right-click Zoom In and Zoom Out clear range.
            try await reselect1Y()
            try await user.rightClick(.view(canvas).part(0.4, 0.4))
            try await user.click(.row("Zoom In"))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")

            try await reselect1Y()
            try await user.rightClick(.view(canvas).part(0.4, 0.4))
            try await user.click(.row("Zoom Out"))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == nil && user.store.tradeChartState.instance().intervalId == "D")

            // 4. What KEEPS the range lit: crosshair hover, pinning a candle, tool/drawing, price-axis drag, symbol switch, resize, page switch, replay.
            try await reselect1Y()
            // Hover crosshair
            try await user.hover(over: .view(canvas).part(0.5, 0.5))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // Pin a candle
            try await user.click(.view(canvas).part(0.5, 0.5))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)
            await user.press(.escape)
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // Activate a tool (Ruler) & clear it
            try await user.click(.named("Measure", in: ChartToolbarView.self))
            try await user.click(.row("Ruler"))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)
            await user.press(.escape)
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // Price-axis drag keeps range lit
            let priceAxisX = canvas.currentLayout.priceAxisRect.midX / max(1, canvas.bounds.width)
            try await user.drag(.view(canvas).part(priceAxisX, 0.35), by: CGVector(dx: 0, dy: 40))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // Switch symbol keeps range lit
            try await user.click(.row("AAPL"))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.navigation.activeSymbol == "AAPL")
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // Resize window keeps range lit (both collapsed Range ▾ and full Range strip)
            user.window.setContentSize(NSSize(width: 1_120, height: 900))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)
            #expect(!bar.rangePullButton.isHidden && bar.rangePullButton.title == "1Y" && bar.rangePullButton.isTintedActive)
            user.window.setContentSize(NSSize(width: 1_440, height: 900))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // A new trade date moves the range stretch forward by one trading day while keeping the range lit.
            let oneMonthSpec = ChartRangeCatalog.spec(for: .oneMonth)
            let day1Start = oneMonthSpec.startTradeDate(endingAt: TradeDate(year: 2026, month: 12, day: 4), schedule: .usEquities)
            let day2Start = oneMonthSpec.startTradeDate(endingAt: TradeDate(year: 2026, month: 12, day: 7), schedule: .usEquities)
            #expect(day1Start == TradeDate(year: 2026, month: 11, day: 4))
            #expect(day2Start == TradeDate(year: 2026, month: 11, day: 7))

            // Switch page and back keeps range lit
            try await user.chooses("View", "Charts")
            await user.settle()
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear)

            // Click on lit range keeps it lit (no click leaves every choice dark)
            try await user.click(.named("1 year, daily candles", in: ChartToolbarView.self))
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .oneYear && user.store.tradeChartState.instance().intervalId == "D")

            // Replay: range ends with the replayed day
            try await user.click(.named("5 days, 30-minute candles", in: ChartToolbarView.self))
            await user.store.market.settled()
            await user.settle()
            try await user.click(.named("Analyst actions", in: ReplayTrackView.self))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .fiveDays)
            if let lastBar = canvas.model.bars.last {
                #expect(lastBar.timestamp <= user.store.replayEngine.moment.timestamp.addingTimeInterval(1_800))
            }
        }
    }

    // MARK: - Width Sweep 1600 down to 340 in EN & ZH with 0, 4, and all 17 pins + Live Open More

    @Test("Width sweep 1600..340 step 10 in EN & ZH with 0, 4, and all 17 pins: equal gaps, no overlap, exact giving-way order, D W M Q Y XOR bar/More")
    func widthSweep1600DownTo340EnglishAndChineseAllPinCounts() async throws {
        let allPinnableIds = ChartIntervalCatalog.all.filter(\.isPinnable).map(\.id)
        let pinSets: [(String, [String])] = [
            ("0-pins", []),
            ("4-pins", ChartIntervalCatalog.defaultPinnedIds),
            ("all-17-pins", allPinnableIds)
        ]

        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()

            let bar = user.controller.tradePageViewController.chartToolbarView

            for lang in [AppLanguageChoice.english, AppLanguageChoice.simplifiedChinese] {
                try await user.store.setLanguage(lang)
                await user.settle()
                let loc = user.store.localizer
                let expectedCalendar = ChartIntervalCatalog.fixedBarIds

                for (pinLabel, pins) in pinSets {
                    // Set exact pins
                    for existing in user.store.tradeChartState.pinnedIntervals {
                        user.store.togglePinnedChartInterval(existing)
                    }
                    for p in pins {
                        user.store.togglePinnedChartInterval(p)
                    }
                    user.store.selectTradeChartInterval("5m")
                    await user.settle()

                    // Open More popover so we verify the live open popover follows width changes too!
                    if user.store.overlays.popover?.id != TradeChartToolbarViewModel.intervalPopoverId {
                        bar.toggleIntervalPopover()
                        await user.settle()
                    }
                    let ivPop = try #require(user.controller.chartIntervalPopoverView)

                    var prevStage = -1
                    for width in stride(from: CGFloat(1_600), through: 340, by: -10) {
                        bar.frame = CGRect(x: 0, y: 0, width: width, height: ChartToolbarView.barHeight)
                        bar.needsLayout = true
                        bar.layoutSubtreeIfNeeded()

                        let plan = bar.currentLayoutPlan
                        let groups = bar.visibleGroupFrames
                        #expect(groups.count == 3)

                        // 1. No overlap, nothing cut, 24 pt height, 2 equal gaps.
                        for (gi, g) in groups.enumerated() {
                            #expect(g.minX >= 0 && g.maxX <= width + 0.5, "[\(lang) \(pinLabel) w=\(Int(width))] group \(gi) out of bounds: \(g)")
                            #expect(abs(g.height - 24) <= 0.5, "[\(lang) \(pinLabel) w=\(Int(width))] group \(gi) height=\(g.height)")
                        }
                        let gaps = (0..<2).map { groups[$0 + 1].minX - groups[$0].maxX }
                        for (gi, gap) in gaps.enumerated() {
                            #expect(gap >= 1.5, "[\(lang) \(pinLabel) w=\(Int(width))] overlap at gap \(gi): \(gap)")
                        }
                        #expect(abs(gaps[0] - gaps[1]) <= 0.5,
                                "[\(lang) \(pinLabel) w=\(Int(width))] unequal gaps: \(gaps)")
                        if plan.groupGap == 16 {
                            #expect(abs(groups[0].minX - 10) <= 0.5)
                            #expect(abs(gaps[0] - 16) <= 0.5)
                        }

                        // 2. Active interval always in sight.
                        let visibleIvIds = Set(bar.pinnedStripView.chips.map(\.id))
                        let activeVisible = visibleIvIds.contains("5m") || (bar.pinnedStripView.isMoreSelected && bar.pinnedStripView.moreTitle == ChartIntervalCatalog.spec(for: "5m").localizedShortLabel(using: loc))
                        #expect(activeVisible, "[\(lang) \(pinLabel) w=\(Int(width))] active interval 5m lost")

                        // 3. Monotonic giving-way order (never jumps backwards as width shrinks).
                        let stage: Int
                        if !plan.isRangeCollapsed { stage = 0 }
                        else if plan.visibleCalendarIds == ["D", "W", "M", "Q", "Y"] { stage = 1 }
                        else if plan.visibleCalendarIds == ["D", "W", "M"] { stage = 2 }
                        else if plan.visibleCalendarIds == ["D"] { stage = 3 }
                        else if !plan.isToolsCollapsed { stage = 4 }
                        else { stage = 5 + (pins.count - plan.visiblePinnedIds.count) }
                        #expect(stage >= prevStage, "[\(lang) \(pinLabel) w=\(Int(width))] stage went backward: \(prevStage) -> \(stage)")
                        prevStage = stage

                        // 4. Every one of D W M Q Y is in bar XOR in More (and live open ChartIntervalPopover matches!).
                        let inBar = Set(plan.visibleCalendarIds)
                        let inOverflow = Set(plan.calendarOverflowIds)
                        #expect(inBar.isDisjoint(with: inOverflow), "[\(lang) \(pinLabel) w=\(Int(width))] overlap bar vs More")
                        #expect(inBar.union(inOverflow) == Set(expectedCalendar), "[\(lang) \(pinLabel) w=\(Int(width))] missing calendar id")

                        let daysHeading = ChartIntervalGroupId.daysAndLonger.localizedTitle(using: loc)
                        let popDaysGroup = ivPop.groups.first { $0.title == daysHeading }
                        if inOverflow.isEmpty {
                            #expect(popDaysGroup == nil, "[\(lang) \(pinLabel) w=\(Int(width))] Days and Longer must be omitted when all 5 fit in bar")
                        } else {
                            let popDaysIds = popDaysGroup?.items.map(\.id) ?? []
                            #expect(popDaysIds == plan.calendarOverflowIds, "[\(lang) \(pinLabel) w=\(Int(width))] live More popover mismatch: \(popDaysIds) vs \(plan.calendarOverflowIds)")
                            #expect(popDaysGroup?.items.allSatisfy { !$0.isPinnable } == true, "Calendar items in More must have no pin star")
                        }

                        // 5. Check Chinese bar at 1440 (barW=1120) and narrow collapse (barW=820) with 4 pins (3 groups, A243).
                        if lang == .simplifiedChinese, pinLabel == "4-pins" {
                            if width == 1_120 {
                                #expect(!plan.isRangeCollapsed && !plan.isToolsCollapsed && plan.calendarOverflowIds.isEmpty,
                                        "ZH at barW=1120 (1440 window) should fit all 3 groups in full")
                            } else if width == 820 {
                                #expect(plan.isRangeCollapsed && !plan.isToolsCollapsed && plan.calendarOverflowIds.isEmpty,
                                        "ZH at barW=820 should collapse Range only")
                            }
                        }
                    }

                    user.store.closePopover()
                    await user.settle()
                }
            }
            try await user.store.setLanguage(.english)
        }
    }

    // MARK: - Part 5: Price Tick Does Zero Toolbar Work

    @Test("A price tick alone changes no toolbar button, runs no bar layout, and builds no menu")
    func priceTickDoesZeroToolbarWork() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()

            let bar = user.controller.tradePageViewController.chartToolbarView
            bar.layoutSubtreeIfNeeded()
            let syncsBefore = bar.controlSyncCount
            let layoutsBefore = bar.layoutComputeCount
            let menusBefore = bar.menuBuildCount

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let base = user.store.quote(for: nvda)?.last ?? 184.40
            for i in 1...15 {
                let px = base + Double(i) * 0.03
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 178.39, lastTradeTimestamp: user.clock.now))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                await user.settle()
                bar.layoutSubtreeIfNeeded()
            }

            #expect(bar.controlSyncCount == syncsBefore, "Price ticks must not sync toolbar controls (\(bar.controlSyncCount - syncsBefore))")
            #expect(bar.layoutComputeCount == layoutsBefore, "Price ticks must not re-layout toolbar (\(bar.layoutComputeCount - layoutsBefore))")
            #expect(bar.menuBuildCount == menusBefore, "Price ticks must not build menus (\(bar.menuBuildCount - menusBefore))")
        }
    }

    // MARK: - Non-Trade Surfaces Stay Unchanged Until A186

    @Test("Charts page, tiles, pop-out window, Order window, Peek preview, and New Alert stay identical to pre-A157 even with a range active on Trade")
    func nonTradeSurfacesStayUnchangedUntilA186() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()

            // Activate a range on Trade (`5D` -> 30m)
            try await user.click(.named("5 days, 30-minute candles", in: ChartToolbarView.self))
            await user.store.market.settled()
            await user.settle()
            #expect(user.store.tradeChartState.instance().rangeId == .fiveDays)

            // 1. Charts page uses `D 1m 5m 15m 1h` (`A186`) and keeps its own 5m interval (no Trade range leak).
            try await user.chooses("View", "Charts")
            await user.store.market.settled()
            await user.settle()
            let chartsVC = user.controller.chartsPageViewController
            #expect(chartsVC.intervalSegments.segments.map(\.title) == ["D", "1m", "5m", "15m", "1h"])
            #expect(chartsVC.intervalSegments.selectedId == "5m")
            #expect(chartsVC.viewModel.activeToolbarRange == nil)
            #expect(!chartsVC.gridView.tileViews.isEmpty)
            // Pop-out window of a set keeps exact same controls and never inherits Trade's range.
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            let popPane = try #require(chartsVC.popOutPanes["semis"])
            #expect(!popPane.gridView.tileViews.isEmpty)

            // 2. Order Window keeps its own chart interval (`5m`, never Trade's `5D` range).
            try await user.chooses("View", "Trade")
            await user.settle()
            try await user.click(.named("Buy", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let orderChart = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            let orderIvTitle = user.sight.views(of: KeelButton.self, in: orderChart).compactMap { ($0 as? KeelButton)?.title }
            #expect(orderIvTitle.contains("5m") || orderIvTitle.contains("D"), "Expected Order chart button without Trade's range, got \(orderIvTitle)")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderLeftChartAndBookView.self)))

            // 3. Peek stock preview keeps `1D 5D 1M 1Y` range strip untouched.
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))
            for lbl in ["1D", "5D", "1M", "1Y"] {
                #expect(await user.nowSees(.named(lbl, in: PeekHeaderAndTabsView.self)), "Peek missing \(lbl)")
            }
            await user.press(.space)
            #expect(await user.nowMisses(.kind(PeekHeaderAndTabsView.self)))

            // 4. New Alert window stays untouched.
            try await user.click(.named("Alert\u{2026}", in: TradeQuoteHeaderView.self))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))
        }
    }

    // MARK: - Narrow Clear Visibility, Keyboard Arrows on More, and Live Range Popover Widening

    @Test("Clear stays hidden at bar width 480 when opening and closing every popover and menu (both started narrow and narrowed from wide)")
    func clearButtonStaysHiddenAndNeverOverlapsGroupsAt480WhenPopoversAndMenusOpen() async throws {
        @MainActor func assertClearHiddenAndDisjoint(_ bar: ChartToolbarView, _ label: String) {
            #expect(bar.clearToolButton.isHidden, "[\(label)] Clear must stay hidden when bar is 480 wide")
            let visibleFrames = bar.subviews.filter { !$0.isHidden }.map(\.frame)
            #expect(visibleFrames.count == 3, "[\(label)] Expected 3 visible group subviews, got \(visibleFrames.count): \(visibleFrames)")
            for i in 0..<visibleFrames.count {
                for j in (i + 1)..<visibleFrames.count {
                    #expect(!visibleFrames[i].intersects(visibleFrames[j]), "[\(label)] Visible frames \(i) and \(j) meet: \(visibleFrames[i]) vs \(visibleFrames[j])")
                }
            }
        }

        @MainActor func exerciseAllPopoversAndMenus(user: AppUser, bar: ChartToolbarView, prefix: String) async {
            assertClearHiddenAndDisjoint(bar, "\(prefix)-initial")

            // Range popover
            bar.toggleRangePopover()
            await user.settle()
            assertClearHiddenAndDisjoint(bar, "\(prefix)-range-open")
            user.store.closePopover()
            await user.settle()
            assertClearHiddenAndDisjoint(bar, "\(prefix)-range-closed")

            // More popover
            bar.toggleIntervalPopover()
            await user.settle()
            assertClearHiddenAndDisjoint(bar, "\(prefix)-more-open")
            user.store.closePopover()
            await user.settle()
            assertClearHiddenAndDisjoint(bar, "\(prefix)-more-closed")

            // Tools menu (and individual tool menus)
            let menus: [(String, @MainActor () -> Void)] = [
                ("tools", { bar.presentToolsMenu() }),
                ("indicators", { bar.presentIndicatorsMenu() }),
                ("measure", { bar.presentMeasureMenu() }),
                ("patterns", { bar.presentPatternsMenu() })
            ]
            for (name, present) in menus {
                present()
                await user.settle()
                assertClearHiddenAndDisjoint(bar, "\(prefix)-\(name)-open")
                user.store.presentContextMenu(nil)
                await user.settle()
                assertClearHiddenAndDisjoint(bar, "\(prefix)-\(name)-closed")
            }
        }

        // The preview lies over the page and no longer narrows it (A225): the window itself makes the bar 480 wide, and the
        // preview, open over it, changes nothing of the bar.
        @MainActor func narrowsBar(_ user: AppUser, _ bar: ChartToolbarView) async {
            let besideBar = user.window.contentLayoutRect.width - bar.bounds.width
            user.window.setContentSize(NSSize(width: 480 + besideBar, height: 900))
            await user.settle()
        }

        // Case 1: Bar starts wide (Clear visible with non-zero frame), then narrows to 480 wide (with 7 pins so Clear has no leftover room).
        try await AppUser.opensKeel(width: 1_600, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            for id in ["2m", "3m", "10m"] { user.store.togglePinnedChartInterval(id) }
            await user.store.market.settled()
            await user.settle()

            let bar = user.controller.tradePageViewController.chartToolbarView
            user.store.setTradeChartTool(.measure(.ruler))
            await user.settle()
            #expect(!bar.clearToolButton.isHidden, "Clear should be visible while bar is wide")
            #expect(bar.clearToolButton.frame.width > 0)

            await user.press(.space)
            await narrowsBar(user, bar)
            #expect(abs(bar.bounds.width - 480) <= 1, "Expected bar width 480, got \(bar.bounds.width)")

            await exerciseAllPopoversAndMenus(user: user, bar: bar, prefix: "was-wide")
        }

        // Case 2: Bar starts at 480 wide with tool activated while already narrow (with 7 pins so Clear has no leftover room).
        try await AppUser.opensKeel(width: 1_600, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            for id in ["2m", "3m", "10m"] { user.store.togglePinnedChartInterval(id) }
            await user.store.market.settled()
            await user.settle()
            let bar = user.controller.tradePageViewController.chartToolbarView
            await narrowsBar(user, bar)
            await user.press(.space)
            await user.settle()

            #expect(abs(bar.bounds.width - 480) <= 1, "Expected bar width 480, got \(bar.bounds.width)")
            user.store.setTradeChartTool(.measure(.ruler))
            await user.settle()

            await exerciseAllPopoversAndMenus(user: user, bar: bar, prefix: "started-narrow")
        }
    }

    @Test("Right arrow on More does nothing and Left arrow returns to last available chip (both when More is lit and when keyboard is on More)")
    func keyboardArrowsOnMoreNeverJumpToFirstChipAndLeftReturnsToLastAvailable() async throws {
        try await AppUser.opensKeel(width: 1_440, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.store.market.settled()
            await user.settle()

            let bar = user.controller.tradePageViewController.chartToolbarView
            let strip = bar.pinnedStripView

            // Part A: More is lit with unpinned interval 30m.
            user.store.selectTradeChartInterval("30m")
            await user.store.market.settled()
            await user.settle()
            #expect(strip.isMoreSelected && strip.moreTitle == "30m")
            #expect(user.window.makeFirstResponder(strip))

            await user.press(.right)
            #expect(user.store.tradeChartState.instance().intervalId == "30m", "Right arrow with More lit must not jump to first chip")
            #expect(strip.isMoreSelected)

            await user.press(.left)
            #expect(user.store.tradeChartState.instance().intervalId == "1h", "Left arrow with More lit must move to last available chip (1h)")
            #expect(!strip.isMoreSelected)

            // Part B: Keyboard stepped right onto More while 1h (last chip) is lit.
            #expect(user.window.makeFirstResponder(strip))
            await user.press(.right) // moves keyboard onto More
            #expect(user.store.tradeChartState.instance().intervalId == "1h")
            await user.press(.right) // Right on More must do nothing (not jump to D)
            #expect(user.store.tradeChartState.instance().intervalId == "1h")
            await user.press(.space) // confirms keyboard is still on More
            #expect(user.store.overlays.popover?.id == TradeChartToolbarViewModel.intervalPopoverId)
            user.store.closePopover()
            await user.settle()

            #expect(user.window.makeFirstResponder(strip))
            await user.press(.right) // keyboard back onto More
            await user.press(.left) // Left returns to last available chip (1h)
            #expect(user.store.tradeChartState.instance().intervalId == "1h")
            await user.press(.space) // no longer on More, so Space does not open More
            #expect(user.store.overlays.popover == nil)
            await user.press(.left) // next Left moves from 1h to 15m
            #expect(user.store.tradeChartState.instance().intervalId == "15m")
        }

        // Part C: Last chip unavailable -> Left from More skips unavailable chip to last available chip.
        let strip = CompactPinnedIntervalsView(theme: .default)
        strip.frame = CGRect(x: 0, y: 0, width: 220, height: ChartButtonLook.height)
        var picked: [String] = []
        strip.onSelectInterval = { picked.append($0) }
        func keyEvent(_ code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code
            ))
        }

        strip.apply(
            chips: [
                ChartPinnedChipDisplayItem(id: "D", shortLabel: "D", tooltip: "Day", isSelected: false, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5 min", isSelected: false, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "1h", shortLabel: "1h", tooltip: "1 hour", isSelected: false, isAvailable: false)
            ],
            moreTitle: "30m",
            isMoreSelected: true,
            moreAccessibilityLabel: "30 minutes, More"
        )
        strip.keyDown(with: try keyEvent(124)) // Right with More lit
        #expect(picked.isEmpty, "Right with More lit must not select any chip")
        strip.keyDown(with: try keyEvent(123)) // Left with More lit
        #expect(picked == ["5m"], "Left with More lit must select last available chip (5m), got \(picked)")

        picked.removeAll()
        strip.apply(
            chips: [
                ChartPinnedChipDisplayItem(id: "D", shortLabel: "D", tooltip: "Day", isSelected: false, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5 min", isSelected: true, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "1h", shortLabel: "1h", tooltip: "1 hour", isSelected: false, isAvailable: false)
            ],
            moreTitle: "More",
            isMoreSelected: false,
            moreAccessibilityLabel: "More"
        )
        strip.keyDown(with: try keyEvent(124)) // Right past last available chip -> keyboard on More
        strip.keyDown(with: try keyEvent(124)) // Right on More -> does nothing
        #expect(picked.isEmpty)
        strip.keyDown(with: try keyEvent(123)) // Left from keyboard-on-More -> last available chip (5m)
        #expect(picked == ["5m"], "Left from keyboard on More must select last available chip (5m), got \(picked)")
    }

    @Test("Widening the window live across 30 steps with Range popover open causes no second layout in the same pass, no flash, and leaves no popover behind")
    func wideningWindowWithRangePopoverOpen30LiveStepsHasNoDoubleLayoutFlashOrOrphan() async throws {
        try await AppUser.opensKeel(width: 1_220, height: 900) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.store.market.settled()
            await user.settle()

            let root = try #require(user.window.contentView)
            let bar = user.controller.tradePageViewController.chartToolbarView
            #expect(bar.currentLayoutPlan.isRangeCollapsed, "Range should be collapsed at 1220")

            bar.toggleRangePopover()
            await user.settle()
            #expect(user.controller.chartRangePopoverView != nil)
            #expect(user.store.overlays.popover?.id == TradeChartToolbarViewModel.rangePopoverId)

            var dirtiedRootNeedsLayoutInLayout = 0
            var reentrantSyncInLayout = 0
            var removedPopoverInLayout = 0
            var flashFrames = 0
            var detachedPlacements = 0

            let originalHandler = bar.onLayoutPlanChanged
            bar.onLayoutPlanChanged = { plan in
                let hadPop = user.controller.chartRangePopoverView != nil
                let syncsBefore = bar.controlSyncCount
                originalHandler?(plan)
                if root.needsLayout { dirtiedRootNeedsLayoutInLayout += 1 }
                if bar.controlSyncCount > syncsBefore { reentrantSyncInLayout += 1 }
                if hadPop && user.controller.chartRangePopoverView == nil { removedPopoverInLayout += 1 }
            }
            defer { bar.onLayoutPlanChanged = originalHandler }

            for step in 1...30 {
                let nextW = 1_220 + CGFloat(step) * 10
                let popBefore = user.controller.chartRangePopoverView
                let frameBefore = popBefore?.frame

                user.window.setContentSize(NSSize(width: nextW, height: 900))
                user.window.layoutIfNeeded()
                user.window.displayIfNeeded()
                CATransaction.flush()

                if !bar.currentLayoutPlan.isRangeCollapsed,
                   let pop = user.controller.chartRangePopoverView,
                   !pop.isHidden {
                    flashFrames += 1
                }
                if let popBefore, popBefore.superview == nil, popBefore.frame != frameBefore {
                    detachedPlacements += 1
                }

                await user.settle()
            }

            #expect(!bar.currentLayoutPlan.isRangeCollapsed, "Range should be expanded at 1520")
            #expect(user.controller.chartRangePopoverView == nil, "Range popover left behind after widening")
            #expect(user.store.overlays.popover == nil, "Popover overlay state left open after widening")
            let remainingPopovers = root.subviews.filter { $0 is ChartRangePopover }
            #expect(remainingPopovers.isEmpty, "Orphan ChartRangePopover subview left in rootView")
            #expect(dirtiedRootNeedsLayoutInLayout == 0, "layoutWorkspace/rootView dirtied needsLayout inside layout() \(dirtiedRootNeedsLayoutInLayout)x (triggers second layout in same pass)")
            #expect(reentrantSyncInLayout == 0, "handleChartToolbarLayoutChanged triggered re-entrant syncControls() inside layout() \(reentrantSyncInLayout)x")
            #expect(removedPopoverInLayout == 0, "handleChartToolbarLayoutChanged removed popover subview synchronously inside layout() \(removedPopoverInLayout)x")
            #expect(flashFrames == 0, "Visible Range popover flashed while Range strip was already expanded (\(flashFrames) frames)")
            #expect(detachedPlacements == 0, "Detached ChartRangePopover received place() inside layoutWorkspace() (\(detachedPlacements)x)")
        }
    }

    // MARK: - Live GlassCamera Picture Capture (Active Only When `KEEL_A157_PICTURES` Is Set)

    @Test("Capture dark & light EN + ZH live GlassCamera photographs for visual inspection")
    func captureA157ReviewPictures() async throws {
        guard let dirPath = ProcessInfo.processInfo.environment["KEEL_A157_PICTURES"], !dirPath.isEmpty else {
            return
        }
        let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        @MainActor func snap(_ view: NSView, _ name: String, settled: Bool = true) throws {
            let atTime: CFTimeInterval? = settled ? CACurrentMediaTime() + 0.6 : nil
            let shot = try #require(GlassCamera.photo(view, scale: 2, at: atTime), "GlassCamera failed for \(name)")
            try shot.write(to: dir.appendingPathComponent("\(name).png"))
        }

        // Capture dark & light EN, plus dark ZH
        let modes: [(String, AppearanceThemeChoice, AppLanguageChoice)] = [
            ("dark-en", .dark, .english),
            ("light-en", .light, .english),
            ("dark-zh", .dark, .simplifiedChinese)
        ]

        for (tag, themePref, lang) in modes {
            try await AppUser.opensKeel(width: 1_440, height: 900) { user in
                user.marketMoves = false
                try await user.store.setTheme(themePref)
                try await user.store.setLanguage(lang)
                await user.press("2", .command)
                await user.store.market.settled()
                await user.settle()

                let root = try #require(user.window.contentView)
                let bar = user.controller.tradePageViewController.chartToolbarView

                // 1. Full bar at 1440
                try snap(root, "trade-full-\(tag)")

                // 2. Pressed lens live GlassCamera photograph (holding down on 5m in Group 2, right-side-up on root)
                let pressPt = bar.pinnedStripView.convert(CGPoint(x: bar.pinnedStripView.bounds.width * 0.62, y: bar.pinnedStripView.bounds.midY), to: nil)
                if let down = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: pressPt, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                    context: nil, eventNumber: 10, clickCount: 1, pressure: 1
                ) {
                    bar.pinnedStripView.mouseDown(with: down)
                    try snap(root, "trade-press-\(tag)", settled: false)
                    if let up = NSEvent.mouseEvent(
                        with: .leftMouseUp, location: pressPt, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                        context: nil, eventNumber: 11, clickCount: 1, pressure: 0
                    ) {
                        bar.pinnedStripView.mouseUp(with: up)
                    }
                    bar.pinnedStripView.mouseExited(with: down)
                }
                user.store.selectTradeChartInterval("5m")
                await user.store.market.settled()
                await user.settle()

                // 3. Ranges: 1M and 5D
                user.store.selectTradeChartRange(.oneMonth)
                await user.store.market.settled()
                await user.settle()
                try snap(root, "trade-range-1m-\(tag)")

                user.store.selectTradeChartRange(.fiveDays)
                await user.store.market.settled()
                await user.settle()
                try snap(root, "trade-range-5d-\(tag)")

                // 4. Month, Quarter, Year candles
                for (iv, label) in [("M", "month"), ("Q", "quarter"), ("Y", "year")] {
                    user.store.selectTradeChartInterval(iv)
                    await user.store.market.settled()
                    await user.settle()
                    try snap(root, "trade-\(label)-\(tag)")
                }

                // 5. More popover under full bar (no Days and Longer)
                user.store.selectTradeChartInterval("5m")
                await user.store.market.settled()
                await user.settle()
                bar.toggleIntervalPopover()
                await user.settle()
                try snap(root, "pop-more-full-\(tag)")
                user.store.closePopover()
                await user.settle()

                // 6. Giving way steps: 1280 (Step 1), 1190 (Step 2a), 1120 (Step 2b), 1070 (Step 2c), 1000 (Step 3), 1440 docked (Step 4a), 1280 docked (Step 4d)
                for (w, label) in [(CGFloat(1_280), "1280"), (CGFloat(1_190), "step2a"), (CGFloat(1_120), "step2b"), (CGFloat(1_070), "step2c"), (CGFloat(1_000), "step3")] {
                    user.window.setContentSize(NSSize(width: w, height: 900))
                    await user.settle()
                    try snap(root, "trade-\(label)-\(tag)")
                    if label == "1280" {
                        bar.toggleRangePopover()
                        await user.settle()
                        try snap(root, "pop-range-\(tag)")
                        user.store.closePopover()
                        await user.settle()
                    }
                    if label == "step3" {
                        bar.toggleIntervalPopover()
                        await user.settle()
                        try snap(root, "pop-more-narrow-\(tag)")
                        user.store.closePopover()
                        await user.settle()
                    }
                }

                // Docked preview at 1440 (Step 4a) and 1280 (Step 4d)
                user.window.setContentSize(NSSize(width: 1_440, height: 900))
                await user.settle()
                await user.press(.space)
                await user.settle()
                try snap(root, "trade-docked-1440-\(tag)")
                user.window.setContentSize(NSSize(width: 1_280, height: 900))
                await user.settle()
                try snap(root, "trade-docked-1280-\(tag)")
                await user.press(.space)
                user.window.setContentSize(NSSize(width: 1_440, height: 900))
                await user.settle()

                // 7. Untouched surfaces (EN dark & light): Charts, Pop-out chart window, Order Window
                if lang == .english {
                    await user.press("3", .command)
                    await user.store.market.settled()
                    await user.settle()
                    try snap(root, "charts-\(tag)")

                    await user.press("2", .command)
                    await user.settle()
                    await user.press("b")
                    await user.settle()
                    try snap(root, "order-\(tag)")
                    await user.press(.escape)
                    await user.settle()
                }
            }
        }
    }
}
