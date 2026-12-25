import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `A149` — Standard macOS 27 window buttons at `(19, 19)` (`14 × 14`) via an empty unified toolbar on all five window kinds.
@Suite("Using the app: A149 window buttons and heads", .serialized)
@MainActor
struct UsingTheWindowButtonsA149Tests {
    /// Converts a view's bounds into top-left window coordinates (`y = 0` at the top edge of the window).
    private static func topLeftRect(of view: NSView, in window: NSWindow) -> CGRect {
        let bottomLeft = view.convert(view.bounds, to: nil)
        let h = window.frame.height
        return CGRect(
            x: bottomLeft.minX,
            y: h - bottomLeft.maxY,
            width: bottomLeft.width,
            height: bottomLeft.height
        )
    }

    /// Converts a top-left window point (`y = 0` at top edge) to AppKit bottom-left window/frame coordinates.
    private static func bottomLeftPoint(_ topLeft: CGPoint, in window: NSWindow) -> NSPoint {
        NSPoint(x: topLeft.x, y: window.frame.height - topLeft.y)
    }

    private static func axValue(_ object: Any, _ key: String) -> Any? {
        guard let obj = object as? NSObject, obj.responds(to: NSSelectorFromString(key)) else { return nil }
        return obj.value(forKey: key)
    }

    // MARK: - 1 & 4. Standard button positions, unique empty unified toolbars, and offscreen constant parity

    @Test("All 5 window kinds place close button at macOS unified (19, 19, 14x14) matching the single offscreen constant")
    func standardButtonsAndOffscreenConstantMatchMacOS() async throws {
        try await AppUser.opensKeel { user in
            let main = user.window
            user.store.openAuxiliaryWindow("settings")
            let settings = try #require(await user.opensWindow("settings"))
            user.store.openAuxiliaryWindow("settings.about")
            let about = try #require(await user.opensWindow("settings.about"))
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let shortcuts = try #require(await user.opensWindow("settings.shortcuts"))

            let pane1 = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop1 = ChartPopoutWindowController(setId: "semis", pane: pane1, frame: NSRect(x: 200, y: 200, width: 640, height: 460))
            let pane2 = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop2 = ChartPopoutWindowController(setId: "mine", pane: pane2, frame: NSRect(x: 240, y: 180, width: 640, height: 460))
            defer {
                pop1.closeFromStore()
                pop2.closeFromStore()
            }
            let chart1 = try #require(pop1.window)
            let chart2 = try #require(pop2.window)

            let all: [(name: String, window: NSWindow, showsThree: Bool)] = [
                ("main", main, true),
                ("settings", settings, false),
                ("about", about, false),
                ("shortcuts", shortcuts, false),
                ("chart-1", chart1, true),
                ("chart-2", chart2, true)
            ]

            var identifiers = Set<NSToolbar.Identifier>()
            for entry in all {
                let win = entry.window
                win.layoutIfNeeded()
                let toolbar = try #require(win.toolbar, "\(entry.name) must have an empty unified toolbar")
                #expect(identifiers.insert(toolbar.identifier).inserted, "\(entry.name) toolbar identifier must be unique")
                #expect(toolbar.items.isEmpty, "\(entry.name) toolbar must be empty")
                #expect(toolbar.isVisible, "\(entry.name) toolbar must start visible")
                #expect(!toolbar.allowsUserCustomization, "\(entry.name) no customization")
                #expect(!toolbar.autosavesConfiguration, "\(entry.name) no saved configuration")
                #expect(toolbar.displayMode == .iconOnly, "\(entry.name) iconOnly")
                #expect(!toolbar.allowsDisplayModeCustomization, "\(entry.name) no display-mode menu")
                #expect(win.toolbarStyle == .unified, "\(entry.name) unified style")
                #expect(win.titlebarSeparatorStyle == .none, "\(entry.name) no separator line")
                #expect(win.titlebarAppearsTransparent, "\(entry.name) transparent titlebar")
                #expect(win.titleVisibility == .hidden, "\(entry.name) hidden title")
                #expect(win.tabbingMode == .disallowed, "\(entry.name) no tabbing")

                let close = try #require(win.standardWindowButton(.closeButton))
                #expect(!close.isHidden)
                let closeRect = Self.topLeftRect(of: close, in: win)
                #expect(abs(closeRect.minX - WindowHeadChrome.closeButtonOrigin.x) <= 0.5, "\(entry.name) close.minX=\(closeRect)")
                #expect(abs(closeRect.minY - WindowHeadChrome.closeButtonOrigin.y) <= 0.5, "\(entry.name) close.minY=\(closeRect)")
                #expect(abs(closeRect.width - WindowHeadChrome.buttonDiameter) <= 0.5, "\(entry.name) close.width=\(closeRect)")
                #expect(abs(closeRect.height - WindowHeadChrome.buttonDiameter) <= 0.5, "\(entry.name) close.height=\(closeRect)")
                #expect(WindowHeadChrome.closeButtonOrigin == CGPoint(x: 19, y: 19) && WindowHeadChrome.buttonDiameter == 14)

                if entry.showsThree {
                    let minBtn = try #require(win.standardWindowButton(.miniaturizeButton))
                    let zoomBtn = try #require(win.standardWindowButton(.zoomButton))
                    #expect(!minBtn.isHidden && !zoomBtn.isHidden)
                    let minRect = Self.topLeftRect(of: minBtn, in: win)
                    let zoomRect = Self.topLeftRect(of: zoomBtn, in: win)
                    #expect(abs(minRect.minX - (WindowHeadChrome.closeButtonOrigin.x + WindowHeadChrome.buttonStep)) <= 0.5, "\(entry.name) min=\(minRect)")
                    #expect(abs(zoomRect.minX - (WindowHeadChrome.closeButtonOrigin.x + WindowHeadChrome.buttonStep * 2)) <= 0.5, "\(entry.name) zoom=\(zoomRect)")
                    #expect(abs(minRect.minY - WindowHeadChrome.closeButtonOrigin.y) <= 0.5)
                    #expect(abs(zoomRect.minY - WindowHeadChrome.closeButtonOrigin.y) <= 0.5)
                } else {
                    #expect(win.standardWindowButton(.miniaturizeButton)?.isHidden == true)
                    #expect(win.standardWindowButton(.zoomButton)?.isHidden == true)
                }
            }
        }
    }

    // MARK: - 1. No ground, line, or shadow from the empty toolbar across all appearance/accessibility modes

    @Test("Empty unified toolbar draws no ground, line, or shadow over Keel's head in dark, light, Reduce Transparency, Increase Contrast, active and inactive")
    func emptyToolbarBringsNoVisualChrome() throws {
        let appearances: [(String, NSAppearance.Name, Bool, Bool)] = [
            ("dark", .darkAqua, false, false),
            ("light", .aqua, false, false),
            ("dark-reduce-transparency", .darkAqua, true, false),
            ("light-reduce-transparency", .aqua, true, false),
            ("dark-increase-contrast", .accessibilityHighContrastDarkAqua, false, true),
            ("light-increase-contrast", .accessibilityHighContrastAqua, false, true)
        ]

        @MainActor func renderHead(_ window: NSWindow) throws -> NSBitmapImageRep {
            let frameView = try #require(window.contentView?.superview)
            window.layoutIfNeeded()
            frameView.layoutSubtreeIfNeeded()
            let headRect = NSRect(x: 0, y: frameView.bounds.height - 52, width: frameView.bounds.width, height: 52)
            let rep = try #require(frameView.bitmapImageRepForCachingDisplay(in: headRect))
            frameView.cacheDisplay(in: headRect, to: rep)
            return rep
        }

        for (label, appearanceName, reduceTransparency, increaseContrast) in appearances {
            for isInactive in [false, true] {
                let theme = KeelTheme(
                    reduceTransparency: reduceTransparency,
                    increaseContrast: increaseContrast,
                    isWindowInactive: isInactive
                )
                let appearance = NSAppearance(named: appearanceName)

                @MainActor func makeWindow(withToolbar: Bool) -> NSWindow {
                    let win = NSWindow(
                        contentRect: NSRect(x: 0, y: 0, width: 480, height: 220),
                        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                        backing: .buffered,
                        defer: false
                    )
                    win.appearance = appearance
                    win.titlebarAppearsTransparent = true
                    win.titleVisibility = .hidden
                    win.titlebarSeparatorStyle = .none
                    if withToolbar {
                        WindowHeadChrome.attachEmptyUnifiedToolbar(to: win, kind: "visual-\(label)")
                    }
                    let ground = KeelGroundView(frame: NSRect(x: 0, y: 0, width: 480, height: 220))
                    ground.wantsLayer = true
                    win.backgroundColor = theme.background
                    win.contentView = ground
                    return win
                }

                let plainWin = makeWindow(withToolbar: false)
                let toolbarWin = makeWindow(withToolbar: true)
                let plainRep = try renderHead(plainWin)
                let toolbarRep = try renderHead(toolbarWin)

                // Sample across the head outside the left-side window-button strip (x >= 96, y = 4..<52).
                var maxDiff = 0
                for y in stride(from: 4, to: 52, by: 2) {
                    for x in stride(from: 96, to: 472, by: 4) {
                        let px = x * (plainRep.pixelsWide / 480)
                        let py = y * (plainRep.pixelsHigh / 52)
                        guard px < plainRep.pixelsWide, py < plainRep.pixelsHigh else { continue }
                        let c1 = plainRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB)
                        let c2 = toolbarRep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB)
                        guard let c1, let c2 else { continue }
                        let dr = Int(abs(c1.redComponent - c2.redComponent) * 255)
                        let dg = Int(abs(c1.greenComponent - c2.greenComponent) * 255)
                        let db = Int(abs(c1.blueComponent - c2.blueComponent) * 255)
                        maxDiff = max(maxDiff, dr, dg, db)
                    }
                }
                #expect(maxDiff <= 1, "\(label) inactive=\(isInactive): toolbar altered head pixels by \(maxDiff)")
            }
        }
    }

    // MARK: - 2. 4 pt grid hitTest over the upper 52 pt of every window

    @Test("4 pt grid hitTest from frame view over upper 52 pt of all 5 windows finds controls (no drag) and empty head (drags window)")
    func fourPointGridHitTestOverUpper52Points() async throws {
        let accounts = [CanonicalMarket.liveAccountId] + ["U0000042"].compactMap { try? AccountNumber($0) }
        try await AppUser.opensKeel(likeGateway: true, login: accounts) { user in
            @MainActor func checkGrid(
                name: String,
                window: NSWindow,
                interactiveViews: [NSView]
            ) throws {
                window.layoutIfNeeded()
                window.contentView?.layoutSubtreeIfNeeded()
                let frameView = try #require(window.contentView?.superview, "\(name) missing frame view")
                let stdButtons: [NSView] = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
                    .compactMap { window.standardWindowButton($0) }
                    .filter { !$0.isHidden }
                let visibleInteractive = interactiveViews.filter { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 0 && $0.bounds.height > 0 }
                let interactiveRects: [(NSView, CGRect)] = visibleInteractive.map { ($0, Self.topLeftRect(of: $0, in: window)) }
                let stdRects: [(NSView, CGRect)] = stdButtons.map { ($0, Self.topLeftRect(of: $0, in: window)) }

                var emptyHits = 0
                var controlHits = 0
                var badControls: [String] = []
                var badEmpties: [String] = []

                let width = Int(window.frame.width)
                for y in stride(from: 2, to: 52, by: 4) {
                    for x in stride(from: 2, to: width - 2, by: 4) {
                        let pt = CGPoint(x: CGFloat(x), y: CGFloat(y))
                        let bl = Self.bottomLeftPoint(pt, in: window)
                        let hit = frameView.hitTest(bl)

                        if let (_, _) = stdRects.first(where: { $0.1.insetBy(dx: -1, dy: -1).contains(pt) }) {
                            continue
                        }

                        // Skip 2 pt boundary fringe around interactive controls to avoid subpixel rounding noise.
                        if let (ctrl, _) = interactiveRects.first(where: { $0.1.insetBy(dx: 2, dy: 2).contains(pt) }) {
                            controlHits += 1
                            if let hit {
                                let insideControl = hit === ctrl || hit.isDescendant(of: ctrl)
                                if !insideControl || hit.mouseDownCanMoveWindow {
                                    badControls.append("(\(x),\(y)) expected \(type(of: ctrl)) got \(type(of: hit)) canMove=\(hit.mouseDownCanMoveWindow)")
                                }
                            } else {
                                badControls.append("(\(x),\(y)) expected \(type(of: ctrl)) got nil")
                            }
                        } else if !interactiveRects.contains(where: { $0.1.insetBy(dx: -2, dy: -2).contains(pt) }) {
                            emptyHits += 1
                            if let hit, !hit.mouseDownCanMoveWindow {
                                badEmpties.append("(\(x),\(y)) empty hit \(type(of: hit)) canMove=false")
                            }
                        }
                    }
                }

                #expect(emptyHits > 0, "\(name) should have empty draggable areas in top 52 pt")
                if !visibleInteractive.isEmpty {
                    #expect(controlHits > 0, "\(name) should have hit-tested interactive controls in top 52 pt")
                }
                #expect(badControls.isEmpty, "\(name) control hitTest failures: \(badControls.prefix(8))")
                #expect(badEmpties.isEmpty, "\(name) empty hitTest failures: \(badEmpties.prefix(8))")
            }

            // 1a. Main window: toolbar visible, multi-account button, Replay (Back to Today), Notice capsule
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Previous Day")
            #expect(await user.waits { !user.bar.backToTodayGroup.isHidden })
            user.store.tell(.info, "checkmark", "Order sent", "Limit 184.36", goal: .orders)
            await user.settle()
            let bar = user.bar
            try checkGrid(
                name: "main-toolbar",
                window: user.window,
                interactiveViews: [
                    bar.sidebarToggleGroup, bar.accountTitle, bar.searchField,
                    bar.backToTodayGroup, bar.noticeCapsule, bar.bellGroup, bar.lockGroup
                ]
            )
            // Also verify under Reduce Transparency + Increase Contrast
            user.store.setDisplayOptions(reduceTransparency: true, increaseContrast: true, showBorders: true, reduceMotion: true)
            await user.settle()
            try checkGrid(
                name: "main-toolbar-reduced-contrast",
                window: user.window,
                interactiveViews: [
                    bar.sidebarToggleGroup, bar.accountTitle, bar.searchField,
                    bar.backToTodayGroup, bar.noticeCapsule, bar.bellGroup, bar.lockGroup
                ]
            )
            user.store.setDisplayOptions(reduceTransparency: false, increaseContrast: false, showBorders: false, reduceMotion: true)
            // Back to today & let notice finish
            try await user.chooses("Trade", "Back to Today")
            await user.waits(.seconds(8))
            await user.settle()

            // 1b. Main window: toolbar hidden (with and without sidebar)
            try await user.chooses("View", "Hide Toolbar")
            await user.settle()
            try checkGrid(
                name: "main-hidden-toolbar-with-sidebar",
                window: user.window,
                interactiveViews: [user.controller.hiddenToolbarTitle.accountTitle]
            )
            try await user.chooses("View", "Hide Sidebar")
            await user.settle()
            try checkGrid(
                name: "main-hidden-toolbar-no-sidebar",
                window: user.window,
                interactiveViews: [user.controller.hiddenToolbarTitle.accountTitle]
            )
            try await user.chooses("View", "Show Sidebar")
            try await user.chooses("View", "Show Toolbar")
            await user.settle()

            // 1c. Main window: Lock screen
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            let lock = user.controller.lockScreenCoverView
            try checkGrid(
                name: "main-locked",
                window: user.window,
                interactiveViews: [lock.pickerButton, lock.unlockGroundView, lock.touchIDButton]
            )
            await user.type("123456")
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()

            // 2. Chart pop-out window
            let chartPane = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop = ChartPopoutWindowController(setId: "semis", pane: chartPane, frame: NSRect(x: 200, y: 200, width: 640, height: 460))
            defer { pop.closeFromStore() }
            let chartWin = try #require(pop.window)
            chartPane.keepOnTopButton.title = "Keep on Top"
            chartPane.backButton.title = "Back to Main Window"
            chartPane.titleLabel.text = "Semis \u{00B7} Charts"
            try checkGrid(
                name: "chart-popout",
                window: chartWin,
                interactiveViews: [chartPane.keepOnTopButton, chartPane.backButton]
            )

            // 3. Settings window (unscrolled and scrolled down so controls enter y = 42..52)
            user.store.openAuxiliaryWindow("settings")
            let settingsWin = try #require(await user.opensWindow("settings"))
            try checkGrid(name: "settings-unscrolled", window: settingsWin, interactiveViews: [])

            user.controller.settingsWindowController.scrollToBottom()
            await user.settle()
            let scrolledScroll = try #require(settingsWin.contentView?.firstSubview(NSScrollView.self))
            let scrolledDoc = try #require(scrolledScroll.documentView)
            // Any interactive section card overlapping y = 42..52 inside the visible scroll clip must have mouseDownCanMoveWindow == false.
            let scrolledFrameView = try #require(settingsWin.contentView?.superview)
            var scrolledCardHits = 0
            for y in stride(from: 44, to: 52, by: 2) {
                for x in stride(from: 240, to: Int(settingsWin.frame.width) - 40, by: 8) {
                    let pt = CGPoint(x: CGFloat(x), y: CGFloat(y))
                    if let hit = scrolledFrameView.hitTest(Self.bottomLeftPoint(pt, in: settingsWin)),
                       hit !== scrolledDoc && hit.isDescendant(of: scrolledDoc) {
                        scrolledCardHits += 1
                        #expect(!hit.mouseDownCanMoveWindow, "Settings scrolled control \(type(of: hit)) at (\(x),\(y)) must not move window")
                    }
                }
            }
            #expect(scrolledCardHits > 0, "Scrolling Settings should bring interactive controls into y = 42..52")

            // 4. About window
            user.store.openAuxiliaryWindow("settings.about")
            let aboutWin = try #require(await user.opensWindow("settings.about"))
            try checkGrid(name: "about", window: aboutWin, interactiveViews: [])

            // 5. Keyboard Shortcuts window (empty search and with typed query showing clear button)
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let shortcutsWin = try #require(await user.opensWindow("settings.shortcuts"))
            let shortcutsField = user.controller.shortcutsWindowController.searchField
            try checkGrid(name: "shortcuts-empty", window: shortcutsWin, interactiveViews: [shortcutsField])
            shortcutsField.text = "buy"
            await user.settle()
            try checkGrid(name: "shortcuts-filled", window: shortcutsWin, interactiveViews: [shortcutsField])
        }
    }

    // MARK: - 2. Full screen hides and restores the empty toolbar

    @Test("Full screen notifications hide the empty toolbar on enter and restore it on exit without changing frame or other windows")
    func fullScreenHidesAndRestoresToolbar() async throws {
        try await AppUser.opensKeel { user in
            let main = user.window
            let mainBeforeFrame = main.frame
            let pane = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop = ChartPopoutWindowController(setId: "semis", pane: pane, frame: NSRect(x: 200, y: 200, width: 640, height: 460))
            defer { pop.closeFromStore() }
            let chart = try #require(pop.window)
            let chartBeforeFrame = chart.frame

            #expect(main.toolbar?.isVisible == true)
            #expect(chart.toolbar?.isVisible == true)

            // Enter full screen on main via notification: only main's toolbar hides.
            NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: main)
            #expect(main.toolbar?.isVisible == false)
            #expect(chart.toolbar?.isVisible == true, "Distinct identifiers keep other windows' toolbars independent")
            #expect(main.frame == mainBeforeFrame)
            #expect(main.minSize == NSSize(width: 960, height: 600))

            // Leave full screen on main: toolbar comes back and buttons return to (19, 19).
            NotificationCenter.default.post(name: NSWindow.willExitFullScreenNotification, object: main)
            main.layoutIfNeeded()
            #expect(main.toolbar?.isVisible == true)
            #expect(main.frame == mainBeforeFrame)
            #expect(main.minSize == NSSize(width: 960, height: 600))
            let mainClose = Self.topLeftRect(of: try #require(main.standardWindowButton(.closeButton)), in: main)
            #expect(abs(mainClose.minX - 19) <= 0.5 && abs(mainClose.minY - 19) <= 0.5)

            // Test delegate calls directly on ChartPopoutWindowController as well.
            pop.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification, object: chart))
            #expect(chart.toolbar?.isVisible == false)
            #expect(main.toolbar?.isVisible == true)
            #expect(chart.minSize == NSSize(width: 320, height: 240))
            pop.windowWillExitFullScreen(Notification(name: NSWindow.willExitFullScreenNotification, object: chart))
            chart.layoutIfNeeded()
            #expect(chart.toolbar?.isVisible == true)
            #expect(chart.frame == chartBeforeFrame)
            #expect(chart.minSize == NSSize(width: 320, height: 240))
            let chartClose = Self.topLeftRect(of: try #require(chart.standardWindowButton(.closeButton)), in: chart)
            #expect(abs(chartClose.minX - 19) <= 0.5 && abs(chartClose.minY - 19) <= 0.5)
        }
    }

    // MARK: - 2. Sizes, saved frames, content sizes, and minimum sizes

    @Test("Window frames, saved frames, content sizes, minimum sizes, and Settings scroll insets match before A149")
    func windowSizesAndMinimumsUnchanged() async throws {
        try await AppUser.opensKeel { user in
            // Main window default & minimum size
            #expect(user.window.frame.size == KeelMetrics.windowDefaultSize)
            #expect(user.window.contentView?.frame.size == KeelMetrics.windowDefaultSize)
            #expect(user.window.contentMinSize == NSSize(width: 960, height: 600))
            #expect(user.window.minSize == NSSize(width: 960, height: 600))

            // Saved frame restoration produces the exact saved frame
            let saved = NSRect(x: 120, y: 120, width: 1120, height: 740)
            user.store.rememberMainWindow(frame: OverlayAnchorRect(saved))
            user.controller.placeMainWindow()
            let placed = ChartPopoutWindowController.placement(
                of: saved,
                visibleFrames: NSScreen.screens.map(\.visibleFrame),
                home: NSScreen.main?.visibleFrame ?? user.window.frame
            )
            #expect(user.window.frame == placed)
            #expect(user.window.contentView?.frame.size == placed.size)

            // Settings, About, Shortcuts: setContentSize must NOT add toolbar height
            let expectedAux: [(String, CGSize)] = [
                ("settings", SettingsWindowController.preferredWindowSize),
                ("settings.about", AboutWindowController.preferredWindowSize),
                ("settings.shortcuts", ShortcutsWindowController.preferredWindowSize)
            ]
            for (id, expectedSize) in expectedAux {
                user.store.openAuxiliaryWindow(id)
                let win = try #require(await user.opensWindow(id))
                win.layoutIfNeeded()
                #expect(win.frame.size == expectedSize, "\(id) frame=\(win.frame.size) expected=\(expectedSize)")
                #expect(win.contentView?.frame.size == expectedSize, "\(id) content=\(String(describing: win.contentView?.frame.size))")
                if let scroll = win.contentView?.firstSubview(NSScrollView.self) {
                    #expect(scroll.contentInsets.top == 0, "\(id) scroll top inset must stay 0")
                }
            }

            // Chart pop-out window frame, content size, and minimum size
            let chartFrame = NSRect(x: 200, y: 200, width: 640, height: 460)
            let pane = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop = ChartPopoutWindowController(setId: "semis", pane: pane, frame: chartFrame)
            defer { pop.closeFromStore() }
            let chartWin = try #require(pop.window)
            chartWin.layoutIfNeeded()
            #expect(chartWin.frame == chartFrame)
            #expect(chartWin.contentView?.frame.size == chartFrame.size)
            #expect(chartWin.contentMinSize == NSSize(width: 320, height: 240))
            #expect(chartWin.minSize == NSSize(width: 320, height: 240))
        }
    }

    // MARK: - 2. Menus, right-click in head, and Keel's Hide Toolbar

    @Test("No macOS toolbar or tab bar menu appears in menus or on right-click in the head; Keel Hide Toolbar keeps empty toolbar")
    func menusAndRightClickClean() async throws {
        try await AppUser.opensKeel { user in
            #expect(NSWindow.allowsAutomaticWindowTabbing == false)

            user.store.openAuxiliaryWindow("settings")
            let settings = try #require(await user.opensWindow("settings"))
            user.store.openAuxiliaryWindow("settings.about")
            let about = try #require(await user.opensWindow("settings.about"))
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let shortcuts = try #require(await user.opensWindow("settings.shortcuts"))
            let pane = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop = ChartPopoutWindowController(setId: "semis", pane: pane, frame: NSRect(x: 200, y: 200, width: 640, height: 460))
            defer { pop.closeFromStore() }
            let chart = try #require(pop.window)

            let forbidden = ["Show Toolbar", "Customize Toolbar", "Show Tab Bar", "Show All Tabs", "Icon and Text", "Icon Only", "Text Only"]
            let blockedSelectors: [Selector] = [
                #selector(NSWindow.toggleToolbarShown(_:)),
                #selector(NSWindow.runToolbarCustomizationPalette(_:)),
                #selector(NSWindow.toggleTabBar(_:)),
                #selector(NSWindow.toggleTabOverview(_:))
            ]

            for (name, win) in [("main", user.window), ("settings", settings), ("about", about), ("shortcuts", shortcuts), ("chart", chart)] {
                win.layoutIfNeeded()
                for sel in blockedSelectors {
                    let item = NSMenuItem(title: "Test", action: sel, keyEquivalent: "")
                    #expect(!win.validateUserInterfaceItem(item), "\(name) must not validate \(sel)")
                }
                win.toggleToolbarShown(nil)
                #expect(win.toolbar?.isVisible == true, "\(name) toggleToolbarShown must not hide the empty toolbar")

                let frameView = try #require(win.contentView?.superview)
                for y in [10, 26, 44] {
                    for x in stride(from: 24, to: Int(win.frame.width) - 24, by: 60) {
                        let bl = Self.bottomLeftPoint(CGPoint(x: CGFloat(x), y: CGFloat(y)), in: win)
                        guard let event = NSEvent.mouseEvent(
                            with: .rightMouseDown, location: bl, modifierFlags: [], timestamp: 0,
                            windowNumber: win.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                        ) else { continue }
                        if let hit = frameView.hitTest(bl), let menu = hit.menu(for: event) {
                            let titles = menu.items.map(\.title)
                            #expect(!titles.contains { t in forbidden.contains { t.contains($0) } }, "\(name) at (\(x),\(y)) opened \(titles)")
                        }
                        @MainActor func checkSubtree(_ v: NSView) {
                            if let menu = v.menu(for: event) {
                                let titles = menu.items.map(\.title)
                                #expect(!titles.contains { t in forbidden.contains { t.contains($0) } }, "\(name) \(type(of: v)) menu=\(titles)")
                            }
                            for sub in v.subviews { checkSubtree(sub) }
                        }
                        checkSubtree(frameView)
                    }
                }
            }

            // Keel's own View > Hide Toolbar hides Keel's toolbar view without touching the empty NSToolbar.
            try await user.chooses("View", "Hide Toolbar")
            await user.settle()
            #expect(user.bar.isHidden)
            #expect(!user.controller.hiddenToolbarTitle.isHidden)
            #expect(user.window.toolbar?.isVisible == true)
            let close = Self.topLeftRect(of: try #require(user.window.standardWindowButton(.closeButton)), in: user.window)
            #expect(abs(close.minX - 19) <= 0.5 && abs(close.minY - 19) <= 0.5)
        }
    }

    // MARK: - 2. Tab and VoiceOver ignore the empty toolbar

    @Test("Tab never enters the empty toolbar and VoiceOver sees no empty AXToolbar on any of the 5 windows")
    func tabAndVoiceOverIgnoreEmptyToolbar() async throws {
        try await AppUser.opensKeel { user in
            user.store.openAuxiliaryWindow("settings")
            let settings = try #require(await user.opensWindow("settings"))
            user.store.openAuxiliaryWindow("settings.about")
            let about = try #require(await user.opensWindow("settings.about"))
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let shortcuts = try #require(await user.opensWindow("settings.shortcuts"))
            let pane = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop = ChartPopoutWindowController(setId: "semis", pane: pane, frame: NSRect(x: 200, y: 200, width: 640, height: 460))
            defer { pop.closeFromStore() }
            let chart = try #require(pop.window)

            for (name, win) in [("main", user.window), ("settings", settings), ("about", about), ("shortcuts", shortcuts), ("chart", chart)] {
                win.layoutIfNeeded()
                let content = try #require(win.contentView)

                // Tab cycling stays inside contentView (never reaches NSToolbarView / NSTitlebarView).
                for _ in 0..<12 {
                    win.selectNextKeyView(nil)
                    if let responder = win.firstResponder as? NSView {
                        #expect(responder === content || responder.isDescendant(of: content), "\(name) Tab landed outside contentView on \(type(of: responder))")
                    }
                }

                // VoiceOver tree starting from window contains no empty AXToolbar.
                var seen = Set<ObjectIdentifier>()
                @MainActor func checkNoEmptyToolbar(_ element: AnyObject, depth: Int = 0) {
                    guard depth < 40, seen.insert(ObjectIdentifier(element)).inserted else { return }
                    let role = Self.axValue(element, "accessibilityRole") as? String
                    let children = Self.axValue(element, "accessibilityChildren") as? [Any] ?? []
                    if role == NSAccessibility.Role.toolbar.rawValue {
                        #expect(!children.isEmpty, "\(name) VoiceOver exposed empty AXToolbar \(type(of: element))")
                    }
                    for child in children { checkNoEmptyToolbar(child as AnyObject, depth: depth + 1) }
                }
                checkNoEmptyToolbar(win)
            }
        }
    }

    // MARK: - 3. Chart pop-out 52 pt head, hidden toolbar row, and auxiliary red-button clearance

    @Test("Chart pop-out head is 52 pt with centered title, buttons centered in 52 pt and 14 pt from right, and charts below 52 pt")
    func chartPopoutHead52() async throws {
        try await AppUser.opensKeel { user in
            #expect(ChartPopoutContentView.titleHeight == 52)
            let pane = ChartPopoutContentView(localizer: user.store.localizer, theme: user.controller.theme)
            let pop = ChartPopoutWindowController(setId: "semis", pane: pane, frame: NSRect(x: 200, y: 200, width: 640, height: 460))
            defer { pop.closeFromStore() }
            let chartWin = try #require(pop.window)
            pane.keepOnTopButton.title = "Keep on Top"
            pane.backButton.title = "Back to Main Window"
            pane.titleLabel.text = "Semis \u{00B7} Charts"
            chartWin.layoutIfNeeded()
            pane.layoutSubtreeIfNeeded()

            let close = Self.topLeftRect(of: try #require(chartWin.standardWindowButton(.closeButton)), in: chartWin)
            let zoom = Self.topLeftRect(of: try #require(chartWin.standardWindowButton(.zoomButton)), in: chartWin)

            #expect(abs(pane.backButton.frame.maxX - (pane.bounds.width - 14)) <= 0.5)
            #expect(abs(pane.backButton.frame.midY - 26) <= 0.5)
            #expect(abs(pane.keepOnTopButton.frame.midY - 26) <= 0.5)
            #expect(abs((pane.backButton.frame.minX - pane.keepOnTopButton.frame.maxX) - 8) <= 0.5)
            #expect(abs(pane.titleLabel.frame.midY - close.midY) <= 0.5)
            #expect(pane.titleLabel.frame.minX >= zoom.maxX + 8)
            #expect(pane.titleLabel.frame.maxX <= pane.keepOnTopButton.frame.minX - 6)
            // Charts begin below the 52 pt head (gridView has -margin inset so tiles start at y = 52).
            #expect(abs((pane.gridView.frame.minY + MultiChartGridView.margin) - 52) <= 0.5)
        }
    }

    @Test(
        "Hidden toolbar row aligns page title with buttons at 19 / 19 with and without sidebar",
        arguments: [true, false], [AppLanguageChoice.english, .simplifiedChinese]
    )
    func hiddenToolbarTitleAlignedWith19x19Buttons(hasSidebar: Bool, language: AppLanguageChoice) async throws {
        for width in [1440.0, 960.0] {
            try await AppUser.opensKeel(width: width, height: 600, settings: KeelSettings(language: language)) { user in
                let loc = user.store.localizer
                let viewMenu = loc.string("menu.view")
                if !hasSidebar { try await user.chooses(viewMenu, loc.string("menu.item.hideSidebar")) }
                try await user.chooses(viewMenu, loc.string("menu.item.hideToolbar"))
                await user.settle()

                let close = Self.topLeftRect(of: try #require(user.window.standardWindowButton(.closeButton)), in: user.window)
                let zoom = Self.topLeftRect(of: try #require(user.window.standardWindowButton(.zoomButton)), in: user.window)
                #expect(abs(close.minX - 19) <= 0.5 && abs(close.minY - 19) <= 0.5)

                let titleView = user.controller.hiddenToolbarTitle
                let titleFrame = Self.topLeftRect(of: titleView, in: user.window)
                #expect(titleFrame.height == 52)
                #expect(abs(titleFrame.midY - close.midY) <= 0.5)
                if !hasSidebar {
                    #expect(titleView.leadingRoom >= zoom.maxX + 8)
                } else {
                    #expect(user.controller.sidebarViewController.topClearanceHeight >= close.maxY + 8)
                }
                let strip = try await user.frame(of: .kind(MarketStripView.self))
                #expect(strip.minY >= 52)
            }
        }
    }

    @Test(
        "Settings, About, and Shortcuts keep >= 8 pt clearance from the red close button at every text size and in Chinese",
        arguments: TextSizeChoice.allCases, [AppLanguageChoice.english, .simplifiedChinese]
    )
    func auxiliaryWindowsRedButtonClearance(textSize: TextSizeChoice, language: AppLanguageChoice) async throws {
        var settings = KeelSettings(language: language)
        settings.textSize = textSize
        try await AppUser.opensKeel(settings: settings) { user in
            let forbidden = CGRect(
                x: WindowHeadChrome.closeButtonOrigin.x - 8,
                y: WindowHeadChrome.closeButtonOrigin.y - 8,
                width: WindowHeadChrome.buttonDiameter + 16,
                height: WindowHeadChrome.buttonDiameter + 16
            )

            @MainActor func checkRedButtonZoneIsFlat(_ window: NSWindow, label: String) throws {
                let content = try #require(window.contentView)
                window.layoutIfNeeded()
                content.layoutSubtreeIfNeeded()
                let zone = CGRect(
                    x: WindowHeadChrome.closeButtonOrigin.x - 8,
                    y: WindowHeadChrome.closeButtonOrigin.y - 8,
                    width: WindowHeadChrome.buttonDiameter + 16,
                    height: WindowHeadChrome.buttonDiameter + 16
                )
                // Render the entire 30 x 30 clearance zone around (19, 19, 14, 14) inside contentView (macOS draws the red
                // button in NSThemeFrame, so contentView must be pure uniform ground with zero text/icon/control pixels here).
                let rep = try #require(content.bitmapImageRepForCachingDisplay(in: zone))
                content.cacheDisplay(in: zone, to: rep)
                let base = try #require(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
                var maxDiff = 0
                for py in 0..<rep.pixelsHigh {
                    for px in 0..<rep.pixelsWide {
                        guard let c = rep.colorAt(x: px, y: py)?.usingColorSpace(.sRGB) else { continue }
                        let dr = Int(abs(c.redComponent - base.redComponent) * 255)
                        let dg = Int(abs(c.greenComponent - base.greenComponent) * 255)
                        let db = Int(abs(c.blueComponent - base.blueComponent) * 255)
                        maxDiff = max(maxDiff, dr, dg, db)
                    }
                }
                #expect(maxDiff <= 2, "\(label): pixels drawn inside 8 pt clearance of red button (diff=\(maxDiff))")
            }

            // Settings across all 6 panes
            for pane in SettingsPane.allCases {
                user.store.openSettings(pane: pane)
                let win = try #require(await user.opensWindow("settings"))
                await user.turns(to: win)
                await user.settle()
                let close = Self.topLeftRect(of: try #require(win.standardWindowButton(.closeButton)), in: win)
                #expect(abs(close.minX - 19) <= 0.5 && abs(close.minY - 19) <= 0.5)
                try checkRedButtonZoneIsFlat(win, label: "Settings \(pane) (\(textSize), \(language))")
                for thing in user.sight.things() where !thing.name.isEmpty && thing.role != "Window" && thing.role != "Group" && thing.role != "RadioGroup" {
                    #expect(!thing.frame.intersects(forbidden), "Settings \(pane) element '\(thing.name)' (\(thing.role)) at \(thing.frame) too close to red button")
                }
            }

            // About
            user.store.openAuxiliaryWindow("settings.about")
            let aboutWin = try #require(await user.opensWindow("settings.about"))
            await user.turns(to: aboutWin)
            await user.settle()
            try checkRedButtonZoneIsFlat(aboutWin, label: "About (\(textSize), \(language))")

            // Keyboard Shortcuts
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let shortcutsWin = try #require(await user.opensWindow("settings.shortcuts"))
            await user.turns(to: shortcutsWin)
            await user.settle()
            try checkRedButtonZoneIsFlat(shortcutsWin, label: "Shortcuts (\(textSize), \(language))")
            let searchRect = Self.topLeftRect(of: user.controller.shortcutsWindowController.searchField, in: shortcutsWin)
            #expect(!searchRect.intersects(forbidden))
        }
    }

    // MARK: - 2. Lock screen, sheets, preview panel, and toolbar-hanging popovers open where they opened

    @Test("Lock screen, sheets, preview panel, and toolbar-hanging popovers keep their places with the unified toolbar")
    func overlaysAndPanelsKeepTheirPlaces() async throws {
        try await AppUser.opensKeel { user in
            let lockFrame = user.place(of: user.bar.lockGroup)
            let searchFrame = user.place(of: user.bar.searchField)
            let bellFrame = user.place(of: user.bar.bellGroup)

            // Command Palette hangs on the search field
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))
            let openSearch = user.place(of: user.controller.commandPalettePopover.panel.field)
            #expect(openSearch == searchFrame)
            await user.press(.escape)

            // Bell popover body hangs below the bell button
            try await user.click(.at(bellFrame.midX, bellFrame.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let bellBody = user.place(of: user.controller.bellPopoverController.bodyView)
            #expect(bellBody.minY >= bellFrame.maxY && bellBody.maxX <= user.window.frame.width)
            await user.press(.escape)

            // Order sheet fills workspace bounds
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            #expect(user.controller.orderWindowSheetController.view.frame == user.window.contentView?.bounds)
            await user.press(.escape)

            // Peek floating panel screen frame converts directly from contentView bounds (unchanged)
            let peekRect = CGRect(x: 800, y: 66, width: 520, height: 620)
            let screenRect = PeekFloatingPanel.screenFrame(forWorkspacePanelRect: peekRect, inHostWindow: user.window)
            let expectedScreen = user.window.convertToScreen(CGRect(
                x: peekRect.minX,
                y: user.window.frame.height - peekRect.maxY,
                width: peekRect.width,
                height: peekRect.height
            ))
            #expect(screenRect == expectedScreen)

            // Lock screen unlock button lands on the exact same rectangle as Lock
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            #expect(user.place(of: user.controller.lockScreenCoverView.touchIDButton) == lockFrame)
        }
    }

    // MARK: - 2. Real clicks, drags, hover, and scroll wheel in the upper 52 pt

    @Test("Real clicks, hover, and scroll wheel in the upper 52 pt reach controls in main, chart, shortcuts, and settings windows")
    func realClicksHoverAndWheelInUpper52Points() async throws {
        let accounts = [CanonicalMarket.liveAccountId] + ["U0000042"].compactMap { try? AccountNumber($0) }
        try await AppUser.opensKeel(likeGateway: true, login: accounts) { user in
            // 1. Sidebar toggle button in upper 52 pt
            let sideBtn = user.place(of: user.bar.sidebarToggleGroup)
            #expect(sideBtn.maxY <= 52)
            let wasSidebarVisible = user.store.isSidebarVisible
            try await user.click(.at(sideBtn.midX, sideBtn.midY))
            #expect(await user.waits { user.store.isSidebarVisible != wasSidebarVisible })
            try await user.click(.at(user.place(of: user.bar.sidebarToggleGroup).midX, user.place(of: user.bar.sidebarToggleGroup).midY))
            #expect(await user.waits { user.store.isSidebarVisible == wasSidebarVisible })

            // 2. Multi-account title button in y = 24..44 opens the account menu
            let acctRect = user.place(of: user.bar.accountTitle)
            #expect(acctRect.minY >= 20 && acctRect.maxY <= 52)
            try await user.click(.at(acctRect.midX, acctRect.midY))
            #expect(await user.waits { user.store.overlays.popover?.id == KeelStore.accountMenuId })
            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.popover == nil })

            // 3. Notice capsule in upper 52 pt receives hover and click
            user.store.tell(.info, "checkmark", "Order sent", "Limit 184.36", goal: .orders)
            await user.settle()
            let noticeRect = user.place(of: user.bar.noticeCapsule)
            #expect(noticeRect.width > 40 && noticeRect.maxY <= 52)
            try await user.hover(over: .at(noticeRect.minX + 20, noticeRect.midY))
            await user.settle()
            try await user.click(.at(noticeRect.minX + 20, noticeRect.midY))
            await user.waits(.seconds(8))

            // 4. Chart pop-out window buttons ("Keep on Top" and "Back to Main Window")
            try await user.chooses("View", "Charts")
            _ = await user.store.popOutChartsSet(id: "semis")
            await user.settle()
            let popCtrl = try #require(user.controller.chartsPageViewController.popOutWindows["semis"])
            let popWin = try #require(popCtrl.window)
            let popPane = try #require(popWin.contentView as? ChartPopoutContentView)
            await user.turns(to: popWin)
            let topRect = Self.topLeftRect(of: popPane.keepOnTopButton, in: popWin)
            #expect(topRect.maxY <= 52)
            try await user.click(.at(topRect.midX, topRect.midY))
            #expect(await user.waits { user.store.chartsGridState.poppedOutWindows.first(where: { $0.setId == "semis" })?.keepOnTop == true })
            let backRect = Self.topLeftRect(of: popPane.backButton, in: popWin)
            #expect(backRect.maxY <= 52)
            try await user.click(.at(backRect.midX, backRect.midY))
            #expect(await user.waits { user.store.chartsGridState.poppedOutWindows.isEmpty })

            // 5. Keyboard Shortcuts search field in upper 52 pt
            user.store.openAuxiliaryWindow("settings.shortcuts")
            let shortcutsWin = try #require(await user.opensWindow("settings.shortcuts"))
            await user.turns(to: shortcutsWin)
            let sField = user.controller.shortcutsWindowController.searchField
            let sRect = Self.topLeftRect(of: sField, in: shortcutsWin)
            #expect(sRect.maxY <= 52)
            try await user.click(.at(sRect.midX, sRect.midY))
            await user.type("lock")
            #expect(await user.waits { user.controller.shortcutsWindowController.viewModel.searchText == "lock" })

            // 6. Settings scroll wheel at y = 46 (inside upper 52 pt) scrolls the pane.
            // Place at origin (0, 0) because CGEvent->NSEvent on an unordered window keeps screen coordinates as locationInWindow.
            user.store.openSettings(pane: .general)
            let settingsCtrl = SettingsWindowController(store: user.store, theme: user.controller.theme)
            let wheelWin = AuxiliaryWindow(
                contentRect: NSRect(origin: .zero, size: SettingsWindowController.preferredWindowSize),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            WindowHeadChrome.attachEmptyUnifiedToolbar(to: wheelWin, kind: "settings-wheel")
            wheelWin.contentView = settingsCtrl.card
            wheelWin.setContentSize(SettingsWindowController.preferredWindowSize)
            wheelWin.layoutIfNeeded()
            settingsCtrl.card.layoutSubtreeIfNeeded()
            await user.turns(to: wheelWin)
            let scroll = try #require(wheelWin.contentView?.firstSubview(NSScrollView.self))
            let y0 = scroll.contentView.bounds.origin.y
            try await user.scroll(over: .at(460, 46), down: 120)
            let yAfter46 = scroll.contentView.bounds.origin.y
            #expect(yAfter46 > y0, "Wheel at y = 46 in Settings must scroll (yAfter46=\(yAfter46))")
            wheelWin.contentView = nil
            wheelWin.orderOut(nil)
        }
    }
}
