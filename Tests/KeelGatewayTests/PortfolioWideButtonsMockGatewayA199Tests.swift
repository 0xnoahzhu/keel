import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelMock
@testable import KeelStorage
@testable import KeelUI

/// A199: Orders of the mock gateway (`WireScenarioBuilder.rehearsalDay`) at 1280 and 1440,
/// pointer resting on META, in English and Chinese, dark and light:
/// verifies buttons stay inline in the row without moving anything or covering text, and saves `a199-*` PNGs.
@Suite("A199: wide Orders of MockGateway at 1280 and 1440 with resting pointer on META", .serialized, .timeLimit(.minutes(4)))
@MainActor
struct PortfolioWideButtonsMockGatewayA199Tests {
    private var picturesDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
    }

    private func mouseEvent(
        _ type: NSEvent.EventType,
        at windowPoint: CGPoint,
        window: NSWindow
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type,
            location: windowPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 0,
            pressure: 0
        ))
    }

    private func requireComes(
        _ what: String,
        _ isTrue: () async -> Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let end = ContinuousClock.now + .seconds(90)
        while await !isTrue() {
            if ContinuousClock.now >= end {
                try #require(Bool(false), "It never came to this: \(what)", sourceLocation: sourceLocation)
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("Orders of MockGateway at 1280 and 1440 with pointer resting on META keeps inline Cancel button in EN and ZH (dark & light) and captures a199-* pictures")
    func mockGatewayOrdersAt1280And1440PointerOnMeta() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let outDir = picturesDir
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a199-mock")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(
            WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41),
            clock: Rehearsal.clock(from: start),
            timing: .recorded
        )
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        try await DiskStore(rootDirectory: root).saveGatewayChoice(
            GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false)
        )
        let words = [
            "KEEL_HAND": "/hand",
            "KEEL_TEST_REHEARSAL": "\(listener.port) orders",
            "KEEL_TEST_CLOCK": Rehearsal.word(for: start)
        ]
        let app = AppDelegate(
            isHeadless: true,
            customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place,
                    isReadOnly: isReadOnly,
                    isForced: isForced,
                    autoReconnect: autoReconnect,
                    clock: clock,
                    log: log,
                    rehearsal: Rehearsal(environment: words)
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
        window.setFrame(CGRect(x: 40, y: 40, width: 1440, height: 900), display: false)
        window.contentView?.layoutSubtreeIfNeeded()

        var failure: (any Error)?
        do {
            store.selectPortfolioTab(.orders)
            let tv = controller.portfolioPageViewController.tableView
            try await requireComes("MockGateway working orders arrived including META and NVDA option") {
                controller.syncFromStore()
                window.contentView?.layoutSubtreeIfNeeded()
                let rows = tv.portfolioViewModel.ordersTab.workingRows
                return tv.portfolioViewModel.activeTab == .orders
                    && rows.contains(where: { $0.underlyingSymbol == "META" })
                    && rows.contains(where: { $0.isPlacedInAnotherApp })
                    && rows.contains(where: { $0.instrumentDisplayLabel.contains("192.5") })
            }

            for language in [AppLanguageChoice.english, .simplifiedChinese] {
                let langTag = language == .english ? "en" : "zh"
                try await store.setLanguage(language)

                for width in [CGFloat(1280), 1440] {
                    let size = CGSize(width: width, height: 900)
                    for theme in [AppearanceThemeChoice.dark, .light] {
                        try await store.setTheme(theme)
                        store.setSelection(nil)
                        window.setContentSize(size)
                        controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                        controller.syncFromStore()
                        controller.workspaceRootView.layoutSubtreeIfNeeded()

                        let ordersTV = tv.ordersTableView
                        let ctx = "a199-\(Int(width))-\(langTag)-\(theme.rawValue)"
                        #expect(!tv.ordersActionsHaveOwnLine, "\(ctx): MockGateway Orders must keep buttons inline in the row")

                        let working = tv.portfolioViewModel.ordersTab.workingRows
                        let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                        let metaRowIdx = try #require(working.firstIndex { $0.underlyingSymbol == "META" }) + cap
                        let metaOrderId = working[metaRowIdx - cap].orderId
                        let metaRectBefore = ordersTV.rect(ofRow: metaRowIdx)
                        #expect(abs(metaRectBefore.height - 36) <= 0.5, "\(ctx): META row must be 36 pt")

                        // Hover pointer on META without selecting it; verify Cancel appears inline and row does not move.
                        let hoverPt = ordersTV.convert(CGPoint(x: metaRectBefore.minX + 60, y: metaRectBefore.midY), to: nil)
                        ordersTV.mouseEntered(with: try mouseEvent(.mouseMoved, at: hoverPt, window: window))
                        ordersTV.mouseMoved(with: try mouseEvent(.mouseMoved, at: hoverPt, window: window))
                        controller.workspaceRootView.layoutSubtreeIfNeeded()

                        let metaRectAfter = ordersTV.rect(ofRow: metaRowIdx)
                        #expect(metaRectAfter == metaRectBefore, "\(ctx): hovering META must not resize or move it")
                        let overlay = ordersTV.rowActionsOverlay
                        let hasCancel = overlay.bodiesById.keys.contains { $0.contains("can") && $0.contains(metaOrderId) }
                        #expect(hasCancel, "\(ctx): expected inline Cancel button for META, got \(Array(overlay.bodiesById.keys))")

                        // Verify no inline button overlaps drawn text on META row.
                        let btnFrames = overlay.bodiesById.values
                            .filter { !$0.isHidden }
                            .map { ordersTV.convert($0.bounds, from: $0) }
                            .filter { $0.intersects(metaRectAfter) }
                        #expect(btnFrames.count == 3, "\(ctx): expected 3 inline buttons on META row")

                        let wasBtns = overlay.isHidden
                        overlay.isHidden = true
                        DrawnTextRecorder.start()
                        if let rep = ordersTV.bitmapImageRepForCachingDisplay(in: metaRectAfter) {
                            ordersTV.cacheDisplay(in: metaRectAfter, to: rep)
                        }
                        let drawn = DrawnTextRecorder.stop().filter { $0.frame.intersects(metaRectAfter.insetBy(dx: -1, dy: -1)) }
                        overlay.isHidden = wasBtns
                        for btn in btnFrames {
                            for t in drawn {
                                let drawnW = min(t.frame.width, t.neededSize.width)
                                let inked = CGRect(x: t.frame.minX, y: t.frame.minY, width: drawnW, height: t.frame.height)
                                let inter = btn.intersection(inked)
                                #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(ctx): button \(btn) covers '\(t.text)' (\(inked))")
                            }
                        }

                        // Render PNG with hover buttons visible on META.
                        let data = try OffscreenRenderer.renderPNGData(
                            view: controller.workspaceRootView,
                            size: size,
                            appearance: theme == .dark ? .darkAqua : .aqua
                        )
                        try data.write(to: outDir.appendingPathComponent("\(ctx).png"))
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
        life.cancel()
        await listener.end()
        #expect(await gateway.wireFaults == [])
        await gateway.shutDown()
        if let failure { throw failure }
    }
}
