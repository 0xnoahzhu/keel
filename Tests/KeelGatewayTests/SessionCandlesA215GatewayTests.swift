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

/// A215: the candles of hours of the whole program over the simulated Gateway: how many questions they cost, how soon the first picture
/// is there, and, with `KEEL_A215_PICTURES=<folder>`, what it looks like.
@Suite("A215: candles of hours over the simulated Gateway", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct SessionCandlesA215GatewayTests {
    enum Day: String, CaseIterable, Sendable {
        /// After the closing bell of a normal Tuesday, and of the half day before Christmas.
        case normal = "2026-12-22T17:40", half = "2026-12-24T14:10"
    }

    private func comes(_ what: String, _ isTrue: @MainActor () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(90)
        while !isTrue() {
            try #require(ContinuousClock.now < end, "It never came to this: \(what)")
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("Few questions, a first picture at once, and the candles of the sessions", arguments: Day.allCases)
    func hours(day: Day) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let folder = ProcessInfo.processInfo.environment["KEEL_A215_PICTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a215")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: day.rawValue))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 42), clock: Rehearsal.clock(from: start), timing: .immediate
        )
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: true)
        )
        let words = [
            "KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port)", "KEEL_TEST_CLOCK": Rehearsal.word(for: start), "KEEL_READ_ONLY": "1",
        ]
        let app = AppDelegate(
            isHeadless: true, customRootDirectory: root,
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
        if let seen = store.noticeDesk.queue.visible { store.endNotice(seen.id) }
        let controller = MainWindowController(store: store, createLiveWindow: true)
        let size = CGSize(width: 1440, height: 900)
        controller.window?.setFrame(CGRect(x: 40, y: 40, width: size.width, height: size.height), display: false)
        controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
        try await comes("connected") { store.connectionState.isConnected }
        try await store.setLanguage(.english)
        store.setTradeChartExtendedHours(true)

        var lines: [String] = []
        // `[1h]`, `[4h]`, each for a stock nobody looked at before, and then `4h` where `1h` was; the last two for the pictures.
        for (symbol, interval, length) in [
            ("MSFT", "1h", BarInterval.hour1), ("TSLA", "4h", .hour4), ("MSFT", "4h", .hour4), ("NVDA", "1h", .hour1), ("NVDA", "4h", .hour4),
        ] {
            await store.selectSymbol("SPY", page: .portfolio)
            store.selectTradeChartInterval(interval)
            try? await Task.sleep(for: .milliseconds(600))
            let before = await gateway.requests(named: "HistoricalDataRequest")
            let began = ContinuousClock.now
            await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            let canvas = controller.tradePageViewController.chartCanvasView
            try await comes("\(symbol) \(interval)") {
                controller.syncFromStore()
                controller.workspaceRootView.layoutSubtreeIfNeeded()
                return controller.tradePageViewController.currentChartViewModel?.symbol == symbol
                    && canvas.model.interval == length && canvas.model.bars.count >= 10
            }
            let took = ContinuousClock.now - began
            let first = canvas.model.bars.count
            try? await Task.sleep(for: .milliseconds(1_500))
            controller.syncFromStore()
            controller.workspaceRootView.layoutSubtreeIfNeeded()
            let asked = await gateway.requests(named: "HistoricalDataRequest").dropFirst(before.count)
            // On a day with an opening bell a candle begins with it: none runs over it.
            let bars = canvas.model.bars
            for (one, next) in zip(bars, bars.dropFirst()) {
                let (from, to) = (EasternWallTime(date: one.timestamp), EasternWallTime(date: next.timestamp))
                guard from.calendarDate == to.calendarDate, SessionSchedule.usEquities.isTradingDay(from.calendarDate), from.minuteOfDay < 570 else {
                    continue
                }
                #expect(to.minuteOfDay <= 570, "\(symbol) \(interval): the candle of \(from) runs over 9:30 to \(to)")
            }
            lines.append("\(day) \(symbol) \(interval): \(asked.count) questions, first picture after \(took) with \(first) candles, then \(canvas.model.bars.count)")
            lines += asked.map { "   " + String(describing: $0).replacingOccurrences(of: "\n", with: " ") }
            guard let folder else { continue }
            for theme in [AppearanceThemeChoice.dark, .light] {
                try await store.setTheme(theme)
                controller.syncFromStore()
                controller.workspaceRootView.layoutSubtreeIfNeeded()
                let data = try OffscreenRenderer.renderPNGData(
                    view: controller.workspaceRootView, size: size, appearance: theme == .dark ? .darkAqua : .aqua
                )
                try data.write(to: folder.appendingPathComponent("\(day)-\(symbol)-\(interval)-\(theme == .dark ? "dark" : "light").png"))
            }
        }
        if let folder { try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("figures-\(day).txt"), atomically: true, encoding: .utf8) }
        await controller.shutdown()
        controller.window?.contentView = nil
        controller.window?.close()
        await app.performGracefulQuit()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
    }
}
