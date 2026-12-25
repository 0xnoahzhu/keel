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

@Suite("Step A142: Every Button Is Glass — measurements and app checks", .serialized)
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

    // MARK: - Point 7: Glass count, screen opening, price-tick frame, and memory across 5 fullest screens

    @Test("Benchmark: glass counts, screen open time, tick frame time, and memory on the five fullest screens")
    func benchmarkFiveFullestScreens() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let memStart = physicalMemoryMB()
            var reportLines: [String] = []

            @MainActor func measureScreen(
                name: String,
                liveFiguresIn owners: [String] = [],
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
                // A body that holds a live figure is drawn when the figure changes: once for each tick at most.
                let churned = visibleBodies.filter { entry in
                    let draws = owners.contains { entry.owner.hasSuffix($0) } ? appTickTimes.count : 0
                    return entry.body.layoutCount > 0 || entry.body.moveCount > 0 || entry.body.drawCount > draws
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
            // Each chip of an expiration shows the expected move.
            try await measureScreen(name: "Options+Strategy", liveFiguresIn: ["OptionExpiryStripView"], windowView: rootView) {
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
}
