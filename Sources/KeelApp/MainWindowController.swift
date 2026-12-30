import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Primary `1440 × 900` macOS 27 programmatic AppKit window controller (`PLAN.md` A01, `LIQUID-GLASS-RULES.md` §1–4,
/// `MACOS27-MEASURED.md`, `Q-Peek.src.html`).
///
/// Hosts the edge-to-edge Liquid Glass `SidebarViewController` (`296 pt`, draggable `244...380 pt`), floating `52 pt`
/// `ToolbarController`, persistent `MarketStripView`, the 4 page view controllers (`Portfolio`,
/// `Trade`, `Charts`, `Notifications`), docked/floating `520 pt` `PeekContainerController`, modal sheets (`OrderWindowSheetController`,
/// `AlertWindowSheetController`), popovers (`CommandPalettePopover`, `BellPopoverController`), auxiliary window cards
/// (`Settings`, `Shortcuts`, `About`), `KeelConfirmationAlertView`, and `LockScreenCoverView`.
///
/// When `createLiveWindow` is `false` (default for unit tests and `--snapshot` runs), builds and lays out the complete
/// `1440 × 900` `workspaceRootView` hierarchy off-screen without creating or ordering any `NSWindow` (`RULES.md` Rule 15).
@MainActor
public final class MainWindowController: NSWindowController, NSMenuItemValidation {
    public let store: KeelStore
    public let workspaceRootView: NSView

    // Chrome Controllers & Views
    public let sidebarViewController: SidebarViewController
    public let toolbarController: ToolbarController
    public let marketStripView: MarketStripView

    // 4 Workspace Page Surfaces
    public let portfolioPageViewController: PortfolioPageViewController
    public let tradePageViewController: TradePageViewController
    public let chartsPageViewController: ChartsPageViewController
    let historyPageViewController: HistoryPageViewController
    public let notificationsPageViewController: NotificationsPageViewController

    // Docked / Floating Peek, Sheets, Popovers, Auxiliary Windows, & Lock Cover
    public let peekContainerController: PeekContainerController
    public let orderWindowSheetController: OrderWindowSheetController
    public let commandPalettePopover: CommandPalettePopover
    public let alertWindowSheetController: AlertWindowSheetController
    /// The accounts of a login that has several, below the title.
    let accountMenu: PageMenuOverlayView
    public let bellPopoverController: BellPopoverController
    /// A08: what the alert window, the bell's popover and the Notifications page share.
    public let alertsCoordinator: AlertsCoordinator
    public let settingsWindowController: SettingsWindowController
    public let lockScreenCoverView: LockScreenCoverView
    public let shortcutsWindowController: ShortcutsWindowController

    /// Current sidebar width in points, clamped to `244...380 pt` (`ANSWERS.md`).
    public private(set) var sidebarWidth: CGFloat = KeelMetrics.sidebarDefaultWidth

    // A03 Watchlist & Chart Overlays
    public private(set) var manageListsSheetView: ManageListsSheet?
    private(set) var importStatementSheet: ImportStatementSheet?
    private(set) var anotherMacSheet: AnotherMacSheet?
    private(set) var problemSheet: ProblemSheet?
    private(set) var makeCardSheet: MakeCardSheet?
    let problemDesk: ProblemDesk
    public private(set) var watchlistPickerPopoverView: WatchlistPickerPopover?
    public private(set) var addSymbolPopoverView: AddSymbolPopover?
    public private(set) var chartIntervalPopoverView: ChartIntervalPopover?
    public private(set) var chartRangePopoverView: ChartRangePopover?
    private var pendingRangePopoverClose = false

    public private(set) var theme: KeelTheme

    private let rootView: WorkspaceRootContainerView
    private let unlockedWorkspaceLayer = KeelCoveredLayer()
    private let contentColumnView = KeelCoveredLayer()
    private let pageContainerView = KeelFlippedView()
    public let sidebarResizeHandleView: KeelSplitDividerView
    let sidebarFold = PageFold()
    private var draggingSidebarWidth: CGFloat?
    private var dragStartDisplayedSidebarWidth: CGFloat = 0
    private var lastSidebarLayoutWidth: CGFloat = 0
    /// True while `"notifications.bell"` was opened from `TradeQuoteHeaderView.alertCountButton` rather than the toolbar bell.
    private var isBellAnchoredToTradeAlerts = false
    /// Beside a sidebar that lies over the page: a click there sends it away.
    private lazy var sidebarCoverView = MenuCoverView { [weak self] _ in
        guard let store = self?.store else { return }
        Task { await store.setSidebarVisible(false) }
    }
    private let offscreenWindowControlsView: OffscreenTrafficLightsView

    /// Settings, Keyboard Shortcuts and About as real windows; nil in pictures and tests, which draw them as cards.
    private(set) var auxiliaryWindows: AuxiliaryWindowHost?
    /// Shared window-ordering bridge (live AppKit by default; injected in tests).
    let windowOrder = WindowOrderSystem.live()
    /// Remembers and restores z-order across all managed windows once per lock/unlock cycle (`A167`).
    let lockWindowCoordinator: LockWindowCoordinator
    /// Called when a window beside the main one opened, closed or got another name.
    var onWindowsChanged: (@MainActor () -> Void)?
    /// The menu bar of the app: a shortcut that had to wait for an earlier key goes on to it.
    var menuBar: (@MainActor () -> NSMenu?)?
    private var lastOtherWindowTitles: [String] = []
    /// How much lay over the page at the last look: the lock, a question, a menu, a popover, a sheet, the floating preview, other windows.
    private var coversOfPage = 0
    private var windowObservers: [any NSObjectProtocol] = []
    private var chartsWindowKeys: ChartsWindowKeys?
    private var lastPage: WorkspacePageId?
    private var confirmationAlertView: KeelConfirmationAlertView?
    /// Test seam skipping one overlay update on an open confirmation alert to verify Safeguard B (`A188`).
    var freezesConfirmationAlertOnceForTests: Bool = false
    private var auxiliaryScrimView = KeelFlippedView()
    private(set) var openMenuOverlayView: KeelMenuView?
    private var menuCover: MenuCoverView?
    private var shownMenu: ShownMenu?
    private var shownTooltip: TooltipOverlay?
    private weak var ownerBehindMenu: NSView?
    private var tooltipOverlayView: KeelTooltipView?
    private var observerToken: UUID?
    private var displayOptionsObserver: (any NSObjectProtocol)?
    private var lastAppliedTheme: KeelTheme?
    private var lastAppliedAppearanceChoice: AppearanceThemeChoice?
    private var lastAppliedLanguage: SupportedLanguage?
    private var lastChromeLayoutKey: ChromeLayoutKey?
    /// Tracks the last lock state synced to the main window's Dock tile & backing store (`A173`).
    private var lastSyncedMainLocked: Bool?
    /// True between `NSWindow.willMiniaturizeNotification` and `didMiniaturizeNotification` on the main window (`A173`).
    private var isMainWindowMiniaturizing = false
    /// A94: says the page and the account while the toolbar is hidden.
    let hiddenToolbarTitle = HiddenToolbarTitleView(theme: .default)

    private struct ChromeLayoutKey: Equatable {
        let theme: KeelTheme
        let language: SupportedLanguage
        let page: WorkspacePageId
        let showSidebar: Bool
        let isSidebarCrowdedOut: Bool
        let showToolbar: Bool
        let showMarketStrip: Bool
        let isPeekOpen: Bool
        var isPeekFloating: Bool
        let isLocked: Bool
        let sheet: SheetOverlay?
        let auxiliaryWindow: AuxiliaryWindowOverlay?
        let popover: PopoverOverlay?
        let confirmationAlert: ConfirmationAlertOverlay?
        let openMenuId: MenuSectionId?
        let contextMenu: ContextMenuOverlay?
        let tooltip: TooltipOverlay?
    }

    public init(store: KeelStore, createLiveWindow: Bool = false) {
        self.store = store
        let initialTheme = Self.makeTheme(from: store)
        self.theme = initialTheme
        self.lockWindowCoordinator = LockWindowCoordinator(windowOrder: windowOrder)

        self.sidebarViewController = SidebarViewController(store: store, theme: initialTheme)
        self.sidebarResizeHandleView = KeelSplitDividerView(orientation: .vertical, theme: initialTheme)
        self.toolbarController = ToolbarController(store: store, theme: initialTheme)
        self.marketStripView = MarketStripView(store: store, theme: initialTheme)

        self.portfolioPageViewController = PortfolioPageViewController(store: store, theme: initialTheme)
        self.tradePageViewController = TradePageViewController(store: store, theme: initialTheme)
        self.chartsPageViewController = ChartsPageViewController(store: store, theme: initialTheme)
        self.chartsPageViewController.windowOrder = windowOrder
        self.chartsPageViewController.lockCoordinator = lockWindowCoordinator
        self.lockWindowCoordinator.chartsPage = chartsPageViewController
        // A08: the alerts' view model watches the market from the start of the app, not from the first look at the bell.
        let alerts = AlertsCoordinator(store: store)
        self.alertsCoordinator = alerts
        self.historyPageViewController = HistoryPageViewController(store: store, theme: initialTheme)
        self.notificationsPageViewController = NotificationsPageViewController(store: store, theme: initialTheme, coordinator: alerts)

        self.peekContainerController = PeekContainerController(store: store, theme: initialTheme)
        self.peekContainerController.windowOrder = windowOrder
        self.peekContainerController.onBeforeLock = { [weak lockWindowCoordinator] in
            lockWindowCoordinator?.handleLockIfNeeded()
        }
        self.orderWindowSheetController = OrderWindowSheetController(store: store, theme: initialTheme)
        self.problemDesk = ProblemDesk(store: store)
        store.willNoteProblem = { [problemDesk] in problemDesk.begin() }
        self.commandPalettePopover = CommandPalettePopover(store: store, theme: initialTheme)
        self.alertWindowSheetController = AlertWindowSheetController(store: store, theme: initialTheme, menus: alerts.menus)
        alerts.alertWindow = alertWindowSheetController
        self.bellPopoverController = BellPopoverController(store: store, theme: initialTheme, coordinator: alerts)
        self.accountMenu = PageMenuOverlayView(theme: initialTheme)
        self.settingsWindowController = SettingsWindowController(store: store, theme: initialTheme)
        self.lockScreenCoverView = LockScreenCoverView(store: store, theme: initialTheme)
        lockScreenCoverView.isHidden = !store.isLocked
        self.shortcutsWindowController = ShortcutsWindowController(store: store, theme: initialTheme)
        self.offscreenWindowControlsView = OffscreenTrafficLightsView(theme: initialTheme)

        let root = WorkspaceRootContainerView(
            frame: CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize),
            theme: initialTheme
        )
        self.rootView = root
        self.workspaceRootView = root

        let liveWin: NSWindow?
        if createLiveWindow {
            let win = KeyRoutingWindow(
                contentRect: CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false  // Events name their window by its number, which a deferred window gets only when it is shown.
            )
            win.title = ""
            WindowHeadChrome.attachEmptyUnifiedToolbar(to: win, kind: "main")
            // What stands in the window before the first drawing.
            win.backgroundColor = theme.background
            win.isReleasedWhenClosed = false
            win.contentMinSize = NSSize(width: 960, height: 600)
            win.contentView = root
            liveWin = win
        } else {
            liveWin = nil
        }

        super.init(window: liveWin)
        lockWindowCoordinator.mainWindow = liveWin
        lockWindowCoordinator.onLockWillHideWindows = { [weak self] in
            guard let self else { return }
            self.settingsWindowController.dismissPopUpMenu()
            self.settingsWindowController.viewModel.closeSearch()
        }
        lockScreenCoverView.onHiddenLockSnapshotReady = { [weak self] in
            self?.flushMinimizedMainWindowForLockIfNeeded()
        }
        connectAccountMenu()
        tradePageViewController.quoteHeaderView.onShowAlerts = { [weak self, weak alerts] symbol, anchor in
            self?.isBellAnchoredToTradeAlerts = true
            alerts?.notifications.showAlerts(on: symbol, anchor: anchor)
            self?.rootView.needsLayout = true
        }
        toolbarController.toolbarView.onSelectBell = { [weak self] in
            self?.isBellAnchoredToTradeAlerts = false
        }

        if let keyWin = liveWin as? KeyRoutingWindow {
            keyWin.onUserActivity = { [weak self] in
                self?.noteWorkspaceUserActivity()
            }
            let router = KeyRouter(store: store, window: keyWin)
            router.owner = self
            keyWin.router = router
        }

        settingsWindowController.onUserActivity = { [weak self] in self?.noteWorkspaceUserActivity() }
        shortcutsWindowController.onUserActivity = { [weak self] in self?.noteWorkspaceUserActivity() }

        let initialSidebarW = min(
            KeelMetrics.sidebarMaxWidth,
            max(KeelMetrics.sidebarMinWidth, CGFloat(store.watchlistUIState.sidebarWidth))
        )
        self.sidebarWidth = initialSidebarW
        self.toolbarController.sidebarWidth = initialSidebarW

        if let liveWin {
            useRealWindows(beside: liveWin)
            KeelKeyboard.of(liveWin).home = { [weak self] in self?.mainViewOfPage }
        }
        assembleHierarchy()
        alerts.menus.rootView = root
        toolbarController.notifications = alerts.notifications
        toolbarController.toolbarView.onOpenEntry = { [weak alerts] id in Task { @MainActor in await alerts?.openSystemNotification(id) } }
        observerToken = store.addObserver { [weak self] in
            self?.syncFromStore()
        }
        if createLiveWindow {
            displayOptionsObserver = AppearanceAndAccessibilityApplier.followSystemSettings(for: store)
        }
        syncFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Theme Resolution & Public Helpers

    public static func makeTheme(from store: KeelStore) -> KeelTheme {
        AppearanceAndAccessibilityApplier.resolveTheme(from: store)
    }

    private func sidebarWidthRange() -> ClosedRange<CGFloat> {
        var room = KeelMetrics.sidebarMaxWidth
        if rootView.bounds.width > 0 {
            room = min(room, rootView.bounds.width - 360)
        }
        let maxW = max(KeelMetrics.sidebarMinWidth, min(KeelMetrics.sidebarMaxWidth, room))
        return KeelMetrics.sidebarMinWidth...maxW
    }

    private func clampedSidebarWidth(_ proposedWidth: CGFloat) -> CGFloat {
        let range = sidebarWidthRange()
        return min(range.upperBound, max(range.lowerBound, proposedWidth.rounded()))
    }

    private var currentDisplayedSidebarWidth: CGFloat {
        if let draggingSidebarWidth { return draggingSidebarWidth }
        if sidebarFold.isMoving { return sidebarWidth }
        if rootView.bounds.width > 0, !sidebarViewController.view.isHidden, sidebarViewController.view.frame.width > 0 {
            return sidebarViewController.view.frame.width
        }
        return clampedSidebarWidth(sidebarWidth)
    }

    /// Sets the sidebar width, clamping strictly to the narrowest and the widest one of `KeelMetrics`.
    public func setSidebarWidth(_ proposedWidth: CGFloat) {
        sidebarFold.stop()
        // Beside the docked preview it grows as far as the page can spare it.
        let clamped = clampedSidebarWidth(proposedWidth)
        guard clamped != sidebarWidth else { return }
        sidebarWidth = clamped
        toolbarController.sidebarWidth = clamped
        store.setWatchlistSidebarWidth(Int(clamped))
        rootView.needsLayout = true
        rootView.layoutSubtreeIfNeeded()
        sidebarViewController.listPaneView.reloadFromStore()
    }

    private func resetSidebarWidthToStandard() {
        let target = clampedSidebarWidth(KeelMetrics.sidebarDefaultWidth)
        let start = sidebarWidth
        store.setWatchlistSidebarWidth(Int(target))
        if sidebarFold.isWanted(rootView, theme), abs(target - start) > 0.5 {
            sidebarFold.begin(from: start, to: target, in: rootView)
            rootView.needsLayout = true
            rootView.layoutSubtreeIfNeeded()
        } else {
            sidebarFold.stop()
            sidebarWidth = target
            toolbarController.sidebarWidth = target
            rootView.needsLayout = true
            rootView.layoutSubtreeIfNeeded()
            sidebarViewController.listPaneView.reloadFromStore()
        }
    }

    /// Records user activity (key press, click, or scroll in any window) so the idle auto-lock timer resets (`ANSWERS.md`).
    public func noteWorkspaceUserActivity() {
        lockScreenCoverView.noteUserActivity()
    }

    /// Cleanly stops child background tasks and detaches store observers before tearing down an offscreen or live window hierarchy.
    public func shutdown() async {
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
        }
        if let displayOptionsObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(displayOptionsObserver)
            self.displayOptionsObserver = nil
        }
        for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        windowObservers.removeAll()
        auxiliaryWindows?.stop()
        lockWindowCoordinator.reset()
        chartsWindowKeys?.stop()
        alertsCoordinator.stop()
        bellPopoverController.stop()
        historyPageViewController.stop()
        notificationsPageViewController.stop()
        commandPalettePopover.stop()
        sidebarViewController.listPaneView.stop()
        tradePageViewController.stop()
        portfolioPageViewController.stop()
        settingsWindowController.viewModel.closeSearch()
        settingsWindowController.cancelAboutMidnightTimer()
        await lockScreenCoverView.stop()
    }

    /// Converts an AppKit `NSEvent` into `KeyInputEvent` and dispatches it through `KeelStore.handleKeyEvent(_:)`.
    @discardableResult
    public func handleAppKitKeyEvent(_ event: NSEvent) async -> KeyDispatchOutcome {
        lockScreenCoverView.noteUserActivity()
        guard let keyInput = Self.convertKeyEvent(event, in: window) else {
            return .ignored
        }
        return await handleKeyInput(keyInput)
    }

    private func handleKeyInput(_ keyInput: KeyInputEvent) async -> KeyDispatchOutcome {
        if store.isLocked {
            return await lockScreenCoverView.handleKeyInput(keyInput)
        }
        // The prototype's order (`chrome.js`, `KA.key`): a window, a field or a button of the alerts (A08), then the preview panel (A05),
        // then the lists of the bell and of the Notifications page. While the panel is open, the arrow keys and Return are the panel's.
        let width = Double(workspaceRootView.bounds.width)
        let panel: (KeyInputEvent) async -> Bool = { [store] in await store.handlePeekKeyEvent($0, windowWidth: width) }
        if let outcome = await alertsCoordinator.handleKey(keyInput, panel: panel) {
            return outcome
        }
        return await store.handleKeyEvent(keyInput, drawnAlertId: confirmationAlertView?.drawnAlertId)
    }

    public static func convertKeyEvent(_ event: NSEvent, in window: NSWindow? = nil) -> KeyInputEvent? {
        let flags = event.modifierFlags
        var mods: KeyModifiers = []
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.command) }

        let shortcutKey: ShortcutKey
        switch event.keyCode {
        case 53: shortcutKey = .escape
        case 36, 76: shortcutKey = .return
        case 49: shortcutKey = .space
        case 48: shortcutKey = .tab
        case 51: shortcutKey = .delete
        case 117: shortcutKey = .forwardDelete
        case 126: shortcutKey = .arrowUp
        case 125: shortcutKey = .arrowDown
        case 123: shortcutKey = .arrowLeft
        case 124: shortcutKey = .arrowRight
        default:
            guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else {
                return nil
            }
            if chars == " " {
                shortcutKey = .space
            } else {
                shortcutKey = .character(chars)
            }
        }

        let editingText = (window?.firstResponder as? NSTextView)?.isEditable == true
        return KeyInputEvent(
            key: shortcutKey,
            modifiers: mods,
            isEditingText: editingText,
            isCapsLockOn: flags.contains(.capsLock),
            isTimelineFocused: isReplayTimelineFocused(in: window),
            isRepeat: event.type == .keyDown && event.isARepeat
        )
    }

    /// The list or the chart of the page on show: it gets the keyboard when the view that had it is gone.
    private var mainViewOfPage: NSView? {
        switch store.navigation.page {
        case .portfolio: portfolioPageViewController.mainView
        case .trade: tradePageViewController.mainView
        case .charts: chartsPageViewController.gridView
        case .history: historyPageViewController.mainView
        case .notifications: notificationsPageViewController.view
        }
    }

    // MARK: - View Hierarchy Assembly

    private func assembleHierarchy() {
        rootView.onUserActivity = { [weak self] in
            self?.noteWorkspaceUserActivity()
        }
        peekContainerController.onUserActivity = { [weak self] in
            self?.noteWorkspaceUserActivity()
        }
        store.onPeekPlacementChanged = { [weak self] becameFloating in
            self?.handlePeekPlacementChanged(becameFloating: becameFloating)
        }
        if let routingWindow = window as? KeyRoutingWindow {
            routingWindow.onDetachedDragEvent = { [weak self] event in
                guard let self else { return false }
                let header = self.peekContainerController.headerAndTabsView
                guard header.isDraggingTitleBar, header.window !== self.window else { return false }
                if event.type == .leftMouseDragged {
                    header.mouseDragged(with: event)
                } else if event.type == .leftMouseUp {
                    header.mouseUp(with: event)
                }
                return true
            }
            routingWindow.onDetachedDragCancel = { [weak self] in
                self?.peekContainerController.headerAndTabsView.cancelTitleBarDragIfActive()
            }
        }
        rootView.onKeyDown = { [weak self] event in
            guard let self else { return false }
            // In the opened app the press climbs on to the window, which asks `KeyRouter` what to do with it.
            guard !(self.window is KeyRoutingWindow) else { return false }
            Task { @MainActor in
                _ = await self.handleAppKitKeyEvent(event)
            }
            return true
        }
        rootView.onResize = { [weak self] in
            self?.updateRoomForSidebar()
        }
        rootView.onLayout = { [weak self] in
            self?.layoutWorkspace()
        }

        // Layer 1: Unlocked workspace (hidden from VoiceOver accessibility tree while locked per `LOCK-SPEC.md` & `A09`)
        rootView.addSubview(unlockedWorkspaceLayer)
        unlockedWorkspaceLayer.closesPopovers = true

        unlockedWorkspaceLayer.addSubview(contentColumnView)
        contentColumnView.addSubview(marketStripView)
        contentColumnView.addSubview(pageContainerView)

        pageContainerView.addSubview(portfolioPageViewController.view)
        pageContainerView.addSubview(tradePageViewController.view)
        tradePageViewController.chartToolbarView.onLayoutPlanChanged = { [weak self] plan in
            self?.handleChartToolbarLayoutChanged(plan)
        }
        pageContainerView.addSubview(chartsPageViewController.view)
        pageContainerView.addSubview(historyPageViewController.view)
        pageContainerView.addSubview(notificationsPageViewController.view)

        unlockedWorkspaceLayer.addSubview(sidebarViewController.view)
        unlockedWorkspaceLayer.addSubview(sidebarResizeHandleView)
        unlockedWorkspaceLayer.addSubview(peekContainerController.view)
        unlockedWorkspaceLayer.addSubview(sidebarCoverView)
        unlockedWorkspaceLayer.addSubview(toolbarController.toolbarView)
        unlockedWorkspaceLayer.addSubview(hiddenToolbarTitle)
        hiddenToolbarTitle.accountTitle.onPress = { [store] in store.togglePopover(KeelStore.accountMenuId) }
        unlockedWorkspaceLayer.addSubview(offscreenWindowControlsView)

        sidebarResizeHandleView.accessibilityTitle = store.localizer.string("sidebar.divider.label")
        sidebarResizeHandleView.valueProvider = { [weak self] in
            self?.currentDisplayedSidebarWidth ?? KeelMetrics.sidebarDefaultWidth
        }
        sidebarResizeHandleView.boundsProvider = { [weak self] in
            self?.sidebarWidthRange() ?? KeelMetrics.sidebarMinWidth...KeelMetrics.sidebarMaxWidth
        }
        sidebarResizeHandleView.onBeginDrag = { [weak self] in
            guard let self else { return }
            self.sidebarFold.stop()
            let current = self.currentDisplayedSidebarWidth
            self.dragStartDisplayedSidebarWidth = current
            self.draggingSidebarWidth = current
        }
        sidebarResizeHandleView.onDrag = { [weak self] targetWidth in
            guard let self else { return }
            let clamped = self.clampedSidebarWidth(targetWidth)
            self.draggingSidebarWidth = clamped
            guard clamped != self.sidebarWidth else { return }
            self.sidebarWidth = clamped
            self.toolbarController.sidebarWidth = clamped
            self.rootView.needsLayout = true
            self.rootView.layoutSubtreeIfNeeded()
        }
        sidebarResizeHandleView.onEndDrag = { [weak self] cancelled, didMove, finalWidth in
            guard let self else { return }
            self.draggingSidebarWidth = nil
            if cancelled {
                let saved = self.clampedSidebarWidth(CGFloat(self.store.watchlistUIState.sidebarWidth))
                self.sidebarWidth = saved
                self.toolbarController.sidebarWidth = saved
                self.rootView.needsLayout = true
                self.rootView.layoutSubtreeIfNeeded()
            } else if didMove {
                let clamped = self.clampedSidebarWidth(finalWidth)
                if abs(clamped - self.dragStartDisplayedSidebarWidth) > 0.5 {
                    self.sidebarWidth = clamped
                    self.toolbarController.sidebarWidth = clamped
                    self.store.setWatchlistSidebarWidth(Int(clamped))
                }
                self.rootView.needsLayout = true
                self.rootView.layoutSubtreeIfNeeded()
            }
            self.sidebarViewController.listPaneView.reloadFromStore()
        }
        sidebarResizeHandleView.onReset = { [weak self] in
            self?.resetSidebarWidthToStandard()
        }
        sidebarResizeHandleView.onStep = { [weak self] delta in
            guard let self else { return }
            let current = self.currentDisplayedSidebarWidth
            let next = self.clampedSidebarWidth(current + delta)
            guard abs(next - current) > 0.5 else { return }
            self.setSidebarWidth(next)
        }
        sidebarResizeHandleView.onJumpToLimit = { [weak self] limit in
            guard let self else { return }
            let current = self.currentDisplayedSidebarWidth
            let range = self.sidebarWidthRange()
            let target = (limit == .low ? range.lowerBound : range.upperBound).rounded()
            guard abs(target - current) > 0.5 else { return }
            self.setSidebarWidth(target)
        }
        sidebarFold.onFrame = { [weak self] in
            guard let self else { return }
            if let value = self.sidebarFold.value() {
                self.sidebarWidth = self.clampedSidebarWidth(value)
                self.toolbarController.sidebarWidth = self.sidebarWidth
                self.rootView.needsLayout = true
                self.rootView.layoutSubtreeIfNeeded()
            } else {
                let target = self.clampedSidebarWidth(CGFloat(self.store.watchlistUIState.sidebarWidth))
                self.sidebarWidth = target
                self.toolbarController.sidebarWidth = target
                self.rootView.needsLayout = true
                self.rootView.layoutSubtreeIfNeeded()
                self.sidebarViewController.listPaneView.reloadFromStore()
            }
        }

        // Layer 2: Modal Sheets (`1060 × 706` Order Window, `1180 × 744` New Alert Window)
        rootView.addSubview(orderWindowSheetController.view)
        rootView.addSubview(alertWindowSheetController.view)

        // Layer 3: Auxiliary Window Cards (`Settings`, `Keyboard Shortcuts`)
        rootView.addSubview(auxiliaryScrimView)
        if auxiliaryWindows == nil {
            auxiliaryScrimView.addSubview(settingsWindowController.embeddedCardView)
            auxiliaryScrimView.addSubview(shortcutsWindowController.embeddedCardView)
        }

        // Layer 4: Popovers (`⌘K` Command Palette, Toolbar Bell)
        rootView.addSubview(commandPalettePopover)
        rootView.addSubview(bellPopoverController.view)

        // Layer 5: Opaque Lock Screen Cover (`Q-L6-Stock`)
        rootView.addSubview(lockScreenCoverView)
    }

    // MARK: - Store Synchronization & Layout

    static let lockFadeKey = "lock-fade"

    /// The lock screen fades over the window and away again. Only the picture of the window fades: the cover itself stands or is
    /// gone at once, so nothing below it can be reached meanwhile.
    private func fadeLockScreen(isComing: Bool) {
        guard let window, window.isVisible, !theme.reduceMotion, let layer = rootView.layer else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = isComing ? 0.22 : 0.16
        fade.timingFunction = isComing
            ? CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            : CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
        layer.add(fade, forKey: Self.lockFadeKey)
    }

    public func syncFromStore() {
        let nextTheme = AppearanceAndAccessibilityApplier.resolveTheme(from: store)
        theme = nextTheme

        // Prices leave the theme alone; a changed theme, display option of macOS or language draws everything again.
        let language = store.localizer.language
        if lastAppliedTheme != nextTheme || lastAppliedAppearanceChoice != store.settings.theme || lastAppliedLanguage != language {
            lastAppliedTheme = nextTheme
            lastAppliedAppearanceChoice = store.settings.theme
            lastAppliedLanguage = language

            // Apply `Auto / Light / Dark` appearance override (`⇧⌘L`)
            let explicitAppearance = AppearanceAndAccessibilityApplier.resolveAppearance(
                for: store.settings.theme,
                increaseContrast: nextTheme.increaseContrast
            )
            if !OffscreenRenderer.isRenderingOffscreen {
                rootView.appearance = explicitAppearance
                window?.appearance = explicitAppearance
            }

            rootView.theme = nextTheme
            sidebarViewController.theme = nextTheme
            sidebarResizeHandleView.theme = nextTheme
            toolbarController.theme = nextTheme
            hiddenToolbarTitle.theme = nextTheme
            marketStripView.theme = nextTheme
            portfolioPageViewController.theme = nextTheme
            tradePageViewController.theme = nextTheme
            chartsPageViewController.theme = nextTheme
            historyPageViewController.theme = nextTheme
            notificationsPageViewController.theme = nextTheme
            peekContainerController.theme = nextTheme
            orderWindowSheetController.theme = nextTheme
            commandPalettePopover.theme = nextTheme
            alertWindowSheetController.theme = nextTheme
            bellPopoverController.theme = nextTheme
            settingsWindowController.theme = nextTheme
            lockScreenCoverView.theme = nextTheme
            shortcutsWindowController.theme = nextTheme
            offscreenWindowControlsView.theme = nextTheme
            rootView.applyKeelTheme(nextTheme)
            // The card of a window that stands in front keeps the colours of the front one. In the opened app it is not in this tree.
            if nextTheme.isWindowInactive, auxiliaryWindows == nil {
                var front = nextTheme
                front.isWindowInactive = false
                for card in [settingsWindowController.embeddedCardView, shortcutsWindowController.embeddedCardView] {
                    card.applyKeelTheme(front)
                }
            }
        }

        // Page visibility
        let activePage = store.navigation.page
        portfolioPageViewController.view.hide(activePage != .portfolio)
        tradePageViewController.view.hide(activePage != .trade)
        chartsPageViewController.view.hide(activePage != .charts)
        historyPageViewController.view.hide(activePage != .history)
        notificationsPageViewController.view.hide(activePage != .notifications)

        // Sidebar, Toolbar, & Peek visibility
        updateRoomForSidebar()
        let sideVisible = store.isSidebarVisible
        sidebarViewController.view.hide(!sideVisible)
        sidebarResizeHandleView.accessibilityTitle = store.localizer.string("sidebar.divider.label")
        if !sideVisible { _ = sidebarResizeHandleView.cancelDrag() }
        sidebarResizeHandleView.isHidden = !sideVisible
        if draggingSidebarWidth == nil && !sidebarFold.isMoving {
            let storedW = clampedSidebarWidth(CGFloat(store.watchlistUIState.sidebarWidth))
            if storedW != sidebarWidth {
                sidebarWidth = storedW
                toolbarController.sidebarWidth = storedW
            }
        }
        sidebarCoverView.isHidden = !sideVisible || !store.isSidebarCrowdedOut
        toolbarController.toolbarView.isHidden = !store.isToolbarVisible
        hiddenToolbarTitle.hide(store.isToolbarVisible)
        if !store.isToolbarVisible {
            hiddenToolbarTitle.show(
                store.toolbarStatus, isAccountOpen: store.overlays.popover?.id == KeelStore.accountMenuId, localizer: store.localizer
            )
        }
        sidebarViewController.topClearanceHeight = store.isToolbarVisible ? KeelMetrics.toolbarHeight : Self.windowButtonsHeight
        peekContainerController.view.isHidden = !store.overlays.isPeekOpen

        // Lock screen cover & accessibility tree redaction (`LOCK-SPEC.md` §2–4, `A09`)
        let locked = store.isLocked
        if lockScreenCoverView.isHidden == locked {
            // Lock and unlock stand on one spot: the second click of a double click is not meant for the button that appears there.
            let from = ProcessInfo.processInfo.systemUptime + Self.secondsUntilSameSpotTakesClicks
            lockScreenCoverView.refusesUnlockClicksBefore = from
            toolbarController.toolbarView.refusesLockClicksBefore = from
            fadeLockScreen(isComing: locked)
        }
        lockScreenCoverView.isHidden = !locked
        unlockedWorkspaceLayer.setAccessibilityHidden(locked)

        // Modal sheets (`OrderWindowSheetController`, `AlertWindowSheetController`, `ManageListsSheet`, or generic sheet)
        let sheetId = store.overlays.sheet?.id
        if !locked, sheetId == WatchlistManageSheetViewModel.sheetId, store.overlays.sheet?.argument == "new" {
            store.closeSheet(WatchlistManageSheetViewModel.sheetId)
            // The list is written to the disk before its name can be typed: what is typed meanwhile waits for the field.
            store.keyAnswers.answer { [weak self] in _ = await self?.store.startNewWatchlistFlow() }
        }
        let effectiveSheetId = store.overlays.sheet?.id
        let showOrderWindow = !locked && (
            effectiveSheetId == "orderWindow"
                || effectiveSheetId == "review"
                || store.activeOrderDraft != nil
                || store.isOrderReviewOpen
        )
        let showAlertWindow = !locked && !showOrderWindow && (effectiveSheetId == "alertwin")
        let showManageLists = !locked && !showOrderWindow && !showAlertWindow && (effectiveSheetId == WatchlistManageSheetViewModel.sheetId)
        orderWindowSheetController.view.isHidden = !showOrderWindow
        if showOrderWindow, rootView.bounds.width > 0, rootView.bounds.height > 0 {
            if orderWindowSheetController.view.frame != rootView.bounds {
                orderWindowSheetController.view.frame = rootView.bounds
            }
        }
        orderWindowSheetController.syncReviewVisibilityAndDrawIfNeeded()
        alertWindowSheetController.view.isHidden = !showAlertWindow
        syncManageListsSheetOverlay(isVisible: showManageLists)
        syncImportStatementSheet(isVisible: !locked && !showOrderWindow && effectiveSheetId == ImportStatementSheet.sheetId)
        syncAnotherMacSheet(id: !locked && !showOrderWindow ? effectiveSheetId : nil)
        syncProblemSheet(isOpen: effectiveSheetId == ProblemDesk.sheetId, isVisible: !locked && !showOrderWindow)
        syncMakeCardSheet(isVisible: !locked && !showOrderWindow && effectiveSheetId == MakeCardSheet.sheetId)

        // Auxiliary windows (`Settings`, `Keyboard Shortcuts`, `About Keel`): real ones, or cards in pictures and tests
        if locked {
            lockWindowCoordinator.handleLockIfNeeded()
            lockWindowCoordinator.syncAllWindowPrivacy(isLocked: true)
        }
        auxiliaryWindows?.sync(appearance: window?.appearance)
        if !locked {
            if lockWindowCoordinator.isLockedCycleActive {
                if store.overlays.isPeekOpen {
                    peekContainerController.syncLiveFloatingWindowIfApplicable(hostWindow: window)
                }
                lockWindowCoordinator.restoreAfterUnlockIfNeeded(isLocked: false)
            } else {
                lockWindowCoordinator.syncAllWindowPrivacy(isLocked: false)
            }
        }
        let auxId = locked || auxiliaryWindows != nil ? nil : store.overlays.auxiliaryWindow?.id
        let showSettings = (auxId == "settings")
        let showShortcuts = (auxId == "settings.shortcuts")
        auxiliaryScrimView.isHidden = !(showSettings || showShortcuts)
        // Embedded cards are shown/hidden here; separate windows have their content visibility managed solely by `LockWindowCoordinator`.
        let areInWindows = auxiliaryWindows != nil
        if !areInWindows {
            settingsWindowController.embeddedCardView.isHidden = !showSettings
            shortcutsWindowController.embeddedCardView.isHidden = !showShortcuts
        }

        // Popovers (`CommandPalettePopover`, `BellPopoverController`, Watchlist/Chart popovers). The pages draw their own.
        var pop = locked ? nil : store.overlays.popover
        if let lastPage, lastPage != activePage, let open = pop, !Self.popoversOfTheShell.contains(open.id) {
            // It belonged to the page that was left: nothing would show it, and it would still take the keys.
            store.closePopover()
            pop = nil
        }
        lastPage = activePage
        if !locked,
           pop?.id == WatchlistAddResultsPopoverViewModel.popoverId,
           !store.watchlistUIState.isAddFieldActive {
            store.closePopover()
            pop = nil
            Task { @MainActor [weak self] in
                _ = await self?.store.openWatchlistAddSymbolField()
            }
        }
        commandPalettePopover.isHidden = (pop?.id != "palette")
        bellPopoverController.view.isHidden = (pop?.id != "notifications.bell")
        if bellPopoverController.view.isHidden { isBellAnchoredToTradeAlerts = false }
        syncAccountMenu(isOpen: pop?.id == KeelStore.accountMenuId)
        let isA03Popover = (
            pop?.id == WatchlistPickerPopoverViewModel.popoverId
                || pop?.id == WatchlistAddResultsPopoverViewModel.popoverId
                || pop?.id == TradeChartToolbarViewModel.intervalPopoverId
                || pop?.id == TradeChartToolbarViewModel.rangePopoverId
        )
        syncWatchlistAndChartPopovers(popover: isA03Popover ? pop : nil)

        // Confirmation Alert (`Cancel Order`, `Cancel All`, trade gate refusal)
        syncConfirmationAlertOverlay(alert: locked ? nil : store.overlays.confirmationAlert)

        // Open Menu / Context Menu & Tooltip overlays
        syncMenuAndTooltipOverlays()
        holdCancelWhenUncovered(isLocked: locked)
        rootView.reachableSurfaces = reachableSurfaces(isLocked: locked)

        let otherWindowTitles = otherOpenWindows.map(\.title)
        if otherWindowTitles != lastOtherWindowTitles {
            lastOtherWindowTitles = otherWindowTitles
            onWindowsChanged?()
        }

        // Ensure any surface that just became visible refreshes before layout & drawing.
        store.refreshNewlyVisibleObservers()

        let layoutKey = ChromeLayoutKey(
            theme: nextTheme,
            language: language,
            page: activePage,
            showSidebar: sideVisible,
            isSidebarCrowdedOut: store.isSidebarCrowdedOut,
            showToolbar: store.isToolbarVisible,
            showMarketStrip: store.settings.showMarketStrip,
            isPeekOpen: store.overlays.isPeekOpen,
            isPeekFloating: store.overlays.isPeekFloating,
            isLocked: locked,
            sheet: store.overlays.sheet,
            auxiliaryWindow: locked ? nil : store.overlays.auxiliaryWindow,
            popover: pop,
            confirmationAlert: locked ? nil : store.overlays.confirmationAlert,
            openMenuId: store.overlays.openMenuId,
            contextMenu: store.overlays.contextMenu,
            tooltip: store.overlays.tooltip
        )
        if layoutKey != lastChromeLayoutKey {
            lastChromeLayoutKey = layoutKey
            rootView.needsLayout = true
            rootView.needsDisplay = true
        } else if hasOverlayThatFollowsItsContent {
            rootView.needsLayout = true
        }

        syncMainWindowLockedPrivacy(locked: locked)
    }

    /// Extends `LockWindowCoordinator.applyLockedPrivacy` to the main window (`A173`): redacts the Dock tile,
    /// flushes the complete lock screen immediately when locking while minimized/miniaturizing, and refreshes and
    /// flushes unlocked content once when unlocking while still minimized without opening the window.
    private func syncMainWindowLockedPrivacy(locked: Bool) {
        guard let main = window else { return }
        let previousLocked = lastSyncedMainLocked
        lastSyncedMainLocked = locked
        guard previousLocked != locked else { return }
        let isMinimizedOrMiniaturizing = windowOrder.isMiniaturized(main) || isMainWindowMiniaturizing

        if locked {
            lockScreenCoverView.viewModel.prepareImmediateLockDisplay()
            lockScreenCoverView.reloadFromViewModel()
            let shouldFlush = isMinimizedOrMiniaturizing && main.contentView != nil
            if shouldFlush && main.contentView === rootView {
                rootView.needsLayout = true
                rootView.layoutSubtreeIfNeeded()
            }
            LockWindowCoordinator.applyLockedPrivacy(
                to: main,
                isLocked: true,
                windowOrder: windowOrder,
                hidesContentViewWhenLocked: false,
                forceFlush: shouldFlush
            )
        } else {
            guard previousLocked == true else { return }
            let shouldFlush = isMinimizedOrMiniaturizing && main.contentView != nil
            if shouldFlush {
                refreshMinimizedUnlockedContentOnce()
                if main.contentView === rootView {
                    rootView.needsLayout = true
                    rootView.layoutSubtreeIfNeeded()
                }
            }
            LockWindowCoordinator.applyLockedPrivacy(
                to: main,
                isLocked: false,
                windowOrder: windowOrder,
                hidesContentViewWhenLocked: false,
                forceFlush: shouldFlush
            )
        }
    }

    /// Flushes the minimized main window once when the one-shot lock candle snapshot finishes loading (`A173`).
    private func flushMinimizedMainWindowForLockIfNeeded() {
        guard store.isLocked, let main = window,
              main.contentView != nil,
              windowOrder.isMiniaturized(main) || isMainWindowMiniaturizing else { return }
        if main.contentView === rootView {
            rootView.needsLayout = true
            rootView.layoutSubtreeIfNeeded()
        }
        LockWindowCoordinator.applyLockedPrivacy(
            to: main,
            isLocked: true,
            windowOrder: windowOrder,
            hidesContentViewWhenLocked: false,
            forceFlush: true
        )
    }

    /// Updates visible surfaces of a still-minimized main window once right after unlocking so its backing store
    /// shows current prices, positions, and orders without opening the window or resuming quote redraws (`A173`).
    private func refreshMinimizedUnlockedContentOnce() {
        store.refreshVisibleMainWindowObserversOnce()
        if store.navigation.page == .charts {
            chartsPageViewController.refreshMainPageOnce()
        }
        if store.overlays.isPeekOpen && !store.overlays.isPeekFloating {
            peekContainerController.syncFromStore()
        }
    }

    private func handleMainWindowWillMiniaturize(_ main: NSWindow) {
        isMainWindowMiniaturizing = true
        orderWindowSheetController.isHostWindowMiniaturizing = true
        orderWindowSheetController.syncReviewVisibilityAndDrawIfNeeded()
        guard store.isLocked else { return }
        lockScreenCoverView.viewModel.prepareImmediateLockDisplay()
        lockScreenCoverView.reloadFromViewModel()
        let hasContent = main.contentView != nil
        if hasContent && main.contentView === rootView {
            rootView.needsLayout = true
            rootView.layoutSubtreeIfNeeded()
        }
        LockWindowCoordinator.applyLockedPrivacy(
            to: main,
            isLocked: true,
            windowOrder: windowOrder,
            hidesContentViewWhenLocked: false,
            forceFlush: hasContent
        )
    }

    private func handleMainWindowDidMiniaturize(_ main: NSWindow) {
        isMainWindowMiniaturizing = false
        orderWindowSheetController.isHostWindowMiniaturizing = false
        orderWindowSheetController.syncReviewVisibilityAndDrawIfNeeded()
        store.setMainWindowSeen(false)
        guard store.isLocked else { return }
        lockScreenCoverView.viewModel.prepareImmediateLockDisplay()
        lockScreenCoverView.reloadFromViewModel()
        let hasContent = main.contentView != nil
        if hasContent && main.contentView === rootView {
            rootView.needsLayout = true
            rootView.layoutSubtreeIfNeeded()
        }
        LockWindowCoordinator.applyLockedPrivacy(
            to: main,
            isLocked: true,
            windowOrder: windowOrder,
            hidesContentViewWhenLocked: false,
            forceFlush: hasContent
        )
    }

    private func handleMainWindowDidDeminiaturize(_ main: NSWindow) {
        isMainWindowMiniaturizing = false
        orderWindowSheetController.isHostWindowMiniaturizing = false
        orderWindowSheetController.syncReviewVisibilityAndDrawIfNeeded()
        store.setMainWindowSeen(true)
    }

    // MARK: - Windows of macOS (A21)

    /// Popovers that the window itself shows, on every page. The others belong to the page that opened them.
    static let popoversOfTheShell: Set<String> = [
        "palette",
        "notifications.bell",
        KeelStore.accountMenuId,
        WatchlistPickerPopoverViewModel.popoverId,
        WatchlistAddResultsPopoverViewModel.popoverId
    ]

    /// Settings, Keyboard Shortcuts and About get windows of their own.
    func useAuxiliaryWindows(beside main: NSWindow?) {
        let settings = settingsWindowController.viewModel
        let activity: @MainActor () -> Void = { [weak self] in self?.noteWorkspaceUserActivity() }
        let shortcuts = shortcutsWindowController.viewModel
        let phrases: @MainActor () -> Localizer = { [store] in store.localizer }
        auxiliaryWindows = AuxiliaryWindowHost(store: store, mainWindow: main, contents: [
            .init(
                id: "settings",
                card: settingsWindowController.card,
                title: { phrases().string("window.settings") },
                closeInnermost: { [settingsWindowController] in
                    if settingsWindowController.dismissPopUpMenu() { return true }
                    if settings.pinForm != nil {
                        settings.cancelPINChange()
                        return true
                    }
                    return settings.closeSearch()
                },
                onClosed: { [settingsWindowController] in
                    settingsWindowController.dismissPopUpMenu()
                    settings.closeSearch()
                    settings.cancelPINChange()
                },
                onUserActivity: activity
            ),
            .init(id: "settings.shortcuts", card: shortcutsWindowController.card, title: { shortcuts.title }, onUserActivity: activity)
        ])
        auxiliaryWindows?.windowOrder = windowOrder
        auxiliaryWindows?.lockCoordinator = lockWindowCoordinator
        auxiliaryWindows?.menuBar = { [weak self] in self?.menuBarForKeys }
        lockWindowCoordinator.auxiliaryHost = auxiliaryWindows
        if let main { lockWindowCoordinator.mainWindow = main }
    }

    /// The opened app: the three windows, and the store hears whether the main window can be seen and whether it fills the
    /// screen.
    private func useRealWindows(beside main: NSWindow) {
        useAuxiliaryWindows(beside: main)
        chartsWindowKeys = ChartsWindowKeys(store: store, mainWindow: main, page: chartsPageViewController)
        chartsPageViewController.menuBarForKeys = { [weak self] in self?.menuBarForKeys }
        peekContainerController.menuBarForKeys = { [weak self] in self?.menuBarForKeys }
        chartsPageViewController.onWindowActivity = { [weak self] in self?.noteWorkspaceUserActivity() }
        chartsPageViewController.onWindowKey = { [weak self] event, window in
            guard let self, let key = Self.convertKeyEvent(event, in: window) else { return }
            // An order or a question waits in the main window: it is shown, and nothing happens behind it.
            guard store.overlays.sheet == nil, questionForKeys == nil else {
                store.bringMainWindowForward?()
                return
            }
            store.keyAnswers.answer { [weak self] in await self?.answerPageKey(key) }
        }
        store.bringMainWindowForward = { [weak main] in
            guard let main, AuxiliaryWindowHost.canPresentWindows() else { return }
            if main.isMiniaturized { main.deminiaturize(nil) }
            main.makeKeyAndOrderFront(nil)
        }
        store.openMainWindowIfClosed = { [weak store, weak main] in
            guard let main, !main.isVisible, !main.isMiniaturized else { return }
            store?.bringMainWindowForward?()
        }
        (main as? KeyRoutingWindow)?.closeInnermost = { [weak self] in self?.closeInnermostSurface() ?? false }

        func follow(_ name: Notification.Name, _ act: @escaping @MainActor (KeelStore, NSWindow) -> Void) {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: main, queue: .main) { [weak store, weak main] _ in
                MainActor.assumeIsolated {
                    if let store, let main { act(store, main) }
                }
            })
        }
        follow(NSWindow.didChangeOcclusionStateNotification) { $0.setMainWindowSeen($1.occlusionState.contains(.visible)) }
        follow(NSWindow.willMiniaturizeNotification) { [weak self] _, main in self?.handleMainWindowWillMiniaturize(main) }
        follow(NSWindow.didMiniaturizeNotification) { [weak self] _, main in self?.handleMainWindowDidMiniaturize(main) }
        follow(NSWindow.didDeminiaturizeNotification) { [weak self] _, main in self?.handleMainWindowDidDeminiaturize(main) }
        follow(NSWindow.willCloseNotification) { [weak self] _, _ in
            self?.isMainWindowMiniaturizing = false
            self?.orderWindowSheetController.isHostWindowMiniaturizing = false
            self?.orderWindowSheetController.syncReviewVisibilityAndDrawIfNeeded()
        }
        follow(NSWindow.didEnterFullScreenNotification) { store, _ in store.setFullScreen(true) }
        follow(NSWindow.didExitFullScreenNotification) { store, _ in store.setFullScreen(false) }
        for change in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            follow(change) { store, main in
                guard !main.styleMask.contains(.fullScreen), !main.isMiniaturized else { return }
                store.rememberMainWindow(frame: OverlayAnchorRect(main.frame))
            }
        }
    }

    override public func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        if !chartsPageViewController.isMainWindowShown { chartsPageViewController.isMainWindowShown = true }
        orderWindowSheetController.syncReviewVisibilityAndDrawIfNeeded()
    }

    /// Where the main window stood when Keel was quit, on a screen that is still there; the first time in the middle.
    public func placeMainWindow() {
        guard let window else { return }
        guard let kept = store.mainWindowFrame.map(NSRect.init) else {
            window.center()
            return
        }
        window.setFrame(ChartPopoutWindowController.placement(
            of: NSRect(
                x: kept.minX,
                y: kept.minY,
                width: max(kept.width, window.minSize.width),
                height: max(kept.height, window.minSize.height)
            ),
            visibleFrames: NSScreen.screens.map(\.visibleFrame),
            home: NSScreen.main?.visibleFrame ?? window.frame
        ), display: false)
    }

    /// The windows beside the main one that are open now, for the Window menu.
    public var otherOpenWindows: [NSWindow] {
        let charts = chartsPageViewController.popOutWindows.sorted { $0.key < $1.key }.compactMap(\.value.window)
        return (auxiliaryWindows?.openWindows ?? []) + charts
    }

    /// `Close Window` closes what lies in front: a menu, a popover, a question, a sheet, the preview that floats. False when
    /// only the window itself is left.
    func closeInnermostSurface() -> Bool {
        guard !store.isLocked else { return false }
        let overlays = store.overlays
        let hasSurface = overlays.openMenuId != nil || overlays.contextMenu != nil || overlays.popover != nil
            || overlays.confirmationAlert != nil || overlays.sheet != nil || store.isOrderReviewOpen || alertsCoordinator.menus.isOpen
        guard hasSurface else {
            guard overlays.isPeekOpen, overlays.isPeekFloating else { return false }
            store.closeQuickLook()
            return true
        }
        if overlays.tooltip != nil { store.presentTooltip(nil) }
        // Esc knows what lies in front, and what closing it means.
        if let router = (window as? KeyRoutingWindow)?.router {
            router.pressEscape()
        } else {
            store.keyAnswers.answer { _ = await self.handleKeyInput(KeyInputEvent(key: .escape)) }
        }
        return true
    }

    var reachableSurfaces: [NSView]? { rootView.reachableSurfaces }

    /// What can be reached while something covers the page: the lock screen, a question, or a sheet with what opened over it.
    private func reachableSurfaces(isLocked: Bool) -> [NSView]? {
        if isLocked { return [lockScreenCoverView] }
        let modal: NSView?
        if let confirmationAlertView {
            modal = confirmationAlertView
        } else {
            modal = [problemSheet, makeCardSheet, importStatementSheet, anotherMacSheet, manageListsSheetView, alertWindowSheetController.view, orderWindowSheetController.view]
                .compactMap(\.self).last { !$0.isHidden }
        }
        guard let modal, let index = rootView.subviews.firstIndex(of: modal) else { return nil }
        return rootView.subviews[index...].filter { !$0.isHidden }
    }

    /// `Edit › Copy` outside a text field: the selected row, as text.
    @objc public func copy(_ sender: Any?) {
        Task { @MainActor in _ = await store.dispatchCommand(.copy) }
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == CommandId.copy.standardAction else { return true }
        return CommandRouter.find(.copy, in: store.menus())?.isEnabled ?? false
    }

    /// Popovers whose size depends on what they list, and the floating preview panel: they are placed again although the chrome of the window is the same.
    private var hasOverlayThatFollowsItsContent: Bool {
        watchlistPickerPopoverView != nil || addSymbolPopoverView != nil || chartIntervalPopoverView != nil || chartRangePopoverView != nil
            || !commandPalettePopover.isHidden || !bellPopoverController.view.isHidden || accountMenu.superview != nil
            || (store.overlays.isPeekOpen && store.overlays.isPeekFloating)
    }

    private func syncAccountMenu(isOpen: Bool) {
        let accounts = store.accountsOfLogin
        guard isOpen, !accounts.isEmpty else {
            accountMenu.hide()
            if isOpen { store.closePopover() }
            return
        }
        accountMenu.theme = theme
        accountMenu.show(
            rows: accounts.map { .item(KeelMenuView.Item(id: $0.text, title: $0.masked, isChecked: $0 == store.shownAccount)) },
            at: store.isToolbarVisible
                ? toolbarController.accountTitleAnchor(in: rootView)
                : hiddenToolbarTitle.convert(hiddenToolbarTitle.accountTitle.frame, to: rootView),
            in: rootView
        )
    }

    private func connectAccountMenu() {
        accountMenu.onDismiss = { [store] in store.closePopover() }
        accountMenu.onSelect = { [store] id in
            store.closePopover()
            guard let number = try? AccountNumber(id) else { return }
            Task { @MainActor in await store.changeAccount(to: number) }
        }
    }

    private func syncManageListsSheetOverlay(isVisible: Bool) {
        guard isVisible else {
            manageListsSheetView?.removeFromSuperview()
            manageListsSheetView = nil
            return
        }
        if let existing = manageListsSheetView {
            existing.theme = theme
            existing.reloadFromStore()
        } else {
            let sheet = ManageListsSheet(store: store, theme: theme)
            rootView.addSubview(sheet, positioned: .below, relativeTo: auxiliaryScrimView)
            manageListsSheetView = sheet
        }
    }

    private func syncAnotherMacSheet(id: String?) {
        let isExport = id == AnotherMac.exportSheetId
        if let existing = anotherMacSheet, isExport || id == AnotherMac.importSheetId, existing.isExport == isExport {
            existing.theme = theme
            existing.reload()
            return
        }
        anotherMacSheet?.removeFromSuperview()
        anotherMacSheet = nil
        guard isExport || id == AnotherMac.importSheetId else { return }
        let sheet = AnotherMacSheet(store: store, isExport: isExport, theme: theme)
        rootView.addSubview(sheet, positioned: .below, relativeTo: auxiliaryScrimView)
        anotherMacSheet = sheet
    }

    private func syncImportStatementSheet(isVisible: Bool) {
        guard isVisible else {
            importStatementSheet?.removeFromSuperview()
            importStatementSheet = nil
            return
        }
        if let existing = importStatementSheet {
            existing.theme = theme
            existing.reload()
        } else {
            let sheet = ImportStatementSheet(store: store, theme: theme)
            rootView.addSubview(sheet, positioned: .below, relativeTo: auxiliaryScrimView)
            importStatementSheet = sheet
        }
    }

    /// The web view of the cards exists only while this window is open (`A61`).
    private func syncMakeCardSheet(isVisible: Bool) {
        guard isVisible else {
            guard let sheet = makeCardSheet else { return }
            makeCardSheet = nil
            sheet.end()
            return
        }
        if let existing = makeCardSheet {
            existing.theme = theme
            existing.reload()
        } else {
            let sheet = MakeCardSheet(store: store, theme: theme)
            rootView.addSubview(sheet, positioned: .below, relativeTo: auxiliaryScrimView)
            makeCardSheet = sheet
        }
    }

    /// Behind the lock the sheet goes, and what was typed stays on the desk.
    private func syncProblemSheet(isOpen: Bool, isVisible: Bool) {
        guard isOpen, isVisible else {
            guard let sheet = problemSheet else { return }
            sheet.removeFromSuperview()
            problemSheet = nil
            if !isOpen, !store.isLocked { problemDesk.forget() }
            return
        }
        if let existing = problemSheet {
            existing.theme = theme
            existing.reload()
        } else {
            let sheet = ProblemSheet(store: store, desk: problemDesk, theme: theme)
            rootView.addSubview(sheet, positioned: .below, relativeTo: auxiliaryScrimView)
            problemSheet = sheet
        }
    }

    private func syncWatchlistAndChartPopovers(popover: PopoverOverlay?) {
        guard let popover else {
            watchlistPickerPopoverView?.removeFromSuperview()
            watchlistPickerPopoverView = nil
            addSymbolPopoverView?.removeFromSuperview()
            addSymbolPopoverView = nil
            chartIntervalPopoverView?.removeFromSuperview()
            chartIntervalPopoverView = nil
            chartRangePopoverView?.removeFromSuperview()
            chartRangePopoverView = nil
            return
        }

        if popover.id != WatchlistPickerPopoverViewModel.popoverId {
            watchlistPickerPopoverView?.removeFromSuperview()
            watchlistPickerPopoverView = nil
        }
        if popover.id != WatchlistAddResultsPopoverViewModel.popoverId {
            addSymbolPopoverView?.removeFromSuperview()
            addSymbolPopoverView = nil
        }
        if popover.id != TradeChartToolbarViewModel.intervalPopoverId {
            chartIntervalPopoverView?.removeFromSuperview()
            chartIntervalPopoverView = nil
        }
        if popover.id != TradeChartToolbarViewModel.rangePopoverId {
            chartRangePopoverView?.removeFromSuperview()
            chartRangePopoverView = nil
        }

        switch popover.id {
        case WatchlistPickerPopoverViewModel.popoverId:
            if let existing = watchlistPickerPopoverView {
                existing.theme = theme
                existing.isScannerSubmenuOpen = (store.overlays.contextMenu?.items.first?.id.hasPrefix("wl-scan:") == true)
                existing.reloadFromStore()
            } else {
                let picker = WatchlistPickerPopover(store: store, theme: theme)
                picker.isScannerSubmenuOpen = (store.overlays.contextMenu?.items.first?.id.hasPrefix("wl-scan:") == true)
                rootView.addSubview(picker, positioned: .below, relativeTo: lockScreenCoverView)
                watchlistPickerPopoverView = picker
            }

        case WatchlistAddResultsPopoverViewModel.popoverId:
            let activeListPane = store.isSidebarVisible
                ? sidebarViewController.listPaneView
                : tradePageViewController.listPaneView
            if let existing = addSymbolPopoverView {
                existing.theme = theme
                existing.reloadFromStore()
            } else {
                let addPop = AddSymbolPopover(store: store, theme: theme)
                rootView.addSubview(addPop, positioned: .below, relativeTo: lockScreenCoverView)
                addSymbolPopoverView = addPop
            }
            activeListPane.onArrowInAddField = { [weak self] step in self?.addSymbolPopoverView?.moveHighlight(delta: step) ?? false }
            activeListPane.onCommitInAddField = { [weak self] in
                guard let self else { return }
                self.store.pressReturnInAddField(pointedAt: self.addSymbolPopoverView?.pointedCandidateSymbol) {
                    await activeListPane.refreshAsyncState()
                }
            }

        case TradeChartToolbarViewModel.intervalPopoverId:
            tradePageViewController.chartToolbarView.layoutSubtreeIfNeeded()
            let overflowIds = tradePageViewController.chartToolbarView.currentLayoutPlan.calendarOverflowIds
            if let existing = chartIntervalPopoverView {
                existing.theme = theme
                existing.reloadFromStore(calendarOverflowIds: overflowIds)
            } else {
                let ivPop = ChartIntervalPopover(store: store, calendarOverflowIds: overflowIds, theme: theme)
                rootView.addSubview(ivPop, positioned: .below, relativeTo: lockScreenCoverView)
                chartIntervalPopoverView = ivPop
            }

        case TradeChartToolbarViewModel.rangePopoverId:
            if let existing = chartRangePopoverView {
                existing.theme = theme
                existing.reloadFromStore()
            } else {
                let rPop = ChartRangePopover(store: store, theme: theme)
                rootView.addSubview(rPop, positioned: .below, relativeTo: lockScreenCoverView)
                chartRangePopoverView = rPop
            }

        default:
            break
        }
    }

    /// Repositions Peek during an active title-bar drag without invalidating or laying out unrelated pages (`A235`).
    private func handlePeekPlacementChanged(becameFloating: Bool) {
        guard store.overlays.isPeekOpen else { return }
        if becameFloating {
            lastChromeLayoutKey?.isPeekFloating = store.overlays.isPeekFloating
            holdCancelWhenUncovered(isLocked: store.isLocked)
        }
        let buttonsH: CGFloat = store.isSidebarVisible ? HiddenToolbarTitleView.height : Self.windowButtonsHeight
        let toolbarH: CGFloat = store.isToolbarVisible ? KeelMetrics.toolbarHeight : buttonsH
        let nextFrame = peekContainerController.workspaceFrame(in: rootView.bounds, toolbarHeight: toolbarH)
        peekContainerController.applyDragPlacement(workspaceFrame: nextFrame, hostWindow: window)
    }

    /// While Keel does not ask, a click that was meant for what has just closed must not cancel the order that comes to light there.
    private func holdCancelWhenUncovered(isLocked: Bool) {
        let overlays = store.overlays
        let covers = [
            isLocked, overlays.confirmationAlert != nil, overlays.contextMenu != nil, overlays.openMenuId != nil, overlays.popover != nil,
            overlays.sheet != nil, overlays.isPeekMoreMenuOpen, alertsCoordinator.menus.isOpen, overlays.isPeekOpen && overlays.isPeekFloating
        ].count(where: \.self) + otherOpenWindows.count
        defer { coversOfPage = covers }
        guard covers < coversOfPage, store.isCancelAlertResting else { return }
        let end = store.clock.now.addingTimeInterval(PortfolioTableView.postMoveGuardInterval)
        portfolioPageViewController.tableView.cancelHeldUntil = end
        peekContainerController.commandBarView.cancelHeldUntil = end
    }

    private func syncConfirmationAlertOverlay(alert: ConfirmationAlertOverlay?) {
        guard let alert else {
            confirmationAlertView?.removeFromSuperview()
            confirmationAlertView = nil
            return
        }
        let alertView: KeelConfirmationAlertView
        if let existing = confirmationAlertView {
            if freezesConfirmationAlertOnceForTests {
                freezesConfirmationAlertOnceForTests = false
                return
            }
            existing.overlay = alert
            existing.theme = theme
            alertView = existing
        } else {
            let created = KeelConfirmationAlertView(
                overlay: alert,
                theme: theme,
                onSelectButton: { [weak self] buttonId, _ in
                    guard let self, let alertView = self.confirmationAlertView else { return }
                    let drawnId = alertView.drawnAlertId
                    guard let idx = alertView.overlay.buttons.firstIndex(where: { $0.id == buttonId }) else { return }
                    self.store.keyAnswers.answer {
                        await self.store.answerConfirmationAlert(id: drawnId, buttonIndex: idx)
                        await self.sidebarViewController.listPaneView.refreshAsyncState()
                        await self.tradePageViewController.listPaneView.refreshAsyncState()
                    }
                },
                onToggleSuppression: { [weak self] isOn in
                    guard let self, let alert = store.overlays.confirmationAlert, alert.id == confirmationAlertView?.overlay.id else { return }
                    store.setConfirmationAlertSuppression(isOn)
                }
            )
            rootView.addSubview(created, positioned: .below, relativeTo: lockScreenCoverView)
            confirmationAlertView = created
            alertView = created
        }
        if rootView.bounds.width > 0, rootView.bounds.height > 0 {
            if alertView.frame != rootView.bounds { alertView.frame = rootView.bounds }
            if !store.isLocked, let window, window.isVisible, !window.isMiniaturized, alertView.drawnAlertId != alert.id {
                alertView.displayWordsNowIfNeeded()
            }
        }
    }

    /// A menu that opens takes the keyboard, and gives it back when it closes.
    private func giveKeyboard(to menu: KeelMenuView?, after previous: KeelMenuView?) {
        guard menu !== previous, !alertsCoordinator.menus.isOpen else { return }
        if let menu {
            if previous == nil { ownerBehindMenu = window.map(KeelKeyboard.of)?.owner }
            menu.keyboardView.takeKeyboard()
        } else if previous != nil, let window, window.firstResponder === window {
            ownerBehindMenu?.takeKeyboard()
        }
    }

    /// The menu that is open: a section of the menu bar, or a right-click menu by its number.
    private enum ShownMenu: Equatable {
        case section(MenuSectionId)
        case context(Int)
    }

    /// A menu keeps its view, its highlighted line and its handler from its opening until it closes; the market moves on behind it.
    private func syncMenuAndTooltipOverlays() {
        let previousMenu = openMenuOverlayView
        var activeTheme = theme
        activeTheme.isWindowInactive = false

        let wanted: ShownMenu?
        if let openSectionId = store.overlays.openMenuId {
            wanted = .section(openSectionId)
        } else if store.overlays.contextMenu?.items.isEmpty == false {
            wanted = .context(store.openedMenuCount)
        } else {
            wanted = nil
        }

        if wanted != shownMenu || openMenuOverlayView == nil {
            openMenuOverlayView?.removeFromSuperview()
            openMenuOverlayView = makeOpenMenu(theme: activeTheme)
            shownMenu = wanted
            menuCover?.removeFromSuperview()
            menuCover = nil
            if let menu = openMenuOverlayView {
                let cover = MenuCoverView { [weak self] point in
                    guard let self else { return }
                    if store.overlays.openMenuId != nil { return store.setOpenMenu(nil) }
                    // The scanner presets belong to the popover of the lists: a click beside both closes both.
                    let isBesideLists = watchlistPickerPopoverView.map { $0.isScannerSubmenuOpen && $0.isBeside(point) } ?? false
                    store.presentContextMenu(nil)
                    if isBesideLists { store.closePopover() }
                }
                cover.frame = rootView.bounds
                cover.autoresizingMask = [.width, .height]
                rootView.addSubview(cover)
                rootView.addSubview(menu)
                menuCover = cover
            }
        } else if let menu = openMenuOverlayView {
            if menu.theme != activeTheme { menu.theme = activeTheme }
            // The commands of the menu bar are dimmed and ticked while it is open; the lines of a right-click menu stay.
            if case .section = wanted, let rows = makeOpenMenu(theme: activeTheme)?.rows, rows != menu.rows { menu.rows = rows }
        }

        if let tip = store.overlays.tooltip {
            if tooltipOverlayView == nil || tip != shownTooltip || tooltipOverlayView?.theme != activeTheme {
                tooltipOverlayView?.removeFromSuperview()
                let tipView = KeelTooltipView(overlay: tip, bounds: rootView.bounds, theme: activeTheme)
                rootView.addSubview(tipView)
                tooltipOverlayView = tipView
                shownTooltip = tip
            }
        } else {
            tooltipOverlayView?.removeFromSuperview()
            tooltipOverlayView = nil
        }

        // A08: the alert surfaces fill in their own menus (check marks, reasons, what a line does).
        alertsCoordinator.menus.adopt(openMenuOverlayView)
        // A submenu opens beside its line: the menu has its place before the next layout of the window.
        placeMenuAndTooltip(in: rootView.bounds)
        giveKeyboard(to: openMenuOverlayView, after: previousMenu)
    }

    private func makeOpenMenu(theme activeTheme: KeelTheme) -> KeelMenuView? {
        if let openSectionId = store.overlays.openMenuId,
           let section = store.menus().first(where: { $0.id == openSectionId }),
           !section.entries.isEmpty {
            let menuView = KeelMenuView(
                entries: section.entries,
                includeShortcuts: true,
                theme: activeTheme,
                localizer: store.localizer,
                onSelectCommand: { [weak self] cmdId in
                    guard let self else { return }
                    self.store.keyAnswers.answer {
                        _ = await self.store.dispatchCommand(cmdId)
                    }
                }
            )
            menuView.onDismiss = { [weak self] in
                self?.store.setOpenMenu(nil)
            }
            return menuView
        } else if let ctx = store.overlays.contextMenu, !ctx.items.isEmpty {
            let inSubmenus = ctx.items.flatMap { $0.submenu ?? [] }.filter { $0.title != "-" }
            let byId = Dictionary(uniqueKeysWithValues: (ctx.items + inSubmenus).map { ($0.id, $0) })
            let rows = TradeMenuSpecCodec.toMenuRows(ctx.items).map { row -> KeelMenuView.Row in
                guard case .item(let item) = row else { return row }
                let actionId = TradeMenuSpecCodec.actionIdentifier(from: item.id)
                guard actionId.hasPrefix("wl-moveMenu:") else { return row }
                let parts = actionId.dropFirst("wl-moveMenu:".count).split(separator: ":", maxSplits: 1)
                guard parts.count == 2 else { return row }
                let fromId = String(parts[0])
                let sym = String(parts[1])
                let subRows: [KeelMenuView.Row] = store.watchlists
                    .filter { $0.canEditSymbols && $0.id != fromId }
                    .map { dest in
                        .item(KeelMenuView.Item(
                            id: "wl-moveTo:\(fromId):\(dest.id):\(sym)",
                            title: dest.name
                        ))
                    }
                return .item(KeelMenuView.Item(
                    id: item.id,
                    title: item.title,
                    shortcutText: item.shortcutText,
                    isChecked: item.isChecked,
                    isEnabled: item.isEnabled && !subRows.isEmpty,
                    isDestructive: item.isDestructive,
                    hasSubmenu: true,
                    disabledReason: item.disabledReason,
                    submenuRows: subRows
                ))
            }
            let handler = store.contextMenuHandler
            let menuView = KeelMenuView(
                rows: rows,
                theme: activeTheme,
                onSelectItem: { [weak self] rawId in
                    guard let self else { return }
                    if let spec = byId[rawId] {
                        if handler?(spec) == true { return }
                        self.handleContextMenuItemSelected(spec)
                    } else if rawId.hasPrefix("wl-moveTo:") {
                        self.handleContextMenuItemSelected(ContextMenuItemSpec(id: rawId, title: ""))
                    }
                }
            )
            menuView.onDismiss = { [weak self] in
                self?.store.presentContextMenu(nil)
            }
            return menuView
        }
        return nil
    }

    static let secondsUntilSameSpotTakesClicks: TimeInterval = 0.6

    /// The upper edge of the window that belongs to its three buttons when the toolbar is hidden.
    private static let windowButtonsHeight: CGFloat = KeelMetrics.toolbarHeight

    /// Docked preview stands over the page without narrowing it or crowding out the sidebar (`A225` Part 2).
    private func updateRoomForSidebar() {
        store.setSidebarCrowdedOut(false)
    }

    private func layoutWorkspace() {
        let bounds = rootView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        unlockedWorkspaceLayer.frame = bounds
        lockScreenCoverView.frame = bounds

        // Without the toolbar and the sidebar the close button and its neighbors would lie on the page.
        let buttonsH: CGFloat = store.isSidebarVisible ? HiddenToolbarTitleView.height : Self.windowButtonsHeight
        let toolbarH: CGFloat = store.isToolbarVisible ? KeelMetrics.toolbarHeight : buttonsH
        toolbarController.sidebarWidth = sidebarWidth
        toolbarController.toolbarView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: KeelMetrics.toolbarHeight)

        let showOffscreenControls = (window == nil || OffscreenRenderer.isRenderingOffscreen)
        offscreenWindowControlsView.isHidden = !showOffscreenControls
        offscreenWindowControlsView.frame = WindowHeadChrome.threeButtonsFrame

        if bounds.width != lastSidebarLayoutWidth {
            lastSidebarLayoutWidth = bounds.width
            if sidebarFold.isMoving {
                sidebarFold.stop()
                sidebarWidth = clampedSidebarWidth(CGFloat(store.watchlistUIState.sidebarWidth))
            }
        }
        let sideVisible = store.isSidebarVisible
        let resolvedSideW: CGFloat
        if sideVisible {
            let desired = (draggingSidebarWidth != nil || sidebarFold.isMoving)
                ? sidebarWidth
                : CGFloat(store.watchlistUIState.sidebarWidth)
            resolvedSideW = clampedSidebarWidth(desired)
            if draggingSidebarWidth == nil && !sidebarFold.isMoving && resolvedSideW != sidebarWidth {
                sidebarWidth = resolvedSideW
                toolbarController.sidebarWidth = resolvedSideW
            }
        } else {
            resolvedSideW = 0
        }

        if sideVisible {
            sidebarViewController.view.frame = CGRect(x: 0, y: 0, width: resolvedSideW, height: bounds.height)
            let stripW = KeelSplitDividerView.stripThickness
            sidebarResizeHandleView.frame = CGRect(x: resolvedSideW - stripW * 0.5, y: toolbarH, width: stripW, height: max(0, bounds.height - toolbarH))
        }

        // Docked Peek covers the page directly without narrowing or re-laying out the content column (`A225` Part 2).
        let contentX = store.isSidebarCrowdedOut ? 0 : resolvedSideW
        let contentW = max(0, bounds.width - contentX)
        sidebarCoverView.frame = CGRect(x: resolvedSideW + 3, y: toolbarH, width: max(0, bounds.width - resolvedSideW - 3), height: bounds.height)
        hiddenToolbarTitle.frame = CGRect(x: contentX, y: 0, width: contentW, height: buttonsH)
        hiddenToolbarTitle.leadingRoom = resolvedSideW > 0 ? resolvedSideW - contentX + 12 : 96
        let contentY = toolbarH
        let contentH = max(0, bounds.height - contentY)
        contentColumnView.frame = CGRect(x: contentX, y: contentY, width: contentW, height: contentH)

        let stripH: CGFloat = store.settings.showMarketStrip ? MarketStripView.barHeight : 0
        marketStripView.frame = CGRect(x: 0, y: 0, width: contentW, height: stripH)

        let pageY = stripH
        let pageFrame = CGRect(x: 0, y: pageY, width: contentW, height: max(0, contentH - pageY))
        pageContainerView.frame = pageFrame

        let pageLocalBounds = pageContainerView.bounds
        portfolioPageViewController.view.frame = pageLocalBounds
        tradePageViewController.view.frame = pageLocalBounds
        chartsPageViewController.view.frame = pageLocalBounds
        historyPageViewController.view.frame = pageLocalBounds
        notificationsPageViewController.view.frame = pageLocalBounds

        if store.overlays.isPeekOpen {
            peekContainerController.view.frame = peekContainerController.workspaceFrame(
                in: bounds,
                toolbarHeight: toolbarH
            )
            peekContainerController.syncLiveFloatingWindowIfApplicable(hostWindow: window)
        } else {
            peekContainerController.syncLiveFloatingWindowIfApplicable(hostWindow: window)
        }

        // Sheets & Confirmation Alerts
        orderWindowSheetController.view.frame = bounds
        alertWindowSheetController.view.frame = bounds
        manageListsSheetView?.frame = bounds
        importStatementSheet?.frame = bounds
        anotherMacSheet?.frame = bounds
        problemSheet?.frame = bounds
        makeCardSheet?.frame = bounds
        confirmationAlertView?.frame = bounds

        // Auxiliary Window Cards (`Settings`, `Shortcuts`)
        auxiliaryScrimView.frame = bounds
        if auxiliaryWindows == nil {
            centerCard(settingsWindowController.embeddedCardView, size: SettingsWindowController.preferredWindowSize, in: bounds)
            centerCard(shortcutsWindowController.embeddedCardView, size: ShortcutsWindowController.preferredWindowSize, in: bounds)
        }

        // Popovers
        if !commandPalettePopover.isHidden {
            // With the toolbar hidden too: where its field would be.
            toolbarController.toolbarView.layoutSubtreeIfNeeded()
            let anchor = toolbarController.searchFieldAnchor(in: rootView)
            commandPalettePopover.place(at: anchor, within: bounds)
        }

        if !bellPopoverController.view.isHidden {
            let liveAnchor: CGRect?
            if isBellAnchoredToTradeAlerts, store.navigation.page == .trade {
                tradePageViewController.view.layoutSubtreeIfNeeded()
                liveAnchor = tradePageViewController.quoteHeaderView.alertCountButtonAnchor(in: rootView)
            } else {
                toolbarController.toolbarView.layoutSubtreeIfNeeded()
                liveAnchor = toolbarController.bellButtonAnchor(in: rootView)
            }
            let anchor = liveAnchor.flatMap { $0.isEmpty ? nil : $0 }
                ?? store.overlays.popover?.anchor.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
                ?? toolbarController.bellButtonAnchor(in: rootView)
            bellPopoverController.place(at: anchor, within: bounds)
        }

        if accountMenu.superview != nil { syncAccountMenu(isOpen: true) }

        if let pickerPop = watchlistPickerPopoverView {
            let activeListPane = store.isSidebarVisible
                ? sidebarViewController.listPaneView
                : tradePageViewController.listPaneView
            activeListPane.layoutSubtreeIfNeeded()
            let live = activeListPane.titleAnchorInRoot(rootView)
            let anchor = live.isEmpty
                ? (store.overlays.popover?.anchor.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? live)
                : live
            pickerPop.place(at: anchor, within: bounds)
        }

        if let addPop = addSymbolPopoverView {
            let activeListPane = store.isSidebarVisible
                ? sidebarViewController.listPaneView
                : tradePageViewController.listPaneView
            activeListPane.layoutSubtreeIfNeeded()
            let live = activeListPane.addFieldAnchorInRoot(rootView)
            let anchor = live.isEmpty
                ? (store.overlays.popover?.anchor.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? live)
                : live
            addPop.place(at: anchor, within: bounds)
        }

        if let ivPop = chartIntervalPopoverView {
            tradePageViewController.view.layoutSubtreeIfNeeded()
            let overflowIds = tradePageViewController.chartToolbarView.currentLayoutPlan.calendarOverflowIds
            if ivPop.calendarOverflowIds != overflowIds {
                ivPop.reloadFromStore(calendarOverflowIds: overflowIds)
            }
            let live = tradePageViewController.chartToolbarView.moreButtonAnchorInRoot(rootView)
            let anchor = live.isEmpty
                ? (store.overlays.popover?.anchor.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? live)
                : live
            ivPop.place(at: anchor, within: bounds)
        }

        if let rPop = chartRangePopoverView {
            tradePageViewController.view.layoutSubtreeIfNeeded()
            if tradePageViewController.chartToolbarView.currentLayoutPlan.isRangeCollapsed {
                rPop.isHidden = false
                let live = tradePageViewController.chartToolbarView.rangeButtonAnchorInRoot(rootView)
                let anchor = live.isEmpty
                    ? (store.overlays.popover?.anchor.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? live)
                    : live
                rPop.place(at: anchor, within: bounds)
            } else {
                rPop.isHidden = true
                scheduleCloseRangePopoverAfterLayout()
            }
        }

        placeMenuAndTooltip(in: bounds)
    }

    private func scheduleCloseRangePopoverAfterLayout() {
        guard !pendingRangePopoverClose else { return }
        pendingRangePopoverClose = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.pendingRangePopoverClose = false
            if self.store.overlays.popover?.id == TradeChartToolbarViewModel.rangePopoverId,
               !self.tradePageViewController.chartToolbarView.currentLayoutPlan.isRangeCollapsed {
                self.store.closePopover()
            }
        }
    }

    private func handleChartToolbarLayoutChanged(_ plan: ChartBarLayoutPlan) {
        if let ivPop = chartIntervalPopoverView {
            if ivPop.calendarOverflowIds != plan.calendarOverflowIds {
                ivPop.reloadFromStore(calendarOverflowIds: plan.calendarOverflowIds)
            }
            let live = tradePageViewController.chartToolbarView.moreButtonAnchorInRoot(rootView)
            if !live.isEmpty, rootView.bounds.width > 0, rootView.bounds.height > 0 {
                ivPop.place(at: live, within: rootView.bounds)
            }
        }
        if let rPop = chartRangePopoverView {
            if !plan.isRangeCollapsed {
                rPop.isHidden = true
                scheduleCloseRangePopoverAfterLayout()
            } else {
                rPop.isHidden = false
                let live = tradePageViewController.chartToolbarView.rangeButtonAnchorInRoot(rootView)
                if !live.isEmpty, rootView.bounds.width > 0, rootView.bounds.height > 0 {
                    rPop.place(at: live, within: rootView.bounds)
                }
            }
        }
    }

    /// Open Menu / Context Menu & Tooltip
    private func placeMenuAndTooltip(in bounds: CGRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let menuView = openMenuOverlayView {
            let size = menuView.intrinsicContentSize
            if let openId = store.overlays.openMenuId {
                let menuX = Self.menuBarAnchorX(for: openId)
                menuView.frame = CGRect(
                    x: min(max(8, menuX), max(8, bounds.width - size.width - 8)),
                    y: 6,
                    width: size.width,
                    height: size.height
                )
            } else if let ctx = store.overlays.contextMenu {
                let placed = KeelPlacement.place(
                    anchor: CGRect(x: ctx.x, y: ctx.y, width: 1, height: 1),
                    size: size,
                    preferredSide: .bottom,
                    alignment: .start,
                    gap: 1,
                    bounds: bounds.insetBy(dx: 8, dy: 8)
                )
                menuView.frame = placed.frame
            }
        }

        if let tipView = tooltipOverlayView, let tip = store.overlays.tooltip {
            _ = tipView.place(at: tip.anchor, bounds: bounds.insetBy(dx: 8, dy: 8))
        }
    }

    private func centerCard(_ card: NSView, size: CGSize, in bounds: CGRect) {
        let w = min(size.width, max(200, bounds.width - 32))
        let h = min(size.height, max(160, bounds.height - 48))
        card.frame = CGRect(
            x: ((bounds.width - w) * 0.5).rounded(),
            y: ((bounds.height - h) * 0.5).rounded(),
            width: w,
            height: h
        )
    }

    private func handleContextMenuItemSelected(_ spec: ContextMenuItemSpec) {
        store.presentContextMenu(nil)
        sidebarViewController.listPaneView.contextMenuHighlightedSymbol = nil
        tradePageViewController.listPaneView.contextMenuHighlightedSymbol = nil

        if let cmdId = spec.commandId {
            Task { @MainActor in
                _ = await store.dispatchCommand(cmdId)
            }
            return
        }

        let actionId = TradeMenuSpecCodec.actionIdentifier(from: spec.id)
        Task { @MainActor in
            if actionId.hasPrefix("wl-hide:") {
                let id = String(actionId.dropFirst("wl-hide:".count))
                await store.setWatchlistHidden(id: id, isHidden: true)
            } else if actionId.hasPrefix("wl-ren:") {
                let id = String(actionId.dropFirst("wl-ren:".count))
                await store.beginWatchlistTitleRename(listId: id)
            } else if actionId.hasPrefix("wl-del:") {
                let id = String(actionId.dropFirst("wl-del:".count))
                _ = await store.requestDeleteWatchlist(id: id)
            } else if actionId.hasPrefix("wl-scan:") {
                let code = String(actionId.dropFirst("wl-scan:".count))
                if let preset = WatchlistScannerPreset(rawValue: code) {
                    _ = await store.createWatchlistScanner(preset: preset)
                }
            } else if actionId == "wl-resetCols" {
                await store.resetAllWatchlistColumns()
            } else if actionId.hasPrefix("wl-openCharts:") {
                let sym = String(actionId.dropFirst("wl-openCharts:".count))
                await store.selectSymbol(sym, page: .charts, tradeSubView: nil)
            } else if actionId.hasPrefix("wl-chain:") {
                let sym = String(actionId.dropFirst("wl-chain:".count))
                await store.selectSymbol(sym, page: .trade, tradeSubView: .optionChain)
            } else if actionId.hasPrefix("wl-buy:") {
                let sym = String(actionId.dropFirst("wl-buy:".count))
                _ = store.openOrderTicket(symbol: sym, side: .buy)
            } else if actionId.hasPrefix("wl-sell:") {
                let sym = String(actionId.dropFirst("wl-sell:".count))
                _ = store.openOrderTicket(symbol: sym, side: .sell)
            } else if actionId.hasPrefix("wl-alert:") {
                let sym = String(actionId.dropFirst("wl-alert:".count))
                store.openSheet("alertwin", argument: sym)
            } else if actionId.hasPrefix("wl-moveTo:") {
                let parts = actionId.dropFirst("wl-moveTo:".count).split(separator: ":", maxSplits: 2)
                if parts.count == 3 {
                    await store.moveSymbol(String(parts[2]), fromWatchlist: String(parts[0]), toWatchlist: String(parts[1]))
                }
            } else if actionId.hasPrefix("wl-remove:") {
                let parts = actionId.dropFirst("wl-remove:".count).split(separator: ":")
                if parts.count == 2 {
                    await store.removeSymbol(String(parts[1]), fromWatchlist: String(parts[0]))
                }
            } else if actionId.hasPrefix("ch-ma:") {
                if let p = Int(actionId.dropFirst("ch-ma:".count)) {
                    await store.toggleTradeChartMovingAverage(p)
                }
            } else if actionId == "ch-vol" {
                store.setTradeChartShowVolume(!store.tradeChartState.showVolume)
            } else if actionId == "ch-ext" {
                store.setTradeChartExtendedHours(!store.tradeChartState.showExtendedHours)
            } else if actionId == "ch-vap" {
                _ = await store.dispatchCommand(.vap)
            } else if actionId.hasPrefix("ch-meas:") {
                let raw = String(actionId.dropFirst("ch-meas:".count))
                if let kind = MeasureKind(rawValue: raw) {
                    store.setTradeChartTool(.measure(kind))
                }
            } else if actionId.hasPrefix("ch-pat:") {
                let raw = String(actionId.dropFirst("ch-pat:".count))
                if let kind = PatternKind(rawValue: raw) {
                    store.setTradeChartTool(.pattern(kind))
                }
            } else if actionId.hasPrefix("ch-alertAt:") {
                let pxStr = String(actionId.dropFirst("ch-alertAt:".count)).replacingOccurrences(of: ",", with: "")
                if let px = Double(pxStr) {
                    _ = await store.createInstantPriceAlert(atRawPrice: px)
                }
            } else if actionId == "ch-zoomIn" {
                store.zoomTradeChart(by: 1)
            } else if actionId == "ch-zoomOut" {
                store.zoomTradeChart(by: -1)
            } else if actionId == "ch-ext" {
                store.setTradeChartExtendedHours(!store.tradeChartState.showExtendedHours)
            } else if actionId == "ch-unpin" {
                store.unpinTradeChartBar()
            }
        }
    }

    private static func menuBarAnchorX(for section: MenuSectionId) -> CGFloat {
        switch section {
        case .keel: return 8
        case .file: return 50
        case .edit: return 86
        case .view: return 124
        case .trade: return 168
        case .window: return 216
        case .help: return 278
        case .simulate: return 320
        }
    }
}

// MARK: - Keys (A25)

extension MainWindowController: KeyRouterOwner {
    var lockDialogForKeys: NSView? { lockScreenCoverView.resetDialog }

    var openMenuForKeys: KeelMenuView? {
        openMenuOverlayView?.keyboardView ?? peekContainerController.alertIntervalMenuView?.keyboardView
    }

    var questionForKeys: KeelConfirmationAlertView? { confirmationAlertView }

    /// Everything that opens over the page is a view of the root above the workspace; the last one lies on top.
    var topSurfaceForKeys: NSView? {
        guard let page = rootView.subviews.firstIndex(of: unlockedWorkspaceLayer) else { return nil }
        return rootView.subviews[(page + 1)...].last { view in
            !view.isHidden && view !== lockScreenCoverView && view !== confirmationAlertView && view !== openMenuOverlayView
                && !(view is KeelTooltipView)
        }
    }

    func isOnPageForKeys(_ view: NSView) -> Bool {
        view.isDescendant(of: portfolioPageViewController.view) || view.isDescendant(of: peekContainerController.view)
    }

    var pageViewForKeys: NSView? {
        let navigation = store.navigation
        switch navigation.page {
        case .portfolio:
            return navigation.portfolioDisplayMode == .gallery
                ? portfolioPageViewController.galleryView
                : portfolioPageViewController.tableView.activeNSTableView
        case .trade:
            guard navigation.tradeSubView == .chart else { return nil }
            if navigation.tradeDisplayMode == .gallery { return tradePageViewController.galleryView.tilesView }
            if store.overlays.isPeekOpen {
                return store.settings.showSidebar || store.isSidebarCrowdedOut ? sidebarViewController.listPaneView : tradePageViewController.listPaneView
            }
            return tradePageViewController.chartCanvasView
        case .charts:
            return chartsPageViewController.gridView
        case .history:
            return historyPageViewController.mainView
        case .notifications:
            return nil
        }
    }

    var menuBarForKeys: NSMenu? { menuBar?() ?? NSApp.mainMenu }

    func answerLockKey(_ key: KeyInputEvent) { lockScreenCoverView.takeKey(key) }

    func answerPageKey(_ key: KeyInputEvent) async { _ = await handleKeyInput(key) }
}

// MARK: - Internal Supporting Views

@MainActor
private final class WorkspaceRootContainerView: KeelGroundView, KeelThemeable, KeelPointerCovering {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var onResize: (() -> Void)?
    var onLayout: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onUserActivity: (() -> Void)?

    let pointerCover = KeelPointerCover()

    /// What VoiceOver and the pointer can reach while a sheet, a question or the lock screen covers the rest; nil when all of
    /// it is free.
    var reachableSurfaces: [NSView]? {
        didSet {
            if oldValue?.map(ObjectIdentifier.init) != reachableSurfaces?.map(ObjectIdentifier.init) {
                pointerCover.reachable = reachableSurfaces
                NSAccessibility.post(element: self, notification: .layoutChanged)
            }
        }
    }

    override func accessibilityChildren() -> [Any]? {
        guard let reachableSurfaces else { return super.accessibilityChildren() }
        return NSAccessibility.unignoredChildren(from: reachableSurfaces)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        // AppKit asks on the main thread, but does not say so in the type.
        nonisolated(unsafe) var covered: Any?
        let isCovered = MainActor.assumeIsolated {
            guard let reachableSurfaces else { return false }
            covered = reachableSurfaces.last { $0.accessibilityFrame().contains(point) }?.accessibilityHitTest(point) ?? self
            return true
        }
        return isCovered ? covered : super.accessibilityHitTest(point)
    }

    init(frame: CGRect, theme: KeelTheme) {
        self.theme = theme
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onResize?()
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func mouseDown(with event: NSEvent) {
        onUserActivity?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onUserActivity?()
        super.rightMouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        onUserActivity?()
        super.otherMouseDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        onUserActivity?()
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        // Tab is the window's: it goes to the next control.
        if event.keyCode == 48 || onKeyDown?(event) != true { super.keyDown(with: event) }
    }

    override var ground: NSColor { theme.background }
}

/// Draws macOS 27 `14 × 14` window controls at `x = 19, 42, 65, y = 19` strictly during off-screen snapshot rendering (`MACOS27-MEASURED.md` §1 & §7).
@MainActor
private final class OffscreenTrafficLightsView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        WindowHeadChrome.drawTrafficLights(at: .zero, isInactive: theme.isWindowInactive, theme: theme)
    }
}

/// Lies between an open menu and the window. A click beside a menu closes it and does nothing else, as macOS does it.
private final class MenuCoverView: KeelFlippedView {
    /// With the place of the click in the window.
    private let onClick: (CGPoint) -> Void

    init(onClick: @escaping (CGPoint) -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) { onClick(event.locationInWindow) }
    override func rightMouseDown(with event: NSEvent) { onClick(event.locationInWindow) }
    override func otherMouseDown(with event: NSEvent) { onClick(event.locationInWindow) }
    override func scrollWheel(with event: NSEvent) {}
}
