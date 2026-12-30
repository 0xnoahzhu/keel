import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp
import KeelTestSupport

@Suite("KeelApp A05 — Space Quick Look (Peek) Preview Panel Across All 11 Kinds")
@MainActor
struct PeekPanelAppTests {

    private func verifyZeroRailCollisionsAndOverviewFit(
        _ peek: PeekContainerController,
        context label: String
    ) {
        let vm = peek.viewModel
        let railFrames = peek.stageCanvasView.placedRailEntryFrames
        #expect(railFrames.count == vm.stage.rail.count, "Rail frame count mismatch on \(label)")

        // Zero pairwise overlap & minimum `36 pt` (`51 pt` after 3-line entry) top-to-top pitch (`PANEL.md` W.4 & R11).
        if railFrames.count >= 2 {
            for idx in 1..<railFrames.count {
                let prev = railFrames[idx - 1]
                let curr = railFrames[idx]
                let prevHasL3 = (vm.stage.rail[idx - 1].line3 != nil)
                let minPitch: CGFloat = prevHasL3 ? 51.0 : 36.0
                #expect(
                    curr.minY - prev.minY >= minPitch - 0.1,
                    "Expected rail pitch >= \(minPitch) on \(label), got \(curr.minY - prev.minY)"
                )
                #expect(
                    !prev.insetBy(dx: 0, dy: 0.5).intersects(curr.insetBy(dx: 0, dy: 0.5)),
                    "Rail entries \(idx - 1) and \(idx) overlap on \(label)"
                )
            }
        }

        // Zero pairwise overlap across top vertical-line pills and bottom event-marker pills.
        let axisTags = peek.stageCanvasView.placedAxisTagFrames
        if axisTags.count >= 2 {
            for i in 0..<(axisTags.count - 1) {
                for j in (i + 1)..<axisTags.count where abs(axisTags[i].midY - axisTags[j].midY) < 12.0 {
                    #expect(
                        !axisTags[i].insetBy(dx: 0.5, dy: 0.5).intersects(axisTags[j].insetBy(dx: 0.5, dy: 0.5)),
                        "Stage axis tags \(i) and \(j) overlap on \(label)"
                    )
                }
            }
        }

        // Overview zero-scroll fit (`PANEL.md` R9): stage (`232 pt`) + lower section (`<= 104 pt`) fits inside `336 pt` body.
        if vm.isOverviewVisible {
            let lowerMaxH = CGFloat(vm.bodyHeight) - PeekStageCanvasView.stageHeight
            #expect(
                peek.overviewLowerView.measuredContentHeight <= lowerMaxH + 0.5,
                "Overview overflowed \(lowerMaxH) pt body budget on \(label): got \(peek.overviewLowerView.measuredContentHeight)"
            )
        }
    }

    @Test("A225 Part 2: Docked preview stands at 560 pt over Portfolio, Trade, Charts, and Notifications at 1440×900 without narrowing any page underneath")
    func dockedZeroContentOverlapAcrossAllFourPages() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let pages: [(WorkspacePageId, NSView)] = [
            (.portfolio, winCtrl.portfolioPageViewController.view),
            (.trade, winCtrl.tradePageViewController.view),
            (.charts, winCtrl.chartsPageViewController.view),
            (.notifications, winCtrl.notificationsPageViewController.view)
        ]

        var undockedPageFrames: [WorkspacePageId: CGRect] = [:]
        var undockedStripFrames: [WorkspacePageId: CGRect] = [:]
        for (page, pageView) in pages {
            await store.navigate(to: page)
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            undockedPageFrames[page] = winCtrl.workspaceRootView.convert(pageView.bounds, from: pageView)
            undockedStripFrames[page] = winCtrl.workspaceRootView.convert(winCtrl.marketStripView.bounds, from: winCtrl.marketStripView)
        }

        store.openPeek()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        for (page, pageView) in pages {
            await store.navigate(to: page)
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

            #expect(!winCtrl.peekContainerController.view.isHidden)
            let peekFrameInRoot = winCtrl.peekContainerController.view.frame
            let pageFrameInRoot = winCtrl.workspaceRootView.convert(pageView.bounds, from: pageView)
            let stripFrameInRoot = winCtrl.workspaceRootView.convert(winCtrl.marketStripView.bounds, from: winCtrl.marketStripView)

            #expect(peekFrameInRoot.width == 560.0)
            #expect(peekFrameInRoot.minX == 866.0) // 1440 - 560 - 14
            #expect(pageFrameInRoot == undockedPageFrames[page], "Docked Peek must not narrow or re-layout \(page)")
            #expect(stripFrameInRoot == undockedStripFrames[page], "Docked Peek must not narrow Market Strip on \(page)")
        }

        await store.shutdown()
    }

    @Test("All 11 kinds render non-blank in Light/Dark with zero rail collisions (>= 36 pt pitch), Overview R9 zero-scroll fit, and fixed tab height")
    func allElevenKindsRailPitchOverviewFitAndTabInvariance() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        store.openPeek()

        let peek = winCtrl.peekContainerController

        // The panel asks for what its open tab shows; the picture is judged once that has been answered.
        func syncAndLayout() async {
            winCtrl.syncFromStore()
            await store.settlePeek()
            await store.flushBrokerEvents()
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        }

        // 1. Kind 1 (`stockPosition` NVDA) + R9 tab & range invariance (`Overview -> Book -> News -> Details`)
        store.setSelection(.position(id: "NVDA"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .stockPosition)
        #expect(peek.preferredPanelHeight == 610.0)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 1 NVDA Overview")
        let overviewTabFrames = peek.headerAndTabsView.tabHitRects.map(\.rect)

        for tab in [PeekTabId.book, .news, .details, .overview] {
            store.selectPeekTab(tab)
            await syncAndLayout()
            #expect(peek.preferredPanelHeight == 610.0)
            #expect(peek.cardView.frame.height == 610.0)
            #expect(peek.headerAndTabsView.tabHitRects.map(\.rect) == overviewTabFrames)
            if tab != .overview {
                #expect(peek.headerAndTabsView.rightSegmentHitRects.isEmpty)
            } else {
                #expect(peek.headerAndTabsView.rightSegmentHitRects.count == 4)
            }
        }

        // 1M candles mode on Kind 1
        store.selectPeekRange(.oneMonth)
        await syncAndLayout()
        #expect(peek.viewModel.stage.isCandleSeries)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 1 NVDA 1M Candles")
        store.selectPeekRange(.oneDay)

        // 2. Kind 2 (`optionPosition` TSLA Dec 18 340 Put: coincident Strike/Alert + Time-left strip)
        store.setSelection(.position(id: "TSLA-P340"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .optionPosition)
        #expect(peek.overviewLowerView.optionTimeLeftStrip?.days.count == 15)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 2 TSLA-P340")

        // 3. Kind 3 (`symbol` AMZN: `.side` head column)
        store.setSelection(.symbol("AMZN"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .symbol)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 3 AMZN")

        // 4. Kind 4 (`workingOrder` AMD Buy 200 @ 134.00 + `Details` `QP.coverage` bar)
        store.selectPortfolioTab(.orders)
        store.setSelection(.order(id: "o2"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .workingOrder)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 4 AMD Order")
        store.selectPeekTab(.details)
        await syncAndLayout()
        #expect(peek.detailsScrollView.measuredDocumentHeight > 200.0)
        store.selectPeekTab(.overview)

        // 5. Kind 5 (`fill` AAPL Sold 50 @ 222.80)
        store.selectPortfolioTab(.filled)
        store.setSelection(.fill(id: "f1"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .fill)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 5 AAPL Fill")

        // 6. Kind 6 (`cancelledOrder` NVDA Sell 100 @ 195.00: active span start-fade + end-cap)
        store.selectPortfolioTab(.cancelled)
        store.setSelection(.cancelledOrder(id: "c1"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .cancelledOrder)
        #expect(peek.viewModel.stage.cancelledSpanMarks?.showStartFade == true)
        #expect(peek.viewModel.stage.cancelledSpanMarks?.showEndCap == true)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 6 NVDA Cancelled")

        // 7. Kind 7 (`optionContract` NVDA Dec 18 185 Call: `Payoff | Price`)
        let callContract = try CanonicalMarket.optionContract(
            underlying: "NVDA",
            expiry: "20261218",
            strike: 185.0,
            right: .call
        )
        store.previewOptionContract(callContract)
        await syncAndLayout()
        #expect(peek.viewModel.kind == .optionContract)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 7 Option Contract Payoff")
        store.selectPeekContractPictureMode(.price)
        await syncAndLayout()
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 7 Option Contract Price")
        store.selectPeekContractPictureMode(.payoff)
        store.previewOptionContract(nil)

        // 8. Kind 8 (`notification` `n1`: rejected-stop gap bracket)
        await store.navigate(to: .notifications)
        store.setSelection(.notification(id: "n1"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .notification)
        #expect(peek.viewModel.stage.customPaths.contains(where: { $0.style == .rejectedStopGapBracket }))
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 8 Rejected Stop Notification")

        // 9. Kind 9 (`tradingDay`, the account P&L curve of today)
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.filled)
        store.setDisplayMode(.gallery, for: .portfolio)
        store.setSelection(.tradeDay(id: "d-0"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .tradingDay)
        #expect(peek.viewModel.stage.statusText == nil)
        #expect(peek.viewModel.stage.customPaths.count == 1)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 9 Trading Day Curve")
        store.setDisplayMode(.list, for: .portfolio)

        // 10. Kind 10 (`index` `SPX` and inverse `VIX`)
        store.setSelection(.index("SPX"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .index)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 10 SPX Index")
        store.setSelection(.index("VIX"))
        await syncAndLayout()
        #expect(peek.viewModel.kind == .index)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 10 VIX Index")

        // 11. Kind 11 (`severalPositions` with 2 and 4 positions)
        store.selectPortfolioTab(.positions)
        store.setSelection(.position(id: "NVDA"))
        _ = store.toggleMultiSelectedPosition(id: "AAPL")
        await syncAndLayout()
        #expect(peek.viewModel.kind == .severalPositions)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 11 Two Positions")

        _ = store.toggleMultiSelectedPosition(id: "MSFT")
        _ = store.toggleMultiSelectedPosition(id: "SPY")
        await syncAndLayout()
        #expect(peek.viewModel.severalTable?.rows.count == 4)
        #expect(peek.viewModel.severalTable?.isScrollableWithBottomFade == true)
        verifyZeroRailCollisionsAndOverviewFit(peek, context: "Kind 11 Four Positions")

        // Verify off-screen rendering of the Peek card in Light and Dark without opening any window (Rule 15).
        let lightRep = try OffscreenRenderer.renderBitmap(
            view: peek.cardView,
            size: CGSize(width: 560, height: peek.preferredPanelHeight),
            appearance: .aqua
        )
        let darkRep = try OffscreenRenderer.renderBitmap(
            view: peek.cardView,
            size: CGSize(width: 560, height: peek.preferredPanelHeight),
            appearance: .darkAqua
        )
        let lightMetrics = OffscreenRenderer.inspect(bitmap: lightRep)
        let darkMetrics = OffscreenRenderer.inspect(bitmap: darkRep)
        #expect(!lightMetrics.isBlank)
        #expect(!darkMetrics.isBlank)
        #expect(lightMetrics.meanBrightness - darkMetrics.meanBrightness >= 20.0)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)

        await store.shutdown()
    }

    @Test("Float/dock round-trip (R2): >= 3 pt title-bar drag detaches over full-width content, NSPanel configures off-screen, double-click docks home, reopen starts docked")
    func floatAndDockRoundTripAndFloatingPanelConfig() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let peek = winCtrl.peekContainerController
        #expect(peek.viewModel.isDocked)
        // A225 Part 2: docked preview covers the page directly without narrowing Portfolio (full 1144 pt).
        let dockedW1 = winCtrl.portfolioPageViewController.view.bounds.width
        #expect(dockedW1 == 1144.0, "dockedW1=\(dockedW1) frame=\(winCtrl.portfolioPageViewController.view.frame)")

        // Sub-threshold drag (< 3 pt) keeps Peek docked.
        peek.headerAndTabsView.onBeginTitleDrag?()
        peek.headerAndTabsView.onUpdateTitleDrag?(-1.5, 1.0)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(peek.viewModel.isDocked)

        // Drag >= 3 pt detaches to float and restores full un-reflowed Portfolio content width (1144 pt).
        peek.headerAndTabsView.onUpdateTitleDrag?(-320.0, 48.0)
        peek.headerAndTabsView.onEndTitleDrag?()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(peek.viewModel.isFloating)
        let floatW = winCtrl.portfolioPageViewController.view.bounds.width
        #expect(floatW == 1144.0, "floatW=\(floatW) frame=\(winCtrl.portfolioPageViewController.view.frame)")
        #expect(peek.view.frame.minX == 546.0) // 866 - 320
        #expect(peek.view.frame.minY == 114.0) // 66 + 48

        // Inspect `PeekFloatingPanel` (`NSPanel`) properties without ever ordering onto screen (Rule 15).
        let panel = peek.ensureFloatingPanel(inHostWindow: nil)
        #expect(panel.isFloatingPanel)
        #expect(!panel.canBecomeKey)
        #expect(!panel.isVisible)
        #expect(panel.frame.width == 560.0)

        // Double-click title bar returns Peek to its docked home slot (`R2`).
        peek.headerAndTabsView.onDoubleClickTitleBar?()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(peek.viewModel.isDocked)
        #expect(peek.view.frame.minX == 866.0)
        let dockedW2 = winCtrl.portfolioPageViewController.view.bounds.width
        #expect(dockedW2 == 1144.0, "dockedW2=\(dockedW2) frame=\(winCtrl.portfolioPageViewController.view.frame)")

        // Closing while floating and reopening always starts docked at home (`R2`).
        store.floatPeek(to: PeekPanelPoint(x: 300.0, y: 120.0))
        peek.headerAndTabsView.onClose?()
        #expect(!store.overlays.isPeekOpen)
        store.openPeek()
        winCtrl.syncFromStore()
        #expect(peek.viewModel.isDocked)

        await store.shutdown()
    }

    @Test("R3 arrow walk, R4 unread notification & Trade symbol preservation, two-step Esc with More menu, R10 zero-send commands, and A05 Light/Dark snapshots")
    func walkUnreadPreservationMoreMenuAndSnapshots() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        // 1. `More ⌄` overflow menu & two-step `Esc` (`More` menu closes first, second `Esc` closes Peek).
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        winCtrl.peekContainerController.commandBarView.onToggleMoreMenu?()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(store.overlays.isPeekMoreMenuOpen)
        #expect(winCtrl.peekContainerController.moreMenuView != nil)

        _ = await store.handlePeekKeyEvent(KeyInputEvent(key: .escape))
        winCtrl.syncFromStore()
        #expect(!store.overlays.isPeekMoreMenuOpen)
        #expect(winCtrl.peekContainerController.moreMenuView == nil)
        #expect(store.overlays.isPeekOpen)

        _ = await store.handlePeekKeyEvent(KeyInputEvent(key: .escape))
        winCtrl.syncFromStore()
        #expect(!store.overlays.isPeekOpen)

        // 2. R4 on Trade: walking Watchlist while Peek is open previews without changing `navigation.activeSymbol`.
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.openPeek()
        #expect(store.navigation.activeSymbol == "NVDA")
        _ = await store.handlePeekKeyEvent(KeyInputEvent(key: .arrowDown))
        winCtrl.syncFromStore()
        #expect(store.navigation.activeSymbol == "NVDA")
        // The last panel stays until the values of the next symbol have come (A20).
        #expect(winCtrl.peekContainerController.viewModel.titleBar.title == "NVDA")
        await store.settlePeek()
        winCtrl.syncFromStore()
        #expect(winCtrl.peekContainerController.viewModel.titleBar.title == "AAPL")
        store.closePeek()
        #expect(store.selection == .symbol("NVDA"))

        // 3. R4 on Notifications: previewing & walking every notification preserves unread flags (`isUnread`).
        let initialUnreadIds = store.notificationEntries.filter(\.item.isUnread).map(\.id)
        #expect(!initialUnreadIds.isEmpty)
        await store.navigate(to: .notifications)
        store.setSelection(.notification(id: "n1"))
        store.openPeek()
        winCtrl.syncFromStore()
        for _ in 0..<store.notificationEntries.count {
            _ = await store.handlePeekKeyEvent(KeyInputEvent(key: .arrowDown))
            winCtrl.syncFromStore()
        }
        let postWalkUnreadIds = store.notificationEntries.filter(\.item.isUnread).map(\.id)
        #expect(postWalkUnreadIds == initialUnreadIds)

        // 4. R10: Command capsule opens Order Window without ever transmitting an order directly to `SimulatedBroker`.
        await store.navigate(to: .portfolio)
        store.setSelection(.position(id: "NVDA"))
        winCtrl.syncFromStore()
        let openOrdersBefore = store.liveOpenOrders.count
        let addBtn = try #require(winCtrl.peekContainerController.viewModel.commandBar.buttons.first)
        winCtrl.peekContainerController.commandBarView.onSelectCommand?(addBtn)
        await store.flushBrokerEvents()
        winCtrl.syncFromStore()
        #expect(store.liveOpenOrders.count == openOrdersBefore)
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)

        await store.shutdown()

        // 5. Render sample A05 snapshots in Light & Dark (`lum(light) - lum(dark) >= 20`).
        let snapOut = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a05-snap-test")
        defer { try? FileManager.default.removeItem(at: snapOut) }
        let records = try await SnapshotHarness.runAll(
            outputDirectory: snapOut,
            filterNames: ["peek-stock-position", "peek-option-position", "peek-symbol-book", "peek-notification-reject"]
        )
        #expect(records.count == 4)
        for rec in records {
            #expect(!rec.lightMetrics.isBlank)
            #expect(!rec.darkMetrics.isBlank)
            #expect(rec.brightnessDelta >= 20.0)
        }
    }

    @Test("Notifications page: with the panel open the arrow keys and Return are the panel's, with it closed they are the page's")
    func keysOfThePanelComeBeforeTheKeysOfTheNotificationsPage() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let window = MainWindowController(store: store, createLiveWindow: false)
        window.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        func press(_ keyCode: UInt16, _ characters: String = "") async throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ))
            await window.handleAppKitKeyEvent(event)
            window.syncFromStore()
            window.workspaceRootView.layoutSubtreeIfNeeded()
        }

        // The rejected sell stop: its blue button on the page is `Fix and Send Again…`, which opens the order window.
        let rejected = try #require(store.notificationEntries.first { $0.item.kind == .reject }).id
        await store.navigate(to: .notifications)
        store.setSelection(.notification(id: rejected))
        window.syncFromStore()

        // Space opens the panel on the selected notification; an arrow key moves the panel along the list.
        try await press(49, " ")
        #expect(store.overlays.isPeekOpen)
        let first = window.peekContainerController.viewModel.titleBar.title
        try await press(126)
        #expect(store.overlays.isPeekOpen)
        #expect(store.selection != .notification(id: rejected))
        try await press(125)
        #expect(store.selection == .notification(id: rejected))
        #expect(window.peekContainerController.viewModel.titleBar.title == first)

        // Return is the panel's Open (`PK.open`, `PK.ntGo`): the panel closes, and the rejected stop stands in the order window.
        try await press(36, "\r")
        #expect(!store.overlays.isPeekOpen)
        #expect(store.overlays.sheet != nil)

        // The order window has the keyboard now: neither Space nor an arrow key reaches the panel or the list behind it.
        try await press(49, " ")
        try await press(125)
        #expect(!store.overlays.isPeekOpen)
        #expect(store.selection == .notification(id: rejected))

        // With the panel closed, the arrow keys are the page's, and Return presses the blue button of the page.
        store.closeSheet(try #require(store.overlays.sheet).id)
        window.syncFromStore()
        try await press(126)
        #expect(!store.overlays.isPeekOpen)
        #expect(store.selection != .notification(id: rejected))
        try await press(125)
        try await press(36, "\r")
        #expect(!store.overlays.isPeekOpen)
        #expect(store.overlays.sheet != nil)
        await store.shutdown()
        await window.shutdown()
    }

    /// What VoiceOver finds in the picture of the panel.
    private func toldByStage(_ peek: PeekContainerController) -> [String] {
        (peek.stageCanvasView.accessibilityChildren() ?? []).compactMap { ($0 as? NSAccessibilityElement)?.accessibilityLabel() }
    }

    @Test("The panel holds its subscriptions while it is open, and none once it is closed or the app is locked")
    func subscriptionsOnlyWhileOpen() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let window = MainWindowController(store: store, createLiveWindow: false)
        window.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        #expect(!store.market.activeSurfaces.contains(.peek))

        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        let peek = window.peekContainerController
        #expect(store.market.activeSurfaces.contains(.peek))
        #expect(peek.viewModel.isWaitingForMarket)
        #expect(toldByStage(peek).contains(store.phraseBook.waitingHistory))
        await store.settlePeek()
        window.syncFromStore()
        #expect(!peek.viewModel.isWaitingForMarket)
        #expect(!toldByStage(peek).contains(store.phraseBook.waitingHistory))
        #expect(!toldByStage(peek).isEmpty)

        store.closePeek()
        #expect(!store.market.activeSurfaces.contains(.peek))
        store.openPeek()
        #expect(store.market.activeSurfaces.contains(.peek))
        _ = await store.lockWorkspace()
        #expect(!store.market.activeSurfaces.contains(.peek))
        await store.shutdown()
        await window.shutdown()
    }
}
