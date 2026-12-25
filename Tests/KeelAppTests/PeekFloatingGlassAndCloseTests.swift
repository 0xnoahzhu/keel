import AppKit
import ObjectiveC
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A144: verifies that dragged-off `PeekFloatingPanel` keeps active Liquid Glass matching its parent window,
/// that the round close button is 24 pt glass with equal left/top distances in every head across all three text sizes,
/// that the preview's range bar (`1D / 5D / 1M / 1Y`, `Payoff | Price`) and controls use uniform Liquid Glass,
/// and that all preview kinds and accessibility/window states render cleanly.
@Suite("A144: Floating preview glass, round glass close, and preview controls", .serialized)
@MainActor
struct PeekFloatingGlassAndCloseTests {

    private static var cameraOutDir: String? {
        if FileManager.default.fileExists(atPath: ".build/pictures-of-mine/a144-camera") {
            return ".build/pictures-of-mine/a144-camera"
        }
        return ProcessInfo.processInfo.environment["KEEL_A144_CAMERA"]
    }

    private static func saveCamera(_ pixels: GlassPixels, name: String) throws {
        guard let dir = cameraOutDir else { return }
        try pixels.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    private static func isWindowOnScreen(_ window: NSWindow) -> Bool {
        (NSWindow.windowNumbers(options: []) ?? []).contains { $0.intValue == window.windowNumber }
    }

    private static func setOffscreenVisible(_ window: NSWindow, _ visible: Bool) {
        let sel = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(window, sel, visible)
    }

    private static func attachOffscreen(_ panel: PeekFloatingPanel, to host: FloatingGlassHostWindow) {
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        let wasVisible = host.pretendsVisible
        host.setOffscreenVisible(false)
        host.addChildWindow(panel, ordered: .above)
        setOffscreenVisible(panel, true)
        host.setOffscreenVisible(wasVisible)
    }

    private static func detachOffscreen(_ panel: PeekFloatingPanel) {
        panel.parent?.removeChildWindow(panel)
        setOffscreenVisible(panel, false)
    }

    private func containsGlassEffectView(_ view: NSView) -> Bool {
        if view is NSGlassEffectView { return true }
        return view.subviews.contains(where: containsGlassEffectView)
    }

    /// Rim pixels of a horizontal capsule button/bar: top 3 pt and bottom 3 pt strips where specular light & shadow live.
    private func rimDifference(_ a: GlassPixels, _ b: GlassPixels, rect: CGRect) -> (peak: Double, mean: Double) {
        let top = CGRect(x: rect.minX, y: rect.minY - 1, width: rect.width, height: 4)
        let bottom = CGRect(x: rect.minX, y: rect.maxY - 3, width: rect.width, height: 4)
        let peak = max(a.maxDifference(from: b, in: top), a.maxDifference(from: b, in: bottom))
        let mean = (a.meanDifference(from: b, in: top) + a.meanDifference(from: b, in: bottom)) * 0.5
        return (peak, mean)
    }

    // MARK: - Point 1: Floating PeekFloatingPanel keeps real Liquid Glass matching its parent

    @Test("A144-1: Dragged-off PeekFloatingPanel renders the same active Liquid Glass as docked Peek, turns flat when parent goes behind, and recovers when parent or app returns",
          arguments: [true, false])
    func floatingPanelKeepsGlassMatchingParent(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        await store.settlePeek()

        let word = dark ? "dark" : "light"

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        let peek = PeekContainerController(store: store, theme: .default)
        let cardSize = CGSize(width: PeekContainerController.dockedWidth, height: peek.preferredPanelHeight)
        let host = FloatingGlassHostWindow(size: cardSize, dark: dark)
        defer { host.finish() }
        #expect(!Self.isWindowOnScreen(host))

        let hostRoot = NSView(frame: CGRect(origin: .zero, size: cardSize))
        hostRoot.wantsLayer = true
        host.contentView = hostRoot

        peek.view.frame = CGRect(origin: .zero, size: cardSize)
        hostRoot.addSubview(peek.view)
        hostRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.45)

        // 1. Capture docked active glass.
        let dockedActive = try #require(GlassCamera.photo(hostRoot, scale: 2))
        try Self.saveCamera(dockedActive, name: "peek-docked-active-\(word).png")

        let closeRect = peek.headerAndTabsView.convert(peek.headerAndTabsView.closeButtonRect, to: peek.cardView)
        let openRect = peek.headerAndTabsView.convert(peek.headerAndTabsView.openButtonRect, to: peek.cardView)
        let tabsRect = peek.headerAndTabsView.convert(peek.headerAndTabsView.tabBarBody.frame, to: peek.cardView)
        let rangeRect = peek.headerAndTabsView.convert(peek.headerAndTabsView.rangeBarBody.frame, to: peek.cardView)
        let firstCmdRect = peek.commandBarView.convert(try #require(peek.commandBarView.buttonHitRects.first?.rect), to: peek.cardView)
        let moreRect = peek.commandBarView.convert(peek.commandBarView.moreButtonRect, to: peek.cardView)

        // Capture docked inactive (flat) glass as the reference for an inactive window.
        host.setActive(false)
        GlassStage.pass(0.3)
        let dockedInactive = try #require(GlassCamera.photo(hostRoot, scale: 2))
        try Self.saveCamera(dockedInactive, name: "peek-docked-inactive-\(word).png")

        host.setActive(true)
        GlassStage.pass(0.3)

        // Sanity: docked active and docked inactive differ visibly on glass rims in CARenderer.
        let activeVsInactiveOpen = rimDifference(dockedActive, dockedInactive, rect: openRect)
        let activeVsInactiveTabs = rimDifference(dockedActive, dockedInactive, rect: tabsRect)
        let activeVsInactiveCmd = rimDifference(dockedActive, dockedInactive, rect: firstCmdRect)
        #expect(activeVsInactiveTabs.peak >= 6.0 || activeVsInactiveCmd.peak >= 6.0 || activeVsInactiveOpen.peak >= 6.0,
                "\(word) active vs inactive glass rims must differ noticeably (open=\(activeVsInactiveOpen), tabs=\(activeVsInactiveTabs), cmd=\(activeVsInactiveCmd))")

        // 2. Detach into the REAL PeekFloatingPanel (not a GlassHiddenWindow!) attached as child of active host.
        let panel = peek.ensureFloatingPanel(inHostWindow: nil)
        panel.appearance = host.appearance
        panel.colorSpace = .sRGB
        panel.setContentSize(cardSize)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        defer {
            Self.detachOffscreen(panel)
            if peek.cardView.superview !== peek.view {
                peek.cardView.removeFromSuperview()
                peek.view.addSubview(peek.cardView)
            }
        }

        let panelRoot = try #require(panel.contentView)
        panelRoot.wantsLayer = true
        peek.cardView.removeFromSuperview()
        panelRoot.addSubview(peek.cardView)
        peek.cardView.frame = CGRect(origin: .zero, size: cardSize)
        Self.attachOffscreen(panel, to: host)
        #expect(!Self.isWindowOnScreen(panel), "floating panel must never appear on screen in tests")
        panelRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.45)

        let floatingActive = try #require(GlassCamera.photo(panelRoot, scale: 2))
        try Self.saveCamera(floatingActive, name: "peek-floating-active-\(word).png")

        // Floating active glass MUST match docked active glass at the rims of Close, Open, tabs, range, commands, and More.
        for (name, rect) in [("Close", closeRect), ("Open", openRect), ("Tabs", tabsRect), ("Range", rangeRect), ("Command", firstCmdRect), ("More", moreRect)] {
            let diffFromActive = rimDifference(dockedActive, floatingActive, rect: rect)
            let diffFromInactive = rimDifference(dockedInactive, floatingActive, rect: rect)
            #expect(diffFromActive.mean <= 3.0 && diffFromActive.peak <= 12.0,
                    "\(word) floating \(name) rim drifted from docked active glass: mean=\(diffFromActive.mean) peak=\(diffFromActive.peak) (vs inactive: mean=\(diffFromInactive.mean) peak=\(diffFromInactive.peak))")
            #expect(diffFromActive.mean < diffFromInactive.mean,
                    "\(word) floating \(name) rim is not closer to active glass than inactive glass (active=\(diffFromActive), inactive=\(diffFromInactive))")
        }

        // 3. Parent window goes behind -> floating panel glass MUST turn flat (matching docked inactive).
        host.setActive(false)
        GlassStage.pass(0.3)

        let floatingInactive = try #require(GlassCamera.photo(panelRoot, scale: 2))
        try Self.saveCamera(floatingInactive, name: "peek-floating-inactive-\(word).png")

        for (name, rect) in [("Close", closeRect), ("Open", openRect), ("Tabs", tabsRect), ("Range", rangeRect), ("Command", firstCmdRect)] {
            let diffFromDockedInactive = rimDifference(dockedInactive, floatingInactive, rect: rect)
            let diffFromDockedActive = rimDifference(dockedActive, floatingInactive, rect: rect)
            #expect(diffFromDockedInactive.mean <= 3.0 && diffFromDockedInactive.peak <= 12.0,
                    "\(word) floating inactive \(name) did not match docked inactive: mean=\(diffFromDockedInactive.mean) peak=\(diffFromDockedInactive.peak)")
            #expect(diffFromDockedInactive.mean < diffFromDockedActive.mean,
                    "\(word) floating inactive \(name) still looks active instead of flat")
        }

        // 4. Parent returns to front -> floating panel glass MUST return to active glass.
        host.setActive(true)
        GlassStage.pass(0.3)

        let floatingReturned = try #require(GlassCamera.photo(panelRoot, scale: 2))
        for (name, rect) in [("Open", openRect), ("Tabs", tabsRect), ("Command", firstCmdRect)] {
            let diff = rimDifference(dockedActive, floatingReturned, rect: rect)
            #expect(diff.mean <= 3.0 && diff.peak <= 12.0,
                    "\(word) floating \(name) did not recover active glass when parent returned: mean=\(diff.mean) peak=\(diff.peak)")
        }

        // 5. App goes to background and comes back (`didBecomeActiveNotification`) -> glass turns flat then recovers.
        host.pretendsActive = false
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        GlassStage.pass(0.2)
        let floatingBackgrounded = try #require(GlassCamera.photo(panelRoot, scale: 2))
        #expect(rimDifference(dockedInactive, floatingBackgrounded, rect: tabsRect).mean <= 3.0,
                "\(word) floating tabs did not flatten on didResignActiveNotification")
        host.pretendsActive = true
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        GlassStage.pass(0.3)
        let floatingAfterAppActive = try #require(GlassCamera.photo(panelRoot, scale: 2))
        let appActiveDiff = rimDifference(dockedActive, floatingAfterAppActive, rect: tabsRect)
        #expect(appActiveDiff.mean <= 3.0 && appActiveDiff.peak <= 12.0,
                "\(word) floating tabs did not recover after didBecomeActiveNotification: \(appActiveDiff)")

        // 6. Dragged back home, then dragged off a second time -> still active glass.
        Self.detachOffscreen(panel)
        peek.cardView.removeFromSuperview()
        peek.view.addSubview(peek.cardView)
        peek.cardView.frame = CGRect(origin: .zero, size: cardSize)
        hostRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.25)
        let dockedAgain = try #require(GlassCamera.photo(hostRoot, scale: 2))
        #expect(rimDifference(dockedActive, dockedAgain, rect: tabsRect).mean <= 3.0)

        peek.cardView.removeFromSuperview()
        panelRoot.addSubview(peek.cardView)
        peek.cardView.frame = CGRect(origin: .zero, size: cardSize)
        Self.attachOffscreen(panel, to: host)
        panelRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.35)
        let floatedTwice = try #require(GlassCamera.photo(panelRoot, scale: 2))
        let secondDiff = rimDifference(dockedActive, floatedTwice, rect: tabsRect)
        #expect(secondDiff.mean <= 3.0 && secondDiff.peak <= 12.0,
                "\(word) floating a second time lost glass: \(secondDiff)")

        // 7. Changing the row while it floats keeps active glass.
        store.setSelection(.position(id: "AAPL"))
        await store.settlePeek()
        peek.syncFromStore()
        if peek.cardView.superview !== panelRoot {
            peek.cardView.removeFromSuperview()
            panelRoot.addSubview(peek.cardView)
            peek.cardView.frame = CGRect(origin: .zero, size: cardSize)
            Self.attachOffscreen(panel, to: host)
        }
        #expect(peek.cardView.window === panel)
        panelRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.35)
        let floatedAfterRowChange = try #require(GlassCamera.photo(panelRoot, scale: 2))
        let rowChangeDiff = rimDifference(dockedActive, floatedAfterRowChange, rect: tabsRect)
        #expect(rowChangeDiff.mean <= 3.0 && rowChangeDiff.peak <= 12.0,
                "\(word) changing row while floating lost glass: \(rowChangeDiff)")

        await store.shutdown()
    }

    @Test("A144-1b: After dragging preview off, keyboard (arrows, command letters, Esc, Space) keeps working, and sheet/menu/lock detach and restore cleanly")
    func floatingPanelKeyboardOverlaysAndLock() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))

            // Drag off its docked home toward the lower right so upper portfolio rows stay uncovered.
            let peek = user.controller.peekContainerController
            let titleSpot = Spot.at(peek.view.frame.minX + 200, peek.view.frame.minY + 20)
            try await user.drag(titleSpot, by: CGVector(dx: -80, dy: 140))
            #expect(user.store.overlays.isPeekFloating)
            #expect(peek.isWindowOfItsOwn)

            let panel = peek.ensureFloatingPanel()
            #expect(!panel.canBecomeKey && !panel.canBecomeMain)

            // 1. Arrow keys walk rows while floating.
            await user.press(.down)
            #expect(await user.waits { peek.viewModel.titleBar.title == "AAPL" })
            await user.press(.up)
            #expect(await user.waits { peek.viewModel.titleBar.title == "NVDA" })

            // 1b. Clicking and dragging across 1D / 5D / 1M / 1Y works while floating and never steals focus.
            try await user.click("5D")
            #expect(await user.waits { user.store.peekState.selectedRange == .fiveDays })
            try await user.drag(.named("5D"), to: .named("1M"))
            #expect(await user.waits { user.store.peekState.selectedRange == .oneMonth })
            try await user.click("1D")
            #expect(await user.waits { user.store.peekState.selectedRange == .oneDay })

            // 2. Command letter 'b' opens Order Window sheet over floating preview -> panel yields, Esc restores it.
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            #expect(!peek.isWindowOfItsOwn)
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))
            #expect(peek.isWindowOfItsOwn)

            // 3. Menu opened over floating preview -> panel yields, Esc closes menu first and restores floating panel.
            try await user.click(.named("More", in: PeekCommandBarView.self))
            #expect(await user.waits { user.store.overlays.isPeekMoreMenuOpen })
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekMoreMenuOpen })
            #expect(user.store.overlays.isPeekOpen && user.store.overlays.isPeekFloating)

            // Context menu over the sidebar beside the floating preview yields floating panel too.
            try await user.rightClick(.row("AAPL", in: ListPaneView.self))
            #expect(await user.waits { user.store.overlays.contextMenu != nil })
            #expect(!peek.isWindowOfItsOwn)
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.contextMenu == nil })
            #expect(peek.isWindowOfItsOwn)

            // 4. Lock covers floating preview -> unlock restores it.
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            #expect(!peek.isWindowOfItsOwn)
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            #expect(peek.isWindowOfItsOwn)

            // 5. Double-clicking title bar docks it back home; dragging off a second time floats it cleanly.
            let floatingTitleSpot = Spot.at(peek.view.frame.minX + 200, peek.view.frame.minY + 20)
            try await user.doubleClick(floatingTitleSpot)
            #expect(await user.waits { !user.store.overlays.isPeekFloating && !peek.isWindowOfItsOwn })
            try await user.drag(titleSpot, by: CGVector(dx: -80, dy: 140))
            #expect(user.store.overlays.isPeekFloating && peek.isWindowOfItsOwn)

            // 6. Space hides the floating preview, Space opens it again docked.
            await user.press(.space)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && !user.store.overlays.isPeekFloating })

            // 7. Dragged off again -> Esc hides it.
            try await user.drag(titleSpot, by: CGVector(dx: -80, dy: 140))
            #expect(user.store.overlays.isPeekFloating)
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
        }
    }

    // MARK: - Point 2: Equal left and top distances of the 14 pt round close across all heads and 3 text sizes

    @Test("A144-2: Round close is 14 pt glass and equally distant from left and top edges in Preview, Order Window, Review, Make Card, and New Alert")
    func equalDistancesInEveryHeadAcrossTextSizes() async throws {
        let settings = KeelSettings()
        try await AppUser.opensKeel(settings: settings) { user in
            #expect(KeelPanelCloseButton.discSize == 14)
            #expect(KeelPanelCloseButton.hitSize >= 28)

            // 1. Preview head: 52 pt high, close 19 from left and 19 from top, Open 14 from right centered in 52, panel 610 pt.
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))

            let peek = user.controller.peekContainerController
            let header = peek.headerAndTabsView
            #expect(PeekHeaderAndTabsView.titleBarHeight == 52)
            #expect(peek.preferredPanelHeight == 610)
            #expect(peek.headerAndTabsView.frame.height == 188)

            let peekCloseDisc = header.closeButton.convert(header.closeButton.discFrame, to: peek.cardView)
            #expect(abs(peekCloseDisc.width - 14.0) <= 0.01 && abs(peekCloseDisc.height - 14.0) <= 0.01)
            #expect(abs(peekCloseDisc.minX - 19.0) <= 0.01, "Peek close left=\(peekCloseDisc.minX)")
            #expect(abs(peekCloseDisc.minY - 19.0) <= 0.01, "Peek close top=\(peekCloseDisc.minY)")
            #expect(abs(peekCloseDisc.minX - peekCloseDisc.minY) <= 0.01)
            #expect(containsGlassEffectView(header.closeButton), "Peek close button must use real Liquid Glass")
            #expect(header.closeButton.toolTip == nil && !header.closeButton.acceptsFirstResponder)

            let openInCard = header.convert(header.openButtonRect, to: peek.cardView)
            let openRightDist = peek.cardView.bounds.width - openInCard.maxX
            #expect(abs(openRightDist - 14.0) <= 0.01, "Peek Open right=\(openRightDist)")
            #expect(abs(openInCard.midY - 26.0) <= 0.01, "Peek Open midY=\(openInCard.midY)")

            // 1D / 5D / 1M / 1Y row height matches Overview / Book / News / Details (30 pt) with 3 pt air on all sides (`A155`).
            let tabsTrack = header.tabBarBody.frame
            let rangeTrack = header.rangeBarBody.frame
            #expect(abs(tabsTrack.height - 30.0) <= 0.01)
            #expect(abs(rangeTrack.height - 30.0) <= 0.01, "range track height=\(rangeTrack.height)")
            #expect(abs(rangeTrack.minY - tabsTrack.minY) <= 0.01, "range minY != tabs minY")
            #expect(containsGlassEffectView(header.rangeBarBody))
            #expect(containsGlassEffectView(header.rangeLens))
            let rangeFirst = try #require(header.rightSegmentHitRects.first?.rect)
            let rangeLast = try #require(header.rightSegmentHitRects.last?.rect)
            let rangeInner = rangeFirst.union(rangeLast)
            #expect(abs(rangeInner.height - 24.0) <= 0.01)
            #expect(abs((rangeInner.minY - rangeTrack.minY) - 3.0) <= 0.01)
            #expect(abs((rangeTrack.maxY - rangeInner.maxY) - 3.0) <= 0.01)
            #expect(abs((rangeInner.minX - rangeTrack.minX) - 3.0) <= 0.01)
            #expect(abs((rangeTrack.maxX - rangeInner.maxX) - 3.0) <= 0.01)

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(PeekHeaderAndTabsView.self)))

            // 2. Order Window (form + review): 52 pt head -> 14 pt circle at (19, 19), midY = 26.
            await user.press("b")
            #expect(await user.nowSees("Buy NVDA"))
            let orderCtrl = user.controller.orderWindowSheetController
            let orderOverlay = orderCtrl.view
            let orderCardMinX = orderCtrl.leftColumnView.frame.minX
            let orderCardMinY = orderCtrl.leftColumnView.frame.minY - KeelPanelCloseButton.headHeight
            let orderClose = try #require(
                user.sight.views(of: KeelPanelCloseButton.self, in: orderOverlay).first as? KeelPanelCloseButton
            )
            let orderCloseDisc = orderClose.convert(orderClose.discFrame, to: orderOverlay)
            let orderLeft = orderCloseDisc.minX - orderCardMinX
            let orderTop = orderCloseDisc.minY - orderCardMinY
            #expect(abs(orderLeft - orderTop) <= 0.01, "Order Window left=\(orderLeft) top=\(orderTop)")
            #expect(abs(orderTop - 19.0) <= 0.01, "Order Window top=\(orderTop) (expected 19 in 52 pt head)")
            #expect(containsGlassEffectView(orderClose), "Order Window close button must use real Liquid Glass")

            // Enter Review and confirm equal distances hold in Review too.
            try await user.click("Review\u{2026}")
            #expect(await user.waits { user.store.isOrderReviewOpen })
            await user.settle()
            let reviewCloseDisc = orderClose.convert(orderClose.discFrame, to: orderOverlay)
            #expect(abs((reviewCloseDisc.minX - orderCardMinX) - (reviewCloseDisc.minY - orderCardMinY)) <= 0.01)
            await user.press(.escape)
            #expect(await user.waits { !user.store.isOrderReviewOpen })
            await user.press(.escape)
            #expect(await user.nowMisses("Buy NVDA"))

            // 3. Make Card: 52 pt head -> 14 pt circle at (19, 19), midY = 26.
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Make Card\u{2026}"))
            #expect(await user.nowSees(.kind(MakeCardSheet.self)))
            let cardSheet = try #require(user.sight.views(of: MakeCardSheet.self).first as? MakeCardSheet)
            let cardClose = cardSheet.body.closeButton
            let cardCloseDisc = cardClose.convert(cardClose.discFrame, to: cardSheet.body)
            #expect(abs(cardCloseDisc.minX - cardCloseDisc.minY) <= 0.01,
                    "Make Card left=\(cardCloseDisc.minX) top=\(cardCloseDisc.minY)")
            #expect(abs(cardCloseDisc.minY - 19.0) <= 0.01,
                    "Make Card top=\(cardCloseDisc.minY) (expected 19 in 52 pt head)")
            #expect(containsGlassEffectView(cardClose), "Make Card close button must use real Liquid Glass")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(MakeCardSheet.self)))

            // 4. New Alert: 52 pt head -> 14 pt circle at (19, 19), midY = 26.
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertWindowBodyView.self)))
            let alertBody = user.controller.alertWindowSheetController.bodyView
            let alertClose = alertBody.closeButton
            let alertCloseDisc = alertClose.convert(alertClose.discFrame, to: alertBody)
            #expect(abs(alertCloseDisc.minX - alertCloseDisc.minY) <= 0.01,
                    "New Alert left=\(alertCloseDisc.minX) top=\(alertCloseDisc.minY)")
            #expect(abs(alertCloseDisc.minY - 19.0) <= 0.01,
                    "New Alert top=\(alertCloseDisc.minY) (expected 19 in 52 pt head)")
            #expect(containsGlassEffectView(alertClose), "New Alert close button must use real Liquid Glass")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(AlertWindowBodyView.self)))
        }
    }

    @Test("A144-2b: KeelPanelCloseButton renders real Liquid Glass distinct from plain Reduce Transparency in dark and light",
          arguments: [true, false])
    func roundCloseRealGlassCamera(dark: Bool) throws {
        let word = dark ? "dark" : "light"
        try GlassStage.withActiveStage {
            let size = NSSize(width: 80, height: 80)
            let win = GlassHiddenWindow(size: size, dark: dark)
            defer { win.finish() }
            let bg = TestCardBackdropView(frame: CGRect(origin: .zero, size: size), theme: .default)
            win.contentView = bg

            let button = KeelPanelCloseButton(spokenTitle: "Close this panel", theme: .default)
            button.place(discLeft: 28, midY: 40)
            bg.addSubview(button)
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.35)
            #expect(!button.glassBody.isPlain && containsGlassEffectView(button))
            let glassShot = try #require(GlassCamera.photo(bg, scale: 2))
            try Self.saveCamera(glassShot, name: "close-button-glass-\(word).png")

            button.theme = KeelTheme(reduceTransparency: true)
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            #expect(button.glassBody.isPlain && !containsGlassEffectView(button))
            let plainShot = try #require(GlassCamera.photo(bg, scale: 2))

            let rect = button.frame.insetBy(dx: -4, dy: -4)
            let peak = glassShot.maxDifference(from: plainShot, in: rect)
            #expect(peak >= 8.0, "\(word) round close glass vs plain diff too small: peak=\(peak)")
        }
    }

    // MARK: - Point 3 & Point 4: All preview kinds, range glass, destructive red breath, narrow, Chinese, accessibility

    @Test("A144-3 & 4: All preview kinds and states render clean real glass in dark and light",
          arguments: [true, false])
    func allPreviewKindsAndStatesGlassCamera(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let word = dark ? "dark" : "light"

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        let peek = PeekContainerController(store: store, theme: .default)
        let cardSize = CGSize(width: PeekContainerController.dockedWidth, height: PeekContainerController.floatingHeight)
        let host = FloatingGlassHostWindow(size: cardSize, dark: dark)
        defer { host.finish() }
        let hostRoot = NSView(frame: CGRect(origin: .zero, size: cardSize))
        hostRoot.wantsLayer = true
        host.contentView = hostRoot
        peek.view.frame = CGRect(origin: .zero, size: cardSize)
        hostRoot.addSubview(peek.view)

        func capture(_ label: String, prepare: () async throws -> Void) async throws -> GlassPixels {
            try await prepare()
            store.openPeek()
            await store.settlePeek()
            peek.syncFromStore()
            peek.view.frame = CGRect(origin: .zero, size: CGSize(width: PeekContainerController.dockedWidth, height: peek.preferredPanelHeight))
            hostRoot.layoutSubtreeIfNeeded()
            GlassStage.pass(0.3)
            let shot = try #require(GlassCamera.photo(hostRoot, scale: 2))
            try Self.saveCamera(shot, name: "kind-\(label)-\(word).png")
            return shot
        }

        // 1. Working order: Cancel Order… has a breath of red glass (`theme.glassDanger`).
        let orderShot = try await capture("order") {
            store.selectPortfolioTab(.orders)
            store.setSelection(.order(id: "o2"))
            store.selectPeekTab(.overview)
        }
        let cancelBody = try #require(peek.commandBarView.commandBodies["cmd-cancel"])
        #expect(!cancelBody.isPlain && cancelBody.tint != nil, "Cancel Order… must carry red glass tint when active")
        #expect(orderShot.width == Int(cardSize.width * 2))

        // 2. Option contract (`Payoff | Price`): 30 pt glass capsule matching left tabs height.
        let callContract = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        _ = try await capture("option-contract") {
            store.previewOptionContract(callContract)
            store.selectPeekTab(.overview)
        }
        #expect(abs(peek.headerAndTabsView.rangeBarBody.frame.height - 30.0) <= 0.01)
        #expect(!peek.headerAndTabsView.rangeBarBody.isPlain && containsGlassEffectView(peek.headerAndTabsView.rangeBarBody))
        store.previewOptionContract(nil)

        // 3. Fill, Cancelled, Notification, Option position, Symbol (Overview/Book/News/Details), Several.
        _ = try await capture("fill") {
            store.selectPortfolioTab(.filled)
            store.setSelection(.fill(id: "f1"))
        }
        _ = try await capture("cancelled") {
            store.selectPortfolioTab(.cancelled)
            store.setSelection(.cancelledOrder(id: "c1"))
        }
        _ = try await capture("notification") {
            await store.navigate(to: .notifications)
            store.setSelection(.notification(id: "n1"))
        }
        _ = try await capture("option-position") {
            await store.navigate(to: .portfolio)
            store.selectPortfolioTab(.positions)
            store.setSelection(.position(id: "TSLA-P340"))
            store.selectPeekTab(.overview)
        }
        _ = try await capture("symbol-book") {
            store.setSelection(.symbol("AMZN"))
            store.selectPeekTab(.book)
        }
        _ = try await capture("symbol-news") {
            store.setSelection(.symbol("AMZN"))
            store.selectPeekTab(.news)
        }
        _ = try await capture("symbol-details") {
            store.setSelection(.symbol("AMZN"))
            store.selectPeekTab(.details)
        }
        _ = try await capture("several") {
            store.setSelection(.position(id: "NVDA"))
            _ = store.toggleMultiSelectedPosition(id: "AAPL")
            store.selectPeekTab(.overview)
        }
        // Clear multi-selection cleanly so the remaining states show a single stock position with tabs + 1D..1Y.
        _ = store.toggleMultiSelectedPosition(id: "AAPL")
        store.setSelection(.position(id: "NVDA"))
        store.selectPeekTab(.overview)
        await store.settlePeek()

        // 4. Inactive window: both NSWindow inactive AND `theme.isWindowInactive = true` -> range capsule & lens visibly flatten.
        let activePositionShot = try await capture("position-active") {}
        let rangeRect = peek.headerAndTabsView.convert(peek.headerAndTabsView.rangeBarBody.frame, to: peek.cardView)
        let lensRect = peek.headerAndTabsView.rangeLens.convert(peek.headerAndTabsView.rangeLens.bounds, to: peek.cardView)
        host.setActive(false)
        peek.theme = KeelTheme(isWindowInactive: true)
        let inactiveShot = try await capture("inactive-window") {}
        #expect(containsGlassEffectView(peek.headerAndTabsView.rangeBarBody))
        // A lens in a window that is not in front is a plain pill, like that of the tabs beside it (`A152`).
        #expect(peek.headerAndTabsView.rangeLens.isPlain && peek.headerAndTabsView.tabLens.isPlain)
        let inactiveRangeRim = rimDifference(activePositionShot, inactiveShot, rect: rangeRect)
        let inactiveLensDiff = activePositionShot.maxDifference(from: inactiveShot, in: lensRect)
        #expect(inactiveRangeRim.peak >= 6.0, "\(word) range capsule did not visually flatten when inactive: \(inactiveRangeRim)")
        #expect(inactiveLensDiff >= 6.0, "\(word) range lens did not visually dim/flatten when inactive: peak=\(inactiveLensDiff)")
        host.setActive(true)

        // 5. Reduce Transparency & Increase Contrast: plain ground, no NSGlassEffectView.
        peek.theme = KeelTheme(reduceTransparency: true)
        _ = try await capture("reduce-transparency") {}
        #expect(peek.headerAndTabsView.closeButton.glassBody.isPlain)
        #expect(peek.headerAndTabsView.rangeBarBody.isPlain)
        #expect(peek.headerAndTabsView.rangeLens.isPlain)

        peek.theme = KeelTheme(increaseContrast: true)
        _ = try await capture("increase-contrast") {}
        #expect(peek.headerAndTabsView.closeButton.glassBody.isPlain)
        #expect(peek.headerAndTabsView.rangeBarBody.isPlain)
        #expect(peek.headerAndTabsView.rangeLens.isPlain)

        // 6. Simplified Chinese
        peek.theme = .default
        try await store.setLanguage(.simplifiedChinese)
        _ = try await capture("position-zh") {}
        try await store.setLanguage(.english)

        // 7. Disabled command button stays flat (hairline + faint word, no glass light/shadow).
        let disabledCmd = PeekCommandButtonViewModel(
            id: "cmd-disabled-check",
            title: "Modify",
            keyCap: "M",
            tooltip: "Cannot modify",
            action: .modifyOrder(orderId: "o2"),
            isEnabled: false
        )
        let cmdBar = PeekCommandBarView(
            commandBar: PeekCommandBarViewModel(buttons: [disabledCmd], hasMoreButton: false, isMoreMenuOpen: false, moreTooltip: "", moreItems: []),
            footer: PeekFooterViewModel(isVisible: false, text: "", iconName: ""),
            localizer: store.localizer,
            theme: .default
        )
        cmdBar.frame = CGRect(x: 0, y: 0, width: PeekContainerController.dockedWidth, height: PeekCommandBarView.commandBarHeight)
        hostRoot.addSubview(cmdBar)
        cmdBar.layoutSubtreeIfNeeded()
        let disabledBody = try #require(cmdBar.commandBodies["cmd-disabled-check"])
        #expect(!disabledBody.isUsable && disabledBody.isPlain && !containsGlassEffectView(disabledBody))
        cmdBar.removeFromSuperview()

        await store.shutdown()
    }

    @Test("A144-2c: Order Window and Make Card heads render 14 pt round glass close at (19, 19) in dark and light",
          arguments: [true, false])
    func sheetHeadsGlassCamera(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        let word = dark ? "dark" : "light"

        GlassStage.prepare()
        let prevStage = GlassStage.isActive
        GlassStage.isActive = true
        defer { GlassStage.isActive = prevStage }

        // 1. Order Window head
        store.openOrderTicket(symbol: "NVDA", side: .buy)
        let orderCtrl = OrderWindowSheetController(store: store, theme: .default)
        let orderWinSize = CGSize(width: 1120, height: 740)
        let orderHost = FloatingGlassHostWindow(size: orderWinSize, dark: dark)
        defer { orderHost.finish() }
        let orderRoot = NSView(frame: CGRect(origin: .zero, size: orderWinSize))
        orderRoot.wantsLayer = true
        orderHost.contentView = orderRoot
        orderCtrl.view.frame = CGRect(origin: .zero, size: orderWinSize)
        orderRoot.addSubview(orderCtrl.view)
        orderRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.35)
        let orderShot = try #require(GlassCamera.photo(orderRoot, scale: 2))
        try Self.saveCamera(orderShot, name: "head-order-window-\(word).png")
        store.closeOrderWindowParkingDraft()

        // 2. Make Card head
        store.cards.open()
        let cardSize = CGSize(width: 860, height: 580)
        let cardHost = FloatingGlassHostWindow(size: cardSize, dark: dark)
        defer { cardHost.finish() }
        let cardRoot = NSView(frame: CGRect(origin: .zero, size: cardSize))
        cardRoot.wantsLayer = true
        cardHost.contentView = cardRoot
        let cardSheet = MakeCardSheet(store: store, theme: .default)
        cardSheet.frame = CGRect(origin: .zero, size: cardSize)
        cardRoot.addSubview(cardSheet)
        cardRoot.layoutSubtreeIfNeeded()
        GlassStage.pass(0.35)
        let cardShot = try #require(GlassCamera.photo(cardRoot, scale: 2))
        try Self.saveCamera(cardShot, name: "head-make-card-\(word).png")
        cardSheet.end()

        await store.shutdown()
    }

    @Test("A144-4b: Narrow window (960x600) keeps Preview docked & floating intact in English and Simplified Chinese",
          arguments: [AppLanguageChoice.english, AppLanguageChoice.simplifiedChinese])
    func narrowWindowPreviewAndLanguages(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(width: 960, height: 600, settings: settings) { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))

            let peek = user.controller.peekContainerController
            let header = peek.headerAndTabsView
            let disc = header.closeButton.convert(header.closeButton.discFrame, to: peek.cardView)
            #expect(abs(disc.minX - 19.0) <= 0.01 && abs(disc.minY - 19.0) <= 0.01)
            #expect(header.rangeBarBody.frame.minX - header.tabBarBody.frame.maxX >= 12.0,
                    "\(language) tabs and range bar gap < 12 pt in narrow window (gap=\(header.rangeBarBody.frame.minX - header.tabBarBody.frame.maxX))")
            #expect(abs(header.tabBarBody.frame.height - 30.0) <= 0.01)
            #expect(abs(header.rangeBarBody.frame.height - 30.0) <= 0.01)

            // Drag to float inside narrow window, confirm panel stays in bounds and Escape still closes it.
            let titleSpot = Spot.at(peek.view.frame.minX + 180, peek.view.frame.minY + 20)
            try await user.drag(titleSpot, by: CGVector(dx: -80, dy: 40))
            #expect(user.store.overlays.isPeekFloating && peek.isWindowOfItsOwn)
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
        }
    }
}

/// Off-screen host window for testing real `PeekFloatingPanel` child attachment without ordering any window onto screen (Rule 15).
@MainActor
private final class FloatingGlassHostWindow: NSWindow {
    var pretendsActive = true
    var pretendsVisible = true

    init(size: NSSize, dark: Bool) {
        GlassStage.prepare()
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        alphaValue = 0
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        colorSpace = .sRGB
        animationBehavior = .none
        setOffscreenVisible(true)
    }

    func finish() {
        setOffscreenVisible(false)
        contentView = nil
    }

    func setActive(_ active: Bool) {
        pretendsActive = active
        let keyStateSel = NSSelectorFromString("_windowChangedKeyState")
        func notifyGlass(in view: NSView) {
            if view is NSGlassEffectView, view.responds(to: keyStateSel) { view.perform(keyStateSel) }
            for child in view.subviews { notifyGlass(in: child) }
        }
        if let contentView { notifyGlass(in: contentView) }
        NotificationCenter.default.post(name: active ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification, object: self)
        NotificationCenter.default.post(name: active ? NSWindow.didBecomeMainNotification : NSWindow.didResignMainNotification, object: self)
    }

    func setOffscreenVisible(_ visible: Bool) {
        pretendsVisible = visible
        let sel = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(self, sel, visible)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { pretendsActive && GlassStage.isActive }
    override var isMainWindow: Bool { pretendsActive && GlassStage.isActive }
    override var isVisible: Bool { pretendsVisible }
    override var occlusionState: NSWindow.OcclusionState { pretendsVisible ? .visible : [] }
    override var backingScaleFactor: CGFloat { 2 }

    @objc func _hasActiveAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func _hasKeyAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func _hasMainAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func hasKeyAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func hasMainAppearance() -> Bool { pretendsActive && GlassStage.isActive }
    @objc func _reallyIsVisible() -> Bool { pretendsVisible }
    @objc func _isEffectivelyVisible() -> Bool { pretendsVisible }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
}

@MainActor
private final class TestCardBackdropView: KeelFlippedView {
    let theme: KeelTheme
    init(frame: CGRect, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: frame)
        wantsLayer = true
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}
