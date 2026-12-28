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

/// A218: IBKR refuses the candles because it counts another session of the login. Every chart says so in one line, in the language of the
/// app, keeps the candles it has, and is whole again without a click.
@Suite("Using the app (A218): no candles while the login is in use elsewhere", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct UsingCandlesTakenElsewhereA218Tests {
    enum Place: String, CaseIterable, Sendable { case trade, tile, window, order, preview, newAlert }

    private struct Shown {
        let canvas: @MainActor () -> ChartCanvasView?
        let surrounding: NSView
    }

    private func opens(_ place: Place, in user: AppUser) async throws -> Shown {
        let store = user.store
        switch place {
        case .trade:
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            let page = user.controller.tradePageViewController
            return Shown(canvas: { page.chartCanvasView }, surrounding: page.view)
        case .tile, .window:
            await user.press("3", .command)
            let set = try #require(store.watchlists.first { $0.id == "semis" })
            try await user.click(.named(set.localizedDisplayName(using: store.localizer), in: ChartsSetTabsView.self))
            let page = user.controller.chartsPageViewController
            #expect(await user.waits { page.gridView.tileViews.count == 4 })
            var grid = page.gridView
            if place == .window {
                try await user.chooses(store.localizer.string("menu.file"), store.localizer.string("menu.item.popOut"))
                #expect(await user.waits { !page.popOutWindows.isEmpty })
                await user.turns(to: try #require(page.popOutWindows.values.first?.window))
                grid = try #require(page.popOutPanes.values.first).gridView
            }
            let shown = grid
            return Shown(canvas: { shown.tileView(of: "NVDA")?.canvas }, surrounding: shown)
        case .order:
            let stock = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
            #expect(await store.openOrderTicket(for: stock, side: .buy))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            @MainActor func shown() -> OrderLeftChartAndBookView? { user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView }
            #expect(await user.waits { shown() != nil })
            return Shown(canvas: { shown()?.chartCanvasView }, surrounding: try #require(shown()))
        case .preview:
            let rule = try #require(store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" && $0.chartLevelPrice != nil })
            store.setSelection(.alert(id: rule.id))
            store.openPeek()
            @MainActor func shown() -> PeekAlertPreviewView? { user.sight.views(of: PeekAlertPreviewView.self).first as? PeekAlertPreviewView }
            #expect(await user.waits { shown() != nil })
            return Shown(canvas: { shown()?.chartCanvasView }, surrounding: try #require(shown()))
        case .newAlert:
            store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let form = try #require(user.sight.views(of: AlertPreviewColumnView.self).first)
            return Shown(
                canvas: { (user.sight.views(of: AlertPreviewChartView.self).first as? AlertPreviewChartView)?.canvas }, surrounding: form
            )
        }
    }

    private func texts(of view: NSView) -> [String] {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep) }
        return DrawnTextRecorder.stop().map(\.text)
    }

    private func picture(_ view: NSView, _ name: String, dark: Bool) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let png = try OffscreenRenderer.renderPNGData(view: view, size: view.bounds.size, appearance: dark ? .darkAqua : .aqua)
        try png.write(to: folder.appendingPathComponent("a218-\(name).png"))
    }

    @Test("Empty or with the candles it has: one line, whole, never IBKR's own words; then the candles come by themselves",
          arguments: Place.allCases, [AppLanguageChoice.english, .simplifiedChinese])
    func saysSoAndComesBack(place: Place, language: AppLanguageChoice) async throws {
        let isChinese = language != .english
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(autoLockTimeout: .never), likeGateway: true) { user in
            user.marketMoves = false
            let store = user.store
            try await store.setLanguage(language)
            if isChinese { try await store.setTheme(.light) }
            await user.broker.takeHistory(true)
            let shown = try await opens(place, in: user)
            let sentence = store.localizer.string("market.elsewhere")
            #expect(sentence.contains("IBKR") && sentence.contains("elsewhere") == !isChinese)
            var drawn: [String] = []
            #expect(await user.waits {
                drawn = self.texts(of: shown.surrounding)
                return drawn.contains { $0.contains(sentence) }
            }, "\(place): \(drawn)")
            #expect(!drawn.contains { $0.contains("different IP") || $0.contains("162") }, "\(place): \(drawn)")
            let noBars = store.localizer.string("alertwin.preview.noCount")
            #expect(!drawn.contains { $0.contains(noBars) }, "\(place): \(drawn)")
            try picture(shown.surrounding, "\(place.rawValue)-empty-\(isChinese ? "zh" : "en")", dark: !isChinese)

            await user.broker.takeHistory(false)
            store.market.pricesAreNoLongerTaken()
            #expect(await user.waits { (shown.canvas()?.model.bars.count ?? 0) > 10 }, "\(place): the candles came by themselves")
            #expect(await user.waits { !self.texts(of: shown.surrounding).contains { $0.contains(sentence) } }, "\(place)")

            // The same with candles on the chart: they stay.
            let before = shown.canvas()?.model.bars.count ?? 0
            let error = BrokerError.gatewayError(code: 162, message: "Trading TWS session is connected from a different IP address")
            await user.broker.takeHistory(true)
            for lease in store.market.barLeasesByKey.values { store.market.barsWereTaken(error, key: lease.key, count: lease.requestedCount) }
            store.market.notifyChanged()
            await user.settle()
            drawn = texts(of: shown.surrounding)
            #expect((shown.canvas()?.model.bars.count ?? 0) >= before, "\(place)")
            #expect(!drawn.contains { $0.contains("different IP") }, "\(place): \(drawn)")
            // The window of an alert took its candles once and keeps them.
            if place != .newAlert {
                #expect(drawn.contains { $0 == sentence || $0 == store.localizer.string("chart.tile.elsewhere") }, "\(place): \(drawn)")
            }
            try picture(shown.surrounding, "\(place.rawValue)-kept-\(isChinese ? "zh" : "en")", dark: !isChinese)
        }
    }
}
