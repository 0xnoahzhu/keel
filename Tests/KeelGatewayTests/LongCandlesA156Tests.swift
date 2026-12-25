import AppKit
import Foundation
import KeelDomain
import KeelGateway
@testable import KeelMock
import KeelRehearsalKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A156 Part B: Month (`M`), Quarter (`Q`), and Year (`Y`) candles over the mock gateway.
@Suite("A156 Part B: Month, Quarter, and Year candles from MockGateway", .serialized, .timeLimit(.minutes(4)))
@MainActor
struct LongCandlesA156Tests {
    private func comes(_ what: String, _ isTrue: @MainActor () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            guard ContinuousClock.now < end else {
                Issue.record("It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func opens(_ work: @MainActor (KeelStore, MainWindowController, MockGateway) async throws -> Void) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a156-long")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41),
            clock: Rehearsal.clock(from: start),
            timing: .immediate
        )
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: true)
        )
        let words = [
            "KEEL_HAND": "/hand",
            "KEEL_TEST_REHEARSAL": "\(listener.port)",
            "KEEL_TEST_CLOCK": Rehearsal.word(for: start),
            "KEEL_READ_ONLY": "1"
        ]
        let app = AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log,
                    rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        let controller = MainWindowController(store: store, createLiveWindow: true)
        controller.window?.setContentSize(KeelMetrics.windowDefaultSize)
        var failure: (any Error)?
        do { try await work(store, controller, gateway) } catch { failure = error }
        controller.window?.orderOut(nil)
        await app.performGracefulQuit()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }

    private func savePictures(of controller: MainWindowController, store: KeelStore, hoverPoint: CGPoint, name: String) async {
        let outDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/pictures-of-mine/a156", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)) != nil else { return }
        let view = controller.workspaceRootView
        let chart = controller.tradePageViewController.chartCanvasView
        for (choice, appearance, suffix) in [
            (AppearanceThemeChoice.dark, NSAppearance.Name.darkAqua, "dark"),
            (AppearanceThemeChoice.light, NSAppearance.Name.aqua, "light")
        ] {
            try? await store.setTheme(choice)
            controller.syncFromStore()
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            chart.simulateHover(at: hoverPoint)
            if let png = try? OffscreenRenderer.renderPNGData(view: view, appearance: appearance) {
                try? png.write(to: outDir.appendingPathComponent("\(name)-\(suffix).png"))
            }
        }
        chart.simulateHoverExit()
        try? await store.setTheme(.dark)
        controller.syncFromStore()
    }

    @Test("M, Q, and Y request '1 month' from MockGateway, fold into calendar quarters/years, and show month/quarter/year labels without a day")
    func monthQuarterAndYearOverMockGateway() async throws {
        try await opens { store, controller, gateway in
            await comes("connected") { store.connectionState.isConnected }
            await store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)

            @MainActor func syncAndBars() -> [Bar] {
                controller.syncFromStore()
                controller.tradePageViewController.view.needsLayout = true
                controller.window?.contentView?.layoutSubtreeIfNeeded()
                return controller.tradePageViewController.chartCanvasView.model.bars
            }

            // 1. Month (`M`, not range `r1M`)
            store.selectTradeChartInterval("M")
            await comes("monthly bars") { syncAndBars().count >= 12 && controller.tradePageViewController.chartCanvasView.model.interval == .month1 }
            let monthReqs = await gateway.requests(named: "HistoricalDataRequest").filter { $0.text("barSizeSetting") == "1 month" }
            #expect(!monthReqs.isEmpty, "M interval must send a HistoricalDataRequest with barSizeSetting '1 month'")

            let monthBars = syncAndBars()
            let monthDates = monthBars.map { EasternWallTime(date: $0.timestamp).calendarDate }
            // Each candle is one consecutive calendar month, including running December 2026.
            #expect(monthDates.last?.year == 2026 && monthDates.last?.month == 12)
            for (prev, next) in zip(monthDates, monthDates.dropFirst()) {
                let prevKey = prev.year * 12 + prev.month - 1
                let nextKey = next.year * 12 + next.month - 1
                #expect(nextKey == prevKey + 1, "Months must be consecutive: \(prev) -> \(next)")
            }

            let chart = controller.tradePageViewController.chartCanvasView
            let mLastIdx = monthBars.count - 1
            let mPt = CGPoint(x: CGFloat(chart.currentLayout.frame.x(forBarAt: mLastIdx)), y: CGFloat(chart.currentLayout.frame.plot.minY + 40))
            chart.simulateHover(at: mPt)
            let mPill = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            #expect(mPill == "Dec 2026", "Month crosshair label must name month and year with no day, got '\(mPill)'")
            await savePictures(of: controller, store: store, hoverPoint: mPt, name: "mock-month")
            chart.simulateHoverExit()

            // 2. Quarter (`Q`) folded from monthly bars
            store.selectTradeChartInterval("Q")
            await comes("quarterly bars") { syncAndBars().count >= 4 && controller.tradePageViewController.chartCanvasView.model.interval == .quarter1 }
            let quarterBars = syncAndBars()
            // Pull the raw monthly bars from SeriesStore to verify OHLC + summed volume.
            let apple = try #require(store.brokerContract(forSymbol: "AAPL"))
            let monthKey = MarketBarSeriesKey(contract: apple, interval: .month1, extendedHours: false, isLive: true)
            let rawMonths = try #require(store.market.bars(monthKey).value)
            let monthsByQuarter = Dictionary(grouping: rawMonths) { bar -> Int in
                let d = EasternWallTime(date: bar.timestamp).calendarDate
                return d.year * 4 + (d.month - 1) / 3
            }
            for (i, qBar) in quarterBars.enumerated() {
                let d = EasternWallTime(date: qBar.timestamp).calendarDate
                if i > 0 {
                    #expect([1, 4, 7, 10].contains(d.month), "Quarter candle \(i) should start in Jan/Apr/Jul/Oct, got \(d)")
                }
                let qKey = d.year * 4 + (d.month - 1) / 3
                let parts = try #require(monthsByQuarter[qKey]).sorted { $0.timestamp < $1.timestamp }
                #expect(qBar.open == parts.first?.open)
                #expect(qBar.close == parts.last?.close)
                #expect(qBar.high == parts.map(\.high).max())
                #expect(qBar.low == parts.map(\.low).min())
                #expect(qBar.volume == parts.reduce(0) { $0 + $1.volume })
            }
            let qLastIdx = quarterBars.count - 1
            let qPt = CGPoint(x: CGFloat(chart.currentLayout.frame.x(forBarAt: qLastIdx)), y: CGFloat(chart.currentLayout.frame.plot.minY + 40))
            chart.simulateHover(at: qPt)
            let qPill = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            #expect(qPill == "Q4 2026", "Quarter crosshair label must name quarter and year with no day, got '\(qPill)'")
            await savePictures(of: controller, store: store, hoverPoint: qPt, name: "mock-quarter")
            chart.simulateHoverExit()

            // 3. Year (`Y`) folded from monthly bars
            store.selectTradeChartInterval("Y")
            await comes("yearly bars") { syncAndBars().count >= 2 && controller.tradePageViewController.chartCanvasView.model.interval == .year1 }
            let yearBars = syncAndBars()
            // Re-read raw monthly bars after switching to `Y` since `Y` requests a longer monthly span.
            let rawMonthsForYear = try #require(store.market.bars(monthKey).value)
            let monthsByYear = Dictionary(grouping: rawMonthsForYear) { EasternWallTime(date: $0.timestamp).calendarDate.year }
            for (i, yBar) in yearBars.enumerated() {
                let d = EasternWallTime(date: yBar.timestamp).calendarDate
                if i > 0 {
                    #expect(d.month == 1, "Year candle \(i) should start in January, got \(d)")
                }
                let parts = try #require(monthsByYear[d.year]).sorted { $0.timestamp < $1.timestamp }
                #expect(yBar.open == parts.first?.open)
                #expect(yBar.close == parts.last?.close)
                #expect(yBar.high == parts.map(\.high).max())
                #expect(yBar.low == parts.map(\.low).min())
                #expect(yBar.volume == parts.reduce(0) { $0 + $1.volume })
            }
            let yLastIdx = yearBars.count - 1
            let yPt = CGPoint(x: CGFloat(chart.currentLayout.frame.x(forBarAt: yLastIdx)), y: CGFloat(chart.currentLayout.frame.plot.minY + 40))
            chart.simulateHover(at: yPt)
            let yPill = try #require(chart.currentOverlayPlan.timeAxisPills.first?.primaryText)
            #expect(yPill == "2026", "Year crosshair label must name year with no day, got '\(yPill)'")
            await savePictures(of: controller, store: store, hoverPoint: yPt, name: "mock-year")
            chart.simulateHoverExit()
        }
    }

    @Test("First quarter or year may be incomplete only where history starts, and Chinese crosshair labels name month/quarter/year with no day")
    func incompleteFirstQuarterOrYearAndChineseLabels() {
        // History beginning in May 2025 through Dec 2026: first quarter is May-Jun (Q2 2025), every later quarter starts in Jan/Apr/Jul/Oct.
        var months: [Bar] = []
        for (year, month) in [(2025, 5), (2025, 6), (2025, 7), (2025, 8), (2025, 9), (2025, 10), (2025, 11), (2025, 12)]
            + (1...12).map({ (2026, $0) }) {
            let idx = months.count + 1
            months.append(Bar(
                timestamp: TradeDate(year: year, month: month, day: 1).easternDate(hour: 9, minute: 30),
                open: Double(100 + idx), high: Double(110 + idx), low: Double(90 + idx), close: Double(105 + idx),
                volume: idx * 100, interval: .month1
            ))
        }
        let quarters = BarFolding.fold(months, into: .quarter1)
        #expect(quarters.count == 7)
        #expect(EasternWallTime(date: quarters[0].timestamp).calendarDate.month == 5)
        #expect(quarters[0].open == months[0].open && quarters[0].close == months[1].close && quarters[0].volume == 300)
        #expect(quarters.dropFirst().map { EasternWallTime(date: $0.timestamp).calendarDate.month } == [7, 10, 1, 4, 7, 10])

        let years = BarFolding.fold(months, into: .year1)
        #expect(years.count == 2)
        #expect(EasternWallTime(date: years[0].timestamp).calendarDate.month == 5)
        #expect(EasternWallTime(date: years[1].timestamp).calendarDate.month == 1)
        #expect(years[0].open == months[0].open && years[0].close == months[7].close)

        // Simplified Chinese month ("2026 year 2 month"), quarter ("2026 year Q2"), and year ("2026") labels with no day.
        let feb = TradeDate(year: 2026, month: 2, day: 28)
        let may = TradeDate(year: 2026, month: 5, day: 29)
        #expect(CandleDateWords.text(for: feb, interval: .month1, yearOfNow: 2026, localeIdentifier: "zh-Hans") == "2026\u{5E74}2\u{6708}")
        #expect(CandleDateWords.text(for: may, interval: .quarter1, yearOfNow: 2026, localeIdentifier: "zh-Hans") == "2026\u{5E74}\u{7B2C}2\u{5B63}\u{5EA6}")
        #expect(CandleDateWords.text(for: feb, interval: .year1, yearOfNow: 2026, localeIdentifier: "zh-Hans") == "2026")
    }

    @Test("Both first-trading-day and last-trading-day monthly bar dates fold and label identically")
    func firstAndLastTradingDayMonthlyBarsBothWork() {
        let firstDays = (1...12).map { m in
            Bar(
                timestamp: TradeDate(year: 2026, month: m, day: 1).easternDate(hour: 9, minute: 30),
                open: Double(100 + m), high: Double(110 + m), low: Double(90 + m), close: Double(105 + m),
                volume: 100 * m, interval: .month1
            )
        }
        let lastDays = (1...12).map { m in
            let last = TradeDate.daysInMonth(year: 2026, month: m)
            return Bar(
                timestamp: TradeDate(year: 2026, month: m, day: last).easternDate(hour: 9, minute: 30),
                open: Double(100 + m), high: Double(110 + m), low: Double(90 + m), close: Double(105 + m),
                volume: 100 * m, interval: .month1
            )
        }
        for (label, months) in [("first-day", firstDays), ("last-day", lastDays)] {
            let quarters = BarFolding.fold(months, into: .quarter1)
            #expect(quarters.count == 4, "\(label)")
            #expect(quarters.map { EasternWallTime(date: $0.timestamp).calendarDate.month } == [1, 4, 7, 10], "\(label)")
            #expect(quarters.map(\.volume) == [600, 1_500, 2_400, 3_300], "\(label)")
            #expect(quarters[0].open == 101 && quarters[0].close == 108 && quarters[0].high == 113 && quarters[0].low == 91, "\(label)")

            let years = BarFolding.fold(months, into: .year1)
            #expect(years.count == 1, "\(label)")
            #expect(years[0].open == 101 && years[0].close == 117 && years[0].high == 122 && years[0].low == 91 && years[0].volume == 7_800, "\(label)")

            // indexAtTime finds every month regardless of whether bars are dated on first or last day.
            #expect(ChartGeometry.indexAtTime(bars: months, at: TradeDate(year: 2026, month: 6, day: 15).easternDate(hour: 11, minute: 0)) == 5, "\(label)")
            #expect(ChartGeometry.indexAtTime(bars: quarters, at: TradeDate(year: 2026, month: 8, day: 12).easternDate(hour: 11, minute: 0)) == 2, "\(label)")
            #expect(ChartGeometry.indexAtTime(bars: years, at: TradeDate(year: 2026, month: 5, day: 5).easternDate(hour: 11, minute: 0)) == 0, "\(label)")

            // Crosshair words: month/quarter/year, no day.
            #expect(CandleDateWords.text(for: EasternWallTime(date: months[1].timestamp).calendarDate, interval: .month1, yearOfNow: 2026) == "Feb 2026", "\(label)")
            #expect(CandleDateWords.text(for: EasternWallTime(date: quarters[1].timestamp).calendarDate, interval: .quarter1, yearOfNow: 2026) == "Q2 2026", "\(label)")
            #expect(CandleDateWords.text(for: EasternWallTime(date: years[0].timestamp).calendarDate, interval: .year1, yearOfNow: 2026) == "2026", "\(label)")
        }
    }
}
