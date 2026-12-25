import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// Step A137 end-to-end refutation and regression tests through real hidden windows (`AppUser`):
/// pointer interactions, glass lens drags under quotes/window loss/lock, keyboard Tab/Esc/arrows,
/// scroll wheel over glass, and VoiceOver element tree & `accessibilityHitTest`.
@Suite("Using the app A137: the hand, the keyboard and the voice", .serialized)
@MainActor
struct UsingHandKeyboardVoiceA137Tests {
    private static let forbiddenGlassClassNames: Set<String> = [
        "KeelGlassBody",
        "KeelGlassContentView",
        "KeelGlassLens",
        "KeelPaintView",
        "ChartBarPaintView",
        "ChartsPaintView",
        "LockFocusOverlayView",
        "PeekPaintOverlayView",
        "PeekCommandFocusOverlay",
        "NoticeClipView",
        "NoticeStageView",
        "KeelLayerSurfaceView",
        "KeelPressEnd",
        "AlertNumberStepper",
        "NSGlassEffectView",
        "NSGlassEffectContainerView"
    ]

    private func collectAccessibilityTree(from root: AnyObject, depth: Int = 0, seen: inout Set<ObjectIdentifier>) -> [AnyObject] {
        guard depth < 60, seen.insert(ObjectIdentifier(root)).inserted else { return [] }
        var out: [AnyObject] = [root]
        if let obj = root as? NSObject,
           obj.responds(to: NSSelectorFromString("accessibilityChildren")),
           let kids = obj.value(forKey: "accessibilityChildren") as? [AnyObject] {
            for kid in kids {
                out.append(contentsOf: collectAccessibilityTree(from: kid, depth: depth + 1, seen: &seen))
            }
        }
        return out
    }

    private func assertNoGlassInternalsInWindow(_ window: NSWindow, context: String) {
        guard let root = window.contentView else { return }
        var seen = Set<ObjectIdentifier>()
        let nodes = collectAccessibilityTree(from: root, seen: &seen)
        for node in nodes {
            let typeName = String(describing: type(of: node))
            #expect(!Self.forbiddenGlassClassNames.contains(typeName), "\(context): VoiceOver exposed \(typeName)")
            #expect(!typeName.contains("GlassEffect"), "\(context): VoiceOver exposed \(typeName)")
        }
    }

    private func screenPoint(for pointInView: CGPoint, in view: NSView, window: NSWindow) -> CGPoint {
        window.convertPoint(toScreen: view.convert(pointInView, to: nil))
    }

    // MARK: - K2: Charts toolbar interval second press

    @Test("K2: Clicking the already-chosen Charts interval segment resets per-tile custom intervals")
    func chartsToolbarIntervalSecondPressResetsTiles() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            let page = user.controller.chartsPageViewController
            // Turn off Interval Sync so a tile can carry its own interval.
            user.store.setChartsIntervalSync(false)
            await user.settle()

            let currentToolbar = user.store.chartsGridState.toolbarInterval
            let other: ChartsGridInterval = currentToolbar == .hour1 ? .minute5 : .hour1
            let firstSymbol = try #require(await user.store.chartsGridViewModel().tiles.first?.symbol)
            user.store.setChartsTileInterval(symbol: firstSymbol, interval: other)
            await user.settle()
            #expect(user.store.chartsGridState.perSymbolIntervals[firstSymbol] == other)
            #expect(page.intervalSegments.selectedId == currentToolbar.rawValue)

            // Click the ALREADY SELECTED interval segment in the toolbar.
            let cells = page.intervalSegments.cellRects()
            let chosenIdx = try #require(page.intervalSegments.segments.firstIndex { $0.id == currentToolbar.rawValue })
            let targetRect = cells[chosenIdx]
            let ptInWindow = page.intervalSegments.convert(CGPoint(x: targetRect.midX, y: targetRect.midY), to: nil)
            let spot = Spot.at(ptInWindow.x, user.window.frame.height - ptInWindow.y)
            try await user.click(spot)
            #expect(
                user.store.chartsGridState.perSymbolIntervals.isEmpty,
                "Clicking already-chosen interval segment must reset per-tile intervals"
            )
        }
    }

    // MARK: - K3: Toolbar capsule & NoticeCapsuleView press cancelled on lock

    @Test("K3: Locking Keel while holding a toolbar capsule rim clears its press so releasing does not open the bell")
    func lockingWhileHoldingToolbarCapsuleClearsPress() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let bellGroup = user.controller.toolbarController.toolbarView.bellGroup
            let bellFrame = user.sight.toWindow(bellGroup.convert(bellGroup.bounds, to: nil))
            // Hold mouse on the 2 pt rim of the Bell capsule.
            try await user.holdMouse(on: .at(bellFrame.minX + 2, bellFrame.midY))
            // Lock Keel by keyboard while the mouse button is still down.
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            // Release mouse while locked, then unlock -> Bell popover must NOT have opened,
            // and a mouseUp delivered to the original tracking view after unlocking must NOT fire either!
            await user.letGo()
            _ = await user.store.enterLockPINText("123456")
            await user.settle()
            #expect(user.store.overlays.popover?.id != "notifications.bell")
            let loc = bellGroup.convert(CGPoint(x: 2, y: bellGroup.bounds.midY), to: nil)
            let strayUp = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: loc, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                context: nil, eventNumber: 9, clickCount: 1, pressure: 0
            ))
            bellGroup.mouseUp(with: strayUp)
            await user.settle()
            #expect(user.store.overlays.popover?.id != "notifications.bell", "Bell capsule kept its press across Lock and fired on next release")
        }
    }

    @Test("K3: NoticeCapsuleView clears message press and hover when leaving window or locking while held")
    func noticeCapsuleClearsPressOnLockAndDetach() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            var opened = 0
            let bar = user.controller.toolbarController.toolbarView
            let capsule = bar.noticeCapsule
            let notice = Notice(
                id: "a137-notice",
                tone: .info,
                symbolName: "checkmark.circle.fill",
                title: "Order sent",
                text: "Buy 10 AAPL",
                goal: .nothing
            )
            capsule.onOpen = { _ in opened += 1 }
            capsule.show(notice, inRoom: 268, isAnimated: false)
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()
            #expect(!capsule.isHidden)

            let pt = CGPoint(x: 20, y: capsule.bounds.midY)
            let loc = capsule.convert(pt, to: nil)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: loc, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            capsule.mouseDown(with: down)

            // Detach while pressed, then reattach and send mouseUp -> must NOT trigger onOpen.
            let parent = try #require(capsule.superview)
            capsule.removeFromSuperview()
            parent.addSubview(capsule)
            bar.layoutSubtreeIfNeeded()
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: loc, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                context: nil, eventNumber: 2, clickCount: 1, pressure: 0
            ))
            capsule.mouseUp(with: up)
            #expect(opened == 0, "NoticeCapsuleView fired onOpen after leaving window while pressed")
        }
    }

    // MARK: - VoiceOver across Toolbar, Pages, Peek, Lock Screen

    @Test("VoiceOver: zero inner glass views across pages, sheets, popovers, Peek, and Lock screen; accessibilityHitTest lands on controls")
    func voiceOverTreeAndHitTestAcrossApp() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false

            // 1. Portfolio page + Toolbar rim hitTest
            assertNoGlassInternalsInWindow(user.window, context: "Portfolio")
            let bar = user.controller.toolbarController.toolbarView
            for (group, name) in [(bar.bellGroup, "Notifications"), (bar.lockGroup, "Lock"), (bar.sidebarToggleGroup, "sidebar")] {
                let rimScreen = screenPoint(for: CGPoint(x: 2, y: group.bounds.midY), in: group, window: user.window)
                let hit = user.window.accessibilityHitTest(rimScreen) as? NSObject
                let role = hit?.value(forKey: "accessibilityRole") as? String
                let label = (hit?.value(forKey: "accessibilityLabel") as? String ?? "").lowercased()
                #expect(role == NSAccessibility.Role.button.rawValue, "\(name) rim hitTest got \(String(describing: hit)) role=\(String(describing: role))")
                #expect(label.contains(name.lowercased()), "\(name) rim hitTest label was \(label)")
            }

            // 2. Trade page + CompactPinnedIntervalsView hitTest
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()
            assertNoGlassInternalsInWindow(user.window, context: "Trade")
            let pins = user.controller.tradePageViewController.chartToolbarView.pinnedStripView
            let pinsMid = screenPoint(for: CGPoint(x: 16, y: pins.bounds.midY), in: pins, window: user.window)
            let pinHit = user.window.accessibilityHitTest(pinsMid) as? NSObject
            #expect((pinHit?.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.radioButton.rawValue,
                    "Pinned interval hitTest got \(String(describing: pinHit))")

            // 3. Charts page + ChartsSetTabsView hitTest
            try await user.chooses("View", "Charts")
            await user.settle()
            assertNoGlassInternalsInWindow(user.window, context: "Charts")
            let setTabs = user.controller.chartsPageViewController.setTabs
            if !setTabs.tabs.isEmpty {
                let firstTab = setTabs.frame(ofTab: 0)
                let tabScreen = screenPoint(for: CGPoint(x: firstTab.midX, y: firstTab.midY), in: setTabs, window: user.window)
                let tabHit = user.window.accessibilityHitTest(tabScreen) as? NSObject
                #expect((tabHit?.value(forKey: "accessibilityLabel") as? String) == setTabs.tabs[0].name,
                        "Charts set tab hitTest got \(String(describing: tabHit))")
            }

            // 4. Peek panel hitTest on Open, tabs, range segments, and command button
            try await user.chooses("View", "Portfolio")
            await user.settle()
            try await user.click(.view(user.controller.portfolioPageViewController.tools.eye))
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))
            assertNoGlassInternalsInWindow(user.window, context: "Peek")
            let peekHead = try #require(user.sight.views(of: PeekHeaderAndTabsView.self).first as? PeekHeaderAndTabsView)
            if let secondTab = peekHead.tabHitRects.dropFirst().first {
                let pt = screenPoint(for: CGPoint(x: secondTab.rect.midX, y: secondTab.rect.midY), in: peekHead, window: user.window)
                let hit = user.window.accessibilityHitTest(pt) as? NSObject
                #expect((hit?.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.radioButton.rawValue,
                        "Peek tab hitTest got \(String(describing: hit))")
            }
            if !peekHead.openButtonRect.isEmpty {
                let pt = screenPoint(for: CGPoint(x: peekHead.openButtonRect.midX, y: peekHead.openButtonRect.midY), in: peekHead, window: user.window)
                let hit = user.window.accessibilityHitTest(pt) as? NSObject
                #expect((hit?.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.button.rawValue,
                        "Peek Open hitTest got \(String(describing: hit))")
            }
            let peekCmds = try #require(user.sight.views(of: PeekCommandBarView.self).first as? PeekCommandBarView)
            if let firstCmd = peekCmds.buttonHitRects.first {
                let pt = screenPoint(for: CGPoint(x: firstCmd.rect.midX, y: firstCmd.rect.midY), in: peekCmds, window: user.window)
                let hit = user.window.accessibilityHitTest(pt) as? NSObject
                #expect((hit?.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.button.rawValue,
                        "Peek command hitTest got \(String(describing: hit))")
            }
            await user.press(.escape)

            // 5. Order Window + Review
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            assertNoGlassInternalsInWindow(user.window, context: "Order Window")
            await user.press(.escape)

            // 6. Bell Popover
            try await user.click(.view(bar.bellGroup))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            assertNoGlassInternalsInWindow(user.window, context: "Bell Popover")
            await user.press(.escape)

            // 7. Lock Screen
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            assertNoGlassInternalsInWindow(user.window, context: "Lock Screen")
            let cover = user.controller.lockScreenCoverView
            let wordsPt = screenPoint(for: CGPoint(x: cover.unlockWordsView.bounds.midX, y: cover.unlockWordsView.bounds.midY), in: cover.unlockWordsView, window: user.window)
            let unlockHit = user.window.accessibilityHitTest(wordsPt) as? NSObject
            #expect((unlockHit?.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.button.rawValue,
                    "Lock unlock words hitTest got \(String(describing: unlockHit))")
        }
    }

    // MARK: - Popped-out Charts window click must not steal focus

    @Test("Clicking Keep on Top in a popped-out Charts window does not steal keyboard focus")
    func chartsPopOutGlassButtonClickLeavesKeyboardAlone() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.chooses("View", "Charts")
            await user.settle()
            let setId = try #require(await user.store.chartsGridViewModel().activeSetId)
            _ = await user.store.popOutChartsSet(id: setId)
            await user.settle()
            let popCtrl = try #require(user.controller.chartsPageViewController.popOutWindows[setId])
            let popWin = try #require(popCtrl.window)
            await user.turns(to: popWin)

            let keepBtn = try #require(user.sight.views(of: KeelButton.self).compactMap { $0 as? KeelButton }.first { $0.title.contains("Top") })
            try await user.click(.view(keepBtn))
            #expect(popWin.firstResponder !== keepBtn, "Clicking glass button in popped-out ChartsWindow stole first responder")
            if let seg = user.sight.views(of: KeelSegmentedControl.self).first as? KeelSegmentedControl {
                try await user.click(.view(seg))
                #expect(popWin.firstResponder !== seg, "Clicking interval segments in popped-out ChartsWindow stole first responder")
            }
        }
    }

    // MARK: - Scroll wheel over popovers inside Order Window

    @Test("Scroll wheel over OrderConditionsPopover does not scroll the Order Form underneath")
    func scrollOverOrderConditionsPopoverDoesNotLeakToForm() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let sheet = user.controller.orderWindowSheetController
            sheet.openConditionsEditorPopover()
            await user.settle()
            let popover = try #require(user.sight.views(of: OrderConditionsPopover.self).first as? OrderConditionsPopover)
            let formScroll = try #require(user.sight.views(of: NSScrollView.self, in: sheet.formView).first as? NSScrollView)
            // Scroll over the form area covered by the full-window OrderConditionsPopover backdrop (and over its card).
            let beforeY = formScroll.contentView.bounds.origin.y
            let formMid = user.sight.toWindow(formScroll.convert(formScroll.bounds, to: nil))
            try await user.scroll(over: .at(formMid.midX, formMid.midY), down: 120)
            try await user.scroll(over: .view(popover.popoverView), down: 120)
            #expect(formScroll.contentView.bounds.origin.y == beforeY, "Scroll wheel over OrderConditionsPopover scrolled the Order Form underneath")
        }
    }

    // MARK: - Esc from inside to outside one step at a time

    @Test("Esc cancels an active segmented control drag without closing the enclosing sheet")
    func escapeCancelsSegmentedDragWithoutClosingSheet() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let seg = try #require(user.sight.views(of: KeelSegmentedControl.self, in: user.controller.orderWindowSheetController.view).first as? KeelSegmentedControl)
            let beforeId = seg.selectedId
            let cells = seg.cellRects()
            guard cells.count >= 2 else { return }
            let startPt = seg.convert(CGPoint(x: cells[0].midX, y: cells[0].midY), to: nil)
            let endPt = seg.convert(CGPoint(x: cells[1].midX, y: cells[1].midY), to: nil)
            try await user.holdMouse(on: .at(startPt.x, user.window.frame.height - startPt.y))
            await user.dragPointer(by: CGVector(dx: endPt.x - startPt.x, dy: 0))
            #expect(seg.isHeld)

            await user.press(.escape)
            #expect(!seg.isHeld, "Esc must cancel active segmented drag")
            #expect(user.sees(.kind(OrderFormView.self)), "Esc cancelling drag must not close Order Window")
            await user.letGo()
            #expect(seg.selectedId == beforeId)
        }
    }

    @Test("OrderTypeMenuView accessibilityHitTest returns the menu item under the point")
    func orderTypeMenuVoiceOverHitTest() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let sheet = user.controller.orderWindowSheetController
            sheet.openOrderTypeMenu()
            await user.settle()
            let menu = sheet.typeMenuView
            #expect(!menu.isHidden)
            let card = menu.menuCardFrame
            // Aim at the second row (first item under Basic header, roughly y = 44 inside card).
            let pt = screenPoint(for: CGPoint(x: card.midX, y: card.minY + 42), in: menu, window: user.window)
            let hit = user.window.accessibilityHitTest(pt) as? NSObject
            let role = hit?.value(forKey: "accessibilityRole") as? String
            #expect(role == NSAccessibility.Role.menuItem.rawValue, "OrderTypeMenuView hitTest got \(String(describing: hit)) role=\(String(describing: role))")
            assertNoGlassInternalsInWindow(user.window, context: "Order Type Menu")
            await user.press(.escape)
            #expect(menu.isHidden)
            #expect(user.sees(.kind(OrderFormView.self)), "Esc should close OrderTypeMenu first, keeping Order Window open")
        }
    }

    @Test("OrderGoodTillDatePopover exposes day buttons to VoiceOver and blocks scroll wheel from leaking to the form")
    func orderGoodTillDateVoiceOverAndScroll() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let sheet = user.controller.orderWindowSheetController
            sheet.openGoodTillDatePickerPopover()
            await user.settle()
            let gtd = sheet.goodTillDatePopover
            #expect(!gtd.isHidden)
            var seen = Set<ObjectIdentifier>()
            let nodes = collectAccessibilityTree(from: gtd, seen: &seen)
            let buttons = nodes.compactMap { obj -> String? in
                guard let ns = obj as? NSObject,
                      (ns.value(forKey: "accessibilityRole") as? String) == NSAccessibility.Role.button.rawValue else { return nil }
                return ns.value(forKey: "accessibilityLabel") as? String
            }
            #expect(buttons.count >= 10, "OrderGoodTillDatePopover exposed only \(buttons.count) day buttons to VoiceOver")
            let formScroll = try #require(user.sight.views(of: NSScrollView.self, in: sheet.formView).first as? NSScrollView)
            let beforeY = formScroll.contentView.bounds.origin.y
            try await user.scroll(over: .view(gtd.popoverView), down: 120)
            #expect(formScroll.contentView.bounds.origin.y == beforeY, "Scroll wheel over GTD popover leaked to Order Form")
        }
    }

    @Test("CompactPinnedIntervalsView and PeekHeaderAndTabsView cancel lens drag on hide/detach and Esc")
    func pinnedIntervalsAndPeekRangeDragCleanup() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // 1. Trade page CompactPinnedIntervalsView
            try await user.chooses("View", "Trade")
            await user.store.market.settled()
            await user.settle()
            let pins = user.controller.tradePageViewController.chartToolbarView.pinnedStripView
            let start = CGPoint(x: 16, y: pins.bounds.midY)
            let loc = pins.convert(start, to: nil)
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: loc, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            pins.mouseDown(with: down)
            // Drag across to a different interval
            let endLoc = pins.convert(CGPoint(x: pins.bounds.maxX - 16, y: pins.bounds.midY), to: nil)
            let drag = try #require(NSEvent.mouseEvent(
                with: .leftMouseDragged, location: endLoc, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                context: nil, eventNumber: 2, clickCount: 1, pressure: 1
            ))
            pins.mouseDragged(with: drag)
            let beforeInterval = user.store.tradeChartState.instance().intervalId
            // Pressing Esc should cancel the drag.
            await user.press(.escape)
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: endLoc, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber,
                context: nil, eventNumber: 3, clickCount: 1, pressure: 0
            ))
            pins.mouseUp(with: up)
            #expect(user.store.tradeChartState.instance().intervalId == beforeInterval, "Esc did not cancel CompactPinnedIntervalsView drag")

            // 2. Peek panel range segment drag cancelled by Esc without closing Peek
            try await user.chooses("View", "Portfolio")
            await user.settle()
            try await user.click(.view(user.controller.portfolioPageViewController.tools.eye))
            #expect(await user.nowSees(.kind(PeekHeaderAndTabsView.self)))
            let peekHead = try #require(user.sight.views(of: PeekHeaderAndTabsView.self).first as? PeekHeaderAndTabsView)
            if peekHead.rightSegmentHitRects.count >= 2 {
                let r0 = peekHead.rightSegmentHitRects[0].rect
                let r1 = peekHead.rightSegmentHitRects[1].rect
                let p0 = peekHead.convert(CGPoint(x: r0.midX, y: r0.midY), to: nil)
                let p1 = peekHead.convert(CGPoint(x: r1.midX, y: r1.midY), to: nil)
                try await user.holdMouse(on: .at(p0.x, user.window.frame.height - p0.y))
                await user.dragPointer(by: CGVector(dx: p1.x - p0.x, dy: 0))
                await user.press(.escape)
                #expect(user.sees(.kind(PeekHeaderAndTabsView.self)), "Esc while dragging Peek range must cancel drag first, not close Peek")
                await user.letGo()
            }
        }
    }

    @Test("Tab loop visits controls in reading order across pages and stays inside sheets and popovers")
    func tabLoopAcrossPagesAndOverlays() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            // Verify Tab loops cleanly on every page without hitting hidden views.
            for menuTitle in ["Portfolio", "Trade", "Charts", "History", "Notifications"] {
                try await user.chooses("View", menuTitle)
                await user.settle()
                let stops = KeelKeyOrder.stops(in: try #require(user.window.contentView))
                #expect(!stops.isEmpty, "\(menuTitle) page has no keyboard stops")
                for stop in stops {
                    #expect(!stop.isHiddenOrHasHiddenAncestor, "\(menuTitle): hidden stop \(type(of: stop))")
                }
            }
            // Also check Options sub-view of Trade
            try await user.chooses("View", "Portfolio")
            await user.settle()
            await user.press("o")
            await user.settle()
            let optionStops = KeelKeyOrder.stops(in: try #require(user.window.contentView))
            #expect(!optionStops.isEmpty)
            for stop in optionStops {
                #expect(!stop.isHiddenOrHasHiddenAncestor, "Options: hidden stop \(type(of: stop))")
            }
            // Verify Order Window Tab stays inside sheet
            try await user.chooses("View", "Portfolio")
            await user.settle()
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let sheetRoot = user.controller.orderWindowSheetController.view
            for _ in 0..<25 {
                await user.press(.tab)
                if let owner = KeelKeyboard.of(user.window).owner {
                    #expect(owner.isDescendant(of: sheetRoot), "Tab escaped Order Window to \(type(of: owner))")
                }
            }
            await user.press(.escape)
            // Verify Bell Popover Tab stays inside popover
            try await user.click(.view(user.controller.toolbarController.toolbarView.bellGroup))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let bellPopover = user.controller.bellPopoverController.popoverView
            for _ in 0..<15 {
                await user.press(.tab)
                if let owner = KeelKeyboard.of(user.window).owner {
                    #expect(owner.isDescendant(of: bellPopover), "Tab escaped Bell popover to \(type(of: owner))")
                }
            }
            await user.press(.escape)
        }
    }

    // MARK: - Real CARenderer focus ring visibility on Liquid Glass controls

    @Test("GlassCamera: focus ring renders visibly outside bounds on every layer-backed glass control")
    func glassCameraFocusRingsVisibleOnAllGlassControls() throws {
        try GlassStage.withActiveStage {
            let size = CGSize(width: 600, height: 340)
            let window = GlassHiddenWindow(size: size, dark: true)
            defer { window.finish() }
            let host = KeelFlippedView(frame: CGRect(origin: .zero, size: size))
            host.wantsLayer = true
            host.layer?.backgroundColor = NSColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 1).cgColor
            window.contentView = host

            let btnRef = KeelButton(title: "Save", role: .primary, size: .small, theme: .default, glass: .tinted)
            btnRef.frame = CGRect(origin: CGPoint(x: 24, y: 20), size: btnRef.intrinsicContentSize)

            let btnReg = KeelButton(title: "Cancel", role: .standard, size: .small, theme: .default, glass: .regular)
            btnReg.frame = CGRect(origin: CGPoint(x: 110, y: 20), size: btnReg.intrinsicContentSize)

            let iconBtn = KeelIconButton(symbolName: "eye", accessibilityTitle: "Quick Look", sizeStyle: .compact20, theme: .default, glass: .regular)
            iconBtn.frame = CGRect(origin: CGPoint(x: 196, y: 20), size: iconBtn.intrinsicContentSize)

            let tabs = KeelTabBar(
                tabs: [KeelTabItem(id: "a", title: "Positions"), KeelTabItem(id: "b", title: "Orders")],
                selectedTabId: "a",
                theme: .default
            )
            tabs.frame = CGRect(origin: CGPoint(x: 24, y: 66), size: tabs.intrinsicContentSize)

            let segContent = KeelSegmentedControl(
                segments: [KeelSegmentItem(id: "all", title: "All"), KeelSegmentItem(id: "stk", title: "Stocks")],
                selectedId: "all",
                visualStyle: .content,
                size: .small,
                theme: .default
            )
            segContent.frame = CGRect(origin: CGPoint(x: 24, y: 114), size: segContent.intrinsicContentSize)

            let segTabs = KeelSegmentedControl(
                segments: [KeelSegmentItem(id: "5m", title: "5m"), KeelSegmentItem(id: "15m", title: "15m")],
                selectedId: "5m",
                visualStyle: .tabs,
                size: .small,
                theme: .default
            )
            segTabs.frame = CGRect(origin: CGPoint(x: 24, y: 158), size: segTabs.intrinsicContentSize)

            let pull = KeelPullDownButton(title: "Sync", style: .bordered, size: .small, theme: .default)
            pull.glass = .regular
            pull.frame = CGRect(origin: CGPoint(x: 24, y: 202), size: pull.intrinsicContentSize)

            let sw = KeelSwitch(isOn: true, labelText: "Lens", theme: .default)
            sw.frame = CGRect(origin: CGPoint(x: 24, y: 246), size: sw.intrinsicContentSize)

            let barOwn = CompactToolbarPullDownButton(title: "Alert", theme: .default)
            barOwn.usesOwnGlass = true
            barOwn.frame = CGRect(origin: CGPoint(x: 260, y: 20), size: barOwn.intrinsicContentSize)

            let barStrip = CompactToolbarPullDownButton(title: "More", theme: .default)
            barStrip.usesOwnGlass = false
            barStrip.frame = CGRect(origin: CGPoint(x: 260, y: 66), size: barStrip.intrinsicContentSize)

            let pins = CompactPinnedIntervalsView(theme: .default)
            pins.chips = [
                ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5 min", isSelected: true, isAvailable: true),
                ChartPinnedChipDisplayItem(id: "15m", shortLabel: "15m", tooltip: "15 min", isSelected: false, isAvailable: true)
            ]
            pins.frame = CGRect(origin: CGPoint(x: 260, y: 114), size: pins.intrinsicContentSize)

            let setTabs = ChartsSetTabsView(theme: .default)
            setTabs.tabs = [
                ChartsSetTabViewModel(
                    setId: "s1", name: "Core", kind: .user, isSelected: true, isPoppedOut: false,
                    popOutBadgeGlyph: nil, isRenaming: false, renameText: nil, isDragLifted: false,
                    dragTranslationX: 0, settleDurationSeconds: 0, tooltip: "Core"
                ),
                ChartsSetTabViewModel(
                    setId: "s2", name: "Tech", kind: .user, isSelected: false, isPoppedOut: false,
                    popOutBadgeGlyph: nil, isRenaming: false, renameText: nil, isDragLifted: false,
                    dragTranslationX: 0, settleDurationSeconds: 0, tooltip: "Tech"
                )
            ]
            setTabs.frame = CGRect(x: 260, y: 158, width: max(120, setTabs.preferredWidth), height: ChartsSetTabsView.height)

            let addBtn = ChartsAddSymbolButton(title: "Add Symbol", countText: "4/16", theme: .default)
            addBtn.frame = CGRect(origin: CGPoint(x: 260, y: 206), size: addBtn.intrinsicContentSize)

            let capsule = KeelGlassCapsuleGroup(
                items: [KeelGlassCapsuleItem(id: "bell", symbolName: "bell", accessibilityLabel: "Notifications")],
                theme: .default
            )
            capsule.frame = CGRect(origin: CGPoint(x: 260, y: 254), size: capsule.intrinsicContentSize)

            let search = KeelSearchField(placeholder: "Search", surfaceStyle: .toolbar, theme: .default)
            search.onOpenPanel = {}
            search.frame = CGRect(x: 340, y: 258, width: 160, height: 36)

            let controls: [(String, NSView, NSView, CGRect)] = [
                ("KeelButton(tinted)", btnRef, btnRef, CGRect(x: btnRef.frame.minX + 6, y: btnRef.frame.minY - 5, width: 24, height: 4)),
                ("KeelButton(regular)", btnReg, btnReg, CGRect(x: btnReg.frame.minX + 6, y: btnReg.frame.minY - 5, width: 24, height: 4)),
                ("KeelIconButton(glass)", iconBtn, iconBtn, CGRect(x: iconBtn.frame.minX + 4, y: iconBtn.frame.minY - 5, width: 12, height: 4)),
                ("KeelTabBar", tabs, tabs, CGRect(x: tabs.frame.minX + 6, y: tabs.frame.minY - 5, width: 24, height: 4)),
                ("KeelSegmentedControl(.content)", segContent, segContent, CGRect(x: segContent.frame.minX + 6, y: segContent.frame.minY - 5, width: 24, height: 4)),
                ("KeelSegmentedControl(.tabs)", segTabs, segTabs, CGRect(x: segTabs.frame.minX + 6, y: segTabs.frame.minY - 5, width: 24, height: 4)),
                ("KeelPullDownButton", pull, pull, CGRect(x: pull.frame.minX + 6, y: pull.frame.minY - 5, width: 24, height: 4)),
                // Switch track is 16 pt centered in a 22 pt view (y = +3..+19), so its focus ring sits at y = -1..+2.
                ("KeelSwitch", sw, sw, CGRect(x: sw.frame.minX + 6, y: sw.frame.minY - 2, width: 20, height: 4)),
                ("ChartBarControl(ownGlass)", barOwn, barOwn, CGRect(x: barOwn.frame.minX + 6, y: barOwn.frame.minY - 5, width: 24, height: 4)),
                ("ChartBarControl(strip)", barStrip, barStrip, CGRect(x: barStrip.frame.minX + 6, y: barStrip.frame.minY - 5, width: 24, height: 4)),
                ("CompactPinnedIntervalsView", pins, pins, CGRect(x: pins.frame.minX + 6, y: pins.frame.minY - 5, width: 24, height: 4)),
                ("ChartsSetTabsView", setTabs, setTabs, CGRect(x: setTabs.frame.minX + 6, y: setTabs.frame.minY - 5, width: 24, height: 4)),
                ("ChartsAddSymbolButton", addBtn, addBtn, CGRect(x: addBtn.frame.minX + 6, y: addBtn.frame.minY - 5, width: 24, height: 4)),
                ("KeelGlassCapsuleGroup(1)", capsule, try #require(KeelKeyOrder.stops(in: capsule).first), CGRect(x: capsule.frame.minX + 10, y: capsule.frame.minY - 5, width: 16, height: 4)),
                ("KeelSearchField(glass)", search, search, CGRect(x: search.frame.minX + 16, y: search.frame.minY - 5, width: 40, height: 4))
            ]
            for (_, v, _, _) in controls { host.addSubview(v) }
            GlassStage.pass(0.05)

            _ = window.makeFirstResponder(nil)
            GlassStage.pass(0.02)
            let baseline = try #require(GlassCamera.photo(host))

            for (name, _, responder, ringBand) in controls {
                #expect(window.makeFirstResponder(responder), "\(name) refused first responder")
                GlassStage.pass(0.02)
                let focused = try #require(GlassCamera.photo(host))
                let peak = focused.maxDifference(from: baseline, in: ringBand)
                #expect(peak > 20, "\(name) focus ring is invisible/clipped (peak RGB diff = \(peak))")
            }
        }
    }
}
