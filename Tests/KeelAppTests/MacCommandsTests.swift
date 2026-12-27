import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

/// A21: the menu bar does what it says, every surface that can be opened has a real view, and Settings, Keyboard Shortcuts
/// and About are windows of macOS in the opened app. No window is put on the screen here (`AuxiliaryWindowHost` presents
/// nothing in a process without a Dock icon), and the one test that makes windows lets go of them before it suspends.
@Suite("KeelApp A21 — Menu Bar, Surfaces, and Windows of macOS")
@MainActor
struct MacCommandsTests {

    @MainActor
    private final class Fixture {
        let store: KeelStore
        let window: MainWindowController
        let clock = TestClock()
        private let tempDir: URL

        init(pin: String? = "123456", size: CGSize = KeelMetrics.windowDefaultSize, isLikeGateway: Bool = false) async throws {
            OffscreenRenderer.prepareHeadlessApplication()
            (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
                clock: clock,
                broker: SimulatedBroker(clock: clock),
                initialPIN: pin,
                refreshInterval: .milliseconds(200),
                gatewayRun: isLikeGateway ? .likeGateway : GatewayRun(),
                isLikeGateway: isLikeGateway
            )
            try await store.start()
            window = MainWindowController(store: store, createLiveWindow: false)
            window.workspaceRootView.frame = CGRect(origin: .zero, size: size)
            await settle()
        }

        var detail: TradeDetailViewController { window.tradePageViewController.detailViewController }

        var root: NSView { window.workspaceRootView }

        func settle() async {
            for _ in 0..<3 {
                await store.flushBrokerEvents()
                clock.advance(by: .milliseconds(200))
                await store.flushBrokerEvents()
                root.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(5))
            }
        }

        /// Backs out of everything that lies open, then stands on `page`.
        func reset(to page: CommandId = .portfolio) async {
            if store.isLocked { _ = await store.enterLockPINText("123456") }
            for _ in 0..<12 where await store.handleEscape() != .none { continue }
            if store.replayEngine.isReplaying { _ = store.returnToLive() }
            _ = await store.dispatchCommand(page)
            await settle()
        }

        /// What lies over the page now: the views of the root that were not there before.
        func surfaces(beyond before: Set<ObjectIdentifier>) -> [NSView] {
            root.subviews.filter { !$0.isHidden && $0.frame.width > 0 && !before.contains(ObjectIdentifier($0)) }
        }

        var shownNow: Set<ObjectIdentifier> { Set(surfaces(beyond: []).map(ObjectIdentifier.init)) }

        func close() async {
            await window.shutdown()
            await store.shutdown()
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private static func items(of menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { [$0] + ($0.submenu.map(items(of:)) ?? []) }
    }

    // MARK: Menu Bar

    @Test("The items of macOS carry AppKit's selectors without a target; Help keeps only what has an effect")
    func standardItems() async throws {
        let f = try await Fixture()
        let controller = MenuController(store: f.store, attachToApplicationMenuBar: false)
        let all = Self.items(of: controller.mainMenu)
        let expected: [(CommandId, String)] = [
            (.hide, "hide:"), (.hideOthers, "hideOtherApplications:"), (.showAll, "unhideAllApplications:"),
            (.quit, "terminate:"), (.closeWindow, "performClose:"), (.minimize, "performMiniaturize:"),
            (.zoom, "performZoom:"), (.fullScreen, "toggleFullScreen:"),
            (.cut, "cut:"), (.copy, "copy:"), (.paste, "paste:"), (.selectAll, "selectAll:")
        ]
        for (id, selector) in expected {
            let title = try #require(CommandRouter.find(id, in: f.store.menus())?.title)
            let found = all.filter { $0.title == title && $0.action == NSSelectorFromString(selector) }
            #expect(found.count == 1, "\(id) has \(selector)")
            #expect(found.first?.target == nil, "\(id) goes to whoever answers")
        }
        for (id, selector) in [(CommandId.undo, "undo:"), (.redo, "redo:")] {
            let item = try #require(all.first { $0.action == NSSelectorFromString(selector) }, "\(id)")
            #expect(item.target === controller.undoTarget)
        }
        let help = try #require(f.store.menus().first { $0.id == .help })
        let ids = help.entries.compactMap { entry -> CommandId? in if case .item(let item) = entry { item.id } else { nil } }
        #expect(ids == [.shortcuts, .noteProblem] && help.entries.count == 2)
        await f.close()
    }

    @Test("Customize Toolbar is dimmed, and Copy is until a row is selected; Export and Import for another Mac are not (A50)")
    func dimmedItems() async throws {
        let f = try await Fixture()
        func isEnabled(_ id: CommandId) -> Bool? { CommandRouter.find(id, in: f.store.menus())?.isEnabled }
        #expect(isEnabled(.export) == true && isEnabled(.importFromMac) == true)
        #expect(isEnabled(.customize) == false)

        f.store.setSelection(nil)
        #expect(f.store.copyableSelectionText() == nil)
        #expect(isEnabled(.copy) == false)
        let first = try #require(f.store.livePositions.first)
        f.store.setSelection(.position(id: first.id))
        #expect(f.store.copyableSelectionText()?.isEmpty == false)
        #expect(isEnabled(.copy) == true)
        await f.close()
    }

    /// The commands whose effect is AppKit's; `standardItems` checks them.
    private static let systemIds: Set<CommandId> = [
        .hide, .hideOthers, .showAll, .quit, .closeWindow, .minimize, .zoom, .fullScreen, .cut, .paste, .selectAll
    ]

    @Test("No enabled item of the menu bar is without effect, on Portfolio, Trade, and Charts")
    func everyEnabledItemActs() async throws {
        // The store alone decides what is enabled and what it does; the window would only draw it.
        let (store, folder) = try await KeelStore.makeInMemoryTestStore()
        try await store.start()
        func reset(to page: CommandId) async {
            if store.isLocked { _ = await store.enterLockPINText("123456") }
            for _ in 0..<12 where await store.handleEscape() != .none { continue }
            if store.replayEngine.isReplaying { _ = store.returnToLive() }
            _ = await store.dispatchCommand(page)
        }
        for page in [CommandId.portfolio, .trade, .charts] {
            let ids = store.menus().flatMap { Self.commands(of: $0.entries) }
            #expect(ids.count > 40)
            for id in ids where !Self.systemIds.contains(id) {
                await reset(to: page)
                guard let item = CommandRouter.find(id, in: store.menus()), item.submenu == nil else { continue }
                let version = store.stateVersion
                let ran = await store.dispatchCommand(id)
                #expect(ran == item.isEnabled, "\(id) on \(page): enabled \(item.isEnabled), acts \(ran)")
                if ran, id != .copy { #expect(store.stateVersion > version, "\(id) on \(page) changes nothing") }
            }
        }
        await store.shutdown()
        try? FileManager.default.removeItem(at: folder)
    }

    private static func commands(of entries: [MenuEntry]) -> [CommandId] {
        entries.flatMap { entry -> [CommandId] in
            guard case .item(let item) = entry else { return [] }
            return item.submenu.map { commands(of: $0) } ?? [item.id]
        }
    }

    @Test("Edit goes to the text that is being edited; outside a text field Copy and Undo are Keel's own")
    func editCommands() async throws {
        let f = try await Fixture()
        let controller = MenuController(store: f.store, attachToApplicationMenuBar: false)
        let copy = NSMenuItem(title: "", action: CommandId.copy.standardAction, keyEquivalent: "")
        let undo = NSMenuItem(title: "", action: CommandId.undo.standardAction, keyEquivalent: "")

        // Outside a text field the window controller answers.
        f.store.setSelection(nil)
        #expect(!f.window.validateMenuItem(copy))
        f.store.setSelection(.position(id: try #require(f.store.livePositions.first).id))
        #expect(f.window.validateMenuItem(copy))
        controller.undoTarget.firstResponder = { nil }
        #expect(controller.undoTarget.validateMenuItem(undo) == f.store.undoSnapshot.canUndo)

        // In a text field the text answers first, with its own list of changes.
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 60))
        let changes = TextChanges(UndoManager())
        text.delegate = changes
        text.allowsUndo = true
        for selector in ["cut:", "copy:", "paste:", "selectAll:"] {
            let answers = sequence(first: text as NSResponder?) { $0?.nextResponder }
                .prefix { $0 != nil }.compactMap(\.self).first { $0.responds(to: NSSelectorFromString(selector)) }
            #expect(answers === text, "\(selector) goes to the text")
        }
        controller.undoTarget.firstResponder = { text }
        #expect(!controller.undoTarget.validateMenuItem(undo))
        // Typing would make macOS open its window for text input.
        var isUndone = false
        changes.manager.registerUndo(withTarget: text) { _ in isUndone = true }
        #expect(controller.undoTarget.validateMenuItem(undo))
        controller.undoTarget.undo(nil)
        #expect(isUndone)
        await f.close()
    }

    /// The list of changes that a window keeps for its text.
    private final class TextChanges: NSObject, NSTextViewDelegate {
        let manager: UndoManager
        init(_ manager: UndoManager) { self.manager = manager }
        func undoManager(for view: NSTextView) -> UndoManager? { manager }
    }

    // MARK: Surfaces

    /// How each popover and menu that the code can open is opened: the page it belongs to, and what it is about.
    private struct Opening {
        let id: String
        var page: CommandId = .trade
        var argument: @MainActor (Fixture) -> String? = { _ in nil }
        var prepare: @MainActor (Fixture) async -> Void = { _ in }
        /// For the few that need more than their id.
        var open: (@MainActor (KeelStore, OverlayAnchorRect) async -> Void)?
    }

    private static let openings: [Opening] = [
        Opening(id: "palette"),
        Opening(id: "notifications.bell"),
        Opening(id: "watchlist.pick"),
        Opening(id: "watchlist.add", open: { store, anchor in
            _ = await store.openWatchlistAddSymbolField()
            store.updateWatchlistAddQuery("ma", anchor: anchor)
        }),
        Opening(id: "chart.iv"),
        Opening(id: "timeline.calendar"),
        Opening(id: "timeline.event", argument: { f in
            f.store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40).eventPins.first?.event.id
        }),
        Opening(id: "tradeGallery.tile", argument: { _ in "NVDA" }, prepare: { f in
            f.store.setDisplayMode(.gallery, for: .trade)
            await f.settle()
        }),
        Opening(id: "detail.newsProvider", prepare: { $0.store.selectTradeDetailTab(.news); await $0.settle() }),
        Opening(id: "detail.news", argument: { $0.detail.viewModel.news.headlines.first?.id }, prepare: {
            $0.store.selectTradeDetailTab(.news)
            await $0.settle()
        }),
        Opening(id: "detail.activity", argument: { f in
            f.detail.viewModel.activity.dayGroups.first?.rows.first?.id
        }, prepare: { $0.store.selectTradeDetailTab(.activity); await $0.settle() }),
        Opening(id: "options.cols", page: .chain),
        Opening(id: "grid.sync", page: .charts),
        Opening(id: "grid.arrange", page: .charts),
        Opening(id: "grid.more", page: .charts, prepare: { f in
            // More sets than the bar has room for.
            for number in 0..<14 { _ = try? await f.store.watchlistStore.createList(name: "Another set \(number)") }
            await f.store.refreshT16UndoAndWatchlists()
            await f.settle()
        }),
        Opening(id: "grid.set", page: .charts, argument: { $0.store.chartsGridState.activeSetId }),
        Opening(id: "grid.tile", page: .charts, argument: { _ in "NVDA" }),
        Opening(id: "grid.tileInterval", page: .charts, argument: { _ in "NVDA" }),
        Opening(id: "grid.chart", page: .charts, argument: { _ in "NVDA" }),
        Opening(id: "grid.range", page: .charts),
        Opening(id: "grid.add", page: .charts),
        // Only a login with several accounts has a menu.
        Opening(id: "account", page: .portfolio, prepare: { f in
            await f.store.gatewaySignsIn(to: [CanonicalMarket.accountId, "DU0000042"])
            f.store.dismissConnectionBanner()
            await f.settle()
        }),
        Opening(id: "account.margin", page: .portfolio),
        Opening(id: "history.statements", page: .history, prepare: { f in
            await f.store.market.settled()
            await f.settle()
        }),
        Opening(id: "history.period", page: .history),
        // Only when more than one account has trades.
        Opening(id: "history.account", page: .history, prepare: { f in
            _ = await f.store.tradeHistory.importStatement(StatementWriter(
                account: "U0000042", rows: [.init(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "180.5")]
            ).data)
            f.store.tradeHistory.closeNote()
            await f.settle()
        }),
        Opening(id: "portfolio.columns", page: .portfolio),
        Opening(id: "portfolio.modify", page: .portfolio, open: { store, anchor in
            for order in store.liveOpenOrders where store.openModifyOrderPopover(orderId: order.id, anchor: anchor) { return }
        }),
        // Only a narrow window has a menu of ranges, a wide one shows them all. The last one, because the window stays narrow.
        Opening(id: "chart.range", prepare: { f in
            f.root.frame = CGRect(x: 0, y: 0, width: 960, height: 700)
            await f.settle()
        })
    ]

    @Test("Every popover and menu that the code names is in the list of this test")
    func listIsComplete() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var popovers: Set<String> = []
        var sheets: Set<String> = []
        var windows: Set<String> = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for match in text.matches(of: /static let \w*(?:[pP]opover|[mM]enu)\w*Id = "([^"]+)"/) { popovers.insert(String(match.1)) }
            for match in text.matches(of: /togglePopover\("([^"]+)"/) { popovers.insert(String(match.1)) }
            for match in text.matches(of: /openSheet\("([^"]+)"/) { sheets.insert(String(match.1)) }
            for match in text.matches(of: /static let \w*[sS]heetId = "([^"]+)"/) { sheets.insert(String(match.1)) }
            for match in text.matches(of: /openAuxiliaryWindow\("([^"]+)"/) { windows.insert(String(match.1)) }
        }
        #expect(popovers.subtracting(["popover"]) == Set(Self.openings.map(\.id)))
        #expect(sheets == ["orderWindow", "review", "alertwin", "watchlist.lists", "history.import", "mac.export", "mac.import", "problem", "cards"])
        #expect(windows == ["settings", "settings.shortcuts", "settings.about"])
    }

    @Test("Each popover and menu opens exactly one view, and closing it takes the view away")
    func popoversHaveViews() async throws {
        let f = try await Fixture(isLikeGateway: true)
        for opening in Self.openings {
            await f.reset(to: opening.page)
            f.store.setDisplayMode(.list, for: .trade)
            await opening.prepare(f)
            await f.settle()
            let before = f.shownNow
            let anchor = OverlayAnchorRect(x: 600, y: 200, width: 40, height: 20)
            if let open = opening.open {
                await open(f.store, anchor)
            } else {
                f.store.togglePopover(opening.id, anchor: anchor, argument: opening.argument(f))
            }
            await f.settle()
            #expect(f.store.overlays.popover?.id == opening.id)
            let shown = f.surfaces(beyond: before)
            #expect(shown.count == 1, "\(opening.id): \(shown.map { String(describing: type(of: $0)) })")

            _ = await f.store.handleEscape()
            await f.settle()
            #expect(f.store.overlays.popover == nil, "\(opening.id) is closed")
            #expect(f.surfaces(beyond: before).isEmpty, "\(opening.id) is gone")
        }
        await f.close()
    }

    @Test("Each sheet opens exactly one view, and a popover of a page goes with its page")
    func sheetsHaveViews() async throws {
        let f = try await Fixture()
        await f.reset(to: .trade)
        func check(_ name: String, _ open: () async -> Void) async {
            let before = f.shownNow
            await open()
            await f.settle()
            let shown = f.surfaces(beyond: before)
            #expect(shown.count == 1, "\(name): \(shown.map { String(describing: type(of: $0)) })")
            await f.reset(to: .trade)
            #expect(f.surfaces(beyond: before).isEmpty, "\(name) is gone")
        }
        await check("orderWindow") { _ = await f.store.dispatchCommand(.buy) }
        await check("review") {
            _ = await f.store.dispatchCommand(.buy)
            _ = f.store.openOrderReview()
        }
        await check("alertwin") { _ = await f.store.dispatchCommand(.alert) }
        await check("watchlist.lists") { _ = await f.store.dispatchCommand(.manageLists) }
        await check("history.import") { f.store.openSheet(ImportStatementSheet.sheetId) }

        f.store.togglePopover("chart.iv", anchor: OverlayAnchorRect(x: 600, y: 200, width: 40, height: 20))
        await f.settle()
        _ = await f.store.dispatchCommand(.portfolio)
        await f.settle()
        #expect(f.store.overlays.popover == nil)
        await f.close()
    }

    // MARK: Windows

    @Test("In the opened app Settings, Keyboard Shortcuts, and About are windows of their own: named, closable, side by side")
    func auxiliaryWindows() async throws {
        let f = try await Fixture()
        let menu = MenuController(store: f.store, attachToApplicationMenuBar: false)
        menu.otherWindows = { [window = f.window] in window.otherOpenWindows }
        // Other tests check that the process has no window: this part runs in one piece and lets go of its windows.
        try autoreleasepool { try checkAuxiliaryWindows(f, menu) }
        #expect(AppUserStage.screenIsEmpty)
        await f.close()
    }

    private func checkAuxiliaryWindows(_ f: Fixture, _ menu: MenuController) throws {
        f.window.useAuxiliaryWindows(beside: nil)
        let host = try #require(f.window.auxiliaryWindows)
        let before = f.shownNow
        f.store.openSettings()
        #expect(f.surfaces(beyond: before).isEmpty, "Nothing lies over the main window")
        f.store.openAuxiliaryWindow("settings.shortcuts")
        #expect(host.openWindows.count == 2)
        #expect(f.store.overlays.auxiliaryWindow?.id == "settings.shortcuts")
        do {
            let settings = try #require(host.windows["settings"])
            #expect(settings.styleMask.isSuperset(of: [.titled, .closable]))
            #expect(settings.isMovable)
            #expect(settings.title == "Settings")
            #expect(settings.contentView === f.window.settingsWindowController.embeddedCardView)
            #expect(settings.contentView?.frame.size == SettingsWindowController.preferredWindowSize)
            #expect(settings.contentView?.isHidden == false)
            #expect(!settings.isVisible)

            menu.rebuildMainMenu()
            let windowMenu = try #require(menu.mainMenu.items[5].submenu)
            let item = try #require(windowMenu.items.first { $0.title == "Settings" })
            #expect(item.target === settings)
            #expect(item.action == #selector(NSWindow.makeKeyAndOrderFront(_:)))

            // The main window is clicked: both stay open behind it, and its keys are its own again.
            f.store.auxiliaryWindowLeftFront()
            #expect(f.store.overlays.auxiliaryWindow == nil)
            #expect(host.openWindows.count == 2)
            host.becameKey(settings)
            #expect(f.store.overlays.auxiliaryWindow?.id == "settings")

            settings.close()
            #expect(f.store.auxiliaryWindow("settings") == nil)
            #expect(host.openWindows.count == 1)
            host.windows["settings.shortcuts"]?.cancelOperation(nil)
            #expect(host.openWindows.isEmpty)
        }
        menu.rebuildMainMenu()
        host.stop()
    }

    @Test("Close Window closes what lies in front before the window itself")
    func closeWindow() async throws {
        let f = try await Fixture()
        #expect(!f.window.closeInnermostSurface())
        _ = await f.store.dispatchCommand(.search)
        #expect(f.window.closeInnermostSurface())
        await f.settle()
        #expect(f.store.overlays.popover == nil)
        _ = await f.store.dispatchCommand(.alert)
        #expect(f.window.closeInnermostSurface())
        await f.settle()
        #expect(f.store.overlays.sheet == nil)
        #expect(!f.window.closeInnermostSurface())
        await f.close()
    }

    @Test("Locking without a PIN opens Settings at Privacy and Security, where the note stands")
    func lockWithoutPIN() async throws {
        let f = try await Fixture(pin: nil)
        _ = await f.store.dispatchCommand(.lock)
        await f.settle()
        #expect(!f.store.isLocked)
        #expect(f.store.overlays.auxiliaryWindow?.id == "settings")
        #expect(f.window.settingsWindowController.viewModel.pane == .privacyAndSecurity)
        await f.close()
    }

    // MARK: Drawing Rests

    @Test("A covered main window is not drawn; seen again it shows what changed meanwhile")
    func coveredWindow() async throws {
        let f = try await Fixture()
        var seen = 0
        var always = 0
        let first = f.store.addObserver(isVisible: { true }) { seen += 1 }
        let second = f.store.addObserver { always += 1 }
        f.store.setMainWindowSeen(false)
        // A surface that goes out of sight is told once, so that it can put away what it opened.
        _ = await f.store.dispatchCommand(.charts)
        await f.settle()
        seen = 0
        always = 0
        _ = await f.store.dispatchCommand(.trade)
        await f.settle()
        #expect(seen == 0)
        #expect(always > 0)
        f.store.setMainWindowSeen(true)
        await f.settle()
        #expect(seen > 0)
        #expect(!f.window.tradePageViewController.view.isHidden)
        f.store.removeObserver(first)
        f.store.removeObserver(second)
        await f.close()
    }

    // MARK: Accessibility

    @Test("Behind a sheet, a question, and the lock screen nothing is reachable")
    func reachable() async throws {
        let f = try await Fixture()
        let root = f.window.workspaceRootView
        #expect(f.window.reachableSurfaces == nil)
        let page = f.window.portfolioPageViewController.view

        _ = await f.store.dispatchCommand(.alert)
        await f.settle()
        let sheet = try #require(f.window.reachableSurfaces)
        #expect(sheet.contains(f.window.alertWindowSheetController.view))
        #expect(!sheet.contains { page.isDescendant(of: $0) })
        #expect(!(root.accessibilityChildren() ?? []).isEmpty)
        #expect(!(root.accessibilityChildren() ?? []).contains { ($0 as? NSView) === page })
        await f.reset()
        #expect(f.window.reachableSurfaces == nil)

        _ = await f.store.dispatchCommand(.lock)
        await f.settle()
        #expect(f.window.reachableSurfaces == [f.window.lockScreenCoverView])
        await f.close()
    }

    @Test("Every control has a spoken name of its own in every state, in both languages")
    func spokenNames() async throws {
        let f = try await Fixture()
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            await f.reset()
            try await f.store.setLanguage(language)
            func check(_ state: String) async {
                await f.settle()
                let report = AppearanceAndAccessibilityApplier.auditWorkspaceAccessibilityAndGeometry(in: f.root, isLocked: f.store.isLocked)
                #expect(report.checkedControlCount > 2, "\(state)")
                #expect(report.missingLabelIssues.isEmpty, "\(language), \(state): \(report.missingLabelIssues)")
            }
            await check("portfolio")
            f.store.setDisplayMode(.gallery, for: .portfolio)
            await check("portfolio gallery")
            f.store.setDisplayMode(.list, for: .portfolio)
            _ = await f.store.dispatchCommand(.quickLook)
            await check("preview panel")
            for tab in TradeDetailTabId.allCases {
                await f.reset(to: .trade)
                f.store.selectTradeDetailTab(tab)
                await check("trade, \(tab)")
            }
            for page in [CommandId.chain, .charts, .notifications, .buy, .alert, .manageLists, .shortcuts, .about, .search] {
                await f.reset(to: page)
                await check("\(page)")
            }
            for pane in SettingsPane.allCases {
                await f.reset()
                f.store.openSettings(pane: pane)
                await check("settings, \(pane)")
            }
            await f.reset(to: .lock)
            await check("locked")
        }
        await f.close()
    }

    // MARK: Room for Words

    @Test("The row of the regular session keeps its progress bar beside the longer Chinese words")
    func progressBar() throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let row = PeekStageBuilder.meterFact(
            id: "f-reg",
            label: "\u{5E38}\u{89C4}\u{4EA4}\u{6613}\u{65F6}\u{6BB5}",
            valueText: "\u{5269}\u{4F59} 2 \u{5C0F}\u{65F6} 08 \u{5206}\u{949F}",
            percent: 67
        )
        let theme = KeelTheme.default
        let size = CGSize(width: 232, height: 30)
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        PeekFactGridRenderer.drawFactItem(.init(row: row, frame: CGRect(origin: .zero, size: size)), theme: theme)
        NSGraphicsContext.restoreGraphicsState()
        let filled = (0..<Int(size.width)).filter { x in
            // The only thing with a full color in the row: ink and track are gray.
            guard let color = bitmap.colorAt(x: x, y: Int(size.height / 2)), color.alphaComponent > 0.9 else { return false }
            return abs(color.blueComponent - color.redComponent) > 0.2
        }
        #expect(filled.count >= 10)
    }

    @Test("The line after the account is whole, or its shorter half is")
    func toolbarSubtitle() async throws {
        let f = try await Fixture()
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        let status = f.store.toolbarStatus
        #expect(ToolbarBarView.subtitle(of: status, font: font, width: 400) == "\u{00B7} Regular hours, closes 4:00 PM ET")
        #expect(ToolbarBarView.subtitle(of: status, font: font, width: 120) == "\u{00B7} closes 4:00 PM ET")
        await f.close()
    }
}
