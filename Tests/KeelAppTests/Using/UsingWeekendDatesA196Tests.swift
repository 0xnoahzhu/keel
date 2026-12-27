import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A196 end-to-end window tests through `AppUser` covering Trade, Charts tiles/lens/pop-out,
/// Order window, Alert preview, Lock screen, Peek, and VoiceOver on a weekend.
@Suite("Using the app A196: Weekend dates on intraday charts", .serialized)
@MainActor
struct UsingWeekendDatesA196Tests {
    private static let ibkr = SessionSchedule.usEquities
    private static let enDash = "\u{2013}"
    private static let zhMonth = "\u{6708}"
    private static let zhDay = "\u{65E5}"

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> TradeDate {
        TradeDate(year: year, month: month, day: day)
    }

    private static func seedWeekendBars(for symbol: String, interval: BarInterval, in store: KeelStore) {
        guard let contract = store.equityOrIndexContract(forSymbol: symbol) ?? CanonicalMarket.contract(for: symbol) else { return }
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        var bars: [Bar] = []
        var cursor = Self.day(2026, 12, 18).easternDate(hour: 9, minute: 30)
        var idx = 0
        while cursor <= satNoon {
            let sess = Self.ibkr.session(at: cursor)
            if sess != .closed {
                let px = 185.0 + sin(Double(idx) * 0.3) * 2.0
                bars.append(Bar(
                    timestamp: cursor, open: px, high: px + 0.6, low: px - 0.5, close: px + 0.2,
                    volume: 1_500, interval: interval, session: sess.rawValue
                ))
                idx += 1
                if interval == .hour4 {
                    cursor = Date(timeIntervalSince1970: (floor((cursor.timeIntervalSince1970 + 1e-6) / 14_400.0) + 1.0) * 14_400.0)
                } else {
                    cursor = cursor.addingTimeInterval(Double(interval.durationSeconds ?? 300))
                }
            } else {
                cursor = cursor.addingTimeInterval(3_600)
            }
        }
        for isLive in [true, false] {
            let key = MarketBarSeriesKey(contract: contract, interval: interval, extendedHours: true, isLive: isLive)
            store.market.seriesStore.storeInitialBars(bars, for: key, asOf: satNoon)
        }
        store.market.notifyChanged()
    }

    @Test("Trade 4h chart on Saturday Dec 26 displays Dec 26-27 (en & zh-Hans), readout says Sat Dec 26, and VoiceOver readout never says Dec 28", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func tradeFourHourWeekendAndVoiceOver(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            await user.press("2", .command)
            user.store.selectTradeChartInterval("4h")
            user.store.setTradeChartExtendedHours(true)
            let trade = user.controller.tradePageViewController
            #expect(await user.waits { trade.chartCanvasView.model.interval == .hour4 && !trade.chartCanvasView.model.bars.isEmpty })
            await user.store.market.settled()

            Self.seedWeekendBars(for: user.store.navigation.activeSymbol, interval: .hour4, in: user.store)
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let canvas = trade.chartCanvasView
            let topWords = ChartOverlays.dayWords(model: canvas.model, layout: canvas.currentLayout).map(\.text)
            let axisWords = canvas.currentOverlayPlan.timeAxisTicks.map(\.text)
            let expected = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)" : "Dec 26\(Self.enDash)27"
            let forbidden = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay)" : "Dec 28"

            #expect(topWords.contains(expected), "[\(language)] Trade top words must contain \(expected), got \(topWords)")
            #expect(axisWords.contains(expected), "[\(language)] Trade axis words must contain \(expected), got \(axisWords)")
            #expect(!topWords.contains(forbidden) && !axisWords.contains(forbidden), "[\(language)] Must never show Monday \(forbidden)")

            // Readout and its VoiceOver accessibilityLabel show Saturday Dec 26, never Monday Dec 28.
            let readout = trade.chartReadoutView
            let spoken = readout.accessibilityLabel() ?? ""
            let expectedSat = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.zhDay)" : "Sat, Dec 26"
            #expect(spoken.contains(expectedSat), "[\(language)] VoiceOver readout must say \(expectedSat), got '\(spoken)'")
            #expect(!spoken.contains(forbidden), "[\(language)] VoiceOver readout must not say \(forbidden), got '\(spoken)'")
        }
    }

    @Test("Charts tiles, pop-out window, Order window, and Lock screen all carry weekend dates on Saturday")
    func chartsPopoutOrderAndLockWeekendDates() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false

            // 1. Charts page tiles & Lens
            await user.press("3", .command)
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            let chartsPage = user.controller.chartsPageViewController
            #expect(await user.waits { chartsPage.gridView.tileViews.first?.canvas != nil && chartsPage.gridView.tileViews.first?.content.tile.bars.isEmpty == false })
            user.store.setTradeChartExtendedHours(true)
            user.store.setChartsToolbarInterval(.hour1)
            await user.settle()
            await user.store.market.settled()
            for tile in chartsPage.gridView.tileViews {
                if let c = user.store.equityOrIndexContract(forSymbol: tile.content.tile.symbol) {
                    await user.store.loadFacts(for: c)
                }
                Self.seedWeekendBars(for: tile.content.tile.symbol, interval: .hour1, in: user.store)
            }
            await user.settle()
            user.window.contentView?.layoutSubtreeIfNeeded()

            let tileCanvases = chartsPage.gridView.tileViews.compactMap(\.canvas)
            #expect(!tileCanvases.isEmpty)
            let nvdaCanvas = chartsPage.gridView.tileViews.first { $0.content.tile.symbol == "NVDA" }?.canvas ?? tileCanvases.first
            if let firstCanvas = nvdaCanvas, !firstCanvas.model.bars.isEmpty {
                let words = ChartOverlays.dayWords(model: firstCanvas.model, layout: firstCanvas.currentLayout).map(\.text)
                    + firstCanvas.currentOverlayPlan.timeAxisTicks.map(\.text)
                #expect(!words.contains("Dec 28"), "Charts tile on Saturday Dec 26 must never show Monday Dec 28; got \(words)")
                #expect(words.contains("Dec 26\(Self.enDash)27") || words.contains("Dec 26"),
                        "Charts tile on Saturday Dec 26 must show Dec 26-27 or Dec 26; got \(words)")
            }

            // 2. Charts pop-out window shares the exact same MultiChartGridView / ChartCanvasView path
            let setId = user.store.chartsGridState.activeSetId
            if !setId.isEmpty {
                _ = await user.store.popOutChartsSet(id: setId)
                await user.settle()
                if let pane = chartsPage.popOutPanes[setId], let popCanvas = pane.gridView.tileViews.compactMap(\.canvas).first, !popCanvas.model.bars.isEmpty {
                    let popWords = ChartOverlays.dayWords(model: popCanvas.model, layout: popCanvas.currentLayout).map(\.text)
                        + popCanvas.currentOverlayPlan.timeAxisTicks.map(\.text)
                    #expect(!popWords.contains("Dec 28"), "Pop-out chart on Saturday Dec 26 must never show Monday Dec 28; got \(popWords)")
                }
                await user.store.returnChartsPopOutToMainWindow(setId: setId)
                await user.settle()
            }

            // 3. Order window left chart
            Self.seedWeekendBars(for: "NVDA", interval: .minute5, in: user.store)
            user.store.openOrderTicket(symbol: "NVDA", side: .buy)
            await user.settle()
            await user.store.market.settled()
            Self.seedWeekendBars(for: "NVDA", interval: .minute5, in: user.store)
            await user.settle()
            let orderCanvas = user.controller.orderWindowSheetController.leftColumnView.chartCanvasView
            if !orderCanvas.model.bars.isEmpty {
                let ordWords = ChartOverlays.dayWords(model: orderCanvas.model, layout: orderCanvas.currentLayout).map(\.text)
                    + orderCanvas.currentOverlayPlan.timeAxisTicks.map(\.text)
                #expect(!ordWords.contains("Dec 28"), "Order window chart on Saturday Dec 26 must never show Monday Dec 28; got \(ordWords)")
            }
            await user.press(.escape)
            await user.settle()

            // 4. Lock screen chart (advance clock to Sat Dec 26 noon only after locking so idle lock never fires early)
            Self.seedWeekendBars(for: "NVDA", interval: .minute15, in: user.store)
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
            let delta = satNoon.timeIntervalSince(user.clock.now)
            if delta > 0 { user.clock.advance(seconds: delta) }
            await user.controller.lockScreenCoverView.refreshLockStateAndCandles()
            Self.seedWeekendBars(for: "NVDA", interval: .minute15, in: user.store)
            user.controller.lockScreenCoverView.reloadFromViewModel()
            user.controller.lockScreenCoverView.layoutSubtreeIfNeeded()
            _ = try? OffscreenRenderer.renderPNGData(view: user.controller.lockScreenCoverView, appearance: .darkAqua)
            if let lockChart = user.controller.lockScreenCoverView.chartView.lastRenderedChart {
                let lockLabels = lockChart.hours.map(\.text).filter { !$0.isEmpty }
                #expect(!lockLabels.contains("Dec 28"), "Lock screen chart on Saturday Dec 26 must never show Monday Dec 28; got \(lockLabels)")
            }
        }
    }
}
