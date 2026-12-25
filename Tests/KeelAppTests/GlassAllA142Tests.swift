import AppKit
import Darwin
import Foundation
import KeelTestSupport
import QuartzCore
import Testing
@testable import KeelApp
@testable import KeelCore
import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

@Suite("Step A142: Every Button Is Glass — probes and measurements", .serialized)
@MainActor
struct GlassAllA142Tests {
    private static let picturesDir = ".build/pictures-of-mine"

    private func ensurePicturesDir() throws -> URL {
        let url = URL(fileURLWithPath: Self.picturesDir)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func physicalMemoryMB() -> Double {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
        }
        guard rc == 0 else { return 0 }
        return Double(info.ri_phys_footprint) / (1024.0 * 1024.0)
    }

    private func countGlass(in root: NSView) -> (bodies: Int, liveBodies: Int, effects: Int, lenses: Int, liveLenses: Int, containers: Int) {
        var bodies = 0
        var liveBodies = 0
        var effects = 0
        var lenses = 0
        var liveLenses = 0
        var containers = 0
        @MainActor func walk(_ view: NSView) {
            guard !view.isHidden else { return }
            if let b = view as? KeelGlassBody {
                bodies += 1
                if !b.isPlain { liveBodies += 1 }
            }
            if view is NSGlassEffectView { effects += 1 }
            if let l = view as? KeelGlassLens {
                lenses += 1
                if !l.isPlain { liveLenses += 1 }
            }
            if view is NSGlassEffectContainerView { containers += 1 }
            for sub in view.subviews { walk(sub) }
        }
        walk(root)
        return (bodies, liveBodies, effects, lenses, liveLenses, containers)
    }

    private func durationMS(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000.0 + Double(duration.components.attoseconds) / 1e15
    }

    // MARK: - Point 5 Probe: Real KeelGlassBody on KeelLayerSurfaceView vs Page Ground

    @Test("Probe: side-by-side photographs of real KeelGlassBody on a page vs on KeelLayerSurfaceView (popover & alert)",
          arguments: [true, false])
    func probeRealGlassOnLayerSurfaceSideBySide(dark: Bool) throws {
        let dir = try ensurePicturesDir()
        let mode = dark ? "dark" : "light"
        let baseTheme = KeelTheme.default

        @MainActor func makeControlStack(theme: KeelTheme, useGlass: Bool) -> NSView {
            let stack = KeelFlippedView(frame: CGRect(x: 0, y: 0, width: 210, height: 280))
            stack.wantsLayer = true
            let glassReg: KeelButtonGlass = useGlass ? .regular : .none
            let glassTint: KeelButtonGlass = useGlass ? .tinted : .none

            let std = KeelButton(title: "Cancel", role: .standard, size: .medium, theme: theme, glass: glassReg)
            let pri = KeelButton(title: "Apply Changes", role: .primary, size: .medium, theme: theme, glass: glassTint)
            let buy = KeelButton(title: "Buy", role: .buy, size: .small, theme: theme, glass: glassTint)
            let sell = KeelButton(title: "Sell", role: .sell, size: .small, theme: theme, glass: glassTint)
            let dest = KeelButton(title: "Delete Order", role: .destructive, size: .medium, theme: theme, glass: glassReg)
            let tog = KeelButton(title: "Extended", role: .standard, size: .small, isToggled: true, theme: theme, glass: glassReg)
            let off = KeelButton(title: "Disabled", role: .standard, size: .medium, isEnabled: false, theme: theme, glass: glassReg)
            let icon = KeelIconButton(symbolName: "gearshape", accessibilityTitle: "Settings", sizeStyle: .regular24, theme: theme, glass: glassReg)
            let seg = KeelSegmentedControl(
                segments: [.init(id: "all", title: "All"), .init(id: "st", title: "Stocks"), .init(id: "op", title: "Options")],
                selectedId: "all",
                visualStyle: .content,
                size: .small,
                theme: theme
            )
            let chip = KeelChip(title: "NVDA", isSelected: true, showsRemoveButton: true, theme: theme)

            std.frame = CGRect(x: 12, y: 12, width: 88, height: 24)
            icon.frame = CGRect(x: 112, y: 12, width: 24, height: 24)
            pri.frame = CGRect(x: 12, y: 46, width: 126, height: 24)
            buy.frame = CGRect(x: 12, y: 80, width: 64, height: 20)
            sell.frame = CGRect(x: 86, y: 80, width: 64, height: 20)
            dest.frame = CGRect(x: 12, y: 110, width: 118, height: 24)
            tog.frame = CGRect(x: 12, y: 144, width: 92, height: 20)
            off.frame = CGRect(x: 12, y: 174, width: 92, height: 24)
            seg.frame = CGRect(origin: CGPoint(x: 12, y: 208), size: seg.intrinsicContentSize)
            chip.frame = CGRect(origin: CGPoint(x: 12, y: 240), size: chip.intrinsicContentSize)

            for v in [std, icon, pri, buy, sell, dest, tog, off, seg, chip] as [NSView] {
                stack.addSubview(v)
            }
            return stack
        }

        try GlassStage.withActiveStage {
            let size = NSSize(width: 960, height: 340)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }

            let root = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            root.wantsLayer = true
            root.onDraw = { rect in
                baseTheme.background.setFill()
                rect.fill()
                // Draw bright colorful chart-like bars behind the right half of every card so transparency shows clearly.
                for col in 0..<4 {
                    let bx = CGFloat(col) * 236 + 124
                    for bar in 0..<10 {
                        let x = bx + CGFloat(bar) * 11
                        let isUp = bar % 2 == 0
                        (isUp ? baseTheme.riseFill : baseTheme.fallFill).setFill()
                        let h = CGFloat(40 + (bar * 23) % 160)
                        CGRect(x: x, y: 70 + (180 - h) * 0.5, width: 7, height: h).fill()
                    }
                    baseTheme.warningFill.setFill()
                    CGRect(x: bx - 4, y: 150, width: 112, height: 14).fill()
                }
            }
            window.contentView = root

            // Column 0: Opaque page card (reference) with real glass buttons
            let pageCard = KeelPaintView(frame: CGRect(x: 16, y: 30, width: 212, height: 280))
            pageCard.wantsLayer = true
            pageCard.onDraw = { rect in
                KeelDrawing.fillRoundedRect(rect, radius: 14, color: baseTheme.panel)
                KeelDrawing.strokeRoundedRect(rect, radius: 14, color: baseTheme.line)
            }
            root.addSubview(pageCard)
            let pageStack = makeControlStack(theme: baseTheme, useGlass: true)
            pageCard.addSubview(pageStack)

            // Column 1: Real KeelLayerSurfaceView(.popover) with REAL NSGlassEffectView buttons on top
            let popHost = KeelFlippedView(frame: CGRect(x: 252, y: 30, width: 212, height: 280))
            popHost.wantsLayer = true
            let popSurface = KeelLayerSurfaceView(kind: .popover, theme: baseTheme)
            popHost.addSubview(popSurface)
            popSurface.place(in: popHost.bounds, card: popHost.bounds, radius: 14, theme: baseTheme)
            popHost.addSubview(makeControlStack(theme: baseTheme, useGlass: true))
            root.addSubview(popHost)

            // Column 2: Real KeelLayerSurfaceView(.alert) with REAL NSGlassEffectView buttons on top
            let alertHost = KeelFlippedView(frame: CGRect(x: 488, y: 30, width: 212, height: 280))
            alertHost.wantsLayer = true
            let alertSurface = KeelLayerSurfaceView(kind: .alert, theme: baseTheme)
            alertHost.addSubview(alertSurface)
            alertSurface.place(in: alertHost.bounds, card: alertHost.bounds, radius: 20, theme: baseTheme)
            alertHost.addSubview(makeControlStack(theme: baseTheme, useGlass: true))
            root.addSubview(alertHost)

            // Column 3: Real KeelLayerSurfaceView(.popover) with Reduce Transparency plain buttons (comparison)
            let plainHost = KeelFlippedView(frame: CGRect(x: 724, y: 30, width: 212, height: 280))
            plainHost.wantsLayer = true
            let plainSurface = KeelLayerSurfaceView(kind: .popover, theme: baseTheme)
            plainHost.addSubview(plainSurface)
            plainSurface.place(in: plainHost.bounds, card: plainHost.bounds, radius: 14, theme: baseTheme)
            plainHost.addSubview(makeControlStack(theme: KeelTheme(reduceTransparency: true).onGlass, useGlass: true))
            root.addSubview(plainHost)

            root.layoutSubtreeIfNeeded()
            GlassStage.pass(0.45)

            let shot = try #require(GlassCamera.photo(root, scale: 2))
            try shot.write(to: dir.appendingPathComponent("a142-popover-probe-\(mode).png"))
            #expect(!window.isOnScreen)
        }

        // Second probe: arrowed KeelPopoverView (NSGlassEffectContainerView) + KeelTabBar + KeelGlassLens,
        // and non-opaque window + inactive window.
        try GlassStage.withActiveStage {
            let size = NSSize(width: 760, height: 340)
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }

            let root = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            root.wantsLayer = true
            root.onDraw = { rect in
                baseTheme.background.setFill()
                rect.fill()
                for bar in 0..<24 {
                    let x = CGFloat(bar) * 32 + 12
                    (bar % 2 == 0 ? baseTheme.riseFill : baseTheme.fallFill).setFill()
                    CGRect(x: x, y: 60, width: 12, height: 220).fill()
                }
            }
            window.contentView = root

            // Left: Page reference with TabBar + Buttons
            let leftCard = KeelPaintView(frame: CGRect(x: 16, y: 36, width: 344, height: 270))
            leftCard.wantsLayer = true
            leftCard.onDraw = { rect in
                KeelDrawing.fillRoundedRect(rect, radius: 14, color: baseTheme.panel)
                KeelDrawing.strokeRoundedRect(rect, radius: 14, color: baseTheme.line)
            }
            let leftTabs = KeelTabBar(
                tabs: [KeelTabItem(id: "n", title: "Notifications", countText: "3"), KeelTabItem(id: "a", title: "Alerts", countText: "5")],
                selectedTabId: "n",
                theme: baseTheme
            )
            leftTabs.frame = CGRect(x: 14, y: 14, width: 240, height: 28)
            leftCard.addSubview(leftTabs)
            let leftBtn = KeelButton(title: "See All", role: .standard, size: .small, theme: baseTheme, glass: .regular)
            leftBtn.frame = CGRect(x: 264, y: 18, width: 64, height: 20)
            leftCard.addSubview(leftBtn)
            let leftSeg = KeelSegmentedControl(
                segments: [KeelSegmentItem(id: "1m", title: "1m"), KeelSegmentItem(id: "5m", title: "5m"), KeelSegmentItem(id: "1d", title: "1D")],
                selectedId: "5m",
                visualStyle: .content,
                size: .small,
                theme: baseTheme
            )
            leftSeg.frame = CGRect(x: 14, y: 60, width: 140, height: 20)
            leftCard.addSubview(leftSeg)
            let leftPri = KeelButton(title: "Done", role: .primary, size: .small, theme: baseTheme, glass: .tinted)
            leftPri.frame = CGRect(x: 14, y: 98, width: 72, height: 20)
            leftCard.addSubview(leftPri)
            root.addSubview(leftCard)

            // Right: Arrowed popover (NSGlassEffectContainerView in KeelLayerSurfaceView) with real glass TabBar + Lens + Buttons
            let rightHost = KeelFlippedView(frame: CGRect(x: 392, y: 27, width: 344, height: 279))
            rightHost.wantsLayer = true
            let arrowSurface = KeelLayerSurfaceView(kind: .popover, theme: baseTheme)
            rightHost.addSubview(arrowSurface)
            let cardRect = CGRect(x: 0, y: 9, width: 344, height: 270)
            arrowSurface.place(in: rightHost.bounds, card: cardRect, radius: 14, arrow: KeelLayerCard.Arrow(side: .top, center: 172), theme: baseTheme)
            let rightTabs = KeelTabBar(
                tabs: [KeelTabItem(id: "n", title: "Notifications", countText: "3"), KeelTabItem(id: "a", title: "Alerts", countText: "5")],
                selectedTabId: "n",
                theme: baseTheme
            )
            rightTabs.frame = CGRect(x: 14, y: 23, width: 240, height: 28)
            rightHost.addSubview(rightTabs)
            let rightBtn = KeelButton(title: "See All", role: .standard, size: .small, theme: baseTheme, glass: .regular)
            rightBtn.frame = CGRect(x: 264, y: 27, width: 64, height: 20)
            rightHost.addSubview(rightBtn)
            let rightSeg = KeelSegmentedControl(
                segments: [KeelSegmentItem(id: "1m", title: "1m"), KeelSegmentItem(id: "5m", title: "5m"), KeelSegmentItem(id: "1d", title: "1D")],
                selectedId: "5m",
                visualStyle: .content,
                size: .small,
                theme: baseTheme
            )
            rightSeg.frame = CGRect(x: 14, y: 69, width: 140, height: 20)
            rightHost.addSubview(rightSeg)
            let rightPri = KeelButton(title: "Done", role: .primary, size: .small, theme: baseTheme, glass: .tinted)
            rightPri.frame = CGRect(x: 14, y: 107, width: 72, height: 20)
            rightHost.addSubview(rightPri)
            root.addSubview(rightHost)

            root.layoutSubtreeIfNeeded()
            GlassStage.pass(0.45)

            let shot2 = try #require(GlassCamera.photo(root, scale: 2))
            try shot2.write(to: dir.appendingPathComponent("a142-arrowed-popover-probe-\(mode).png"))
            #expect(!window.isOnScreen)
        }
    }

    // MARK: - Point 7: Glass count, screen opening, price-tick frame, and memory across 5 fullest screens

    @Test("Benchmark: glass counts, screen open time, tick frame time, and memory on the five fullest screens")
    func benchmarkFiveFullestScreens() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let memStart = physicalMemoryMB()
            var reportLines: [String] = []

            @MainActor func measureScreen(
                name: String,
                windowView: @MainActor () -> NSView,
                open: @MainActor () async throws -> Void
            ) async throws {
                let openStart = ContinuousClock.now
                try await open()
                await user.settle()
                let view = windowView()
                view.wantsLayer = true
                view.layoutSubtreeIfNeeded()
                view.window?.displayIfNeeded()
                CATransaction.flush()
                _ = GlassCamera.photo(view, scale: 2)
                let openDur = ContinuousClock.now - openStart
                let counts = countGlass(in: view)

                // Warm 1 tick, then check zero glass body churn on price ticks and measure 5 frames.
                await user.marketMovesOnce()
                view.layoutSubtreeIfNeeded()
                view.window?.displayIfNeeded()
                CATransaction.flush()

                var visibleBodies: [(body: KeelGlassBody, owner: String)] = []
                @MainActor func collectBodies(_ v: NSView) {
                    guard !v.isHidden else { return }
                    if let b = v as? KeelGlassBody {
                        let parentName = b.superview.map { String(describing: type(of: $0)) } ?? "nil"
                        let grandName = b.superview?.superview.map { String(describing: type(of: $0)) } ?? "nil"
                        visibleBodies.append((b, "\(grandName).\(parentName)"))
                    }
                    for sub in v.subviews { collectBodies(sub) }
                }
                collectBodies(view)
                for entry in visibleBodies { entry.body.resetActivityCounters() }

                var appTickTimes: [Double] = []
                var gpuTickTimes: [Double] = []
                for _ in 0..<5 {
                    let t0 = ContinuousClock.now
                    await user.marketMovesOnce()
                    view.layoutSubtreeIfNeeded()
                    view.window?.displayIfNeeded()
                    CATransaction.flush()
                    let t1 = ContinuousClock.now
                    _ = GlassCamera.photo(view, scale: 2)
                    let t2 = ContinuousClock.now
                    appTickTimes.append(durationMS(t1 - t0))
                    gpuTickTimes.append(durationMS(t2 - t0))
                }
                let churned = visibleBodies.filter {
                    $0.body.layoutCount > 0 || $0.body.moveCount > 0 || $0.body.drawCount > 0
                }.map {
                    "\($0.owner)(L=\($0.body.layoutCount),M=\($0.body.moveCount),D=\($0.body.drawCount))"
                }
                let avgApp = appTickTimes.reduce(0, +) / Double(appTickTimes.count)
                let avgTick = gpuTickTimes.reduce(0, +) / Double(gpuTickTimes.count)
                let memNow = physicalMemoryMB()
                let padded = name.padding(toLength: 18, withPad: " ", startingAt: 0)
                let line = "A142-BENCH | \(padded) | bodies=\(counts.bodies) (live=\(counts.liveBodies)) effects=\(counts.effects) lenses=\(counts.lenses) (live=\(counts.liveLenses)) containers=\(counts.containers) | open=\(String(format: "%.1f", durationMS(openDur)))ms | appTick=\(String(format: "%.1f", avgApp))ms | tickFrame=\(String(format: "%.1f", avgTick))ms | mem=\(String(format: "%.1f", memNow))MB (+\(String(format: "%.1f", memNow - memStart))MB) | churn=\(churned.isEmpty ? "0" : churned.joined(separator: ", "))"
                reportLines.append(line)
                #expect(churned.isEmpty, "\(name): glass bodies laid out, moved, or drawn on a price tick: \(churned.joined(separator: ", "))")
            }

            let rootView: @MainActor () -> NSView = { user.controller.workspaceRootView }

            // 1. Portfolio with a chosen row
            try await measureScreen(name: "Portfolio+Row", windowView: rootView) {
                try await user.chooses("View", "Portfolio")
                try await user.click(.row("NVDA", in: PortfolioTableView.self))
            }

            // 2. Trade
            try await measureScreen(name: "Trade", windowView: rootView) {
                try await user.chooses("View", "Trade")
                await user.store.market.settled()
            }

            // 3. Order Window
            try await measureScreen(name: "OrderWindow", windowView: rootView) {
                await user.press("b")
                #expect(await user.nowSees(.kind(OrderFormView.self)))
            }
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // 4. Settings (General pane)
            let mainWindow = user.window
            try await measureScreen(name: "Settings-General", windowView: {
                user.window.contentView ?? user.controller.settingsWindowController.embeddedCardView
            }) {
                user.store.openSettings(pane: .general)
                let win = try #require(await user.opensWindow("settings"))
                await user.turns(to: win)
            }
            await user.press(.escape)
            await user.turns(to: mainWindow)

            // 5. Options with a strategy
            try await measureScreen(name: "Options+Strategy", windowView: rootView) {
                await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
                #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
                try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            }

            let dir = try ensurePicturesDir()
            let fileName = ProcessInfo.processInfo.environment["KEEL_A142_BENCH_NAME"] ?? "a142-bench-latest.txt"
            try (reportLines.joined(separator: "\n") + "\n").write(
                to: dir.appendingPathComponent(fileName),
                atomically: true,
                encoding: .utf8
            )
        }
    }

    // MARK: - Points 3, 4, 5, 6, 8: End-to-end app checks (Settings, Bell popover, Alert, narrow window, 3 text sizes)

    @Test("App end-to-end: Settings pop-ups & segments, Bell popover chips/buttons, Alert buttons, and narrow + text-size layouts")
    func appWideSharedGlassControlsAndLayouts() async throws {
        // 1. Standard 1440x900: Settings, Bell Popover, Confirmation Alert
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let mainWindow = user.window

            // Bell Popover (KeelLayerSurfaceView): tabs, filter chips, settings icon, see all, mark all read -> all live glass!
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let pop = user.controller.bellPopoverController.popoverView
            let popButtons = user.sight.views(of: KeelButton.self, in: pop).compactMap { $0 as? KeelButton }
            let popChips = user.sight.views(of: KeelChip.self, in: pop).compactMap { $0 as? KeelChip }
            let popTabs = try #require(user.sight.views(of: KeelTabBar.self, in: pop).first as? KeelTabBar)
            #expect(!popTabs.bar.isPlain && !popTabs.lens.isPlain)
            #expect(!popButtons.isEmpty && popButtons.allSatisfy { $0.glass != .none })
            #expect(!popChips.isEmpty && popChips.allSatisfy { $0.usesGlass })
            await user.press(.escape)

            // Confirmation Alert (KeelLayerSurfaceView): buttons keep live glass like on a page
            try await user.click("Orders 4")
            try await user.click("Cancel All\u{2026}")
            #expect(await user.nowSees("Keep Orders"))
            let alertView = try #require(user.sight.views(of: KeelConfirmationAlertView.self).first)
            let alertBtns = user.sight.views(of: KeelButton.self, in: alertView).compactMap { $0 as? KeelButton }
            #expect(alertBtns.count >= 2)
            for btn in alertBtns {
                let b = user.sight.views(of: KeelGlassBody.self, in: btn).compactMap { $0 as? KeelGlassBody }.first
                #expect(b?.isPlain == false, "alert button '\(btn.title)' should have live glass on KeelLayerSurfaceView")
            }
            try await user.click("Keep Orders")
            #expect(await user.nowMisses("Keep Orders"))

            // Settings (General + Privacy & Security panes): pop-ups, segments, buttons all live glass
            user.store.openSettings(pane: .general)
            let settingsWin = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWin)
            let settingsRoot = try #require(settingsWin.contentView)
            let popUps = user.sight.views(of: KeelPopUpButton.self, in: settingsRoot).compactMap { $0 as? KeelPopUpButton }
            let segs = user.sight.views(of: KeelSegmentedControl.self, in: settingsRoot).compactMap { $0 as? KeelSegmentedControl }
            #expect(!popUps.isEmpty)
            for popUp in popUps {
                let body = user.sight.views(of: KeelGlassBody.self, in: popUp).compactMap { $0 as? KeelGlassBody }.first
                #expect(body?.isPlain == false && body?.cornerRadius == nil, "Settings KeelPopUpButton must be a live glass capsule")
            }
            #expect(!segs.isEmpty)
            for seg in segs {
                #expect(!seg.glassBar.isPlain && !seg.selectedBody.isPlain)
            }
            user.store.openSettings(pane: .privacyAndSecurity)
            await user.settle()
            let settingsBtns = user.sight.views(of: KeelButton.self, in: settingsRoot).compactMap { $0 as? KeelButton }
            #expect(!settingsBtns.isEmpty)
            for btn in settingsBtns {
                let body = user.sight.views(of: KeelGlassBody.self, in: btn).compactMap { $0 as? KeelGlassBody }.first
                #expect(body?.isPlain == false, "Settings button '\(btn.title)' must have live glass")
            }
            let lockMinus = try #require(user.sight.views(of: LockScreenStocksView.self, in: settingsRoot).first as? LockScreenStocksView).minusButton
            #expect(lockMinus.isDestructive)
            user.store.openSettings(pane: .general)
            await user.settle()
            if let strip = user.sight.views(of: MarketStripReorderView.self, in: settingsRoot).first as? MarketStripReorderView {
                #expect(!strip.chipViews.isEmpty && strip.chipViews.allSatisfy(\.showsSelectionAsFocus))
            }
            await user.press(.escape)
            await user.turns(to: mainWindow)
        }

        // 2. Narrow window (960x600) with Large text size: shared glass controls stay unclipped & finite
        var narrowSettings = KeelSettings()
        narrowSettings.textSize = .large
        try await AppUser.opensKeel(width: 960, height: 600, settings: narrowSettings) { user in
            user.marketMoves = false
            for page in [CommandId.portfolio, .trade] {
                _ = await user.store.dispatchCommand(page)
                await user.settle()
                let root = user.controller.workspaceRootView
                let bodies = user.sight.views(of: KeelGlassBody.self, in: root).compactMap { $0 as? KeelGlassBody }
                #expect(!bodies.isEmpty)
                for body in bodies where !body.isHiddenOrHasHiddenAncestor {
                    let f = body.frame
                    #expect(!f.isNull && !f.isInfinite && f.origin.x.isFinite && f.origin.y.isFinite && f.width.isFinite && f.height.isFinite)
                }
            }
        }
    }

    // MARK: - Point 7: Measure whether NSGlassEffectContainerView helps 20 sibling glass buttons

    @Test("Probe: measure NSGlassEffectContainerView impact on 20 glass buttons (render time, memory, visual)")
    func measureGlassEffectContainerViewImpact() throws {
        let dir = try ensurePicturesDir()
        var lines: [String] = []
        let size = NSSize(width: 640, height: 320)

        @MainActor func runCase(wrapped: Bool, dark: Bool) throws -> (openMS: Double, frameMS: Double, memDeltaMB: Double, photo: GlassPixels) {
            let mem0 = physicalMemoryMB()
            let tOpen0 = ContinuousClock.now
            let window = GlassHiddenWindow(size: size, dark: dark)
            defer { window.finish() }
            let bg = KeelPaintView(frame: CGRect(origin: .zero, size: size))
            bg.wantsLayer = true
            bg.onDraw = { rect in
                KeelTheme.default.background.setFill()
                rect.fill()
            }
            window.contentView = bg

            let targetHost: NSView
            if wrapped {
                let container = NSGlassEffectContainerView(frame: bg.bounds)
                container.spacing = 0
                let inner = KeelFlippedView(frame: bg.bounds)
                inner.wantsLayer = true
                container.contentView = inner
                bg.addSubview(container)
                targetHost = inner
            } else {
                targetHost = bg
            }

            let roles: [KeelButtonRole] = [.standard, .plain, .primary, .buy, .sell, .destructive]
            for idx in 0..<20 {
                let role = roles[idx % roles.count]
                let btn = KeelButton(title: "Action \(idx + 1)", role: role, size: .small, theme: .default)
                let col = idx % 4
                let row = idx / 4
                btn.frame = CGRect(x: 24 + CGFloat(col) * 148, y: 24 + CGFloat(row) * 52, width: 120, height: 24)
                targetHost.addSubview(btn)
            }
            bg.layoutSubtreeIfNeeded()
            GlassStage.pass(0.2)
            let first = try #require(GlassCamera.photo(bg, scale: 2))
            let openMS = durationMS(ContinuousClock.now - tOpen0)

            var frames: [Double] = []
            for _ in 0..<8 {
                let t0 = ContinuousClock.now
                _ = GlassCamera.photo(bg, scale: 2)
                frames.append(durationMS(ContinuousClock.now - t0))
            }
            let avgFrame = frames.reduce(0, +) / Double(frames.count)
            let memDelta = physicalMemoryMB() - mem0
            return (openMS, avgFrame, memDelta, first)
        }

        try GlassStage.withActiveStage {
            for dark in [true, false] {
                let mode = dark ? "dark" : "light"
                let plain = try runCase(wrapped: false, dark: dark)
                let wrapped = try runCase(wrapped: true, dark: dark)
                try plain.photo.write(to: dir.appendingPathComponent("a142-container-plain-\(mode).png"))
                try wrapped.photo.write(to: dir.appendingPathComponent("a142-container-wrapped-\(mode).png"))
                lines.append("\(mode) plain   | open=\(String(format: "%.1f", plain.openMS))ms | frame=\(String(format: "%.1f", plain.frameMS))ms | memDelta=\(String(format: "%.1f", plain.memDeltaMB))MB")
                lines.append("\(mode) wrapped | open=\(String(format: "%.1f", wrapped.openMS))ms | frame=\(String(format: "%.1f", wrapped.frameMS))ms | memDelta=\(String(format: "%.1f", wrapped.memDeltaMB))MB")
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(
            to: dir.appendingPathComponent("a142-container-bench.txt"),
            atomically: true,
            encoding: .utf8
        )
    }
}
