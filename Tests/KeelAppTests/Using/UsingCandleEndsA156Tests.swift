import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A156: real-window checks of 1-hour candle labels, shared crosshairs, fill marks, live price, and order window.
@Suite("Using the app: candle ends across Trade, Charts, Peek, and Order Window (A156)", .serialized)
@MainActor
struct UsingCandleEndsA156Tests {
    private static let schedule = SessionSchedule.usEquities
    private static let fri = TradeDate(year: 2026, month: 12, day: 4)
    private static let thu = TradeDate(year: 2026, month: 12, day: 3)

    /// Hand-written 1-hour candles as a real IB Gateway returns them (never built with `candleEnd` or `BarGenerator`).
    private static func hand1hExtended(for day: TradeDate, throughHour: Int = 19) -> [Bar] {
        let prev = day.addingCalendarDays(-1)
        let starts = [21, 22, 23].map { prev.easternDate(hour: $0, minute: 0) }
            + (0...throughHour).map { day.easternDate(hour: $0, minute: 0) }
        return starts.enumerated().map { idx, ts in
            let base = 180.0 + Double(idx % 7) * 0.6
            return Bar(
                timestamp: ts,
                open: base,
                high: base + 1.2,
                low: base - 0.8,
                close: base + 0.4,
                volume: 50_000 + idx * 1_000,
                interval: .hour1,
                session: schedule.session(at: ts).rawValue
            )
        }
    }

    /// Hand-written regular-hours 1-hour candles (`9:30, 10:00, ..., 15:00`).
    private static func hand1hRegular(for day: TradeDate, throughHour: Int = 15) -> [Bar] {
        let starts = [day.easternDate(hour: 9, minute: 30)]
            + (10...throughHour).map { day.easternDate(hour: $0, minute: 0) }
        return starts.enumerated().map { idx, ts in
            let base = 180.0 + Double(idx) * 0.5
            return Bar(
                timestamp: ts,
                open: base,
                high: base + 1.1,
                low: base - 0.7,
                close: base + 0.3,
                volume: 60_000 + idx * 1_000,
                interval: .hour1,
                session: SessionKind.regular.rawValue
            )
        }
    }

    /// Hand-written 5-minute candles for Friday morning (9:00..11:55) so 9:45 is present.
    private static func hand5mExtended(for day: TradeDate) -> [Bar] {
        var out: [Bar] = []
        for minute in stride(from: 8 * 60, through: 13 * 60 + 50, by: 5) {
            let ts = day.easternDate(minuteOfDay: minute)
            let base = 182.0 + Double((minute / 5) % 10) * 0.25
            out.append(Bar(
                timestamp: ts,
                open: base,
                high: base + 0.5,
                low: base - 0.4,
                close: base + 0.1,
                volume: 10_000,
                interval: .minute5,
                session: schedule.session(at: ts).rawValue
            ))
        }
        return out
    }

    private static func seedBars(_ bars: [Bar], for symbol: String, interval: BarInterval, extendedHours: Bool, in store: KeelStore) {
        guard let contract = store.brokerContract(forSymbol: symbol) else { return }
        for isLive in [true, false] {
            let key = MarketBarSeriesKey(contract: contract, interval: interval, extendedHours: extendedHours, isLive: isLive)
            store.market.seriesStore.storeInitialBars(bars, for: key, asOf: store.clock.now)
        }
        store.market.notifyChanged()
    }

    private static func hoverBar(_ index: Int, on canvas: ChartCanvasView, in user: AppUser) async throws {
        let layout = canvas.currentLayout
        let local = CGPoint(
            x: CGFloat(layout.frame.x(forBarAt: index)),
            y: CGFloat(layout.frame.plot.minY + layout.frame.plot.height * 0.45)
        )
        let inWindow = canvas.convert(local, to: nil)
        let height = user.window.contentView?.bounds.height ?? user.window.frame.height
        try await user.hover(over: Spot.at(inWindow.x, height - inWindow.y))
    }

    private static func drawnStrings(of view: NSView) -> [String] {
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
        }
        return DrawnTextRecorder.stop().map(\.text)
    }

    private static func savePicture(_ view: NSView, name: String, store: KeelStore, window: NSWindow) async {
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine/a156", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)) != nil else { return }
        for (choice, appearance, suffix) in [
            (AppearanceThemeChoice.dark, NSAppearance.Name.darkAqua, "dark"),
            (AppearanceThemeChoice.light, NSAppearance.Name.aqua, "light")
        ] {
            try? await store.setTheme(choice)
            window.contentView?.layoutSubtreeIfNeeded()
            if let png = try? OffscreenRenderer.renderPNGData(view: view, appearance: appearance) {
                try? png.write(to: outDir.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
        try? await store.setTheme(.dark)
    }

    // MARK: - 1. Crosshair label on Trade (English and Simplified Chinese)

    @Test("Trade crosshair and readout show 9:00-10:00 AM and 10:00-11:00 AM for 1h extended (en & zh-Hans)", arguments: [
        AppLanguageChoice.english,
        AppLanguageChoice.simplifiedChinese
    ])
    func tradeCrosshairLabelAt900And1000(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            await user.press("2", .command)
            user.store.selectTradeChartInterval("1h")
            user.store.setTradeChartExtendedHours(true)
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.interval == .hour1 && !chart.model.bars.isEmpty })
            await user.store.market.settled()

            let bars = Self.hand1hExtended(for: Self.thu) + Self.hand1hExtended(for: Self.fri, throughHour: 13)
            Self.seedBars(bars, for: user.store.navigation.activeSymbol, interval: .hour1, extendedHours: true, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx9 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })
            let idx10 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 10 * 60) })

            let expected9 = "9:00\u{2013}10:00 AM"
            let expected10 = "10:00\u{2013}11:00 AM"

            try await Self.hoverBar(idx9, on: chart, in: user)
            let pill9 = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            let readout9 = try #require(user.controller.tradePageViewController.chartReadoutView.displayModel?.timeLabel)
            #expect(pill9.contains(expected9), "9:00 crosshair pill was '\(pill9)'")
            #expect(readout9.contains(expected9), "9:00 readout was '\(readout9)'")
            if language == .simplifiedChinese {
                // "US Eastern" prefix in zh-Hans (`ticket.when.time`)
                #expect(readout9.contains("\u{7F8E}\u{4E1C} \(expected9)"), "zh-Hans readout was '\(readout9)'")
            } else {
                await Self.savePicture(user.controller.workspaceRootView, name: "trade-1h-900", store: user.store, window: user.window)
            }

            try await Self.hoverBar(idx10, on: chart, in: user)
            let pill10 = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            let readout10 = try #require(user.controller.tradePageViewController.chartReadoutView.displayModel?.timeLabel)
            #expect(pill10.contains(expected10), "10:00 crosshair pill was '\(pill10)'")
            #expect(readout10.contains(expected10), "10:00 readout was '\(readout10)'")
            if language == .english {
                await Self.savePicture(user.controller.workspaceRootView, name: "trade-1h-1000", store: user.store, window: user.window)
            }

            // Regular hours only: 9:30-10:00 AM and 10:00-11:00 AM.
            user.store.setTradeChartExtendedHours(false)
            #expect(await user.waits { !user.store.tradeChartState.showExtendedHours })
            await user.store.market.settled()
            let regBars = Self.hand1hRegular(for: Self.thu) + Self.hand1hRegular(for: Self.fri, throughHour: 13)
            Self.seedBars(regBars, for: user.store.navigation.activeSymbol, interval: .hour1, extendedHours: false, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()
            let idx930 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })
            try await Self.hoverBar(idx930, on: chart, in: user)
            let pill930 = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            #expect(pill930.contains("9:30\u{2013}10:00 AM"), "Regular 9:30 pill was '\(pill930)'")
        }
    }

    // MARK: - 2. Shared crosshair of two tiles of Charts (5m and 1h, at 9:45)

    @Test("Charts shared crosshair: hovering 9:45 on a 5m tile links to the 9:00 candle on a 1h extended tile")
    func chartsSharedCrosshair5mAnd1hAt945() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("3", .command)
            user.store.selectChartsGridSet(id: "semis")
            user.store.setChartsIntervalSync(false)
            user.store.setChartsCrosshairSync(true)
            user.store.setTradeChartExtendedHours(true)
            await user.settle()

            let tiles = user.controller.chartsPageViewController.gridView.tileViews
            #expect(tiles.count >= 2)
            let sym5m = tiles[0].content.tile.symbol
            let sym1h = tiles[1].content.tile.symbol
            user.store.setChartsTileInterval(symbol: sym5m, interval: .minute5)
            user.store.setChartsTileInterval(symbol: sym1h, interval: .hour1)
            await user.store.market.settled()
            await user.settle()

            let bars5m = Self.hand5mExtended(for: Self.fri)
            let bars1h = Self.hand1hExtended(for: Self.thu) + Self.hand1hExtended(for: Self.fri, throughHour: 13)
            Self.seedBars(bars5m, for: sym5m, interval: .minute5, extendedHours: true, in: user.store)
            Self.seedBars(bars1h, for: sym1h, interval: .hour1, extendedHours: true, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let tile5m = try #require(user.controller.chartsPageViewController.gridView.tileView(of: sym5m))
            let tile1h = try #require(user.controller.chartsPageViewController.gridView.tileView(of: sym1h))
            let canvas5m = try #require(tile5m.canvas)
            let canvas1h = try #require(tile1h.canvas)

            let idx945 = try #require(canvas5m.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 45) })
            let idx900 = try #require(canvas1h.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })

            try await Self.hoverBar(idx945, on: canvas5m, in: user)
            #expect(tile5m.hoveredBar == idx945)
            #expect(tile1h.linkedBar == idx900, "1h tile linked crosshair at 9:45 must land on 9:00 bar (\(idx900)), got \(String(describing: tile1h.linkedBar))")
        }
    }

    // MARK: - 3. Mark of a fill of 9:45 on a 1h chart + pinned candle switching 5m -> 1h at 9:45

    @Test("Fill mark at 9:45 on a 1h extended chart lands on the 9:00 candle, and a 9:45 pin and drawing survive switching 5m to 1h")
    func fillMarkAndPinnedCandleAt945OnOneHourChart() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            user.store.setTradeChartExtendedHours(true)
            let bars1h = Self.hand1hExtended(for: Self.thu) + Self.hand1hExtended(for: Self.fri, throughHour: 13)
            let chart = user.controller.tradePageViewController.chartCanvasView

            // 3a. Pin 9:45 and draw a measure from 9:45 to 10:15 on 5m, switch to 1h extended -> both map onto 9:00 (and 10:00).
            user.store.selectTradeChartInterval("5m")
            #expect(await user.waits { chart.model.interval == .minute5 && !chart.model.bars.isEmpty })
            await user.store.market.settled()
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx945 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 45) })
            let local = CGPoint(
                x: CGFloat(chart.currentLayout.frame.x(forBarAt: idx945)),
                y: CGFloat(chart.currentLayout.frame.plot.minY + chart.currentLayout.frame.plot.height * 0.45)
            )
            let inWindow = chart.convert(local, to: nil)
            let height = user.window.contentView?.bounds.height ?? user.window.frame.height
            try await user.click(Spot.at(inWindow.x, height - inWindow.y))
            await user.store.market.settled()
            await user.settle()
            let pinnedIdx5m = try #require(chart.model.pinnedBar?.barIndex)
            #expect(EasternWallTime(date: chart.model.bars[pinnedIdx5m].timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 45))

            let idx1015AfterPin = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 10 * 60 + 15) })
            user.store.drawOnTradeChart(.measure(.ruler), from: (pinnedIdx5m, 182.0), to: (idx1015AfterPin, 183.0), of: chart.model.bars)
            await user.settle()

            user.store.selectTradeChartInterval("1h")
            #expect(await user.waits { chart.model.interval == .hour1 && !chart.model.bars.isEmpty })
            await user.store.market.settled()
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx900 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })
            let idx1000 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 10 * 60) })
            #expect(chart.model.pinnedBar?.barIndex == idx900, "Pinned 9:45 candle must map to 9:00 bar (\(idx900)) on 1h extended chart, got \(String(describing: chart.model.pinnedBar?.barIndex))")
            #expect(chart.model.toolOverlay?.start.barIndex == idx900)
            #expect(chart.model.toolOverlay?.end.barIndex == idx1000)

            // 3b. Fill mark of 9:45 on a 1h extended chart stage (PeekStageBuilder + PeekStageCanvasView in window).
            let idx900InBars1h = try #require(bars1h.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })
            let fillTime = Self.fri.easternDate(hour: 9, minute: 45)
            let stage = PeekStageBuilder.buildPriceStage(
                bars: bars1h,
                range: .fiveDays,
                mode: .line,
                interval: .hour1,
                levels: [
                    PeekStageLevelSpec(
                        id: "fill",
                        price: 181.25,
                        priceText: "181.25",
                        tone: .up,
                        label: "Bought \u{00D7} 100",
                        line2: "9:45 AM",
                        span: PeekLevelTimeSpan(from: PeekStageMoment(timestamp: fillTime), to: nil)
                    )
                ],
                markers: [
                    PeekStageMarkerSpec(
                        id: "mk-fill",
                        moment: PeekStageMoment(timestamp: fillTime),
                        price: 181.25,
                        tone: .up,
                        label: "Bought 9:45 AM"
                    )
                ],
                currentTradeDate: Self.fri
            )
            let marker = try #require(stage.markers.first { $0.id == "mk-fill" })
            let frame = try #require(stage.frame)
            let expectedX = ChartGeometry.snap(frame.x(forBarAt: idx900InBars1h), to: 0.1)
            #expect(abs(marker.x - expectedX) <= 0.2, "Fill marker X \(marker.x) should match 9:00 candle X \(expectedX)")
            let stageView = PeekStageCanvasView(stage: stage, theme: .default)
            stageView.frame = CGRect(x: 0, y: 0, width: 504, height: 232)
            let texts = Self.drawnStrings(of: stageView)
            #expect(texts.contains { $0.contains("Bought 9:45 AM") })
        }
    }

    // MARK: - 4. Live price at 9:45 on a 1h extended chart

    @Test("Live price at 9:45 updates the running 9:00 1h extended candle instead of declaring it behind")
    func livePriceAt945InOneHourExtended() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            user.store.selectTradeChartInterval("1h")
            user.store.setTradeChartExtendedHours(true)
            let sym = user.store.navigation.activeSymbol
            let chart = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { chart.model.interval == .hour1 && !chart.model.bars.isEmpty })
            await user.store.market.settled()
            let mon = TradeDate(year: 2026, month: 12, day: 7)
            let bars = Self.hand1hExtended(for: Self.fri) + Self.hand1hExtended(for: mon, throughHour: 9)
            let now945 = mon.easternDate(hour: 9, minute: 45)
            user.clock.setWallClock(to: now945)
            let contract = try #require(user.store.brokerContract(forSymbol: sym))
            let livePrice = 199.75
            await user.broker.setPriceOverride(livePrice, for: contract)
            await user.broker.stepTick()
            Self.seedBars(bars, for: sym, interval: .hour1, extendedHours: true, in: user.store)
            await user.settle()

            let lastBar = try #require(chart.model.bars.last)
            #expect(EasternWallTime(date: lastBar.timestamp) == EasternWallTime(calendarDate: mon, minuteOfDay: 9 * 60))
            #expect(abs(lastBar.close - livePrice) < 1e-6, "9:00 1h candle close should follow 9:45 live price \(livePrice), got \(lastBar.close)")
            let readout = try #require(user.controller.tradePageViewController.chartReadoutView.displayModel)
            #expect(readout.tagText == user.store.localizer.string("trade.latest"), "9:00 candle should be Latest at 9:45, got \(String(describing: readout.tagText))")
        }
    }

    // MARK: - 5. Label in the Order Window (English and Simplified Chinese)

    @Test("Order window chart shows 9:00-10:00 AM and 10:00-11:00 AM on 1h extended (en & zh-Hans)", arguments: [
        AppLanguageChoice.english,
        AppLanguageChoice.simplifiedChinese
    ])
    func orderWindowLabelAt900And1000(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            await user.settle()

            let orderLeft = user.controller.orderWindowSheetController.leftColumnView
            let orderCanvas = orderLeft.chartCanvasView
            let sym = user.store.navigation.activeSymbol
            // Cycle the order window chart's own interval button: 5m -> 15m -> 1h.
            user.window.contentView?.layoutSubtreeIfNeeded()
            let ivButton = try #require(user.sight.views(of: KeelButton.self, in: orderLeft).first as? KeelButton)
            let btnPt = ivButton.convert(CGPoint(x: ivButton.bounds.midX, y: ivButton.bounds.midY), to: nil)
            let winH = user.window.contentView?.bounds.height ?? user.window.frame.height
            let btnSpot = Spot.at(btnPt.x, winH - btnPt.y)
            try await user.click(btnSpot)
            try await user.click(btnSpot)
            #expect(await user.waits { orderCanvas.model.interval == .hour1 && !orderCanvas.model.bars.isEmpty })
            await user.store.market.settled()
            let bars = Self.hand1hExtended(for: Self.thu) + Self.hand1hExtended(for: Self.fri, throughHour: 13)
            Self.seedBars(bars, for: sym, interval: .hour1, extendedHours: true, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx9 = try #require(orderCanvas.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })
            let idx10 = try #require(orderCanvas.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 10 * 60) })

            let expected9 = "9:00\u{2013}10:00 AM"
            let expected10 = "10:00\u{2013}11:00 AM"

            try await Self.hoverBar(idx9, on: orderCanvas, in: user)
            let pill9 = try #require(orderCanvas.currentOverlayPlan.timeAxisPills.first?.primaryText)
            let header9 = Self.drawnStrings(of: orderLeft)
            #expect(pill9.contains(expected9), "Order chart 9:00 pill was '\(pill9)'")
            #expect(header9.contains { $0.contains(expected9) }, "Order chart header did not contain '\(expected9)'; drew \(header9)")

            try await Self.hoverBar(idx10, on: orderCanvas, in: user)
            let pill10 = try #require(orderCanvas.currentOverlayPlan.timeAxisPills.first?.primaryText)
            let header10 = Self.drawnStrings(of: orderLeft)
            #expect(pill10.contains(expected10), "Order chart 10:00 pill was '\(pill10)'")
            #expect(header10.contains { $0.contains(expected10) }, "Order chart header did not contain '\(expected10)'; drew \(header10)")
        }
    }
}
