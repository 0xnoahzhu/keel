import AppKit
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
import KeelTestSupport
@testable import KeelUI

/// Step A132: verifies real macOS 27 Liquid Glass in the toolbar (via `GlassCamera` / `CARenderer` in dark and light),
/// search palette, Keyboard Shortcuts, lock screen buttons, and docked/floating Peek controls.
@Suite("Glass of the controls: toolbar, lock screen, search, and preview")
@MainActor
struct GlassControlsTests {
    private func containsGlassEffectView(_ view: NSView) -> Bool {
        if view is NSGlassEffectView { return true }
        return view.subviews.contains(where: containsGlassEffectView)
    }

    // MARK: - Real glass in the toolbar via CARenderer (Dark & Light)

    @Test("Real Liquid Glass renders in the toolbar in dark and light inside an off-screen window that never comes to a screen",
          arguments: [true, false])
    func realGlassInToolbarDarkAndLight(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        _ = store.enterReplay(dayOffset: -1, relativeMinuteET: 700)

        try GlassStage.withActiveStage {
            let size = NSSize(width: 1200, height: 76)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            #expect(!window.isOnScreen, "hidden glass stage window must never appear on any screen")

            let backdrop = GlassTestBackdropView(frame: CGRect(origin: .zero, size: size), theme: .default)
            window.contentView = backdrop

            let controller = ToolbarController(store: store, theme: .default)
            let bar = controller.toolbarView
            bar.sidebarWidth = 240
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            backdrop.addSubview(bar)
            bar.reloadFromStore()
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.45)

            // Every toolbar control holds real `NSGlassEffectView` in the hidden window.
            #expect(!bar.sidebarToggleGroup.glassBody.isPlain)
            #expect(!bar.backToTodayGroup.glassBody.isPlain)
            #expect(!bar.bellGroup.glassBody.isPlain)
            #expect(!bar.lockGroup.glassBody.isPlain)
            #expect(containsGlassEffectView(bar.searchField))

            let glassShot = try #require(GlassCamera.photo(backdrop, scale: 2))
            if let dir = ProcessInfo.processInfo.environment["KEEL_GLASS_PICTURES"] {
                try glassShot.write(to: URL(fileURLWithPath: dir).appendingPathComponent("camera-toolbar-\(dark ? "dark" : "light").png"))
            }

            // Switch to Reduce Transparency (plain ground, no NSGlassEffectView) and capture again on the exact same ground.
            controller.theme = KeelTheme(reduceTransparency: true)
            backdrop.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)
            #expect(bar.sidebarToggleGroup.glassBody.isPlain)
            #expect(bar.bellGroup.glassBody.isPlain)
            #expect(bar.lockGroup.glassBody.isPlain)
            #expect(!containsGlassEffectView(bar.searchField))

            let plainShot = try #require(GlassCamera.photo(backdrop, scale: 2))
            if let dir = ProcessInfo.processInfo.environment["KEEL_GLASS_PICTURES"] {
                try plainShot.write(to: URL(fileURLWithPath: dir).appendingPathComponent("camera-toolbar-plain-\(dark ? "dark" : "light").png"))
            }

            // Real glass differs visibly from the flat plain ground on the toolbar capsules and search field (rim, specular, shadow).
            let controls: [(String, CGRect)] = [
                ("sidebar", bar.convert(bar.sidebarToggleGroup.frame, to: backdrop).insetBy(dx: -4, dy: -4)),
                ("search", bar.convert(bar.searchField.frame, to: backdrop).insetBy(dx: -4, dy: -4)),
                ("backToToday", bar.convert(bar.backToTodayGroup.frame, to: backdrop).insetBy(dx: -4, dy: -4)),
                ("bell", bar.convert(bar.bellGroup.frame, to: backdrop).insetBy(dx: -4, dy: -4)),
                ("lock", bar.convert(bar.lockGroup.frame, to: backdrop).insetBy(dx: -4, dy: -4))
            ]
            for (name, rect) in controls {
                let peak = glassShot.maxDifference(from: plainShot, in: rect)
                let mean = glassShot.meanDifference(from: plainShot, in: rect)
                #expect(peak >= 8.0 && mean >= 0.8, "\(dark ? "dark" : "light") \(name) glass vs plain diff too small: peak=\(peak) mean=\(mean)")
            }

            // On light mode, the glass search field is clean and bright (never dark or muddy).
            // Sample in the empty glass area right of the placeholder ("Search symbols, pages, settings") and left of "⌘K".
            if !dark {
                let searchInBackdrop = bar.convert(bar.searchField.frame, to: backdrop)
                let inside = glassShot.color(atPointX: searchInBackdrop.minX + searchInBackdrop.width * 0.72, y: searchInBackdrop.midY)
                #expect(inside.r > 220 && inside.g > 220 && inside.b > 220, "search field on light should be bright clean glass, got \(inside)")
            }

            #expect(!window.isOnScreen)
        }
        await store.shutdown()
    }

    /// A234: macOS hangs the list of its AutoFill (`SPRoundedWindow` of SafariPlatformSupport) on the window of an edited field with
    /// `addChildWindow`, at a moment of its own; AppKit then puts the parent on the screen with it. The search field of the panel
    /// above did so in one of many runs.
    @Test("A window that macOS hangs on the hidden glass window brings neither of them onto a screen")
    func childOfTheHiddenWindowStaysOffScreen() {
        GlassStage.withActiveStage {
            let host = GlassHiddenWindow(size: NSSize(width: 200, height: 120), dark: true)
            defer { host.finish() }
            host.contentView = GlassTestBackdropView(frame: CGRect(x: 0, y: 0, width: 200, height: 120), theme: .default)
            let child = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 8, height: 8), styleMask: [.borderless], backing: .buffered, defer: false)
            child.alphaValue = 0
            child.ignoresMouseEvents = true
            child.isReleasedWhenClosed = false
            defer {
                host.removeChildWindow(child)
                child.orderOut(nil)
            }
            host.addChildWindow(child, ordered: .above)
            GlassStage.pass(0.05)
            let onScreen = (NSWindow.windowNumbers(options: []) ?? []).map(\.intValue)
            #expect(!host.isOnScreen, "hidden window \(host.windowNumber) is among \(onScreen)")
            #expect(!onScreen.contains(child.windowNumber), "its child \(child.windowNumber) is among \(onScreen)")
        }
    }

    @Test("Real Liquid Glass renders in the lock screen, search panel, and Peek preview in dark and light",
          arguments: [true, false])
    func realGlassInLockSearchAndPeekDarkAndLight(dark: Bool) async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        await store.settlePeek()

        let word = dark ? "dark" : "light"
        let outDir = ProcessInfo.processInfo.environment["KEEL_GLASS_PICTURES"]

        try GlassStage.withActiveStage {
            // 1. Search panel on the toolbar search anchor
            let palSize = NSSize(width: 600, height: 340)
            let palWin = GlassHiddenWindow(size: palSize, dark: dark)
            defer { palWin.finish() }
            let palBg = GlassTestBackdropView(frame: CGRect(origin: .zero, size: palSize), theme: .default)
            palWin.contentView = palBg
            store.togglePopover("palette")
            let palette = CommandPalettePopover(store: store, theme: .default)
            palBg.addSubview(palette)
            palette.place(at: CGRect(x: 80, y: 12, width: 440, height: 36), within: palBg.bounds)
            palette.setQuery("a")
            palBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.4)
            let palGlass = try #require(GlassCamera.photo(palBg, scale: 2))
            if let outDir { try palGlass.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("camera-palette-\(word).png")) }
            palette.theme = KeelTheme(reduceTransparency: true)
            palBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            let palPlain = try #require(GlassCamera.photo(palBg, scale: 2))
            #expect(palGlass.maxDifference(from: palPlain, in: palette.panel.frame.insetBy(dx: -4, dy: -4)) >= 8.0)
            palette.stop()
            store.closePopover()
            #expect(!palWin.isOnScreen)

            // 2. Peek preview card (Open, tabs + clear lens, range, command bar)
            let peekSize = NSSize(width: 560, height: 620)
            let peekWin = GlassHiddenWindow(size: peekSize, dark: dark)
            defer { peekWin.finish() }
            let peekBg = GlassTestBackdropView(frame: CGRect(origin: .zero, size: peekSize), theme: .default)
            peekWin.contentView = peekBg
            let peek = PeekContainerController(store: store, theme: .default)
            peek.view.frame = CGRect(x: 20, y: 20, width: 520, height: peek.preferredPanelHeight)
            peekBg.addSubview(peek.view)
            peekBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.45)
            let peekGlass = try #require(GlassCamera.photo(peekBg, scale: 2))
            if let outDir { try peekGlass.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("camera-peek-\(word).png")) }
            peek.theme = KeelTheme(reduceTransparency: true)
            peekBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)
            let peekPlain = try #require(GlassCamera.photo(peekBg, scale: 2))
            let tabRect = peek.headerAndTabsView.convert(peek.headerAndTabsView.tabBarBody.frame, to: peekBg).insetBy(dx: -4, dy: -4)
            let cmdRect = peek.commandBarView.convert(peek.commandBarView.bounds, to: peekBg)
            #expect(peekGlass.maxDifference(from: peekPlain, in: tabRect) >= 8.0)
            #expect(peekGlass.maxDifference(from: peekPlain, in: cmdRect) >= 8.0)
            #expect(!peekWin.isOnScreen)
        }

        // 3. Lock screen top bar (locked state with real stock backdrop)
        let cover = LockScreenCoverView(store: store, theme: .default)
        _ = await store.dispatchCommand(.lock)
        await cover.refreshLockStateAndCandles()
        try GlassStage.withActiveStage {
            let lockSize = NSSize(width: 1100, height: 220)
            let lockWin = GlassHiddenWindow(size: lockSize, dark: dark)
            defer { lockWin.finish() }
            cover.frame = CGRect(origin: .zero, size: lockSize)
            lockWin.contentView = cover
            cover.layoutSubtreeIfNeeded()
            GlassStage.pass(0.4)
            let lockGlass = try #require(GlassCamera.photo(cover, scale: 2))
            if let outDir { try lockGlass.write(to: URL(fileURLWithPath: outDir).appendingPathComponent("camera-lock-\(word).png")) }
            cover.theme = KeelTheme(reduceTransparency: true)
            cover.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            let lockPlain = try #require(GlassCamera.photo(cover, scale: 2))
            #expect(lockGlass.maxDifference(from: lockPlain, in: cover.pickerButton.frame.insetBy(dx: -4, dy: -4)) >= 8.0)
            #expect(lockGlass.maxDifference(from: lockPlain, in: cover.unlockGroundView.frame.insetBy(dx: -4, dy: -4)) >= 8.0)
            #expect(!lockWin.isOnScreen)
        }
        await cover.stop()
        await store.shutdown()
    }

    // MARK: - Search palette & Keyboard Shortcuts

    @Test("The toolbar search opens as one glass piece beginning in the field's frame, and Keyboard Shortcuts search has glass")
    func searchPaletteAndShortcutsGlass() async throws {
        try await AppUser.opensKeel { user in
            let fieldFrame = user.place(of: user.controller.toolbarController.toolbarView.searchField)
            await user.press("k", .command)
            #expect(await user.nowSees(.kind(CommandPalettePopover.self)))

            let panel = user.controller.commandPalettePopover.panel
            #expect(!panel.glassBody.isPlain)
            #expect(containsGlassEffectView(panel.glassBody))
            // Field inside panel has no second glass of its own (one piece of glass).
            #expect(!containsGlassEffectView(panel.field))
            let panelFrame = user.place(of: panel)
            #expect(panelFrame.minX == fieldFrame.minX && panelFrame.minY == fieldFrame.minY)
            #expect(user.place(of: panel.field) == fieldFrame)

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(CommandPalettePopover.self)))

            // Keyboard Shortcuts title-row search field has real glass.
            try await user.chooses("Help", "Keyboard Shortcuts")
            let shortcutsWindow = try #require(await user.opensWindow("settings.shortcuts"))
            await user.turns(to: shortcutsWindow)
            let shortcutsField = user.controller.shortcutsWindowController.searchField
            #expect(containsGlassEffectView(shortcutsField))
        }
    }

    // MARK: - Lock screen & Bell swing

    @Test("Lock screen picker and unlock stand on real glass; bell swing turns only the bell icon")
    func lockScreenGlassAndBellSwing() async throws {
        try await AppUser.opensKeel { user in
            let bar = user.controller.toolbarController.toolbarView
            bar.theme = .default
            // Swinging the bell turns only its icon layer, never the capsule or its glass body.
            let iconLayer = try #require(bar.bellGroup.iconLayer(for: "bell"))
            bar.swingBell()
            #expect(iconLayer.animation(forKey: "keel.icon.swing") != nil)
            let bellGroupAnims = bar.bellGroup.layer?.animationKeys() ?? []
            let bellBodyAnims = bar.bellGroup.glassBody.layer?.animationKeys() ?? []
            #expect(bellGroupAnims.isEmpty)
            #expect(bellBodyAnims.isEmpty)

            // Lock screen buttons stand on real glass (wide capsule and narrow circle both).
            await user.press("l", .command)
            #expect(await user.waits { user.store.isLocked })
            await user.settle()
            let cover = user.controller.lockScreenCoverView
            #expect(!cover.pickerButton.glassBody.isPlain)
            #expect(containsGlassEffectView(cover.pickerButton.glassBody))
            #expect(!cover.unlockGroundView.isHidden)
            #expect(!cover.unlockGroundView.glassBody.isPlain)
            #expect(containsGlassEffectView(cover.unlockGroundView.glassBody))
            // While hosted in the wide capsule, `touchIDButton`'s own body is hidden so there is never glass on glass.
            #expect(cover.touchIDButton.glassBody.isHidden)
        }
    }

    // MARK: - Preview (docked and floating)

    @Test("Peek header, tabs, range, and command bar keep their glass bodies and lenses across refreshes, docked and floating")
    func peekGlassPersistenceAndLensMotion() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))

            let peek = user.controller.peekContainerController
            let header = peek.headerAndTabsView
            let cmdBar = peek.commandBarView

            // Real glass in docked preview.
            #expect(!header.openBody.isPlain && containsGlassEffectView(header.openBody))
            #expect(!header.tabBarBody.isPlain && containsGlassEffectView(header.tabBarBody))
            #expect(!header.tabLens.isPlain && containsGlassEffectView(header.tabLens))
            #expect(!header.rangeLens.isPlain && containsGlassEffectView(header.rangeLens))
            #expect(!cmdBar.commandBodies.isEmpty)
            for body in cmdBar.commandBodies.values {
                #expect(!body.isPlain && containsGlassEffectView(body))
            }
            let firstCmdId = try #require(cmdBar.buttonHitRects.first?.button.id)
            let originalCmdBody = try #require(cmdBar.commandBodies[firstCmdId])
            let originalTabLens = header.tabLens

            // Market tick refresh must NOT recreate command bodies or tab lens.
            await user.marketMovesOnce()
            #expect(cmdBar.commandBodies[firstCmdId] === originalCmdBody)
            #expect(header.tabLens === originalTabLens)

            // Tab click moves the lens to the chosen tab (and glides when motion is enabled).
            header.theme = .default
            let bookTab = try #require(header.tabHitRects.first(where: { $0.id == .book }))
            let beforeMid = header.tabLens.place.middle
            try await user.click(.named("Book", in: PeekHeaderAndTabsView.self))
            #expect(await user.waits { peek.viewModel.activeTab == .book })
            #expect(abs(header.tabLens.place.middle - bookTab.rect.midX) < 0.5)
            #expect(header.tabLens.place.middle != beforeMid)

            // Dragging the range thumb on Overview: dragging > 32 pt away leaves range unchanged; dragging onto 1M selects 1M.
            try await user.click(.named("Overview", in: PeekHeaderAndTabsView.self))
            #expect(await user.waits { peek.viewModel.activeTab == .overview })
            #expect(header.rightSegmentHitRects.count == 4)
            let selectedRangeId: @MainActor () -> String? = {
                peek.viewModel.tabRow.rightSegments.first(where: \.isSelected)?.id
            }
            let initialRange = selectedRangeId()
            let seg0 = header.rightSegmentHitRects[0].rect
            let seg2 = header.rightSegmentHitRects[2].rect
            let seg0InWin = user.place(of: header)
            let startSpot = Spot.at(seg0InWin.minX + seg0.midX, seg0InWin.minY + seg0.midY)
            // Drag far vertically (> 32 pt below) -> unchanged.
            try await user.drag(startSpot, to: .at(seg0InWin.minX + seg2.midX, seg0InWin.minY + seg0.maxY + 50))
            #expect(selectedRangeId() == initialRange)
            // Drag horizontally onto 1M -> selects 1M.
            try await user.drag(startSpot, to: .at(seg0InWin.minX + seg2.midX, seg0InWin.minY + seg2.midY))
            #expect(await user.waits { selectedRangeId() == PeekChartRange.oneMonth.rawValue })

            // Floating Peek panel keeps real glass on header, tabs, and command bar too.
            let originalSuperview = peek.cardView.superview
            let originalFrame = peek.cardView.frame
            let panel = peek.ensureFloatingPanel()
            defer {
                if let originalSuperview {
                    peek.cardView.removeFromSuperview()
                    originalSuperview.addSubview(peek.cardView)
                    peek.cardView.frame = originalFrame
                }
            }
            panel.contentView?.addSubview(peek.cardView)
            peek.cardView.frame = CGRect(x: 0, y: 0, width: 520, height: peek.preferredPanelHeight)
            peek.cardView.layoutSubtreeIfNeeded()
            #expect(peek.cardView.window === panel)
            #expect(!header.openBody.isPlain && containsGlassEffectView(header.openBody))
            #expect(!header.tabBarBody.isPlain && containsGlassEffectView(header.tabBarBody))
            #expect(!header.tabLens.isPlain && containsGlassEffectView(header.tabLens))
            #expect(cmdBar.commandBodies[firstCmdId] === originalCmdBody)
            #expect(!originalCmdBody.isPlain && containsGlassEffectView(originalCmdBody))
        }
    }
}

@MainActor
private final class GlassTestBackdropView: KeelFlippedView {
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
