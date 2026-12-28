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

    /// Hand-written candles of half an hour, of which the chart makes its hours: from 9:00 PM of the evening before to the one at `through`.
    private static func halfHours(for day: TradeDate, through: Int = 1_170) -> [Bar] {
        let evening = stride(from: 1_260, to: 1_440, by: 30).map { day.addingCalendarDays(-1).easternDate(minuteOfDay: $0) }
        return candles(evening + stride(from: 0, through: through, by: 30).map { day.easternDate(minuteOfDay: $0) })
    }

    /// The same of regular hours alone.
    private static func regularHalfHours(for day: TradeDate, through: Int = 930) -> [Bar] {
        candles(stride(from: 570, through: through, by: 30).map { day.easternDate(minuteOfDay: $0) })
    }

    private static func candles(_ starts: [Date]) -> [Bar] {
        starts.enumerated().map { idx, ts in
            let base = 180.0 + Double(idx % 7) * 0.6
            return Bar(
                timestamp: ts, open: base, high: base + 1.2, low: base - 0.8, close: base + 0.4, volume: 50_000 + idx * 1_000,
                interval: .minute30, session: schedule.session(at: ts).rawValue
            )
        }
    }

    /// Hand-written 5-minute candles for Friday morning (8:00..13:50) so 9:45 is present.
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

    @Test("Trade crosshair and readout show 9:00-9:30 AM and 9:30-10:30 AM for 1h extended (en & zh-Hans)", arguments: [
        AppLanguageChoice.english,
        AppLanguageChoice.simplifiedChinese
    ])
    func tradeCrosshairLabelAt900And930(language: AppLanguageChoice) async throws {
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

            let bars = Self.halfHours(for: Self.thu) + Self.halfHours(for: Self.fri, through: 810)
            Self.seedBars(bars, for: user.store.navigation.activeSymbol, interval: .minute30, extendedHours: true, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx9 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })
            let idx10 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })

            let expected9 = "9:00\u{2013}9:30 AM"
            let expected10 = "9:30\u{2013}10:30 AM"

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
            #expect(pill10.contains(expected10), "9:30 crosshair pill was '\(pill10)'")
            #expect(readout10.contains(expected10), "9:30 readout was '\(readout10)'")
            if language == .english {
                await Self.savePicture(user.controller.workspaceRootView, name: "trade-1h-930", store: user.store, window: user.window)
            }

            // Regular hours only: the same candle.
            user.store.setTradeChartExtendedHours(false)
            #expect(await user.waits { !user.store.tradeChartState.showExtendedHours })
            await user.store.market.settled()
            let regBars = Self.regularHalfHours(for: Self.thu) + Self.regularHalfHours(for: Self.fri, through: 810)
            Self.seedBars(regBars, for: user.store.navigation.activeSymbol, interval: .minute30, extendedHours: false, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()
            let idx930 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })
            try await Self.hoverBar(idx930, on: chart, in: user)
            let pill930 = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            #expect(pill930.contains("9:30\u{2013}10:30 AM"), "Regular 9:30 pill was '\(pill930)'")
        }
    }

    // MARK: - 2. Shared crosshair of two tiles of Charts (5m and 1h, at 9:45)

    @Test("Charts shared crosshair: hovering 9:45 on a 5m tile links to the 9:30 candle on a 1h extended tile")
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
            let bars1h = Self.halfHours(for: Self.thu) + Self.halfHours(for: Self.fri, through: 810)
            Self.seedBars(bars5m, for: sym5m, interval: .minute5, extendedHours: true, in: user.store)
            Self.seedBars(bars1h, for: sym1h, interval: .minute30, extendedHours: true, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let tile5m = try #require(user.controller.chartsPageViewController.gridView.tileView(of: sym5m))
            let tile1h = try #require(user.controller.chartsPageViewController.gridView.tileView(of: sym1h))
            let canvas5m = try #require(tile5m.canvas)
            let canvas1h = try #require(tile1h.canvas)

            let idx945 = try #require(canvas5m.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 45) })
            let idx930 = try #require(canvas1h.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })

            try await Self.hoverBar(idx945, on: canvas5m, in: user)
            #expect(tile5m.hoveredBar == idx945)
            #expect(tile1h.linkedBar == idx930, "1h tile linked crosshair at 9:45 must land on the 9:30 bar (\(idx930)), got \(String(describing: tile1h.linkedBar))")
        }
    }

    // MARK: - 3. Mark of a fill of 9:45 on a 1h chart + pinned candle switching 5m -> 1h at 9:45

    @Test("Fill mark at 9:45 on a 1h extended chart lands on the 9:30 candle, and a 9:45 pin and drawing survive switching 5m to 1h")
    func fillMarkAndPinnedCandleAt945OnOneHourChart() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            user.store.setTradeChartExtendedHours(true)
            let bars1h = Self.halfHours(for: Self.thu) + Self.halfHours(for: Self.fri, through: 810)
            let chart = user.controller.tradePageViewController.chartCanvasView

            // 3a. Pin 9:45 and draw a measure from 9:45 to 10:45 on 5m, switch to 1h extended: they stand on 9:30 and 10:30.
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

            let idx1045AfterPin = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 10 * 60 + 45) })
            user.store.drawOnTradeChart(.measure(.ruler), from: (pinnedIdx5m, 182.0), to: (idx1045AfterPin, 183.0), of: chart.model.bars)
            await user.settle()

            user.store.selectTradeChartInterval("1h")
            #expect(await user.waits { chart.model.interval == .hour1 && !chart.model.bars.isEmpty })
            await user.store.market.settled()
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx930 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })
            let idx1030 = try #require(chart.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 10 * 60 + 30) })
            #expect(chart.model.pinnedBar?.barIndex == idx930, "Pinned 9:45 candle must map to the 9:30 bar (\(idx930)) on 1h extended chart, got \(String(describing: chart.model.pinnedBar?.barIndex))")
            #expect(chart.model.toolOverlay?.start.barIndex == idx930)
            #expect(chart.model.toolOverlay?.end.barIndex == idx1030)

            // 3b. Fill mark of 9:45 on a 1h extended chart stage (PeekStageBuilder + PeekStageCanvasView in window).
            let hours = BarFolding.fold(bars1h, into: .hour1)
            let idx930InHours = try #require(hours.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })
            let fillTime = Self.fri.easternDate(hour: 9, minute: 45)
            let stage = PeekStageBuilder.buildPriceStage(
                bars: hours,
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
            let expectedX = ChartGeometry.snap(frame.x(forBarAt: idx930InHours), to: 0.1)
            #expect(abs(marker.x - expectedX) <= 0.2, "Fill marker X \(marker.x) should match 9:30 candle X \(expectedX)")
            let stageView = PeekStageCanvasView(stage: stage, theme: .default)
            stageView.frame = CGRect(x: 0, y: 0, width: 504, height: 232)
            let texts = Self.drawnStrings(of: stageView)
            #expect(texts.contains { $0.contains("Bought 9:45 AM") })
        }
    }

    // MARK: - 4. Live price at 10:15 on a 1h extended chart

    @Test("A live price at 10:15 updates the running 1h candle of 9:30 instead of declaring it behind")
    func livePriceInOneHourExtended() async throws {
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
            let bars = Self.halfHours(for: Self.fri) + Self.halfHours(for: mon, through: 600)
            let now1015 = mon.easternDate(hour: 10, minute: 15)
            user.clock.setWallClock(to: now1015)
            let contract = try #require(user.store.brokerContract(forSymbol: sym))
            let livePrice = 199.75
            await user.broker.setPriceOverride(livePrice, for: contract)
            await user.broker.stepTick()
            Self.seedBars(bars, for: sym, interval: .minute30, extendedHours: true, in: user.store)
            await user.settle()

            let lastBar = try #require(chart.model.bars.last)
            #expect(EasternWallTime(date: lastBar.timestamp) == EasternWallTime(calendarDate: mon, minuteOfDay: 9 * 60 + 30))
            #expect(abs(lastBar.close - livePrice) < 1e-6, "The close of the 9:30 candle should follow the live price \(livePrice), got \(lastBar.close)")
            let readout = try #require(user.controller.tradePageViewController.chartReadoutView.displayModel)
            #expect(readout.tagText == user.store.localizer.string("trade.latest"), "The 9:30 candle should be Latest at 10:15, got \(String(describing: readout.tagText))")
        }
    }

    // MARK: - 5. Label in the Order Window (English and Simplified Chinese)

    @Test("Order window chart shows 9:00-9:30 AM and 9:30-10:30 AM on 1h extended (en & zh-Hans)", arguments: [
        AppLanguageChoice.english,
        AppLanguageChoice.simplifiedChinese
    ])
    func orderWindowLabelAt900And930(language: AppLanguageChoice) async throws {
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
            // Open the order window chart's shared Range + Interval menu and pick 1h (`A186`).
            user.window.contentView?.layoutSubtreeIfNeeded()
            let ivButton = orderLeft.intervalButton
            try await user.click(.view(ivButton))
            #expect(await user.waits { user.controller.orderWindowSheetController.isChartIntervalMenuOpen })
            let hourTitle = ChartsGridInterval.hour1.localizedLabel(using: user.store.localizer)
            try await user.click(.named(hourTitle, in: KeelMenuView.self))
            #expect(await user.waits { orderCanvas.model.interval == .hour1 && !orderCanvas.model.bars.isEmpty })
            await user.store.market.settled()
            let bars = Self.halfHours(for: Self.thu) + Self.halfHours(for: Self.fri, through: 810)
            Self.seedBars(bars, for: sym, interval: .minute30, extendedHours: true, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let idx9 = try #require(orderCanvas.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60) })
            let idx10 = try #require(orderCanvas.model.bars.lastIndex { EasternWallTime(date: $0.timestamp) == EasternWallTime(calendarDate: Self.fri, minuteOfDay: 9 * 60 + 30) })

            let expected9 = "9:00\u{2013}9:30 AM"
            let expected10 = "9:30\u{2013}10:30 AM"

            try await Self.hoverBar(idx9, on: orderCanvas, in: user)
            let pill9 = try #require(orderCanvas.currentOverlayPlan.timeAxisPills.first?.primaryText)
            let header9 = Self.drawnStrings(of: orderLeft)
            #expect(pill9.contains(expected9), "Order chart 9:00 pill was '\(pill9)'")
            #expect(header9.contains { $0.contains(expected9) }, "Order chart header did not contain '\(expected9)'; drew \(header9)")

            try await Self.hoverBar(idx10, on: orderCanvas, in: user)
            let pill10 = try #require(orderCanvas.currentOverlayPlan.timeAxisPills.first?.primaryText)
            let header10 = Self.drawnStrings(of: orderLeft)
            #expect(pill10.contains(expected10), "Order chart 9:30 pill was '\(pill10)'")
            #expect(header10.contains { $0.contains(expected10) }, "Order chart header did not contain '\(expected10)'; drew \(header10)")
        }
    }
}
