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

/// A202 visual proofs (`a202-*` in `keel/.build/pictures-of-mine/`):
/// - `KEEL_A202_PICTURES=before` captures pre-fix dark EN screenshots for SPX, VIX, AAPL at 1h & 4h with Extended Hours on.
/// - Default (`after`) captures post-fix dark & light screenshots for SPX, VIX, AAPL at 1h & 4h, plus disabled SPX tooltip
///   and no-older-candles chart note in English & Simplified Chinese.
@Suite("A202: Chart pictures before and after over MockGateway", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct A202PicturesTests {
    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func requireComes(
        _ what: String,
        _ isTrue: @MainActor () async -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            if ContinuousClock.now >= end {
                try #require(Bool(false), "It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    @Test("Capture a202-* chart pictures over MockGateway with Extended Hours on and a night in sight")
    func captureChartPictures() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let outDir = picturesDir
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let mode = ProcessInfo.processInfo.environment["KEEL_A202_PICTURES"] ?? "after"
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-pics-\(mode)")
        defer { try? FileManager.default.removeItem(at: root) }

        // Tue Dec 22, 2026 at 10:30 AM ET: one hour into the regular session, so Monday night & Tuesday early morning are in sight!
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 42),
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
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect,
                    clock: clock, log: log, rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
        await app.bootstrapWorkspace()
        let store = try #require(app.store)
        store.noticeDesk.hasTipped = true
        if let vis = store.noticeDesk.queue.visible { store.endNotice(vis.id) }

        let controller = MainWindowController(store: store, createLiveWindow: true)
        let window = try #require(controller.window)
        let size = CGSize(width: 1440, height: 900)
        window.setFrame(CGRect(x: 40, y: 40, width: size.width, height: size.height), display: false)
        controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)

        var failure: (any Error)?
        do {
            try await requireComes("connected to MockGateway") { store.connectionState.isConnected }
            try await store.setLanguage(.english)
            try await store.setTheme(.dark)
            store.setTradeChartExtendedHours(true)

            @MainActor func render(_ fileName: String, theme: AppearanceThemeChoice) async throws {
                try await store.setTheme(theme)
                controller.syncFromStore()
                controller.tradePageViewController.view.needsLayout = true
                controller.workspaceRootView.layoutSubtreeIfNeeded()
                let data = try OffscreenRenderer.renderPNGData(
                    view: controller.workspaceRootView,
                    size: size,
                    appearance: theme == .dark ? .darkAqua : .aqua
                )
                try data.write(to: outDir.appendingPathComponent(fileName))
            }

            let themes: [AppearanceThemeChoice] = mode == "before" ? [.dark] : [.dark, .light]
            for symbol in ["SPX", "VIX", "AAPL"] {
                await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
                for (intervalId, expectedInterval) in [("1h", BarInterval.hour1), ("4h", BarInterval.hour4)] {
                    store.selectTradeChartInterval(intervalId)
                    try await requireComes("\(symbol) \(intervalId) bars ready") {
                        controller.syncFromStore()
                        controller.workspaceRootView.layoutSubtreeIfNeeded()
                        let vm = controller.tradePageViewController.currentChartViewModel
                        let model = controller.tradePageViewController.chartCanvasView.model
                        return vm?.symbol == symbol
                            && model.interval == expectedInterval
                            && model.bars.count >= 10
                    }
                    // Let any follow-up updates settle briefly.
                    try? await Task.sleep(for: .milliseconds(100))
                    for theme in themes {
                        let suffix = theme == .dark ? "dark" : "light"
                        try await render("a202-\(mode)-\(symbol.lowercased())-\(intervalId)-\(suffix).png", theme: theme)
                    }
                }
            }

            if mode == "after" {
                // 1. SPX with disabled Extended Hours button and its tooltip, both EN and zh-Hans (dark & light).
                await store.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
                store.selectTradeChartInterval("1h")
                try await requireComes("SPX proven regular-only with disabled Extended Hours button") {
                    controller.syncFromStore()
                    controller.workspaceRootView.layoutSubtreeIfNeeded()
                    let btn = controller.tradePageViewController.chartToolbarView.extendedHoursButton
                    return controller.tradePageViewController.currentChartViewModel?.symbol == "SPX"
                        && !btn.isEnabled && !btn.isOn
                }
                for language in [AppLanguageChoice.english, .simplifiedChinese] {
                    let langTag = language == .english ? "en" : "zh"
                    try await store.setLanguage(language)
                    controller.syncFromStore()
                    controller.workspaceRootView.layoutSubtreeIfNeeded()
                    let btn = controller.tradePageViewController.chartToolbarView.extendedHoursButton
                    let tipText = try #require(btn.toolTip)
                    let rectInRoot = btn.convert(btn.bounds, to: controller.workspaceRootView)
                    store.presentTooltip(TooltipOverlay(
                        text: tipText,
                        anchor: OverlayAnchorRect(
                            x: Double(rectInRoot.minX),
                            y: Double(rectInRoot.minY),
                            width: Double(rectInRoot.width),
                            height: Double(rectInRoot.height)
                        )
                    ))
                    for theme in [AppearanceThemeChoice.dark, .light] {
                        let suffix = theme == .dark ? "dark" : "light"
                        try await render("a202-spx-disabled-\(langTag)-\(suffix).png", theme: theme)
                    }
                    store.presentTooltip(nil)
                }

                // 2. Chart with the short note that no older candles came, both EN and zh-Hans (dark & light).
                await store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
                store.selectTradeChartInterval("1h")
                try await requireComes("AAPL 1h ready for older refusal note") {
                    controller.syncFromStore()
                    controller.workspaceRootView.layoutSubtreeIfNeeded()
                    return controller.tradePageViewController.currentChartViewModel?.symbol == "AAPL"
                        && controller.tradePageViewController.chartCanvasView.model.bars.count >= 10
                }
                let apple = try #require(store.chartContract(forSymbol: "AAPL"))
                let key = MarketBarSeriesKey(contract: apple, interval: .minute30, extendedHours: true, isLive: true)
                let earliest = try #require(controller.tradePageViewController.chartCanvasView.model.bars.first?.timestamp)
                store.market.seriesStore.recordOlderRefusal(
                    .gatewayError(code: 321, message: "Historical data query duration is invalid."),
                    at: earliest,
                    for: key
                )
                for language in [AppLanguageChoice.english, .simplifiedChinese] {
                    let langTag = language == .english ? "en" : "zh"
                    try await store.setLanguage(language)
                    for theme in [AppearanceThemeChoice.dark, .light] {
                        let suffix = theme == .dark ? "dark" : "light"
                        try await render("a202-no-older-\(langTag)-\(suffix).png", theme: theme)
                    }
                }
            }
        } catch {
            failure = error
        }

        await controller.shutdown()
        window.contentView = nil
        window.close()
        await app.performGracefulQuit()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }
}
