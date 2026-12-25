import AppKit
import Foundation
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Lean, deterministic A138 regression suite (no timing assertions, no logging):
/// checks redraw/layout/layer counts under quotes, idle/hidden timers & animations,
/// off-screen option chain row dirtying (Point 6), deferred auxiliary window teardown (Point 8),
/// About Keel icon loading without stand-in flash (Point 9), covered Charts page tile-need
/// retention (Point 10), and guard completeness (Point 11).
@Suite("A138 — What It Costs (Counts & Round 2 Regressions)", .serialized)
@MainActor
struct CostAuditA138Tests {
    private static func flushWindowLayoutAndDisplay(_ window: NSWindow) {
        guard let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        content.displayIfNeeded()
    }

    private struct DirtySnapshot {
        var displayCount = 0
        var layoutCount = 0
        var glassLayoutCount = 0
        var buttonDisplayCount = 0
        var chartCanvasDisplayCount = 0
    }

    private static func captureDirty(in window: NSWindow) -> DirtySnapshot {
        var snap = DirtySnapshot()
        @MainActor func walk(_ view: NSView, ancestorHidden: Bool) {
            let hidden = ancestorHidden || view.isHidden
            guard !hidden else { return }
            if view.needsDisplay { snap.displayCount += 1 }
            if view.needsLayout { snap.layoutCount += 1 }
            if NSStringFromClass(type(of: view)).contains("NSGlassEffectView"), view.needsLayout {
                snap.glassLayoutCount += 1
            }
            if view is KeelButton || view is KeelIconButton, view.needsDisplay {
                snap.buttonDisplayCount += 1
            }
            if view is ChartCanvasView, view.needsDisplay {
                snap.chartCanvasDisplayCount += 1
            }
            for sub in view.subviews { walk(sub, ancestorHidden: false) }
        }
        if let root = window.contentView { walk(root, ancestorHidden: false) }
        return snap
    }

    private static func collectActiveAnimations(in root: CALayer?) -> [String] {
        var found: [String] = []
        func walk(_ layer: CALayer) {
            if let keys = layer.animationKeys(), !keys.isEmpty { found.append(contentsOf: keys) }
            for child in layer.sublayers ?? [] { walk(child) }
        }
        if let root { walk(root) }
        return found
    }

    // MARK: - Round 1 Invariants (Counts Only, Fast)

    @Test("Quotes on Trade+Peek and Portfolio+Popout do not trigger layouts, glass layouts, button redraws, or full ChartCanvasView redraws")
    func quoteRedrawAndHiddenGridCounts() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            await user.press(.space)
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            var totalLay = 0
            var totalGlassLay = 0
            var totalBtnDisp = 0
            var totalChartDisp = 0
            var postDraw = 0

            for _ in 0..<5 {
                await user.store.stepSimulatedTick(count: 1)
                await user.settle()
                let snap = Self.captureDirty(in: user.window)
                totalLay += snap.layoutCount
                totalGlassLay += snap.glassLayoutCount
                totalBtnDisp += snap.buttonDisplayCount
                totalChartDisp += snap.chartCanvasDisplayCount
                Self.flushWindowLayoutAndDisplay(user.window)
                postDraw += Self.captureDirty(in: user.window).displayCount
            }

            #expect(totalLay == 0, "Quotes caused \(totalLay) view layouts on Trade+Peek")
            #expect(totalGlassLay == 0, "Quotes caused \(totalGlassLay) NSGlassEffectView layouts")
            #expect(totalBtnDisp == 0, "Quotes redrew \(totalBtnDisp) unchanged buttons")
            #expect(totalChartDisp == 0, "Live ticks dirtied full ChartCanvasView \(totalChartDisp) times")
            #expect(postDraw == 0, "draw(_:) left \(postDraw) views dirty after display")

            // Pop out Charts and return to Portfolio: hidden main-page Charts tiles must not be built.
            await user.press(.escape)
            await user.press("3", .command)
            await user.settle()
            _ = await user.store.popOutChartsSet()
            await user.press("1", .command)
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            await user.store.stepSimulatedTick(count: 2)
            await user.settle()
            #expect(user.controller.chartsPageViewController.viewModel.tiles.isEmpty, "Hidden Charts page must not build main-page tiles for pop-outs")
            #expect(user.controller.peekContainerController.floatingPanel == nil, "Closed Peek must release its floating panel")
        }
    }

    @Test("Hidden/locked idle window has zero steady wakeups, zero active animations, and bounded NoticeCapsuleView history")
    func idleHiddenTimersAndBoundedNotices() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // Cap NoticeCapsuleView.announcedMessages at 32.
            let capsule = user.controller.toolbarController.toolbarView.noticeCapsule
            for i in 0..<50 {
                capsule.show(Notice(
                    id: "n-\(i)", tone: .warning, symbolName: "wifi.slash",
                    title: "Notice \(i)", text: "Detail \(i)", act: nil, actTitle: "", goal: .connection, stays: false
                ), inRoom: 360, isAnimated: false)
            }
            #expect(capsule.announcedMessages.count <= 32)

            // Hidden unlocked window: main-window surfaces get zero wakeups over 65s on TestClock.
            await user.store.setHoldPrices(true)
            user.store.setMainWindowSeen(false)
            await user.settle()
            var mainWindowHits = 0
            let mainTok = user.store.addObserver(isVisible: { true }, restsWithMainWindow: true) { mainWindowHits += 1 }
            defer { user.store.removeObserver(mainTok) }
            for _ in 0..<65 {
                user.clock.advance(by: .seconds(1))
                await Task.yield()
            }
            #expect(mainWindowHits == 0, "Hidden main-window observer woke \(mainWindowHits) times")

            // Hidden locked window (settle past one-shot OutageDesk disconnect sound + NoticeQueue auto-dismiss,
            // then verify zero steady lock-timer wakeups, zero stateVersion bumps, and zero active animations over 65s).
            try await user.store.changeSetting(.autoReconnect(false))
            await user.store.setSimulatedConnection(up: false)
            _ = await user.store.lockWorkspace()
            for _ in 0..<40 {
                user.clock.advance(by: .seconds(1))
                await Task.yield()
            }
            await user.settle()
            var lockedHits = 0
            let lockTok = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) { lockedHits += 1 }
            defer { user.store.removeObserver(lockTok) }
            let vLocked = user.store.stateVersion
            for _ in 0..<65 {
                user.clock.advance(by: .seconds(1))
                await Task.yield()
            }
            #expect(lockedHits == 0 && user.store.stateVersion == vLocked, "Hidden locked window woke \(lockedHits) times")
            let activeAnimations = Self.collectActiveAnimations(in: user.window.contentView?.layer)
            #expect(activeAnimations.isEmpty)
        }
    }

    // MARK: - Point 6: OptionChainRowsDocumentView marks off-screen changed rows dirty

    @Test("Point 6: OptionChainRowsDocumentView marks changed rows outside visibleRect so scroll-ahead cache never shows stale prices")
    func optionChainMarksOffscreenChangedRowsDirty() throws {
        let calls = [OptionColumnHead(id: .bid, title: "Bid", help: "Bid"), OptionColumnHead(id: .ask, title: "Ask", help: "Ask")]
        let puts = [OptionColumnHead(id: .bid, title: "Bid", help: "Bid"), OptionColumnHead(id: .ask, title: "Ask", help: "Ask")]
        let heads = (calls: calls, strike: "Strike", puts: puts)
        let strikes = (0..<40).map { 150.0 + Double($0) * 2.5 }

        func makeRows(offscreenBid: String) -> OptionChainRows {
            OptionChainRows(strikes: strikes, spotPlace: nil, spot: nil) { i in
                let strike = strikes[i]
                let bidText = (i == 35) ? offscreenBid : "5.10"
                return OptionStrikeRow(
                    id: strike,
                    strikeText: String(format: "%.1f", strike),
                    tags: [],
                    isAtTheMoney: false,
                    isInsideExpectedMove: false,
                    isFirstInside: false,
                    isLastInside: false,
                    help: nil,
                    calls: [
                        OptionCell(id: .bid, text: bidText, legText: nil, legHelp: nil, isInTheMoney: i < 20, isCursor: false, help: nil, legSide: .sell),
                        OptionCell(id: .ask, text: "5.20", legText: nil, legHelp: nil, isInTheMoney: i < 20, isCursor: false, help: nil, legSide: .buy)
                    ],
                    puts: [
                        OptionCell(id: .bid, text: "4.10", legText: nil, legHelp: nil, isInTheMoney: i >= 20, isCursor: false, help: nil, legSide: .sell),
                        OptionCell(id: .ask, text: "4.20", legText: nil, legHelp: nil, isInTheMoney: i >= 20, isCursor: false, help: nil, legSide: .buy)
                    ]
                )
            }
        }

        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 640, height: 260))
        let doc = OptionChainRowsDocumentView(columnHeads: heads, rows: makeRows(offscreenBid: "5.10"), theme: .default)
        doc.frame = CGRect(x: 0, y: 0, width: 640, height: 40 * OptionChainTableView.rowHeight + 16)
        scroll.documentView = doc

        let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(scroll)
        scroll.layoutSubtreeIfNeeded()
        doc.displayIfNeeded()
        var invalidatedRects: [CGRect] = []
        doc.onRowRectInvalidated = { invalidatedRects.append($0) }

        // Row 35 sits well below visibleRect (rows 0..10). Updating row 35 must still call setNeedsDisplay(row35Rect)
        // so AppKit's scroll-ahead preparedContentRect cache never keeps stale option prices.
        let offscreenRowRect = doc.rowFrame(at: 35)
        #expect(!doc.visibleRect.intersects(offscreenRowRect))
        doc.rows = makeRows(offscreenBid: "6.45")
        #expect(invalidatedRects.contains(where: { $0.intersects(offscreenRowRect) }), "Off-screen changed option-chain row must be invalidated for AppKit scroll-ahead")
    }

    // MARK: - Point 8: AuxiliaryWindowHost 1s deferred release on store.clock

    @Test("Point 8: closed auxiliary window keeps content for 1s on store clock, reuses same window if reopened, and preserves Settings pane/scroll")
    func auxiliaryWindowDeferredReleaseAndReuse() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            if user.controller.auxiliaryWindows == nil {
                user.controller.useAuxiliaryWindows(beside: user.window)
            }
            let host = try #require(user.controller.auxiliaryWindows)

            // Open Settings on Trading pane.
            user.store.openSettings(pane: .trading)
            await user.settle()
            let firstWindow = try #require(host.windows["settings"])
            #expect(firstWindow.contentView != nil)

            // Close Settings: immediately after close, window & contentView remain intact for fade-out.
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()
            #expect(host.windows["settings"] === firstWindow, "Window must stay alive for 1s fade-out")
            #expect(firstWindow.contentView != nil, "contentView must not be cleared immediately after orderOut")

            // Reopen within 0.5s: the exact same NSWindow comes back.
            user.clock.advance(by: .milliseconds(400))
            await Task.yield()
            user.store.openSettings(pane: .trading)
            await user.settle()
            #expect(host.windows["settings"] === firstWindow, "Reopening within 1s must reuse the same window")

            // Close again and advance past 1s on store.clock: window is now released.
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()
            user.clock.advance(by: .milliseconds(1_200))
            for _ in 0..<10 { await Task.yield() }
            #expect(host.windows["settings"] == nil, "Window should be released 1s after closing")
            #expect(firstWindow.contentView == nil, "contentView should be detached once the 1s grace expires")

            // Reopening after release still restores the Settings pane cleanly.
            user.store.openSettings(pane: .trading)
            await user.settle()
            #expect(host.windows["settings"]?.contentView != nil)
        }
    }

    // MARK: - Point 9: About Keel never flashes stand-in while icon loads & notifies reopened windows

    @Test("Point 9: About Keel draws nothing while icon loads, notifies reopened views, and draws stand-in only when missing")
    func aboutWindowNoIconFlashAndReopenNotification() async throws {
        let clock = TestClock()
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()

        actor LoadGate {
            var waiters: [CheckedContinuation<Void, Never>] = []
            var released = false
            func wait() async {
                if released { return }
                await withCheckedContinuation { waiters.append($0) }
            }
            func release() {
                released = true
                let list = waiters
                waiters.removeAll()
                for c in list { c.resume() }
            }
        }
        let gate = LoadGate()
        AboutWindowController.resetIconCacheForTests { _ in
            await gate.wait()
            return nil // Return nil so we also verify the vector stand-in draws ONLY after loading completes.
        }
        defer { AboutWindowController.resetIconCacheForTests(loader: nil) }

        func iconCenterDiffFromBackground(_ card: NSView) -> CGFloat {
            let size = card.bounds.size
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 32
            )!
            rep.size = size
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!
            (card.appearance ?? NSAppearance(named: .darkAqua)!).performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = ctx
                let cg = ctx.cgContext
                cg.translateBy(x: 0, y: size.height)
                cg.scaleBy(x: 1, y: -1)
                card.draw(card.bounds)
                NSGraphicsContext.restoreGraphicsState()
            }
            let bg = rep.colorAt(x: 10, y: 10)!
            let iconMinX = Int((size.width - 64) * 0.5)
            let iconMaxX = iconMinX + 64
            var maxDiff: CGFloat = 0
            for y in stride(from: 54, to: 116, by: 3) {
                for x in stride(from: iconMinX + 2, to: iconMaxX - 2, by: 3) {
                    guard let c = rep.colorAt(x: x, y: y) else { continue }
                    let d = max(abs(bg.redComponent - c.redComponent), max(abs(bg.greenComponent - c.greenComponent), abs(bg.blueComponent - c.blueComponent)))
                    if d > maxDiff { maxDiff = d }
                }
            }
            return maxDiff
        }

        let about1 = AboutWindowController(store: store, theme: .default)
        let card1 = about1.embeddedCardView
        card1.appearance = NSAppearance(named: .darkAqua)
        card1.frame = CGRect(origin: .zero, size: AboutWindowController.preferredWindowSize)

        // 1. While icon load is in flight: icon box must stay blank (no stand-in flash).
        #expect(iconCenterDiffFromBackground(card1) < 0.02, "About Keel must not flash the drawn stand-in icon while the real icon is loading")

        // 2. A second About view opened while the load is still in flight must be notified when loading finishes.
        let about2 = AboutWindowController(store: store, theme: .default)
        let card2 = about2.embeddedCardView
        card2.appearance = NSAppearance(named: .darkAqua)
        card2.frame = CGRect(origin: .zero, size: AboutWindowController.preferredWindowSize)
        let hostWin = NSWindow(contentRect: card2.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        hostWin.contentView?.addSubview(card2)
        hostWin.contentView?.displayIfNeeded()
        _ = iconCenterDiffFromBackground(card2)
        let drawsBeforeRelease = about2.drawCountForTests
        card2.needsDisplay = false

        await gate.release()
        await AboutWindowController.waitForIconLoadForTests()
        #expect(about2.iconLoadInvalidationCountForTests == 1, "Reopened About Keel view must be notified when background icon load completes")
        #expect(card2.needsDisplay || about2.drawCountForTests > drawsBeforeRelease, "Reopened About Keel view must be marked dirty or redrawn after icon load completes")

        // 3. After load completes with nil icons, the vector stand-in draws cleanly.
        #expect(iconCenterDiffFromBackground(card2) > 0.05, "Vector stand-in should draw once icon load finishes with missing images")

        await store.shutdown()
    }

    // MARK: - Point 10: Covered Charts page keeps tile needs while building 0 main-page tiles

    @Test("Point 10: covered main Charts page with pop-out open keeps its MarketHub needs without building main tiles")
    func coveredChartsPageKeepsTileNeedsWithoutBuildingTiles() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("3", .command)
            await user.settle()
            _ = await user.store.popOutChartsSet()
            await user.settle()

            let mainSurface = MarketSurface.chartsGrid
            let needsBeforeCover = user.store.market.needs(for: mainSurface)
            #expect(!needsBeforeCover.isEmpty, "Charts main page should hold tile needs before being covered")

            // Cover the main window while staying on Charts with pop-out open.
            user.store.setMainWindowSeen(false)
            await user.store.stepSimulatedTick(count: 1)
            await user.settle()

            #expect(user.controller.chartsPageViewController.viewModel.tiles.isEmpty, "Covered Charts page must not build main-page tiles")
            let needsWhileCovered = user.store.market.needs(for: mainSurface)
            #expect(needsWhileCovered == needsBeforeCover, "Covered Charts page must keep its MarketHub tile needs instead of releasing them")
        }
    }

    // MARK: - Point 11: Guard completeness (TradeQuoteHeaderView tooltips, PortfolioPageViewController height, etc.)

    @Test("Point 11: TradeQuoteHeaderView updates disabledReason and alert badge tooltip even when booleans do not change")
    func tradeQuoteHeaderUpdatesTooltipsWhenOnlyReasonChanges() async throws {
        let clock = TestClock()
        let (store, rootDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        try await store.start()

        let header = TradeQuoteHeaderView(store: store, theme: .default)
        header.frame = CGRect(x: 0, y: 0, width: 960, height: TradeQuoteHeaderView.headerHeight)

        func makeModel(buyReason: String?, badgeTip: String?) -> TradeQuoteHeaderDisplayModel {
            TradeQuoteHeaderDisplayModel(
                symbol: "NVDA", name: "NVIDIA Corp", lastText: "184.35", changeText: "+2.10",
                changePercentText: "+1.15%", directionArrow: "▲", tone: .positive, sessionTag: nil,
                extendedCloseComparisonLine: nil, lastTradeTimestampText: "1:50 PM", hasOrderBookQuote: true,
                bidAskText: "184.34 × 184.36", bidAskSizesText: "100 × 200", dayRangeText: "180.00–185.00",
                volumeText: "42M", isDelayed: false, isFrozen: false, frozenText: nil, isReadOnlyIndex: false,
                readOnlyIndexExplanation: nil, proxyETFSymbol: nil,
                isBuyEnabled: false, buyDisabledReason: buyReason,
                isSellEnabled: true, sellDisabledReason: nil,
                isOptionsEnabled: true, optionsDisabledReason: nil,
                isAlertEnabled: true, alertDisabledReason: nil,
                activeAlertCount: 2, activeAlertBadgeText: "2", activeAlertBadgeTooltip: badgeTip
            )
        }

        header.displayModel = makeModel(buyReason: "Read-only connection", badgeTip: "2 alerts on NVDA")
        #expect(header.buyButton.disabledReason == "Read-only connection")
        #expect(header.alertCountButton.toolTip == "2 alerts on NVDA")

        header.displayModel = makeModel(buyReason: "Day Replay is open", badgeTip: "2 alerts (1 triggered)")
        #expect(header.buyButton.disabledReason == "Day Replay is open", "buyDisabledReason must update even when isBuyEnabled stayed false")
        #expect(header.alertCountButton.toolTip == "2 alerts (1 triggered)", "activeAlertBadgeTooltip must update even when count stayed 2")

        await store.shutdown()
    }

    @Test("Point 11: PortfolioPageViewController lays out when AccountSummaryView preferredHeight changes without structure flags changing")
    func portfolioPageRelayoutsWhenSummaryHeightChanges() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.settle()
            let pf = user.controller.portfolioPageViewController
            // Narrow the window so AccountSummaryView details wrap, then open What-If once.
            _ = await user.store.dispatchCommand(.whatIf)
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            // The head stands at a height that is no longer its own; no flag of the structure says so, only the next quote.
            let rightH = pf.accountSummaryView.frame.height
            pf.accountSummaryView.frame.size.height = rightH - 24
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: basePx + 0.25, bid: basePx + 0.24, ask: basePx + 0.26, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            pf.syncFromStore()
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            let expectedH = pf.accountSummaryView.preferredHeight(forWidth: pf.view.bounds.width)
            #expect(abs(pf.accountSummaryView.frame.height - expectedH) <= 1.0, "AccountSummaryView frame height \(pf.accountSummaryView.frame.height) must match preferredHeight \(expectedH) after the next quote")
            #expect(pf.accountSummaryView.frame.height == rightH)
        }
    }

    // MARK: - Round 3 Point 5: The Minute Stays Quiet (Unlocked, Untouched, Quiet Market)

    @Test("Round 3 Point 5: unlocked untouched Keel does zero work across three quiet minutes, then auto-locks at its time with the right first-frame minute")
    func unlockedQuietMinutesDoNoWorkAndAutoLockShowsRightFirstFrame() async throws {
        var settings = KeelSettings()
        settings.autoLockTimeout = .minutes5
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            let bio = try #require(user.store.effects.biometricAuth as? MockBiometricAuth)

            // Move into a quiet evening hour (8:05 PM ET, outside regular hours) and also exercise unlocking after
            // a 10-minute lock so LockScreenViewModel must reset its idle clock on unlock.
            user.clock.advance(by: .seconds(6 * 3600 + 13 * 60))
            _ = await user.store.lockWorkspace()
            await user.settle()
            user.clock.advance(by: .seconds(600))
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            #expect(!user.store.isLocked)
            let v0 = user.store.stateVersion
            let avail0 = bio.availabilityCheckCount
            let auth0 = bio.authenticateCallCount
            var observerCalls = 0
            let obsToken = user.store.addObserver(isVisible: { true }, restsWithMainWindow: false) {
                observerCalls += 1
            }
            defer { user.store.removeObserver(obsToken) }

            // Advance across 3 full simulated minutes (180 s, 3 minute changes) with nobody touching Keel.
            for _ in 0..<180 {
                user.clock.advance(by: .seconds(1))
                await Task.yield()
            }
            let dirty = Self.captureDirty(in: user.window)

            #expect(user.store.stateVersion == v0, "Unlocked quiet minutes called bumpVersion() \(user.store.stateVersion - v0) times")
            #expect(bio.availabilityCheckCount == avail0, "Unlocked quiet minutes checked LAContext/biometry \(bio.availabilityCheckCount - avail0) times")
            #expect(bio.authenticateCallCount == auth0, "Unlocked quiet minutes called biometric authenticate \(bio.authenticateCallCount - auth0) times")
            #expect(observerCalls == 0, "Unlocked quiet minutes notified observers \(observerCalls) times")
            #expect(dirty.displayCount == 0 && dirty.layoutCount == 0, "Unlocked quiet minutes dirtied \(dirty.displayCount) views and \(dirty.layoutCount) layouts")
            #expect(!user.store.isLocked, "Keel must stay unlocked after 3 minutes when auto-lock is 5 minutes")

            // Advance the remaining 2 minutes to reach the 5-minute auto-lock deadline.
            for _ in 0..<121 {
                user.clock.advance(by: .seconds(1))
                await Task.yield()
            }
            await user.settle()

            #expect(user.store.isLocked, "Auto-lock must fire at its 5-minute deadline")
            let expectedMinute = LockClockDisplay.format(date: user.clock.now).accessibilityLabel
            let lockVM = user.controller.lockScreenCoverView.viewModel
            let firstFrameClock = lockVM.chart(width: 800, height: 420).now.text
            #expect(firstFrameClock == expectedMinute, "Lock screen first frame showed '\(firstFrameClock)', expected '\(expectedMinute)'")
            #expect(user.store.lockState?.clockDisplay.accessibilityLabel == expectedMinute)
        }
    }

    // MARK: - Round 3 Point 3: Order Window & Columns Popover Zero Quote-Tick Layout/Chart Churn

    @Test("Round 3 Point 3: quotes while Order Window is open keep card backdrop clean, zero glass layouts, zero full ChartCanvasView redraws, and zero total layouts on fixed-price drafts")
    func orderWindowQuotesCauseZeroLayoutsAndZeroFullChartRedraws() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            await user.settle()
            await user.store.market.settled()
            await user.press("b")
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            let sheet = user.controller.orderWindowSheetController
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0

            @MainActor func countSheetBackdropDirty() -> Int {
                var hits = 0
                func walk(_ v: NSView) {
                    guard !v.isHidden else { return }
                    if NSStringFromClass(type(of: v)).contains("KeelGroundPart"), v.needsDisplay { hits += 1 }
                    for s in v.subviews { walk(s) }
                }
                walk(sheet.view)
                return hits
            }

            // Warm 1 quote so the order ticket settles its initial state.
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: basePx + 0.01, bid: basePx, ask: basePx + 0.02, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            sheet.reloadFromStore()
            Self.flushWindowLayoutAndDisplay(user.window)

            // 1. Default quote-following Limit order: zero glass layouts, zero full chart redraws, card backdrop untouched.
            let wholeBefore = sheet.timesDrawnWhole
            var followingGlassLayouts = 0
            var followingChartRedraws = 0
            var followingBackdropDirty = 0
            for i in 1...5 {
                let px = basePx + Double(i + 1) * 0.02
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                sheet.reloadFromStore()
                let snap = Self.captureDirty(in: user.window)
                followingGlassLayouts += snap.glassLayoutCount
                followingChartRedraws += snap.chartCanvasDisplayCount
                followingBackdropDirty += countSheetBackdropDirty()
                Self.flushWindowLayoutAndDisplay(user.window)
            }
            #expect(followingGlassLayouts == 0, "Quote-following Order Window triggered \(followingGlassLayouts) glass layouts")
            #expect(followingChartRedraws == 0, "Quote-following Order Window dirtied full ChartCanvasView \(followingChartRedraws) times")
            #expect(followingBackdropDirty == 0, "Quote-following Order Window dirtied card backdrop behind form glass \(followingBackdropDirty) times")
            #expect(sheet.timesDrawnWhole == wholeBefore, "Quote-following Order Window redrew whole card backdrop")

            // 2. Fixed-price Limit order: zero view layouts across the entire window as well.
            sheet.editField(.limitPrice, text: "180.00")
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            let wholeFixedBefore = sheet.timesDrawnWhole
            var fixedTotalLayouts = 0
            var fixedChartRedraws = 0
            var fixedBackdropDirty = 0
            for i in 6...10 {
                let px = basePx + Double(i + 1) * 0.02
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                sheet.reloadFromStore()
                let snap = Self.captureDirty(in: user.window)
                fixedTotalLayouts += snap.layoutCount
                fixedChartRedraws += snap.chartCanvasDisplayCount
                fixedBackdropDirty += countSheetBackdropDirty()
                Self.flushWindowLayoutAndDisplay(user.window)
            }
            #expect(fixedTotalLayouts == 0, "Fixed-price Order Window quotes triggered \(fixedTotalLayouts) view layouts across 5 ticks")
            #expect(fixedChartRedraws == 0, "Fixed-price Order Window quotes dirtied full ChartCanvasView \(fixedChartRedraws) times")
            #expect(fixedBackdropDirty == 0, "Fixed-price Order Window quotes dirtied card backdrop behind form glass \(fixedBackdropDirty) times")
            #expect(sheet.timesDrawnWhole == wholeFixedBefore, "Fixed-price Order Window quotes redrew whole card backdrop")
        }
    }

    @Test("Round 3 Point 3: quotes while Columns popover is open cause zero popover layouts and zero post-draw dirtying")
    func columnsPopoverStaysCleanOnQuotesAndNeverMutatesDuringDraw() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("1", .command)
            await user.settle()
            user.store.togglePopover(PortfolioColumnChooserViewModel.popoverId)
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)

            let pf = user.controller.portfolioPageViewController
            let popover = pf.columnChooserPopover
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0

            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: basePx + 0.25, bid: basePx + 0.24, ask: basePx + 0.26, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            pf.syncFromStore()

            var popLayouts = 0
            var popDisplays = 0
            @MainActor func walk(_ v: NSView) {
                guard !v.isHidden else { return }
                if v.needsLayout { popLayouts += 1 }
                if v.needsDisplay { popDisplays += 1 }
                for s in v.subviews { walk(s) }
            }
            walk(popover)
            #expect(popLayouts == 0, "Quote tick triggered \(popLayouts) layouts in Columns popover")
            #expect(popDisplays == 0, "Quote tick dirtied \(popDisplays) views in Columns popover")

            popover.displayIfNeeded()
            popLayouts = 0
            popDisplays = 0
            walk(popover)
            #expect(popLayouts == 0 && popDisplays == 0, "Drawing Columns popover left \(popLayouts) layouts and \(popDisplays) dirty views")
        }
    }

    // MARK: - Round 3 Follow-Up: Chart Pop-Out Glass Isolation & Covered/Minimized Pause

    @Test("Round 3 Follow-Up: popped-out candle tiles keep glass-overlapping layers clean on quotes, do zero work when covered or minimized, and catch up synchronously on frame 1")
    func chartPopOutWindowStaysCleanBehindGlassAndSkipsAllWorkWhenCoveredOrMinimized() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            await user.press("3", .command)
            await user.settle()
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.press("1", .command)
            await user.settle()
            await user.store.market.settled()
            await user.settle()

            let popCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let origPopWin = try #require(popCtrl.window)
            let popPane = try #require(user.controller.chartsPageViewController.popOutPanes["semis"])

            // Host popPane in a defer:false off-screen window so AppKit really flushes layer display state.
            let hostWin = NSWindow(
                contentRect: CGRect(x: -20_000, y: -20_000, width: origPopWin.frame.width, height: origPopWin.frame.height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            WindowHeadChrome.attachEmptyUnifiedToolbar(to: hostWin, kind: "chart")
            hostWin.isReleasedWhenClosed = false
            hostWin.contentView = popPane
            AppUserStage.putOnStage(hostWin)
            defer {
                AppUserStage.takeOffStage(hostWin)
                hostWin.contentView = nil
                origPopWin.contentView = popPane
            }

            user.store.setChartsWindowSeen(true, setId: "semis")
            await user.settle()
            Self.flushWindowLayoutAndDisplay(user.window)
            Self.flushWindowLayoutAndDisplay(hostWin)
            CATransaction.flush()

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0

            // 1. Uncovered live ticks: zero layouts, zero glass layouts, zero full ChartCanvasView redraws,
            //    and ZERO dirty subviews overlapping any tile's interval/remove glass button.
            var totalLay = 0
            var totalGlassLay = 0
            var totalChartFull = 0
            var glassBackdropOverlaps = 0

            for i in 1...5 {
                let px = basePx + Double(i) * 0.03
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                user.controller.chartsPageViewController.syncFromStore()

                let snap = Self.captureDirty(in: hostWin)
                totalLay += snap.layoutCount
                totalGlassLay += snap.glassLayoutCount
                totalChartFull += snap.chartCanvasDisplayCount
                for tile in popPane.gridView.tileViews where tile.showsCandles {
                    let glassFrames = [tile.intervalButton, tile.removeButton]
                        .filter { !$0.isHidden }
                        .map(\.frame)
                    for sub in tile.subviews where !sub.isHidden && sub !== tile.intervalButton && sub !== tile.removeButton {
                        let isDirty = sub.needsDisplay || sub.layer?.needsDisplay() == true
                        if isDirty && glassFrames.contains(where: { $0.intersects(sub.frame) }) {
                            glassBackdropOverlaps += 1
                        }
                    }
                }
                Self.flushWindowLayoutAndDisplay(hostWin)
                CATransaction.flush()
            }

            #expect(totalLay == 0, "Pop-out quotes triggered \(totalLay) view layouts")
            #expect(totalGlassLay == 0, "Pop-out quotes triggered \(totalGlassLay) glass layouts")
            #expect(totalChartFull == 0, "Pop-out quotes triggered \(totalChartFull) full ChartCanvasView redraws")
            #expect(glassBackdropOverlaps == 0, "Pop-out quotes dirtied \(glassBackdropOverlaps) layers overlapping tile glass buttons")

            // Verify live quote text, keep-on-top, interval change, and theme still update cleanly.
            let nvdaTile = try #require(popPane.gridView.tileView(of: "NVDA"))
            let expectedLive = KeelFormat.price(basePx + 0.15)
            #expect(nvdaTile.content.tile.lastText == expectedLive)
            user.store.toggleChartsPopOutKeepOnTop(setId: "semis")
            await user.settle()
            #expect(origPopWin.level == .floating)
            user.store.toggleChartsPopOutKeepOnTop(setId: "semis")
            await user.settle()
            #expect(origPopWin.level == .normal)
            Self.flushWindowLayoutAndDisplay(hostWin)
            CATransaction.flush()

            // 2. Covered by main window (`setChartsWindowSeen(false)`): zero pop-out tile builds, zero dirty views,
            //    MarketHub needs retained, and synchronous catch-up on first frame when uncovered.
            let surface = MarketSurface("charts.window.semis")
            let needsBeforeCover = user.store.market.needs(for: surface)
            #expect(!needsBeforeCover.isEmpty)

            user.store.setChartsWindowSeen(false, setId: "semis")
            let priceBeforeCover = nvdaTile.content.tile.lastText
            let coveredTargetPx = basePx + 2.50
            var coveredDirty = 0
            var coveredLayouts = 0
            for step in 1...5 {
                let px = basePx + 0.50 * Double(step)
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                await user.settle()
                @MainActor func countLayerDirty(_ v: NSView) {
                    guard !v.isHidden else { return }
                    if v.needsLayout { coveredLayouts += 1 }
                    if v.needsDisplay || v.layer?.needsDisplay() == true { coveredDirty += 1 }
                    for s in v.subviews { countLayerDirty(s) }
                }
                countLayerDirty(popPane)
            }
            #expect(coveredLayouts == 0, "Covered pop-out chart window laid out \(coveredLayouts) views on quotes")
            #expect(coveredDirty == 0, "Covered pop-out chart window dirtied \(coveredDirty) views/layers on quotes")
            #expect(nvdaTile.content.tile.lastText == priceBeforeCover, "Covered pop-out chart window must not rebuild tiles while out of sight")
            #expect(user.store.market.needs(for: surface) == needsBeforeCover, "Covered pop-out chart window must retain its MarketHub needs")

            // Uncover: must catch up SYNCHRONOUSLY before any RunLoop pass (first frame fresh).
            user.store.setChartsWindowSeen(true, setId: "semis")
            #expect(nvdaTile.content.tile.lastText == KeelFormat.price(coveredTargetPx), "Uncovered pop-out chart window must catch up synchronously on frame 1")
            Self.flushWindowLayoutAndDisplay(hostWin)
            CATransaction.flush()

            // 3. Minimized / app-hidden: zero work on quotes, synchronous catch-up on restore.
            user.store.setAppHidden(true)
            let priceBeforeHide = nvdaTile.content.tile.lastText
            let hiddenTargetPx = basePx + 4.00
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: hiddenTargetPx, bid: hiddenTargetPx - 0.01, ask: hiddenTargetPx + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            await user.settle()
            var hiddenDirty = 0
            @MainActor func countHiddenDirty(_ v: NSView) {
                guard !v.isHidden else { return }
                if v.needsDisplay || v.layer?.needsDisplay() == true { hiddenDirty += 1 }
                for s in v.subviews { countHiddenDirty(s) }
            }
            countHiddenDirty(popPane)
            #expect(hiddenDirty == 0, "Hidden pop-out chart window dirtied \(hiddenDirty) views/layers")
            #expect(nvdaTile.content.tile.lastText == priceBeforeHide)

            user.store.setAppHidden(false)
            #expect(nvdaTile.content.tile.lastText == KeelFormat.price(hiddenTargetPx), "Restored pop-out chart window must catch up synchronously on frame 1")
        }
    }

    @Test("A chart window that the lock hid is out of sight, and still comes back with the prices of now when Keel is unlocked")
    func chartWindowHiddenByTheLockComesBack() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.store.setHoldPrices(true)
            await user.press("3", .command)
            #expect(await user.store.popOutChartsSet(id: "semis"))
            await user.settle()
            await user.press("1", .command)
            await user.settle()
            let page = user.controller.chartsPageViewController
            page.isMainWindowShown = true
            let window = try #require(page.popOutWindows["semis"]?.window)
            let tile = try #require(page.popOutPanes["semis"]?.gridView.tileView(of: "NVDA"))
            AppUserStage.putOnStage(window)
            defer { AppUserStage.takeOffStage(window) }

            _ = await user.store.lockWorkspace()
            await user.settle()
            // AppKit says so when the lock has ordered the window out.
            user.store.setChartsWindowSeen(false, setId: "semis")
            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let price = (user.store.quote(for: nvda)?.last ?? 185.0) + 1.25
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: price, bid: price - 0.01, ask: price + 0.01, previousClose: 180.0, lastTradeTimestamp: user.clock.now))
            ])
            await user.store.flushBrokerEvents(cycles: 2)
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(!user.store.isLocked)
            #expect(tile.content.tile.lastText == KeelFormat.price(price), "the window stays hidden: \(tile.content.tile.lastText)")
            #expect(page.waitingPopOuts.isEmpty)
        }
    }
}
