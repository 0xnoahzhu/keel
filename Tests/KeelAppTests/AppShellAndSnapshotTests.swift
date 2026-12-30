import AppKit
import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

@Suite("KeelApp A01 — macOS 27 App Shell, Liquid Glass Chrome, Menus, Surfaces, and Headless Snapshots")
@MainActor
struct AppShellAndSnapshotTests {

    @Test("Portfolio default launch, bare DU0000000 PAPER toolbar status with no green dot or gear button, and inverse VIX Market Strip")
    func defaultLaunchChromeAndMarketStrip() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        #expect(winCtrl.window == nil)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)

        // Default launch page is Portfolio (`FEATURE-SPEC.md` §2, §8).
        #expect(store.navigation.page == .portfolio)
        #expect(!winCtrl.portfolioPageViewController.view.isHidden)
        #expect(winCtrl.tradePageViewController.view.isHidden)
        #expect(winCtrl.chartsPageViewController.view.isHidden)
        #expect(winCtrl.notificationsPageViewController.view.isHidden)

        // Toolbar rules (`FEATURE-SPEC.md` §1, §8, §9.5, `TOOLBAR-FIX.md`, Rule 11 `DU0000000`):
        let tbStatus = store.toolbarStatus
        #expect(tbStatus.account == "DU0000000")
        #expect(tbStatus.accountModeBadgeText == "DEMO")
        #expect(tbStatus.hasAlwaysOnConnectionIndicator == false)
        #expect(tbStatus.hasToolbarSettingsButton == false)
        #expect(!winCtrl.portfolioPageViewController.tools.isHidden)
        #expect(winCtrl.toolbarController.toolbarView.backToTodayGroup.isHidden)

        // Market Strip (`SPX`, `NDX`, `RUT`, `VIX` with inverse red VIX when rising).
        let stripVM = winCtrl.marketStripView.viewModel
        #expect(stripVM.isVisible)
        #expect(stripVM.items.map(\.baseSymbol) == ["SPX", "NDX", "RUT", "VIX"])
        let vix = try #require(stripVM.items.first(where: { $0.baseSymbol == "VIX" }))
        #expect(vix.isInverse)
        #expect(vix.isRising)
        #expect(vix.colorRole == .red)

        // Conditional toolbar controls hide completely on Charts & Notifications (`LIQUID-GLASS-RULES.md` §3).
        _ = await store.dispatchCommand(.charts)
        #expect(winCtrl.portfolioPageViewController.tools.isHiddenOrHasHiddenAncestor)
        #expect(!winCtrl.chartsPageViewController.view.isHidden)

        // Entering Day Replay reveals the tinted `Back to Today` toolbar capsule.
        _ = store.enterReplay(dayOffset: -1)
        #expect(!winCtrl.toolbarController.toolbarView.backToTodayGroup.isHidden)
        _ = await store.dispatchCommand(.today)
        #expect(winCtrl.toolbarController.toolbarView.backToTodayGroup.isHidden)

        await store.shutdown()
    }

    @Test("All 18 surfaces wire cleanly to page switches, shortcuts, Docked Peek reflow, sheets, popovers, auxiliary windows, and Lock redaction")
    func allEighteenSurfacesAndOverlayWiring() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // 1. Trade page regions: Chart List, Hide Details (`⇧⌘Y`), Sidebar toggle (`⌃⌘S` -> in-page ListPaneView), Gallery (`⌥⌘2`), Option Chain.
        _ = await store.dispatchCommand(.trade)
        #expect(!winCtrl.tradePageViewController.view.isHidden)
        #expect(winCtrl.tradePageViewController.listPaneView.isHidden)
        #expect(!winCtrl.tradePageViewController.replayTimelineBarView.isHidden)
        #expect(!winCtrl.tradePageViewController.detailViewController.view.isHidden)

        _ = await store.dispatchCommand(.details) // Hide Details (`⇧⌘Y`)
        #expect(winCtrl.tradePageViewController.detailViewController.view.isHidden)
        _ = await store.dispatchCommand(.details)
        #expect(!winCtrl.tradePageViewController.detailViewController.view.isHidden)

        _ = await store.dispatchCommand(.sidebar) // Hide Sidebar (`⌃⌘S`) moves watchlist into Trade's own 300 pt pane
        #expect(winCtrl.sidebarViewController.view.isHidden)
        #expect(!winCtrl.tradePageViewController.listPaneView.isHidden)
        _ = await store.dispatchCommand(.sidebar)
        #expect(!winCtrl.sidebarViewController.view.isHidden)

        _ = await store.dispatchCommand(.asGallery)
        #expect(!winCtrl.tradePageViewController.galleryView.isHidden)

        _ = await store.dispatchCommand(.chain)
        #expect(!winCtrl.tradePageViewController.optionChainViewController.view.isHidden)

        // 2. Notifications page (`⇧⌘N`)
        _ = await store.dispatchCommand(.notifications)
        #expect(!winCtrl.notificationsPageViewController.view.isHidden)

        // 3. Docked Peek (`Space` / `⌘Y`) lies over the page and the page keeps its width (A225, `ROW-BUTTONS.md` part 2).
        _ = await store.dispatchCommand(.portfolio)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let pageFrameBefore = winCtrl.portfolioPageViewController.view.frame
        _ = await store.dispatchCommand(.quickLook)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(!winCtrl.peekContainerController.view.isHidden)
        let peekFrame = winCtrl.peekContainerController.view.frame
        #expect(peekFrame.width == 560)
        #expect(winCtrl.portfolioPageViewController.view.frame == pageFrameBefore)
        let root = winCtrl.workspaceRootView
        let pageInRoot = root.convert(winCtrl.portfolioPageViewController.view.bounds, from: winCtrl.portfolioPageViewController.view)
        let peekInRoot = root.convert(winCtrl.peekContainerController.view.bounds, from: winCtrl.peekContainerController.view)
        #expect(peekInRoot.minX < pageInRoot.maxX && peekInRoot.maxX <= pageInRoot.maxX + 0.5)
        _ = await store.dispatchCommand(.quickLook)
        #expect(winCtrl.peekContainerController.view.isHidden)

        // 4. Sheets (`1060 × 706` OrderWindowSheetController, `1180 × 744` AlertWindowSheetController)
        _ = await store.dispatchCommand(.buy)
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)
        _ = await store.handleEscape()
        #expect(winCtrl.orderWindowSheetController.view.isHidden)

        _ = await store.dispatchCommand(.alert)
        #expect(!winCtrl.alertWindowSheetController.view.isHidden)
        _ = await store.handleEscape()
        #expect(winCtrl.alertWindowSheetController.view.isHidden)

        // 5. Popovers (`CommandPalettePopover` `⌘K`, `BellPopoverController`)
        _ = await store.dispatchCommand(.search)
        #expect(!winCtrl.commandPalettePopover.isHidden)
        _ = await store.handleEscape()
        #expect(winCtrl.commandPalettePopover.isHidden)

        store.togglePopover("notifications.bell")
        #expect(!winCtrl.bellPopoverController.view.isHidden)
        _ = await store.handleEscape()
        #expect(winCtrl.bellPopoverController.view.isHidden)

        // 6. Auxiliary Windows (`Settings` `⌘,`, `Keyboard Shortcuts` `?`, `About Keel`) dim main window (`GLASS-KIT.md` R7)
        _ = await store.dispatchCommand(.settings)
        #expect(!winCtrl.settingsWindowController.embeddedCardView.isHidden)
        #expect(winCtrl.theme.isWindowInactive)
        _ = await store.handleEscape()
        #expect(!winCtrl.theme.isWindowInactive)

        _ = await store.dispatchCommand(.shortcuts)
        #expect(!winCtrl.shortcutsWindowController.embeddedCardView.isHidden)
        _ = await store.handleEscape()

        _ = await store.dispatchCommand(.about)
        #expect(!winCtrl.settingsWindowController.embeddedCardView.isHidden)
        #expect(winCtrl.settingsWindowController.viewModel.pane == .about)
        _ = await store.handleEscape()

        // 7. Lock Screen Cover (`⌘L`) hides underlying accessibility tree & dims menus 2..8 (`LOCK-SPEC.md`)
        let menuCtrl = MenuController(store: store, attachToApplicationMenuBar: false)
        #expect(menuCtrl.mainMenu.items.count == 8)
        _ = await store.dispatchCommand(.lock)
        #expect(store.isLocked)
        #expect(!winCtrl.lockScreenCoverView.isHidden)
        #expect(menuCtrl.mainMenu.items[0].isEnabled)
        #expect(!menuCtrl.mainMenu.items[1].isEnabled)

        _ = await store.enterLockPINText("123456")
        #expect(!store.isLocked)
        #expect(winCtrl.lockScreenCoverView.isHidden)
        #expect(menuCtrl.mainMenu.items[1].isEnabled)

        await store.shutdown()
    }

    @Test("Sidebar resize bounds (212...340 pt), narrow < 248 pt Chg omission rule, 3-click column sorting, and ⇧⌘L theme toggle")
    func sidebarResizeWatchlistSortingAndThemeToggle() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let listPane = winCtrl.sidebarViewController.listPaneView
        #expect(winCtrl.sidebarWidth == KeelMetrics.sidebarDefaultWidth)
        #expect(listPane.visibleColumns == [.symbol, .last, .change, .changePercent])

        // Clamp below sidebarMinWidth -> sidebarMinWidth; narrower than narrowOmitThreshold omits `Chg` (`ANSWERS.md`).
        winCtrl.setSidebarWidth(160)
        #expect(winCtrl.sidebarWidth == KeelMetrics.sidebarMinWidth)
        #expect(listPane.visibleColumns == [.symbol, .last, .changePercent])

        // While sorted by `Chg`, narrow omits `Chg %` instead so the sorting column always stays visible (`ANSWERS.md`).
        listPane.cycleSort(on: .change)
        #expect(listPane.sortStateByListId[listPane.activeList.id]?.order == .descending)
        #expect(listPane.visibleColumns == [.symbol, .last, .change])

        // Second click flips to ascending; third click returns to My Order.
        listPane.cycleSort(on: .change)
        #expect(listPane.sortStateByListId[listPane.activeList.id]?.order == .ascending)
        listPane.cycleSort(on: .change)
        #expect(listPane.sortStateByListId[listPane.activeList.id] == nil)

        // Clamp above sidebarMaxWidth -> sidebarMaxWidth.
        winCtrl.setSidebarWidth(480)
        #expect(winCtrl.sidebarWidth == KeelMetrics.sidebarMaxWidth)
        #expect(listPane.visibleColumns == [.symbol, .last, .change, .changePercent])

        // `⇧⌘L` (`switchTheme`) flips resolved Light/Dark appearance cleanly.
        let initialLight = store.isResolvedLightAppearance
        _ = await store.dispatchCommand(.switchTheme)
        #expect(store.isResolvedLightAppearance == !initialLight)

        await store.shutdown()
    }

    /// The pictures are drawn by their names in the table, in several processes at the same time: a screen that stands on one side
    /// only would be drawn by nobody.
    @Test("docs/dev/snapshots.tsv and the app name the same screens")
    func tableAndAppNameTheSameScreens() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let table = try String(contentsOf: root.appendingPathComponent("docs/dev/snapshots.tsv"), encoding: .utf8)
        let listed = table.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") }.compactMap { line -> String? in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count > 1 else { return nil }
            let name = columns[1].trimmingCharacters(in: .whitespaces)
            return name.isEmpty || name == "-" ? nil : name
        }
        let registered = SnapshotHarness.allCases.map(\.name)
        #expect(Set(registered).symmetricDifference(listed).sorted() == [])
        #expect(registered.count == Set(registered).count)
    }

    @Test("Headless SnapshotHarness renders 1440×900 (2880×1800 @2x) Light and Dark PNGs with lum(light) - lum(dark) >= 20")
    func headlessSnapshotHarnessRendersLightAndDark() async throws {
        let outDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a01-snap-test")
        defer { try? FileManager.default.removeItem(at: outDir) }

        let records = try await SnapshotHarness.runAll(
            outputDirectory: outDir,
            filterNames: ["shell-portfolio", "shell-offline-banner"]
        )
        #expect(records.count == 2)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)

        for record in records {
            #expect(FileManager.default.fileExists(atPath: record.lightURL.path))
            #expect(FileManager.default.fileExists(atPath: record.darkURL.path))
            #expect(record.lightMetrics.pixelWidth == 2880)
            #expect(record.lightMetrics.pixelHeight == 1800)
            #expect(record.darkMetrics.pixelWidth == 2880)
            #expect(record.darkMetrics.pixelHeight == 1800)
            #expect(!record.lightMetrics.isBlank)
            #expect(!record.darkMetrics.isBlank)
            #expect(record.brightnessDelta >= 20.0)
        }

        // CLI parser verification
        let parsed = try KeelCommandLineMode.parse(arguments: ["KeelApp", "--snapshot", outDir.path, "--only", "shell-portfolio"])
        #expect(parsed == .snapshot(outputDirectory: URL(fileURLWithPath: outDir.path, isDirectory: true), filterNames: ["shell-portfolio"]))
    }

    @Test("A word that the program does not know, and a program without its app, never open Keel on the files of the person")
    func neverOpensByAccident() throws {
        for word in ["--help", "--version", "--snapshots"] {
            #expect(throws: (any Error).self, "\(word)") { try KeelCommandLineMode.parse(arguments: ["KeelApp", word]) }
        }
        // What macOS, Xcode and the hidden hand add.
        for words in [[], ["-NSDocumentRevisionsDebugMode", "YES"], ["-AppleLanguages", "(zh-Hans)"], ["--trouble"], ["--hang"]] {
            #expect(try KeelCommandLineMode.parse(arguments: ["KeelApp"] + words) == .interactive, "\(words)")
        }
        #expect(KeelCommandLineMode.refusal(toOpenAs: nil) != nil)
        #expect(KeelCommandLineMode.refusal(toOpenAs: "app.nevorix.keel") == nil)
    }

    @Test("CommandPalettePopover avoids mid-layout subview rebuilds and MainWindowController.shutdown cleanly releases OptionChain, Palette, Review, and Store")
    func commandPaletteLayoutStabilityAndCrossMilestoneSnapshotTeardown() async throws {
        OffscreenRenderer.prepareHeadlessApplication()

        weak var weakStore: KeelStore?
        weak var weakWinCtrl: MainWindowController?
        weak var weakOptionChain: OptionChainViewController?
        weak var weakPalette: CommandPalettePopover?

        let tempRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-teardown-test")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        do {
            let clock = TestClock()
            let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, rootDirectory: tempRoot)
            try await store.start()
            let winCtrl = MainWindowController(store: store, createLiveWindow: false)
            winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

            weakStore = store
            weakWinCtrl = winCtrl
            weakOptionChain = winCtrl.tradePageViewController.optionChainViewController
            weakPalette = winCtrl.commandPalettePopover

            // Trigger Option Chain background load + Order Ticket + armed Review, as before the search is opened.
            _ = await store.dispatchCommand(.trade)
            _ = await store.dispatchCommand(.chain)
            let optionContract = try CanonicalMarket.optionContract(
                underlying: "NVDA",
                expiry: "20261211",
                strike: 172.50,
                right: .put
            )
            _ = await store.openOrderTicket(for: optionContract, side: .buy)
            winCtrl.syncFromStore()
            _ = winCtrl.orderWindowSheetController.triggerReviewButton()

            // Open Command Palette and verify layoutSubtreeIfNeeded() does not tear down & recreate documentView subviews mid-layout.
            await store.closeOrderWindow()
            _ = await store.dispatchCommand(.search)
            winCtrl.syncFromStore()
            // A window lays the panel out on the field before anybody types.
            winCtrl.workspaceRootView.needsLayout = true
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            winCtrl.commandPalettePopover.setQuery("n")
            let scrollViews = winCtrl.commandPalettePopover.panel.subviews.compactMap { $0 as? NSScrollView }
            let docView = try #require(scrollViews.first?.documentView)
            let idsBeforeLayout = docView.subviews.map(ObjectIdentifier.init)
            #expect(docView.subviews.contains { $0 is SearchRowView })

            winCtrl.workspaceRootView.needsLayout = true
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            let idsAfterLayout = docView.subviews.map(ObjectIdentifier.init)
            #expect(idsBeforeLayout == idsAfterLayout)

            await winCtrl.shutdown()
            await store.shutdown()
            await Task.yield()
        }

        for _ in 0..<4 {
            await Task.yield()
        }

        #expect(weakOptionChain == nil)
        #expect(weakPalette == nil)
        #expect(weakWinCtrl == nil)
        #expect(weakStore == nil)
    }
}
