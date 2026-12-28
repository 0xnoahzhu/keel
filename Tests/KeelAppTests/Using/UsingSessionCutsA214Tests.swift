import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A214: every chart of the program with candles of an hour begins the regular session in the middle of the candle from 9:00 to 10:00.
@Suite("Using the app (A214): the shading is cut at 9:30 on every chart", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct UsingSessionCutsA214Tests {
    enum Place: String, CaseIterable, Sendable {
        case trade, tile, window, order, preview, newAlert, replay
    }

    private func opens(_ place: Place, in user: AppUser) async throws -> ChartCanvasView {
        let store = user.store
        switch place {
        case .trade, .replay:
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            store.selectTradeChartInterval("1h")
            store.setTradeChartExtendedHours(true)
            if place == .replay {
                #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 1_090))
                #expect(await user.waits { store.replayEngine.isReplaying })
            }
            return user.controller.tradePageViewController.chartCanvasView
        case .tile, .window:
            await user.press("3", .command)
            let set = try #require(store.watchlists.first { $0.id == "semis" })
            try await user.click(.named(set.localizedDisplayName(using: store.localizer), in: ChartsSetTabsView.self))
            let page = user.controller.chartsPageViewController
            store.setChartsToolbarInterval(try #require(ChartsGridInterval(rawValue: "1h")))
            #expect(await user.waits { page.gridView.tileViews.count == 4 })
            var grid = page.gridView
            if place == .window {
                try await user.chooses(store.localizer.string("menu.file"), store.localizer.string("menu.item.popOut"))
                #expect(await user.waits { !page.popOutWindows.isEmpty })
                await user.turns(to: try #require(page.popOutWindows.values.first?.window))
                grid = try #require(page.popOutPanes.values.first).gridView
            }
            #expect(await user.waits { grid.tileView(of: "NVDA")?.canvas?.model.interval == .hour1 })
            return try #require(grid.tileView(of: "NVDA")?.canvas)
        case .order:
            let stock = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            #expect(await store.openOrderTicket(for: stock, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            store.setOrderChartInterval("1h")
            @MainActor func shown() -> OrderLeftChartAndBookView? { user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView }
            #expect(await user.waits { shown()?.chartCanvasView.model.interval == .hour1 })
            return try #require(shown()).chartCanvasView
        case .preview:
            let rule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" && $0.chartLevelPrice != nil })
            store.setSelection(.alert(id: rule.id))
            store.openPeek()
            @MainActor func shown() -> PeekAlertPreviewView? { user.sight.views(of: PeekAlertPreviewView.self).first as? PeekAlertPreviewView }
            #expect(await user.waits { shown() != nil })
            store.selectPeekAlertChartInterval("1h")
            #expect(await user.waits { shown()?.chartCanvasView.model.interval == .hour1 })
            return try #require(shown()).chartCanvasView
        case .newAlert:
            store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            @MainActor func shown() -> AlertPreviewChartView? { user.sight.views(of: AlertPreviewChartView.self).first as? AlertPreviewChartView }
            #expect(await user.waits { shown() != nil })
            return try #require(shown()).canvas
        }
    }

    @Test("One hour candles: pre-market ends in the middle of the one from 9:00, after-hours begins at 4:00 PM", arguments: Place.allCases)
    func cutAtTheOpen(place: Place) async throws {
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(autoLockTimeout: .never), likeGateway: true) { user in
            user.marketMoves = false
            let canvas = try await opens(place, in: user)
            #expect(await user.waits { canvas.model.interval == .hour1 && canvas.model.bars.count > 20 })
            await user.settle()
            let frame = canvas.currentLayout.frame, bars = canvas.model.bars
            #expect(canvas.model.showsSessionBands, "\(place)")
            var cuts = 0, closes = 0
            for index in frame.fromIndex...frame.toIndex {
                let wall = EasternWallTime(date: bars[index].timestamp), middle = frame.x(forBarAt: index), left = middle - frame.step / 2
                guard left > frame.plot.minX + 1, left + frame.step < frame.plot.maxX - 1 else { continue }
                // New Alert makes its hours itself, from half to half: there the candle from 3:30 PM is the one that is cut.
                let (open, close) = place == .newAlert ? ((570, left), (930, middle)) : ((540, middle), (960, left))
                if wall.minuteOfDay == open.0 {
                    cuts += 1
                    #expect(frame.bands.contains { $0.session == .pre && abs($0.x + $0.width - open.1) < 0.11 }, "\(place): \(wall) at \(middle), \(frame.bands)")
                } else if wall.minuteOfDay == close.0 {
                    closes += 1
                    #expect(frame.bands.contains { $0.session == .after && abs($0.x - close.1) < 0.11 }, "\(place): \(wall) at \(left), \(frame.bands)")
                }
            }
            #expect(cuts > 0 && closes > 0, "\(place): \(cuts) and \(closes) in \(frame.visibleCount) candles")
            // For looking at: the chart as it stands there.
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let png = try OffscreenRenderer.renderPNGData(view: canvas, size: canvas.bounds.size, appearance: .darkAqua)
            try png.write(to: folder.appendingPathComponent("a214-place-\(place.rawValue).png"))
        }
    }
}
