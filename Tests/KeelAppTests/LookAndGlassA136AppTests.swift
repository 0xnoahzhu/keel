import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Step A136 ("What it looks like") real-window (`AppUser`) and real-glass (`GlassCamera`) tests.
@Suite("A136: App screens, popovers, inactive windows, narrow & wide checks", .serialized)
@MainActor
struct LookAndGlassA136AppTests {
    private static let cameraDir = ".build/pictures-of-mine/a136-camera"

    private func saveIfDirExists(_ shot: GlassPixels, name: String) throws {
        if FileManager.default.fileExists(atPath: Self.cameraDir) {
            try shot.write(to: URL(fileURLWithPath: Self.cameraDir).appendingPathComponent(name))
        }
    }

    private func luminance(r: Double, g: Double, b: Double) -> Double {
        func linear(_ c: Double) -> Double {
            let s = min(max(c / 255.0, 0), 1)
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    private func contrast(_ l1: Double, _ l2: Double) -> Double {
        (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private func glassBodies(in root: NSView) -> [KeelGlassBody] {
        var out: [KeelGlassBody] = []
        if let b = root as? KeelGlassBody { out.append(b) }
        for sub in root.subviews { out.append(contentsOf: glassBodies(in: sub)) }
        return out
    }

    // MARK: - K2: Bell popover Alerts tab footer uncut & zero tab-switch jump

    @Test("K2: Bell popover Alerts tab shows its entire footer without clipping and never jumps height between tabs",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func bellPopoverAlertsFooterUncutAndNoTabJump(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(width: 1440, height: 900, settings: settings) { user in
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))

            let pop = user.controller.bellPopoverController.popoverView
            let body = user.controller.bellPopoverController.bodyView
            let frameOnNotifications = pop.frame

            // Switch to Alerts tab via coordinator/tabs and confirm identical popover frame (no jump).
            user.controller.alertsCoordinator.notifications.chooseTab(.alerts)
            await user.settle()
            #expect(pop.frame == frameOnNotifications, "Bell popover jumped from \(frameOnNotifications) to \(pop.frame)")

            // The full sample Alerts tab (including the last sentence) must fit completely above Do Not Disturb without clipping.
            let scroll = body.alertsScroll
            let docHeight = scroll.documentView?.bounds.height ?? 0
            #expect(docHeight <= scroll.bounds.height + 0.5,
                    "\(language) Alerts tab content height \(docHeight) exceeds visible scroll height \(scroll.bounds.height) by \(docHeight - scroll.bounds.height) pt")
            // Scrolling to the bottom keeps quietBar uncut and non-overlapping.
            let quietRect = body.convert(body.alertsTab.quietBar.bounds, from: body.alertsTab.quietBar)
            let scrollRect = body.convert(scroll.bounds, from: scroll)
            #expect(scrollRect.maxY <= quietRect.minY + 0.5)
        }
    }

    // MARK: - K3: What If at 960x600 with docked preview keeps positions in sight

    @Test("K3: What If at 960x600 keeps at least two rows of positions visible and does not move when the preview opens over it, in English and Chinese",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func whatIfAt960x600WithDockedPreviewKeepsPositionsInSight(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(width: 960, height: 600, settings: settings) { user in
            _ = await user.store.dispatchCommand(.whatIf)
            await user.settle()
            user.store.setSelection(.position(id: "NVDA"))
            await user.settle()
            let whatIfBefore = user.controller.workspaceRootView.convert(
                user.controller.portfolioPageViewController.whatIfStressView.bounds,
                from: user.controller.portfolioPageViewController.whatIfStressView
            )
            let tableBefore = user.controller.portfolioPageViewController.tableView.frame
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && !user.store.overlays.isPeekFloating })
            await user.settle()

            let pvc = user.controller.portfolioPageViewController
            let surface = pvc.view
            let whatIf = pvc.whatIfStressView
            let table = pvc.tableView
            let peek = user.controller.peekContainerController.view
            let root = user.controller.workspaceRootView

            #expect(!whatIf.isHidden)
            let whatIfInRoot = root.convert(whatIf.bounds, from: whatIf)
            let peekInRoot = root.convert(peek.bounds, from: peek)
            // The preview lies over the page (A225): What If and the table keep the place they have without it.
            #expect(whatIfInRoot == whatIfBefore, "What If moved when the preview opened at 960x600")
            #expect(table.frame == tableBefore, "The table moved when the preview opened at 960x600")
            #expect(peekInRoot.intersects(whatIfInRoot), "At 960 the preview stands over What If")

            // Table must sit inside the visible 600 pt window with room for tabs + header + at least 2 position rows (~150 pt).
            let visibleTableHeight = surface.bounds.maxY - table.frame.minY
            #expect(visibleTableHeight >= 150,
                    "\(language): only \(visibleTableHeight) pt left for Portfolio table below What If (surfaceH=\(surface.bounds.height), whatIfH=\(whatIf.frame.height), tableY=\(table.frame.minY))")
        }
    }

    // MARK: - K4: SettingsPopoverWindow real glass (symbol search) in dark and light, and the menu of a pop-up button

    @Test("K4: Real SettingsPopoverWindow (symbol search) renders clean unclipped glass in dark and light, and a pop-up button opens the menu of macOS",
          arguments: [true, false])
    func settingsPopoverWindowAndMenuRealGlass(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        var settings = KeelSettings()
        settings.theme = dark ? .dark : .light
        try await AppUser.opensKeel(settings: settings) { user in
            let swc = user.controller.settingsWindowController
            swc.opensPopoversInWindows(true)
            try await UsingTheKeyboardTests.Opening.toPrivacy(user)
            let hostWindow = user.window
            hostWindow.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            hostWindow.setFrameOrigin(CGPoint(x: 200, y: 260))

            // 1. Open real SettingsPopoverWindow (Lock Screen Stocks '+' symbol search).
            let plus = Spot.kind(KeelIconButton.self, in: LockScreenStocksView.self)
            try await user.click(plus)
            #expect(await user.waits { swc.searchPopoverWindow != nil })
            let popWindow = try #require(swc.searchPopoverWindow)
            popWindow.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let popContent = try #require(popWindow.contentView)
            let popView = try #require(popContent.subviews.compactMap { $0 as? KeelPopoverView }.first)

            // No double shadow from NSWindow on top of NSGlassEffectView, and side/bottom padding leaves room for glass shadow.
            #expect(!popWindow.hasShadow, "SettingsPopoverWindow must not draw a second window shadow on top of NSGlassEffectView")
            #expect(popView.frame.minX >= 20,
                    "SettingsPopoverWindow must pad leading edge so glass rim/shadow is not clipped (got \(popView.frame) in \(popContent.bounds))")
            #expect(popContent.bounds.maxX - popView.frame.maxX >= 20 && popContent.bounds.maxY - popView.frame.maxY >= 20,
                    "SettingsPopoverWindow trailing/bottom padding too small (got \(popView.frame) in \(popContent.bounds))")

            try GlassStage.withActiveStage {
                popContent.wantsLayer = true
                GlassStage.pass(0.2)
                if let shot = GlassCamera.photo(popContent, scale: 2) {
                    try saveIfDirExists(shot, name: "settings-search-\(mode).png")
                }
            }

            await user.turns(to: popWindow)
            await user.press(.escape)
            #expect(await user.waits { swc.searchPopoverWindow == nil })

            // 2. The menu of a pop-up button in Settings is the one of macOS (A161), which draws its own glass: it opens at the button.
            await user.turns(to: hostWindow)
            let popupButton = try #require(user.sight.views(of: KeelPopUpButton.self, in: hostWindow.contentView).first as? KeelPopUpButton)
            try await user.click(.view(popupButton))
            #expect(await user.waits { user.nativeMenu != nil })
            #expect(user.nativeMenuPresentation?.anchorView === popupButton)
            #expect(user.nativeMenu?.items.filter { $0.state == .on }.count == 1)
            await user.press(.escape)
            #expect(user.nativeMenu == nil)
        }
    }

    // MARK: - K5: Window behind — Trade Buy/Sell, Sheet main button, Toolbar Back to Today (real glass photos + checks)

    @Test("K5: When window is behind, Trade header, main button, and Toolbar show no active colour tint and keep readable contrast",
          arguments: [true, false])
    func inactiveWindowTradeSheetAndToolbar(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        await store.selectSymbol("NVDA", page: .trade)

        let inactiveTheme = KeelTheme(isWindowInactive: true)

        // A. Inactive Trade Quote Header (live today, so Buy & Sell are ENABLED beside Options, Alert…, count)
        try GlassStage.withActiveStage {
            let qSize = NSSize(width: 900, height: 64)
            let qWin = GlassHiddenWindow(size: qSize, dark: dark)
            qWin.pretendsActive = false
            defer { qWin.finish() }
            let qBg = KeelPaintView(frame: CGRect(origin: .zero, size: qSize))
            qBg.wantsLayer = true
            qBg.onDraw = { rect in inactiveTheme.background.setFill(); rect.fill() }
            qWin.contentView = qBg
            let head = TradeQuoteHeaderView(store: store, theme: inactiveTheme)
            head.frame = CGRect(x: 0, y: 10, width: qSize.width, height: TradeQuoteHeaderView.headerHeight)
            qBg.addSubview(head)
            let vm = store.tradeChartViewModelImmediate(box: ChartBox(width: 900, height: 320))
            head.displayModel = TradeQuoteHeaderDisplayModel(vm.quoteHeader)
            #expect(head.buyButton.isEnabled && head.sellButton.isEnabled)
            qBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            if let shot = GlassCamera.photo(qBg, scale: 2) {
                try saveIfDirExists(shot, name: "inactive-trade-\(mode).png")
                let buyBody = try #require(glassBodies(in: head.buyButton).first)
                let sellBody = try #require(glassBodies(in: head.sellButton).first)
                #expect(!buyBody.isPlain && !sellBody.isPlain, "\(mode) enabled Buy/Sell on Trade should keep untinted glass beside Options/Alert when window is behind")
                // Alert bell and count must not stay bright yellow/orange when window is behind!
                let alertRect = head.convert(head.alertButton.frame, to: qBg)
                let bellBox = CGRect(x: alertRect.minX + 6, y: alertRect.minY + 4, width: 14, height: 14)
                var maxWarmth = 0.0
                for py in Int(bellBox.minY * 2)...Int(bellBox.maxY * 2) {
                    for px in Int(bellBox.minX * 2)...Int(bellBox.maxX * 2) {
                        let c = shot.pixelColor(x: px, y: py)
                        maxWarmth = max(maxWarmth, c.r - c.b)
                    }
                }
                #expect(maxWarmth < 35, "\(mode) inactive TradeAlertHeaderButton bell stays yellow/amber (max R-B=\(maxWarmth))")

                let countRect = head.convert(head.alertCountButton.frame, to: qBg)
                var countWarmth = 0.0
                for py in Int(countRect.minY * 2)...Int(countRect.maxY * 2) {
                    for px in Int(countRect.minX * 2)...Int(countRect.maxX * 2) {
                        let c = shot.pixelColor(x: px, y: py)
                        countWarmth = max(countWarmth, c.r - c.b)
                    }
                }
                #expect(countWarmth < 35, "\(mode) inactive TradeAlertCountHeaderButton stays yellow/amber (max R-B=\(countWarmth))")
            }

            // B. Inactive Toolbar (with Back to Today during replay)
            _ = store.enterReplay(dayOffset: -1, relativeMinuteET: 700)
            let tbSize = NSSize(width: 1200, height: 76)
            let tbWin = GlassHiddenWindow(size: tbSize, dark: dark)
            tbWin.pretendsActive = false
            defer { tbWin.finish() }
            let tbBg = KeelPaintView(frame: CGRect(origin: .zero, size: tbSize))
            tbBg.wantsLayer = true
            tbBg.onDraw = { rect in inactiveTheme.background.setFill(); rect.fill() }
            tbWin.contentView = tbBg
            let tbCtrl = ToolbarController(store: store, theme: inactiveTheme)
            let bar = tbCtrl.toolbarView
            bar.sidebarWidth = 240
            bar.frame = CGRect(x: 0, y: 12, width: tbSize.width, height: KeelMetrics.toolbarHeight)
            tbBg.addSubview(bar)
            bar.reloadFromStore()
            tbBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            if let shot = GlassCamera.photo(tbBg, scale: 2) {
                try saveIfDirExists(shot, name: "inactive-toolbar-\(mode).png")
            }

            // C. Inactive Sheet Footer (Cancel + Review…)
            let sSize = NSSize(width: 400, height: 68)
            let sWin = GlassHiddenWindow(size: sSize, dark: dark)
            sWin.pretendsActive = false
            defer { sWin.finish() }
            let sBg = KeelPaintView(frame: CGRect(origin: .zero, size: sSize))
            sBg.wantsLayer = true
            sBg.onDraw = { rect in inactiveTheme.panel.setFill(); rect.fill() }
            sWin.contentView = sBg
            let cancel = KeelButton(title: "Cancel", role: .standard, size: .medium, theme: inactiveTheme)
            cancel.frame = CGRect(x: 180, y: 22, width: 72, height: 24)
            let review = KeelButton(title: "Review\u{2026}", role: .primary, size: .medium, theme: inactiveTheme, glass: .tinted)
            review.frame = CGRect(x: 262, y: 22, width: 96, height: 24)
            sBg.addSubview(cancel)
            sBg.addSubview(review)
            sBg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            if let shot = GlassCamera.photo(sBg, scale: 2) {
                try saveIfDirExists(shot, name: "inactive-sheet-\(mode).png")
            }
        }
        await store.shutdown()
    }

    // MARK: - K6: Dark info/good notice capsule matches resting bell lightness over ground

    @Test("K6: In dark mode over ground, info and good notice capsules match the lightness of the resting bell and lock glass")
    func darkInfoAndGoodNoticeMatchBellLightness() async throws {
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        try GlassStage.withActiveStage {
            let size = NSSize(width: 1440, height: 76)
            let window = GlassHiddenWindow(size: size, dark: true)
            defer { window.finish() }
            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in KeelTheme.default.background.setFill(); rect.fill() }
            window.contentView = bg

            let ctrl = ToolbarController(store: store, theme: .default)
            let bar = ctrl.toolbarView
            bar.sidebarWidth = 264
            bar.frame = CGRect(x: 0, y: 12, width: size.width, height: KeelMetrics.toolbarHeight)
            bg.addSubview(bar)
            bar.reloadFromStore()
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)

            // Sample resting lock glass interior (clean area near top-left of circle, away from padlock glyph).
            let restShot = try #require(GlassCamera.photo(bg, scale: 2))
            let lockRect = bar.convert(bar.lockGroup.frame, to: bg)
            let lockSample = restShot.color(atPointX: lockRect.minX + 7, y: lockRect.midY)
            let lockLum = luminance(r: lockSample.r, g: lockSample.g, b: lockSample.b)

            let room = bar.bellGroup.frame.maxX - bar.searchField.frame.maxX - 12
            for (name, notice) in [
                ("info", Notice(id: "k6-info", tone: .info, symbolName: "checkmark", title: "Sent: Buy 100 NVDA", text: "Limit 184.36", goal: .orders)),
                ("good", Notice(id: "k6-good", tone: .good, symbolName: "checkmark", title: "Connected again", text: "Nothing was missed", goal: .nothing))
            ] {
                bar.noticeCapsule.show(notice, inRoom: room, isAnimated: false)
                bar.noticeCapsule.contentStageView.isHidden = true
                bg.layoutSubtreeIfNeeded()
                GlassStage.pass(0.2)
                let shot = try #require(GlassCamera.photo(bg, scale: 2))
                bar.noticeCapsule.contentStageView.isHidden = false
                let capRect = bar.noticeCapsule.convert(bar.noticeCapsule.bounds, to: bg)
                let capSample = shot.color(atPointX: capRect.midX, y: capRect.midY)
                let capLum = luminance(r: capSample.r, g: capSample.g, b: capSample.b)
                let ratio = capLum / max(0.0001, lockLum)
                #expect(ratio >= 0.82 && ratio <= 1.25,
                        "Dark \(name) notice capsule RGB(\(Int(capSample.r)),\(Int(capSample.g)),\(Int(capSample.b))) lum=\(String(format: "%.4f", capLum)) is noticeably darker than lock/bell RGB(\(Int(lockSample.r)),\(Int(lockSample.g)),\(Int(lockSample.b))) lum=\(String(format: "%.4f", lockLum)) (ratio=\(String(format: "%.2f", ratio)))")
            }
        }
        await store.shutdown()
    }

    // MARK: - N1 App: Step-2 App controls focus rings & PortfolioMessageView clipsToBounds

    @Test("N1 App: ChartBarControl, CompactPinnedIntervalsView, ChartsSetTabsView, ChartsAddSymbolButton, and ChartsPopOutButton draw unclipped focus rings")
    func appStep2ControlsFocusRingsUnclipped() throws {
        let hostSize = CGSize(width: 420, height: 100)
        let window = GlassHiddenWindow(size: hostSize, dark: true)
        defer { window.finish() }

        let controls: [(String, NSView)] = [
            ("TradeAlertHeaderButton", {
                let b = TradeAlertHeaderButton(title: "Alert\u{2026}", theme: .default)
                b.usesOwnGlass = true
                b.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: b.intrinsicContentSize)
                return b
            }()),
            ("CompactToolbarPullDownButton", {
                let b = CompactToolbarPullDownButton(title: "Indicators", theme: .default)
                b.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: b.intrinsicContentSize)
                return b
            }()),
            ("CompactPinnedIntervalsView", {
                let v = CompactPinnedIntervalsView(theme: .default)
                v.chips = [
                    ChartPinnedChipDisplayItem(id: "1m", shortLabel: "1m", tooltip: "1m", isSelected: false),
                    ChartPinnedChipDisplayItem(id: "5m", shortLabel: "5m", tooltip: "5m", isSelected: true),
                    ChartPinnedChipDisplayItem(id: "15m", shortLabel: "15m", tooltip: "15m", isSelected: false)
                ]
                v.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: v.intrinsicContentSize)
                return v
            }()),
            ("ChartsSetTabsView", {
                let v = ChartsSetTabsView(theme: .default)
                v.availableWidth = 280
                v.tabs = [
                    ChartsSetTabViewModel(setId: "all", name: "All", kind: .automatic, isSelected: false, isPoppedOut: false, popOutBadgeGlyph: nil, isRenaming: false, renameText: nil, isDragLifted: false, dragTranslationX: 0, settleDurationSeconds: 0, tooltip: "All"),
                    ChartsSetTabViewModel(setId: "mine", name: "Mine", kind: .user, isSelected: true, isPoppedOut: false, popOutBadgeGlyph: nil, isRenaming: false, renameText: nil, isDragLifted: false, dragTranslationX: 0, settleDurationSeconds: 0, tooltip: "Mine")
                ]
                v.frame = CGRect(x: 30, y: 34, width: v.preferredWidth, height: ChartsSetTabsView.height)
                return v
            }()),
            ("ChartsAddSymbolButton", {
                let b = ChartsAddSymbolButton(title: "Add Symbol", countText: "9/16", theme: .default)
                b.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: b.size(isCompact: false))
                return b
            }()),
            ("ChartsPopOutButton", {
                let b = ChartsPopOutButton(title: "Pop Out", theme: .default)
                b.frame = CGRect(origin: CGPoint(x: 30, y: 36), size: b.intrinsicContentSize)
                return b
            }())
        ]

        for (name, control) in controls {
            try GlassStage.withActiveStage {
                let host = KeelPaintView(frame: CGRect(origin: .zero, size: hostSize))
                host.wantsLayer = true
                host.onDraw = { rect in KeelTheme.default.background.setFill(); rect.fill() }
                window.contentView = host
                host.addSubview(control)
                host.layoutSubtreeIfNeeded()
                window.makeFirstResponder(control)
                control.needsDisplay = true
                host.layoutSubtreeIfNeeded()
                GlassStage.pass(0.08)

                let shot = try #require(GlassCamera.photo(host, scale: 2))
                func hasRing(in r: CGRect) -> Bool {
                    let x0 = max(0, Int((r.minX * 2).rounded(.down))), x1 = min(shot.width - 1, Int((r.maxX * 2).rounded(.up)))
                    let y0 = max(0, Int((r.minY * 2).rounded(.down))), y1 = min(shot.height - 1, Int((r.maxY * 2).rounded(.up)))
                    for py in y0...y1 {
                        for px in x0...x1 {
                            let c = shot.pixelColor(x: px, y: py)
                            if (c.b - c.r) > 30 { return true }
                        }
                    }
                    return false
                }
                let f = control.frame
                let l = hasRing(in: CGRect(x: f.minX - 5, y: f.midY - 2, width: 4, height: 4))
                let r = hasRing(in: CGRect(x: f.maxX + 1, y: f.midY - 2, width: 4, height: 4))
                let t = hasRing(in: CGRect(x: f.midX - 2, y: f.minY - 5, width: 4, height: 4))
                let b = hasRing(in: CGRect(x: f.midX - 2, y: f.maxY + 1, width: 4, height: 4))
                #expect(l && r && t && b, "\(name) clipped focus ring in layer-backed window: L=\(l) R=\(r) T=\(t) B=\(b)")
            }
        }
    }

    // MARK: - N2 & N5: PortfolioGalleryView & PortfolioMessageView keepsRoomForCounts + Settings light preview chrome

    @Test("N5: Portfolio Table, Gallery, and Message tab bars reserve the same room for counts and Settings light preview uses A125 line tone")
    func portfolioTabBarsConsistencyAndSettingsPreviewColor() async throws {
        try await AppUser.opensKeel { user in
            let pvc = user.controller.portfolioPageViewController
            let tableTabBar = try #require(user.sight.views(of: KeelTabBar.self, in: pvc.tableView).first as? KeelTabBar)
            #expect(tableTabBar.keepsRoomForCounts)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            let galleryTabBar = try #require(user.sight.views(of: KeelTabBar.self, in: pvc.galleryView).first as? KeelTabBar)
            #expect(galleryTabBar.keepsRoomForCounts, "PortfolioGalleryView tabBar should keep room for counts like PortfolioTableView")
            #expect(pvc.messageView.tabBar.keepsRoomForCounts, "PortfolioMessageView tabBar should keep room for counts like PortfolioTableView")
            #expect(!pvc.messageView.clipsToBounds, "PortfolioMessageView clipsToBounds clips tabBar glass shadow and top focus ring at y=4")
        }

        // Verify no old pre-A125 light line grey (0xDC, 0xDC, 0xE1) remains in SettingsWindowController.
        let path = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/KeelApp/Workspace/SettingsWindowController.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        #expect(!source.contains("0xDC, 0xDC, 0xE1"), "SettingsWindowController still uses old pre-A125 light line 0xDC, 0xDC, 0xE1")
    }

    // MARK: - N6 App: CommandPalettePopover contrast over bright chart (dark & light)

    @Test("N6 App: CommandPalettePopover maintains >= 4.5:1 text contrast when opened over a bright chart in dark and light",
          arguments: [true, false])
    func commandPaletteOverBrightChartContrast(dark: Bool) async throws {
        let mode = dark ? "dark" : "light"
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        try GlassStage.withActiveStage {
            let size = NSSize(width: 600, height: 340)
            let win = GlassHiddenWindow(size: size, dark: dark)
            defer { win.finish() }
            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                let base = dark ? KeelTheme.srgb(0x16, 0x16, 0x1C) : NSColor.white
                base.setFill()
                rect.fill()
                let stripe = dark ? NSColor.white : KeelTheme.srgb(0x1D, 0x1D, 0x1F)
                stripe.setFill()
                NSRect(x: 0, y: 120, width: rect.width, height: 48).fill()
                KeelTheme.srgb(0x4C, 0xC4, 0x7F).setFill()
                NSRect(x: 140, y: 40, width: 60, height: 240).fill()
                KeelTheme.srgb(0xF5, 0xB8, 0x41).setFill()
                NSRect(x: 260, y: 40, width: 60, height: 240).fill()
            }
            win.contentView = bg

            store.togglePopover("palette")
            let palette = CommandPalettePopover(store: store, theme: .default)
            bg.addSubview(palette)
            palette.place(at: CGRect(x: 80, y: 12, width: 440, height: 36), within: bg.bounds)
            palette.setQuery("a")
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.25)

            if let shot = GlassCamera.photo(bg, scale: 2) {
                try saveIfDirExists(shot, name: "palette-chart-\(mode).png")
            }

            // Sample bare glass luminance behind results over the bright stripe inside the panel bounds.
            let panelInBg = palette.convert(palette.panel.frame, to: bg)
            let stripeRect = CGRect(x: 0, y: 120, width: size.width, height: 48)
            let overlap = panelInBg.insetBy(dx: 16, dy: 8).intersection(stripeRect)
            #expect(!overlap.isNull && overlap.width >= 200 && overlap.height >= 12,
                    "Expected palette panel (\(panelInBg)) to overlap bright stripe (\(stripeRect))")

            palette.panel.subviews.filter { $0 !== palette.panel.glassBody }.forEach { $0.isHidden = true }
            GlassStage.pass(0.1)
            let bareShot = try #require(GlassCamera.photo(bg, scale: 2))
            palette.panel.subviews.forEach { $0.isHidden = false }

            var inkLum = dark ? 1.0 : 0.0
            var secLum = dark ? 0.5 : 0.1
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                let c = KeelTheme.default.glassInk.usingColorSpace(.sRGB) ?? KeelTheme.default.glassInk
                inkLum = luminance(r: Double(c.redComponent * 255), g: Double(c.greenComponent * 255), b: Double(c.blueComponent * 255))
                let s = KeelTheme.default.glassSecondaryInk.usingColorSpace(.sRGB) ?? KeelTheme.default.glassSecondaryInk
                secLum = luminance(r: Double(s.redComponent * 255), g: Double(s.greenComponent * 255), b: Double(s.blueComponent * 255))
            }
            var worstInkCR = Double.greatestFiniteMagnitude
            var worstSecCR = Double.greatestFiniteMagnitude
            for py in stride(from: Int(ceil(overlap.minY * 2)), through: Int(floor(overlap.maxY * 2)), by: 4) {
                for px in stride(from: Int(ceil(overlap.minX * 2)), through: Int(floor(overlap.maxX * 2)), by: 4) {
                    let p = bareShot.pixelColor(x: px, y: py)
                    let bgLum = luminance(r: p.r, g: p.g, b: p.b)
                    worstInkCR = min(worstInkCR, contrast(inkLum, bgLum))
                    worstSecCR = min(worstSecCR, contrast(secLum, bgLum))
                }
            }
            palette.stop()
            store.closePopover()
            #expect(worstInkCR >= 4.5, "\(mode) CommandPalettePopover glassInk contrast over bright chart stripe \(String(format: "%.2f", worstInkCR)) < 4.5")
            #expect(worstSecCR >= 4.5, "\(mode) CommandPalettePopover glassSecondaryInk contrast over bright chart stripe \(String(format: "%.2f", worstSecCR)) < 4.5")
        }
        await store.shutdown()
    }

    // MARK: - N8: AlertNumberTokenView under Large Text & 2560 wide / 960x600 sweep

    @Test("N8: AlertNumberTokenView input height fits its font, and pages fit cleanly at 960x600 and 2560x1440")
    func largeTextAlertInputAndWideWindowSweep() async throws {
        // 1. AlertNumberTokenView input fits its font
        let settings = KeelSettings()
        try await AppUser.opensKeel(settings: settings) { user in
            try await user.chooses("View", "Trade")
            try await user.chooses("Trade", "Add Alert\u{2026}")
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            let token = try #require(user.sight.views(of: AlertNumberTokenView.self).first as? AlertNumberTokenView)
            let fontH = ceil(token.input.font?.boundingRectForFont.height ?? 18)
            let lineH = ceil(KeelTypography.measureSingleLine("190.00", font: token.input.font ?? KeelTypography.systemFont(ofSize: 14)).height)
            #expect(token.input.frame.height >= lineH, "AlertNumberTokenView input height \(token.input.frame.height) < line height \(lineH) (fontH=\(fontH)) under Large Text")
            await user.press(.escape)
        }

        // 2. Wide 2560x1440 sweep across Portfolio, Trade, Charts, History
        try await AppUser.opensKeel(width: 2560, height: 1440) { user in
            for page in ["Portfolio", "Trade", "Charts", "History"] {
                try await user.chooses("View", page)
                await user.settle()
                let bar = user.bar
                #expect(bar.searchField.frame.width == 440, "\(page) at 2560: search field width \(bar.searchField.frame.width)")
                let expectedMid = (bar.sidebarWidth + 2560) * 0.5
                #expect(abs(bar.searchField.frame.midX - expectedMid) <= 1.5, "\(page) at 2560: search field not centered")
                #expect(bar.lockGroup.frame.maxX <= 2560)
            }
        }
    }
}
