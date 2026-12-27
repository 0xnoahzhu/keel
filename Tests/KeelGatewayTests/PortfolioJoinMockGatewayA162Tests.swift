// Chinese is written as escapes or taken from the catalog: the repository holds it only in the *.lproj files.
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

/// Joining A161/A162 onto A165/A195/A198/A199 with the orders of the MockGateway (`WireScenarioBuilder.rehearsalDay`):
/// sweeps Portfolio across 960, 1100, 1280, 1440, 1700, with and without docked preview, in HK 12h (EN) & Shanghai 24h (ZH),
/// chosen and unselected rows, across all 4 tabs, checking zero cut/covered/lost clock or figure text and zero stray ET.
@Suite("A162 Join: MockGateway Portfolio across 960..1700, docked preview, zones, and languages", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct PortfolioJoinMockGatewayA162Tests {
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

    @Test("MockGateway Portfolio across 960/1100/1280/1440/1700, with/without docked preview, HK 12h EN & Shanghai 24h ZH, chosen & unselected rows, all 4 tabs")
    func mockGatewayPortfolioJoinAcrossWidthsAndZones() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a162-join-mock")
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
        await app.mainWindowController?.shutdown()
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

            let zhET = "\u{7F8E}\u{4E1C}"
            let configs: [(tag: String, lang: AppLanguageChoice, zone: TimeZoneChoice, fmt: TimeFormatChoice, header: String)] = [
                ("hk-12-en", .english, .hongKong, .hour12, "Time (HKT)"),
                ("sh-24-zh", .simplifiedChinese, .shanghai, .hour24, "\u{4E0A}\u{6D77}\u{65F6}\u{95F4}")
            ]
            let widths: [CGFloat] = [960, 1100, 1280, 1440, 1700]
            let tabs: [PortfolioTabId] = [.positions, .orders, .filled, .cancelled]

            for cfg in configs {
                try await store.changeSetting(.language(cfg.lang))
                try await store.changeSetting(.timeZone(cfg.zone))
                try await store.changeSetting(.timeFormat(cfg.fmt))

                for width in widths {
                    let size = CGSize(width: width, height: 900)
                    for dockedPreview in [false, true] {
                        if dockedPreview {
                            if !store.overlays.isPeekOpen { store.openPeek() }
                            if store.overlays.isPeekFloating { store.dockPeekHome() }
                        } else if store.overlays.isPeekOpen {
                            store.closePeek()
                        }
                        window.setContentSize(size)
                        controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                        controller.syncFromStore()
                        controller.workspaceRootView.layoutSubtreeIfNeeded()
                        try? await Task.sleep(for: .milliseconds(25))

                        for tab in tabs {
                            store.selectPortfolioTab(tab)
                            for chosen in [false, true] {
                                if !chosen {
                                    store.setSelection(nil)
                                } else {
                                    switch tab {
                                    case .positions:
                                        if let pid = tv.portfolioViewModel.positionsTab.selectablePositionIds.first { store.setSelection(.position(id: pid)) }
                                    case .orders:
                                        if let oid = tv.portfolioViewModel.ordersTab.workingRows.first?.orderId { store.setSelection(.order(id: oid)) }
                                    case .filled:
                                        if let eid = tv.portfolioViewModel.filledTab.daySections.first?.rows.first?.executionId { store.setSelection(.fill(id: eid)) }
                                    case .cancelled:
                                        if let cid = tv.portfolioViewModel.cancelledTab.rows.first?.orderId { store.setSelection(.cancelledOrder(id: cid)) }
                                    }
                                }
                                controller.syncFromStore()
                                controller.workspaceRootView.layoutSubtreeIfNeeded()

                                let canvas: PortfolioCanvasNSTableView = switch tab {
                                case .positions: tv.positionsTableView
                                case .orders: tv.ordersTableView
                                case .filled: tv.filledTableView
                                case .cancelled: tv.cancelledTableView
                                }
                                let ctx = "[mock \(cfg.tag) w=\(Int(width)) peek=\(dockedPreview) tab=\(tab.rawValue) chosen=\(chosen)]"

                                if tab == .filled || tab == .cancelled || (tab == .orders && !dockedPreview) {
                                    let titles = canvas.tableColumns.map(\.title)
                                    #expect(titles.contains { $0 == cfg.header || $0.contains(store.localizer.clockZoneName) }, "\(ctx): missing time header '\(cfg.header)' in \(titles)")
                                } else if tab == .orders, let timeCol = canvas.tableColumns.first(where: { $0.identifier.rawValue == "time" }) {
                                    #expect(
                                        timeCol.title == cfg.header || timeCol.title.contains(store.localizer.clockZoneName),
                                        "\(ctx): docked Orders time header '\(timeCol.title)' did not match '\(cfg.header)'"
                                    )
                                }

                                // Verify no stray ET and no clipped clock/header text on canvas + header
                                var drawn: Set<DrawnText> = []
                                if canvas.bounds.width > 0 && canvas.bounds.height > 0 {
                                    DrawnTextRecorder.start()
                                    if let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
                                        canvas.cacheDisplay(in: canvas.bounds, to: rep)
                                    }
                                    if let hdr = canvas.headerView, hdr.bounds.width > 0 && hdr.bounds.height > 0,
                                       let hrep = hdr.bitmapImageRepForCachingDisplay(in: hdr.bounds) {
                                        hdr.cacheDisplay(in: hdr.bounds, to: hrep)
                                    }
                                    drawn = DrawnTextRecorder.stop()
                                }
                                for item in drawn {
                                    #expect(item.text.firstMatch(of: #/\bET\b/#) == nil && !item.text.contains(zhET), "\(ctx): stray ET in '\(item.text)'")
                                    if cfg.fmt == .hour24 {
                                        #expect(item.text.firstMatch(of: #/\b\d{1,2}:\d{2}(?::\d{2})?\s+[AP]M\b/#) == nil, "\(ctx): stray AM/PM in '\(item.text)'")
                                    }
                                    if item.isCutOff {
                                        let isClockOrHeader = item.text.contains(":")
                                            || item.text == cfg.header
                                            || item.text.contains("HKT")
                                            || item.text.contains("\u{4E0A}\u{6D77}")
                                        #expect(!isClockOrHeader, "\(ctx): clipped time/header '\(item.text)'")
                                    }
                                }

                                // Verify chosen-row buttons never cover drawn row text
                                if chosen && canvas.selectedRow >= 0 {
                                    let rowRect = canvas.rect(ofRow: canvas.selectedRow)
                                    if rowRect.width > 0 && rowRect.height > 0 {
                                        let btnFrames = canvas.rowActionsOverlay.bodiesById.values
                                            .filter { !$0.isHidden }
                                            .map { canvas.convert($0.bounds, from: $0) }
                                            .filter { $0.intersects(rowRect) }
                                        if !btnFrames.isEmpty {
                                            let wasHidden = canvas.rowActionsOverlay.isHidden
                                            canvas.rowActionsOverlay.isHidden = true
                                            DrawnTextRecorder.start()
                                            if let rep = canvas.bitmapImageRepForCachingDisplay(in: rowRect) {
                                                canvas.cacheDisplay(in: rowRect, to: rep)
                                            }
                                            let rowDrawn = DrawnTextRecorder.stop().filter { $0.frame.intersects(rowRect.insetBy(dx: -1, dy: -1)) }
                                            canvas.rowActionsOverlay.isHidden = wasHidden
                                            for btn in btnFrames {
                                                for t in rowDrawn {
                                                    let drawnW = min(t.frame.width, t.neededSize.width)
                                                    let symMaxX = canvas.numberOfColumns > 0 ? canvas.rect(ofColumn: 0).maxX : 0
                                                    let inked: CGRect
                                                    if symMaxX > 0 && t.frame.minX >= symMaxX - 2 && t.text.allSatisfy({ $0.isNumber || $0 == "," || $0 == "." || $0 == "+" || $0 == "\u{2212}" || $0 == "-" }) {
                                                        inked = CGRect(x: t.frame.maxX - drawnW, y: t.frame.minY, width: drawnW, height: t.frame.height)
                                                    } else {
                                                        inked = CGRect(x: t.frame.minX, y: t.frame.minY, width: drawnW, height: t.frame.height)
                                                    }
                                                    let inter = btn.intersection(inked)
                                                    #expect(inter.isNull || inter.width < 1 || inter.height < 1, "\(ctx): button \(btn) covers '\(t.text)' (\(inked))")
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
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
