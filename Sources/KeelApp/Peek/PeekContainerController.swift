import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `520 pt` opaque Space Quick Look (`Peek`) preview panel controller across all 11 kinds (`PLAN.md` A05, `PANEL.md` v2.3).
///
/// Hosts:
/// - `PeekHeaderAndTabsView` (Regions 1, 2, 3: Title Bar, Head, Tab Row + `R2` drag-to-float & double-click home);
/// - `PeekStageCanvasView` (Region 4a: `504 × 232` `qp-well` plot, `24 pt` Bézier leader rail, markers, payoff/day/multi-series);
/// - `PeekOverviewLowerView` & `PeekDetailsScrollView` (Region 4b & `Details`: 2-col facts, Kind 2 `Time left` strip, Kind 11 `Several` table, `QP.coverage`);
/// - `PeekBookAndNewsView` (`Book` 8-level ladder + 15-print tape & `News` 6 headlines);
/// - `PeekCommandBarView` + `KeelMenuView` `More` overflow menu (Regions 5 & 6: capsule commands with key caps & consequence footer);
/// - `PeekFloatingPanel` (`NSPanel`) for live interactive window detachment (`R2`), while rendering off-screen in `workspaceRootView`
///   during tests and `--snapshot` runs so zero windows ever appear on the owner's screen (`RULES.md` Rule 15).
@MainActor
public final class PeekContainerController: NSViewController {
    public static let dockedWidth: CGFloat = KeelMetrics.peekPanelWidth
    /// Title bar height follows `KeelPanelCloseButton.headHeight` (52 pt), which `PeekPanelMetrics.titleBarHeight` shares (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
    private static let titleBarHeightGrowth: CGFloat = PeekHeaderAndTabsView.titleBarHeight - CGFloat(PeekPanelMetrics.titleBarHeight)
    public static let floatingHeight: CGFloat = CGFloat(PeekPanelMetrics.referenceHeightWithFoot) + titleBarHeightGrowth

    public let store: KeelStore
    /// Using the preview while it is a window of its own.
    public var onUserActivity: (() -> Void)?

    public var theme: KeelTheme {
        didSet {
            let cardTheme = theme.onChoiceSurface
            rootHostView.theme = theme
            cardView.theme = cardTheme
            shadowView.theme = theme
            headerAndTabsView.theme = cardTheme
            stageCanvasView.theme = cardTheme
            overviewLowerView.theme = cardTheme
            bookAndNewsView.theme = cardTheme
            detailsScrollView.theme = cardTheme
            alertPreviewView.theme = cardTheme
            commandBarView.theme = cardTheme
            moreMenuView?.theme = theme
            alertIntervalMenuView?.theme = theme
            rootHostView.needsDisplay = true
        }
    }

    public private(set) var viewModel: PeekPanelViewModel

    public let cardView: PeekCardSurfaceView
    private let shadowView: PeekCardShadowView
    public let headerAndTabsView: PeekHeaderAndTabsView
    public let stageCanvasView: PeekStageCanvasView
    public let overviewLowerView: PeekOverviewLowerView
    public let bookAndNewsView: PeekBookAndNewsView
    public let detailsScrollView: PeekDetailsScrollView
    public let alertPreviewView: PeekAlertPreviewView
    public let commandBarView: PeekCommandBarView

    public private(set) var moreMenuView: KeelMenuView?
    private var moreMenuTarget: PeekResolvedTarget?
    public private(set) var alertIntervalMenuView: KeelMenuView?
    public private(set) var floatingPanel: PeekFloatingPanel?
    var windowOrder = WindowOrderSystem.live()
    var onBeforeLock: (@MainActor () -> Void)?
    var menuBarForKeys: (@MainActor () -> NSMenu?)?

    private let rootHostView: PeekRootHostView
    private let bodyContainerView = KeelFlippedView()
    private let overviewContainerView = KeelFlippedView()
    /// The middle of the panel; it scrolls when the window is too low for all of it (`PLAN.md` A30). `Details` and the news
    /// scroll by themselves.
    let middleScrollView = KeelScrollView()
    private let middleView = KeelFlippedView()
    /// What the middle shows: another row or tab begins at its top.
    private var middleContent: MiddleContent?

    private struct MiddleContent: Equatable {
        let target: PeekResolvedTarget
        let tab: PeekTabId
    }

    private var observerToken: UUID?
    private var isSyncingStore = false
    /// Idle task that creates the empty off-screen `PeekFloatingPanel` ahead of a drag without attaching it (`A235`).
    private var panelPrepareTask: Task<Void, Never>?
    /// True between `mouseDown` on a docked title bar and either detaching (> 3 pt) or releasing without dragging (`A235`).
    private var isHoldingCardInPanelForTitleDrag = false
    /// Keeps the last picture while the next row's values are on their way.
    private let continuity = PeekPanelContinuity()
    private var continuityTask: Task<Void, Never>?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let initialVM = store.peekPanelViewModel()
        self.viewModel = initialVM
        let loc = store.localizer

        let cardTheme = theme.onChoiceSurface
        self.rootHostView = PeekRootHostView(theme: theme)
        self.cardView = PeekCardSurfaceView(theme: cardTheme)
        self.shadowView = PeekCardShadowView(theme: theme)
        self.headerAndTabsView = PeekHeaderAndTabsView(
            titleBar: initialVM.titleBar,
            head: initialVM.head,
            tabRow: initialVM.tabRow,
            localizer: loc,
            theme: cardTheme
        )
        self.stageCanvasView = PeekStageCanvasView(stage: initialVM.stage, theme: cardTheme)
        self.overviewLowerView = PeekOverviewLowerView(
            optionTimeLeftStrip: initialVM.optionTimeLeftStrip,
            facts: initialVM.overviewFacts,
            severalTable: initialVM.severalTable,
            localizer: loc,
            theme: cardTheme
        )
        self.bookAndNewsView = PeekBookAndNewsView(
            mode: initialVM.isNewsVisible ? .news : .book,
            bookTab: initialVM.bookTab,
            newsItems: initialVM.newsItems,
            newsSourceCaption: initialVM.newsSourceCaption,
            openNewsArticle: initialVM.openNewsArticle,
            localizer: loc,
            theme: cardTheme
        )
        self.detailsScrollView = PeekDetailsScrollView(
            groups: initialVM.detailGroups,
            localizer: loc,
            theme: cardTheme
        )
        self.alertPreviewView = PeekAlertPreviewView(theme: cardTheme)
        self.commandBarView = PeekCommandBarView(
            commandBar: initialVM.commandBar,
            footer: initialVM.footer,
            localizer: loc,
            theme: cardTheme,
            clock: store.clock,
            target: initialVM.target
        )

        super.init(nibName: nil, bundle: nil)

        assembleHierarchy()
        wireInteractions()
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let open = !store.isLocked && store.overlays.isPeekOpen
            // An attached floating panel hears of everything also while the main window is covered (e.g. behind a Charts window),
            // and an attached panel always hears of closing or locking so the lock takes it away.
            let isAttached = self?.floatingPanel.flatMap { self?.windowOrder.childWindowParent($0) } != nil
            return (open && store.isMainWindowSeen) || (isAttached && (store.overlays.isPeekFloating || !open || store.isLocked))
        }, restsWithMainWindow: false) { [weak self] in
            self?.syncFromStore()
        }
        if store.overlays.isPeekOpen {
            syncFromStore()
        }
    }

    /// Asks for what the open tab shows and gives everything back when the panel cannot be seen.
    private func syncNeeds() {
        store.updatePeekMarketNeeds()
        if store.peekState.preferredTab == .details || store.peekState.fillQuoteAskedFor != nil {
            Task { [store] in await store.loadPeekFillQuote() }
        }
    }

    /// The values of the next row may be slow or never come: then its own panel, with `—`, takes over.
    private func watchContinuity() {
        guard let deadline = continuity.waitsUntil else {
            continuityTask?.cancel()
            continuityTask = nil
            return
        }
        guard continuityTask == nil else { return }
        continuityTask = Task { @MainActor [weak self, clock = store.clock] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled, let self else { return }
            self.continuityTask = nil
            self.syncFromStore()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = rootHostView
    }

    /// Exact card height (`596 pt` with footer, `568 pt` without footer; invariant across all tabs of a kind per `PANEL.md` R9).
    public var preferredPanelHeight: CGFloat {
        CGFloat(viewModel.panelHeight) + Self.titleBarHeightGrowth
    }

    /// The height that the card gets: in a low window less than it would like to have.
    var fittedPanelHeight: CGFloat {
        if store.overlays.isPeekFloating {
            return min(preferredPanelHeight, CGFloat(currentWorkspaceSize().height - viewModel.layout.panelRect.y) - 8)
        }
        let room = rootHostView.bounds.height
        return room > 0 ? min(preferredPanelHeight, room) : preferredPanelHeight
    }

    /// Computes the workspace frame (in `workspaceBounds` top-left flipped coordinates) for `PeekContainerController.view`,
    /// preserving the docked `520 pt` home slot (`R1`) or the clamped floating drag origin (`R2`).
    public func workspaceFrame(
        in workspaceBounds: CGRect,
        toolbarHeight: CGFloat
    ) -> CGRect {
        let gutter: CGFloat = CGFloat(PeekPanelMetrics.dockedGutter)
        if !store.overlays.isPeekFloating {
            return CGRect(
                x: workspaceBounds.width - Self.dockedWidth - gutter,
                y: toolbarHeight + gutter,
                width: Self.dockedWidth,
                height: max(180.0, workspaceBounds.height - toolbarHeight - gutter * 2.0)
            )
        }
        let vm = store.peekPanelViewModel(
            windowWidth: Double(workspaceBounds.width),
            windowHeight: Double(workspaceBounds.height)
        )
        let rect = vm.layout.panelRect
        let height = min(
            CGFloat(PeekPanelMetrics.maxPanelHeight),
            CGFloat(rect.height) + Self.titleBarHeightGrowth,
            max(180.0, workspaceBounds.height - CGFloat(rect.y) - 8.0)
        )
        // The shadow falls outside of this frame (`PeekCardShadowView`).
        return CGRect(x: CGFloat(rect.x), y: CGFloat(rect.y), width: CGFloat(rect.width), height: height)
    }

    /// Creates or returns the detached `PeekFloatingPanel` (`NSPanel`, never ordered on screen in headless mode per Rule 15).
    @discardableResult
    public func ensureFloatingPanel(inHostWindow hostWindow: NSWindow? = nil) -> PeekFloatingPanel {
        let layoutOrigin = CGPoint(x: CGFloat(viewModel.layout.panelRect.x), y: CGFloat(viewModel.layout.panelRect.y))
        let origin: CGPoint = if !store.overlays.isPeekFloating,
                                 rootHostView.superview != nil,
                                 rootHostView.frame.width > 0,
                                 abs(rootHostView.frame.minX - layoutOrigin.x) <= 1.0 {
            rootHostView.frame.origin
        } else {
            layoutOrigin
        }
        let rect = CGRect(
            x: origin.x,
            y: origin.y,
            width: Self.dockedWidth,
            height: fittedPanelHeight
        )
        let panel: PeekFloatingPanel
        if let existing = floatingPanel {
            panel = existing
        } else {
            let shouldDefer = hostWindow == nil || !windowOrder.canOrderWindows()
            let created = PeekFloatingPanel(contentRect: rect, defer: shouldDefer)
            created.contentView?.wantsLayer = true
            created.onUserActivity = { [weak self] in self?.onUserActivity?() }
            created.heldReturn = store.heldReturn
            created.keyAnswers = store.keyAnswers
            created.postPinKeyGuard = store.postPinKeyGuard
            created.menuBarForKeys = { [weak self] in self?.menuBarForKeys?() }
            created.onDoubleClickHome = { [weak self] in
                self?.store.dockPeekHome()
            }
            floatingPanel = created
            panel = created
        }

        let targetAppearance = AppearanceAndAccessibilityApplier.resolveAppearance(
            for: store.settings.theme,
            increaseContrast: theme.increaseContrast
        )
        if panel.appearance?.name != targetAppearance?.name {
            panel.appearance = targetAppearance
        }
        if let hostWindow {
            panel.syncPlacement(workspacePanelRect: rect, inHostWindow: hostWindow)
        } else {
            let targetSize = NSSize(width: Self.dockedWidth, height: fittedPanelHeight)
            if panel.contentLayoutRect.size != targetSize {
                panel.setContentSize(targetSize)
            }
        }
        return panel
    }

    /// Creates the off-screen `PeekFloatingPanel` itself while idle after Peek opens, without attaching it or moving
    /// the docked card out of the main window, so pressing the title bar does not pay panel creation (`A235`).
    private func prepareFloatingPanelOffscreenIfNeeded(hostWindow: NSWindow?) {
        guard floatingPanel == nil,
              panelPrepareTask == nil,
              isUnobstructed,
              let liveHost = hostWindow,
              windowOrder.isVisible(liveHost),
              windowOrder.canOrderWindows() else { return }
        panelPrepareTask = Task { @MainActor [weak self, weak liveHost] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            self.panelPrepareTask = nil
            guard self.floatingPanel == nil,
                  self.isUnobstructed,
                  let liveHost,
                  self.windowOrder.isVisible(liveHost),
                  self.windowOrder.canOrderWindows() else { return }
            _ = self.ensureFloatingPanel(inHostWindow: liveHost)
        }
    }

    /// Applies a floating-origin update during an active title-bar drag without rebuilding view models,
    /// re-laying out unrelated pages, or redrawing the card (`A235`).
    func applyDragPlacement(workspaceFrame: CGRect, hostWindow: NSWindow?) {
        if store.overlays.isPeekFloating {
            isHoldingCardInPanelForTitleDrag = false
        }
        let ws = currentWorkspaceSize()
        let nextVM = store.peekPanelViewModel(windowWidth: ws.width, windowHeight: ws.height)
        viewModel = nextVM
        headerAndTabsView.titleBar = nextVM.titleBar

        let sizeChanged = rootHostView.frame.size != workspaceFrame.size
        if sizeChanged {
            rootHostView.frame = workspaceFrame
        } else if rootHostView.frame.origin != workspaceFrame.origin {
            rootHostView.setFrameOrigin(workspaceFrame.origin)
        }
        syncLiveFloatingWindowIfApplicable(hostWindow: hostWindow)
    }

    /// True while Peek is open and no lock, sheet, confirmation alert, review, popover, or menu lies over it.
    private var isUnobstructed: Bool {
        let overlays = store.overlays
        return overlays.isPeekOpen && !store.isLocked
            && overlays.sheet == nil && overlays.confirmationAlert == nil && !store.isOrderReviewOpen
            && overlays.popover == nil && overlays.openMenuId == nil && overlays.contextMenu == nil
    }

    /// The dragged preview is a window of its own only while the page behind it can be used. The lock, a sheet, a question, a
    /// popover or a menu lies over it as over the page: then the card is drawn inside the main window, at the same place.
    var isWindowOfItsOwn: Bool {
        isUnobstructed && store.overlays.isPeekFloating
    }

    /// Synchronizes live `NSPanel` detachment when running inside a visible interactive `NSWindow`
    /// (strictly a no-op during headless unit tests and `--snapshot` runs per `RULES.md` Rule 15).
    public func syncLiveFloatingWindowIfApplicable(hostWindow: NSWindow?) {
        if store.isLocked {
            onBeforeLock?()
        }
        let isLiveVisibleHost = (
            hostWindow.map { windowOrder.isVisible($0) } == true
                && windowOrder.canOrderWindows()
        )

        guard isLiveVisibleHost, let liveHost = hostWindow else {
            isHoldingCardInPanelForTitleDrag = false
            if !store.overlays.isPeekOpen {
                panelPrepareTask?.cancel()
                panelPrepareTask = nil
                if let fp = floatingPanel {
                    if windowOrder.childWindowParent(fp) != nil {
                        liveHostSafeDetach(fp)
                    }
                    floatingPanel = nil
                }
            } else if let fp = floatingPanel, windowOrder.childWindowParent(fp) != nil {
                liveHostSafeDetach(fp)
            }
            if cardView.superview !== rootHostView {
                KeelPointer.withWindowReparenting {
                    cardView.removeFromSuperview()
                    rootHostView.addSubview(cardView)
                }
                shadowView.isHidden = false
            }
            return
        }

        let shouldHostInPanel = isWindowOfItsOwn || (isUnobstructed && isHoldingCardInPanelForTitleDrag)
        if shouldHostInPanel {
            panelPrepareTask?.cancel()
            panelPrepareTask = nil
            let panel = ensureFloatingPanel(inHostWindow: liveHost)
            let cardFrame = CGRect(x: 0, y: 0, width: Self.dockedWidth, height: fittedPanelHeight)
            let reparented = cardView.superview !== panel.contentView
            if reparented {
                KeelPointer.withWindowReparenting {
                    cardView.removeFromSuperview()
                    panel.contentView?.addSubview(cardView)
                }
                shadowView.isHidden = true
            }
            if cardView.frame != cardFrame {
                cardView.frame = cardFrame
            }
            let newlyAttached = windowOrder.childWindowParent(panel) !== liveHost
            if newlyAttached {
                windowOrder.attachChildWindow(liveHost, panel)
            }
            if reparented || newlyAttached {
                panel.notifyGlassOfKeyAppearanceChange()
            }
        } else {
            if !isUnobstructed {
                panelPrepareTask?.cancel()
                panelPrepareTask = nil
                isHoldingCardInPanelForTitleDrag = false
            }
            if cardView.superview !== rootHostView {
                KeelPointer.withWindowReparenting {
                    cardView.removeFromSuperview()
                    rootHostView.addSubview(cardView)
                }
                shadowView.isHidden = false
            }
            if let fp = floatingPanel {
                if windowOrder.childWindowParent(fp) != nil {
                    liveHostSafeDetach(fp)
                }
                if !store.overlays.isPeekOpen {
                    floatingPanel = nil
                }
            }
            if isUnobstructed && !store.overlays.isPeekFloating {
                prepareFloatingPanelOffscreenIfNeeded(hostWindow: liveHost)
            }
        }
    }

    private func liveHostSafeDetach(_ panel: PeekFloatingPanel) {
        if let parent = windowOrder.childWindowParent(panel) {
            windowOrder.detachChildWindow(parent, panel)
        }
        windowOrder.orderOut(panel)
    }

    // MARK: - Hierarchy & Wiring

    private func assembleHierarchy() {
        rootHostView.addSubview(shadowView)
        rootHostView.addSubview(cardView)
        rootHostView.onLayout = { [weak self] in
            self?.layoutPeekSurface()
        }
        rootHostView.onShown = { [weak self] in
            guard let self else { return }
            appear(rootHostView, seconds: 0.16)
        }

        cardView.addSubview(headerAndTabsView)
        cardView.addSubview(bodyContainerView)
        cardView.addSubview(commandBarView)

        middleScrollView.drawsBackground = false
        middleScrollView.borderType = .noBorder
        middleScrollView.hasVerticalScroller = true
        middleScrollView.autohidesScrollers = true
        middleScrollView.verticalScrollElasticity = .none
        middleScrollView.horizontalScrollElasticity = .none
        middleScrollView.documentView = middleView
        bodyContainerView.addSubview(middleScrollView)

        middleView.addSubview(overviewContainerView)
        overviewContainerView.addSubview(stageCanvasView)
        overviewContainerView.addSubview(overviewLowerView)

        middleView.addSubview(bookAndNewsView)
        middleView.addSubview(alertPreviewView)
        bodyContainerView.addSubview(detailsScrollView)
    }

    /// Fades `view` in. Nothing moves with Reduce Motion or in a picture.
    private func appear(_ view: NSView, seconds: TimeInterval) {
        guard view.window?.isVisible == true, !theme.reduceMotion, !OffscreenRenderer.isRenderingOffscreen else { return }
        view.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = seconds
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = 1
        }
    }

    private func currentWorkspaceSize() -> (width: Double, height: Double) {
        if let sup = rootHostView.superview, sup.bounds.width >= 600, sup.bounds.height >= 400 {
            return (Double(sup.bounds.width), Double(sup.bounds.height))
        }
        return (
            PeekLayoutGeometry.defaultWindowWidth,
            Double(KeelMetrics.windowDefaultSize.height)
        )
    }

    private func dismissMoreMenuIfOpen() {
        if store.overlays.isPeekMoreMenuOpen {
            store.setPeekMoreMenuOpen(false)
        }
        dismissAlertIntervalMenu()
    }

    public func dismissAlertIntervalMenu() {
        guard let menu = alertIntervalMenuView else { return }
        menu.removeFromSuperview()
        alertIntervalMenuView = nil
    }

    private func toggleAlertIntervalMenu() {
        if alertIntervalMenuView != nil {
            dismissAlertIntervalMenu()
            return
        }
        guard viewModel.kind == .alert, let alertVM = viewModel.alertPreview, !alertVM.isAccountAlert else { return }
        let rows = buildAlertIntervalMenuRows(selectedId: alertVM.intervalId, localizer: store.localizer)
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        let menu = KeelMenuView(
            rows: rows,
            theme: activeTheme,
            onSelectItem: { [weak self] itemId in
                guard let self else { return }
                self.dismissAlertIntervalMenu()
                self.store.selectPeekAlertChartInterval(itemId)
            }
        )
        menu.onDismiss = { [weak self] in
            self?.dismissAlertIntervalMenu()
        }
        cardView.addSubview(menu)
        alertIntervalMenuView = menu
        layoutAlertIntervalMenu()
    }

    private func buildAlertIntervalMenuRows(selectedId: String, localizer loc: Localizer) -> [KeelMenuView.Row] {
        var rows: [KeelMenuView.Row] = ["1m", "5m", "15m", "1h", "D"].map { id in
            let spec = ChartIntervalCatalog.spec(for: id)
            return .item(KeelMenuView.Item(
                id: spec.id,
                title: spec.localizedLongLabel(using: loc),
                isChecked: spec.id == selectedId
            ))
        }
        rows.append(.separator)
        for group in ChartIntervalGroupId.allCases {
            let specs = ChartIntervalCatalog.all.filter { $0.group == group }
            let subRows: [KeelMenuView.Row] = specs.map { spec in
                .item(KeelMenuView.Item(
                    id: spec.id,
                    title: spec.localizedLongLabel(using: loc),
                    isChecked: spec.id == selectedId
                ))
            }
            rows.append(.item(KeelMenuView.Item(
                id: "group-\(group.rawValue)",
                title: group.localizedTitle(using: loc),
                isChecked: nil,
                hasSubmenu: true,
                submenuRows: subRows
            )))
        }
        return rows
    }

    private func layoutAlertIntervalMenu() {
        guard let menu = alertIntervalMenuView else { return }
        let size = menu.intrinsicContentSize
        let panelW = Self.dockedWidth
        let panelH = fittedPanelHeight
        let menuW = min(panelW - 16.0, max(170.0, size.width))
        let menuH = min(panelH - 16.0, size.height)
        let btnInCard = cardView.convert(alertPreviewView.intervalButtonRect, from: alertPreviewView)
        let x = min(max(8.0, btnInCard.minX), max(8.0, panelW - menuW - 8.0))
        let y = min(max(8.0, btnInCard.maxY + 4.0), max(8.0, panelH - menuH - 8.0))
        menu.frame = CGRect(x: x.rounded(), y: y.rounded(), width: menuW, height: menuH)
    }

    private func wireInteractions() {
        let dismissClosure: () -> Void = { [weak self] in
            self?.dismissMoreMenuIfOpen()
        }

        cardView.onBackgroundMouseDown = dismissClosure
        headerAndTabsView.onBackgroundInteraction = dismissClosure
        stageCanvasView.onBackgroundInteraction = dismissClosure
        overviewLowerView.onBackgroundInteraction = dismissClosure
        bookAndNewsView.onBackgroundInteraction = dismissClosure
        bookAndNewsView.onOpenHeadline = { [weak self] id in
            self?.dismissMoreMenuIfOpen()
            _ = self?.store.startOpeningPeekNewsArticle(id: id)
        }
        bookAndNewsView.onCloseArticle = { [weak self] in
            self?.dismissMoreMenuIfOpen()
            _ = self?.store.closePeekNewsArticle()
        }
        detailsScrollView.onBackgroundInteraction = dismissClosure
        alertPreviewView.onBackgroundInteraction = dismissClosure
        commandBarView.onBackgroundInteraction = dismissClosure

        alertPreviewView.onToggleIntervalMenu = { [weak self] in
            self?.toggleAlertIntervalMenu()
        }

        headerAndTabsView.onClose = { [weak self] in
            self?.store.closePeek()
        }
        headerAndTabsView.onOpen = { [weak self] in
            guard let self else { return }
            let ws = self.currentWorkspaceSize()
            Task { @MainActor in
                _ = await self.store.activatePeekOpen(windowWidth: ws.width)
            }
        }
        headerAndTabsView.onShowSection = { [weak self] section in
            self?.headerAndTabsView.onSelectTab?(.details)
            self?.detailsScrollView.scroll(toSection: section)
        }
        headerAndTabsView.onSelectTab = { [weak self] tab in
            self?.store.selectPeekTab(tab)
        }
        headerAndTabsView.onSelectRange = { [weak self] range in
            self?.store.selectPeekRange(range)
        }
        headerAndTabsView.onSelectPictureMode = { [weak self] mode in
            self?.store.selectPeekContractPictureMode(mode)
        }
        headerAndTabsView.onBeginTitleDrag = { [weak self] in
            guard let self else { return }
            let ws = self.currentWorkspaceSize()
            self.store.beginPeekTitleBarDrag(windowWidth: ws.width, windowHeight: ws.height)
            // Move the docked card into the pre-created panel on mouse-down (before any motion) so the
            // first drag move never pays cross-window reparenting; a release without dragging puts it back (`A235`).
            if !self.store.overlays.isPeekFloating, self.isUnobstructed {
                self.isHoldingCardInPanelForTitleDrag = true
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.syncLiveFloatingWindowIfApplicable(hostWindow: self.rootHostView.window)
                CATransaction.commit()
            }
        }
        headerAndTabsView.onUpdateTitleDrag = { [weak self] dx, dy in
            guard let self else { return }
            let ws = self.currentWorkspaceSize()
            self.store.updatePeekTitleBarDrag(
                deltaX: Double(dx),
                deltaY: Double(dy),
                windowWidth: ws.width,
                windowHeight: ws.height
            )
        }
        headerAndTabsView.onEndTitleDrag = { [weak self] in
            guard let self else { return }
            let wasHoldingForDrag = self.isHoldingCardInPanelForTitleDrag
            self.isHoldingCardInPanelForTitleDrag = false
            self.store.endPeekTitleBarDrag()
            if wasHoldingForDrag, !self.store.overlays.isPeekFloating {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.syncLiveFloatingWindowIfApplicable(hostWindow: self.rootHostView.window)
                CATransaction.commit()
            }
        }
        headerAndTabsView.onDoubleClickTitleBar = { [weak self] in
            guard let self else { return }
            let wasHoldingForDrag = self.isHoldingCardInPanelForTitleDrag
            self.isHoldingCardInPanelForTitleDrag = false
            self.store.dockPeekHome()
            if wasHoldingForDrag, !self.store.overlays.isPeekFloating {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.syncLiveFloatingWindowIfApplicable(hostWindow: self.rootHostView.window)
                CATransaction.commit()
            }
        }

        commandBarView.onSelectCommand = { [weak self] btn in
            guard let self, btn.isEnabled else { return }
            switch btn.action {
            case .showSymbolInPeek(let rawSymbol):
                let expected = rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                self.commandBarView.noteOwnBarTargetChange { nextTarget in
                    switch nextTarget {
                    case .symbol(let sym), .index(let sym): return sym.uppercased() == expected
                    default: return false
                    }
                }
            case .deleteAlert(let deletedId):
                self.commandBarView.noteOwnBarTargetChange { nextTarget in
                    if case .alert(let id, _) = nextTarget { return id != deletedId }
                    return false
                }
            default:
                break
            }
            Task { @MainActor in
                _ = await self.store.executePeekCommand(btn.action)
            }
        }
        commandBarView.onToggleMoreMenu = { [weak self] in
            self?.store.togglePeekMoreMenu()
        }
    }

    // MARK: - Store Synchronization & Layout

    public func syncFromStore() {
        guard !isSyncingStore else { return }
        isSyncingStore = true
        defer { isSyncingStore = false }

        syncNeeds()
        let ws = currentWorkspaceSize()
        var nextVM = continuity.shown(
            for: store.peekPanelViewModel(windowWidth: ws.width, windowHeight: ws.height),
            settings: store.peekState,
            now: store.clock.now
        )
        if let openedFor = moreMenuTarget,
           nextVM.target != openedFor || !nextVM.isOpen || nextVM.isLockedRedacted {
            moreMenuView?.removeFromSuperview()
            moreMenuView = nil
            moreMenuTarget = nil
            if store.overlays.isPeekMoreMenuOpen {
                store.setPeekMoreMenuOpen(false)
                nextVM = continuity.shown(
                    for: store.peekPanelViewModel(windowWidth: ws.width, windowHeight: ws.height),
                    settings: store.peekState,
                    now: store.clock.now
                )
            }
        }
        watchContinuity()
        let previousVM = viewModel
        viewModel = nextVM
        let loc = store.localizer

        if cardView.accessibilityLabel() != nextVM.accessibilityLabel {
            cardView.setAccessibilityLabel(nextVM.accessibilityLabel)
        }

        let isAlert = (nextVM.kind == .alert)
        if !isAlert || previousVM.target != nextVM.target || !nextVM.isOpen || nextVM.isLockedRedacted {
            dismissAlertIntervalMenu()
        }

        headerAndTabsView.localizer = loc
        headerAndTabsView.showsHead = !isAlert
        headerAndTabsView.titleBar = nextVM.titleBar
        headerAndTabsView.head = nextVM.head
        headerAndTabsView.tabRow = nextVM.tabRow

        if !isAlert, stageCanvasView.stage != nextVM.stage {
            stageCanvasView.stage = nextVM.stage
        }

        let overviewHidden = isAlert || !nextVM.isOverviewVisible
        if overviewContainerView.isHidden != overviewHidden { overviewContainerView.isHidden = overviewHidden }
        if !overviewHidden {
            overviewLowerView.localizer = loc
            if overviewLowerView.optionTimeLeftStrip != nextVM.optionTimeLeftStrip {
                overviewLowerView.optionTimeLeftStrip = nextVM.optionTimeLeftStrip
            }
            if overviewLowerView.facts != nextVM.overviewFacts {
                overviewLowerView.facts = nextVM.overviewFacts
            }
            if overviewLowerView.severalTable != nextVM.severalTable {
                overviewLowerView.severalTable = nextVM.severalTable
            }
        }

        let bookOrNewsHidden = isAlert || !(nextVM.isBookVisible || nextVM.isNewsVisible)
        if bookAndNewsView.isHidden != bookOrNewsHidden { bookAndNewsView.hide(bookOrNewsHidden) }
        if !bookOrNewsHidden {
            bookAndNewsView.localizer = loc
            let nextMode: PeekBookAndNewsView.Mode = nextVM.isNewsVisible ? .news : .book
            if bookAndNewsView.mode != nextMode { bookAndNewsView.mode = nextMode }
            if bookAndNewsView.bookTab != nextVM.bookTab { bookAndNewsView.bookTab = nextVM.bookTab }
            if bookAndNewsView.newsItems != nextVM.newsItems { bookAndNewsView.newsItems = nextVM.newsItems }
            if bookAndNewsView.newsSourceCaption != nextVM.newsSourceCaption { bookAndNewsView.newsSourceCaption = nextVM.newsSourceCaption }
            if bookAndNewsView.openNewsArticle != nextVM.openNewsArticle { bookAndNewsView.openNewsArticle = nextVM.openNewsArticle }
        }

        let detailsHidden = isAlert || !nextVM.isDetailsVisible
        if detailsScrollView.isHidden != detailsHidden { detailsScrollView.isHidden = detailsHidden }
        if !detailsHidden {
            detailsScrollView.localizer = loc
            if detailsScrollView.subject != nextVM.target { detailsScrollView.subject = nextVM.target }
            if detailsScrollView.groups != nextVM.detailGroups { detailsScrollView.groups = nextVM.detailGroups }
        }

        let previousAlertHeight = alertPreviewView.measuredContentHeight
        if alertPreviewView.isHidden != !isAlert { alertPreviewView.isHidden = !isAlert }
        if isAlert, let alertVM = nextVM.alertPreview {
            alertPreviewView.configure(viewModel: alertVM, store: store)
        }

        commandBarView.update(
            target: nextVM.target,
            commandBar: nextVM.commandBar,
            footer: nextVM.footer,
            localizer: loc
        )

        syncMoreMenuOverlay(commandBar: nextVM.commandBar, target: nextVM.target)

        if middleScrollView.isHidden != (!isAlert && nextVM.isDetailsVisible) {
            middleScrollView.isHidden = (!isAlert && nextVM.isDetailsVisible)
        }
        let nextHeight = fittedPanelHeight
        let alertStructureChanged = isAlert && (
            previousVM.kind != .alert
                || previousVM.alertPreview?.isAccountAlert != nextVM.alertPreview?.isAccountAlert
                || previousVM.alertPreview?.chartIndicator.hasSubPane != nextVM.alertPreview?.chartIndicator.hasSubPane
                || previousVM.alertPreview?.marketFacts.count != nextVM.alertPreview?.marketFacts.count
                || previousVM.alertPreview?.alertFacts.count != nextVM.alertPreview?.alertFacts.count
                || previousVM.alertPreview?.intervalId != nextVM.alertPreview?.intervalId
                || abs(previousAlertHeight - alertPreviewView.measuredContentHeight) > 0.5
        )
        let structureChanged = rootHostView.cardHeight != nextHeight
            || previousVM.kind != nextVM.kind
            || previousVM.target != nextVM.target
            || previousVM.isFloating != nextVM.isFloating
            || previousVM.isOverviewVisible != nextVM.isOverviewVisible
            || previousVM.isBookVisible != nextVM.isBookVisible
            || previousVM.isNewsVisible != nextVM.isNewsVisible
            || previousVM.isDetailsVisible != nextVM.isDetailsVisible
            || previousVM.tabRow.isVisible != nextVM.tabRow.isVisible
            || previousVM.footer.isVisible != nextVM.footer.isVisible
            || previousVM.overviewFacts.count != nextVM.overviewFacts.count
            || previousVM.severalTable?.rows.count != nextVM.severalTable?.rows.count
            || previousVM.bookTab?.asks.count != nextVM.bookTab?.asks.count
            || previousVM.bookTab?.bids.count != nextVM.bookTab?.bids.count
            || previousVM.bookTab?.prints.count != nextVM.bookTab?.prints.count
            || previousVM.newsItems.count != nextVM.newsItems.count
            || previousVM.openNewsArticle != nextVM.openNewsArticle
            || previousVM.detailGroups.count != nextVM.detailGroups.count
            || previousVM.optionTimeLeftStrip != nextVM.optionTimeLeftStrip
            || previousVM.stage.geometry != nextVM.stage.geometry
            || previousVM.commandBar.isMoreMenuOpen != nextVM.commandBar.isMoreMenuOpen
            || alertStructureChanged
        if structureChanged {
            rootHostView.cardHeight = nextHeight
            rootHostView.needsLayout = true
            rootHostView.needsDisplay = true
            cardView.needsDisplay = true
        }
        // Not left to the next layout of the main window: behind another window it may have none.
        if let fp = floatingPanel, windowOrder.childWindowParent(fp) != nil {
            syncLiveFloatingWindowIfApplicable(hostWindow: rootHostView.window)
        } else if store.overlays.isPeekOpen, !store.overlays.isPeekFloating {
            prepareFloatingPanelOffscreenIfNeeded(hostWindow: rootHostView.window)
        }
    }

    private func syncMoreMenuOverlay(commandBar: PeekCommandBarViewModel, target: PeekResolvedTarget) {
        guard commandBar.isMoreMenuOpen, !commandBar.moreItems.isEmpty else {
            moreMenuView?.removeFromSuperview()
            moreMenuView = nil
            moreMenuTarget = nil
            return
        }
        if let openedFor = moreMenuTarget, openedFor != target {
            moreMenuView?.removeFromSuperview()
            moreMenuView = nil
            moreMenuTarget = nil
            return
        }

        let rows: [KeelMenuView.Row] = commandBar.moreItems.map { item in
            .item(KeelMenuView.Item(
                id: item.id,
                title: item.title,
                isEnabled: item.isEnabled,
                isDestructive: item.id == "del",
                disabledReason: item.disabledReason
            ))
        }
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        if let menu = moreMenuView {
            // The menu stays open under the pointer while the market moves; only what it offers may change.
            if menu.rows != rows { menu.rows = rows }
            if menu.theme != activeTheme { menu.theme = activeTheme }
            return
        }
        let openedTarget = target
        let menu = KeelMenuView(
            rows: rows,
            theme: activeTheme,
            onSelectItem: { [weak self] itemId in
                guard let self,
                      self.moreMenuTarget == openedTarget,
                      self.viewModel.target == openedTarget,
                      let chosen = self.viewModel.commandBar.moreItems.first(where: { $0.id == itemId }),
                      chosen.isEnabled else { return }
                Task { @MainActor in
                    _ = await self.store.executePeekCommand(chosen.action)
                }
            }
        )
        menu.onDismiss = { [weak self] in
            self?.store.setPeekMoreMenuOpen(false)
        }
        cardView.addSubview(menu)
        moreMenuView = menu
        moreMenuTarget = openedTarget
    }

    private func layoutPeekSurface() {
        let panelW = Self.dockedWidth
        let panelH = fittedPanelHeight
        rootHostView.cardHeight = panelH

        // The live panel is a window of its own.
        let cardFrame = CGRect(x: 0, y: 0, width: panelW, height: panelH)
        if cardView.frame != cardFrame { cardView.frame = cardFrame }
        // The system draws the shadow of the live panel.
        let shadowHidden = cardView.superview !== rootHostView
        if shadowView.isHidden != shadowHidden { shadowView.isHidden = shadowHidden }
        shadowView.place(around: cardView.frame)

        let headerH = headerAndTabsView.preferredHeight
        let headerFrame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        if headerAndTabsView.frame != headerFrame { headerAndTabsView.frame = headerFrame }

        // The buttons and the foot keep their height; the middle gets what is left.
        let cmdAndFootH = commandBarView.preferredHeight
        let fullBodyH = CGFloat(viewModel.bodyHeight)
        let bodyH = panelH < preferredPanelHeight ? max(0, min(fullBodyH, panelH - headerH - cmdAndFootH)) : fullBodyH
        let bodyFrame = CGRect(x: 0, y: headerH, width: panelW, height: bodyH)
        if bodyContainerView.frame != bodyFrame { bodyContainerView.frame = bodyFrame }
        if detailsScrollView.frame != bodyContainerView.bounds { detailsScrollView.frame = bodyContainerView.bounds }
        if middleScrollView.frame != bodyContainerView.bounds { middleScrollView.frame = bodyContainerView.bounds }

        let isAlert = (viewModel.kind == .alert)
        if isAlert {
            middleScrollView.fitDocument { width in
                max(bodyH, self.alertPreviewView.preferredHeight(forWidth: width))
            }
        } else {
            let middleH = viewModel.isNewsVisible ? bodyH : fullBodyH
            let free = middleScrollView.contentSize
            let targetSize = CGSize(width: free.width, height: max(free.height, middleH))
            if middleView.frame.size != targetSize {
                middleScrollView.fitDocument { _ in middleH }
            }
        }
        let middleW = middleView.frame.width
        let middleH = middleView.frame.height
        let content = MiddleContent(target: viewModel.target, tab: viewModel.tabRow.activeTab)
        if content != middleContent {
            // Another tab of the same thing: its body comes softly.
            if let middleContent, middleContent.target == content.target { appear(bodyContainerView, seconds: 0.12) }
            middleContent = content
            middleView.scroll(.zero)
        }

        if isAlert {
            if alertPreviewView.frame != middleView.bounds {
                alertPreviewView.frame = middleView.bounds
            }
        } else {
            if overviewContainerView.frame != middleView.bounds {
                overviewContainerView.frame = middleView.bounds
            }
            // The drawing has the measures of the whole panel: beside a scroll bar it is there whole and a little smaller.
            let stage = CGSize(width: panelW, height: PeekStageCanvasView.stageHeight)
            let stageH = stage.height * middleW / panelW
            let stageFrame = CGRect(x: 0, y: 0, width: middleW, height: stageH)
            if stageCanvasView.frame != stageFrame { stageCanvasView.frame = stageFrame }
            if stageCanvasView.bounds.size != stage { stageCanvasView.setBoundsSize(stage) }
            let lowerFrame = CGRect(
                x: 0,
                y: stageH,
                width: middleW,
                height: max(0, middleH - stageH)
            )
            if overviewLowerView.frame != lowerFrame { overviewLowerView.frame = lowerFrame }
            if bookAndNewsView.frame != middleView.bounds {
                bookAndNewsView.frame = middleView.bounds
            }
        }

        let cmdY = headerH + bodyH
        let cmdFrame = CGRect(x: 0, y: cmdY, width: panelW, height: cmdAndFootH)
        if commandBarView.frame != cmdFrame { commandBarView.frame = cmdFrame }

        if let menu = moreMenuView {
            let size = menu.intrinsicContentSize
            let menuW = max(200.0, size.width)
            let rightEdge = panelW - CGFloat(PeekPanelMetrics.contentInsetX)
            menu.frame = CGRect(
                x: max(8.0, rightEdge - menuW),
                y: max(8.0, cmdY + 4.0 - size.height),
                width: menuW,
                height: size.height
            )
        }
        layoutAlertIntervalMenu()
    }
}

// MARK: - Root Host View & Opaque Graphite Card Surface (`panel.css` `.qp-panel`)

/// Transparent host container allowing `PeekCardSurfaceView` to hold its exact `582 pt` / `554 pt` height
/// and let the page be used below it (`peek-stock-position-*.png`).
@MainActor
internal final class PeekRootHostView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var cardHeight: CGFloat = PeekContainerController.floatingHeight {
        didSet {
            if cardHeight != oldValue {
                needsDisplay = true
            }
        }
    }

    var onLayout: (() -> Void)?
    /// The preview was closed and is open now.
    var onShown: (() -> Void)?

    override var isHidden: Bool {
        didSet { if oldValue, !isHidden { onShown?() } }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Clicks below the `582 pt` / `554 pt` card pass straight through to the workspace behind.
        let local = superview?.convert(point, to: self) ?? point
        if local.y > cardHeight {
            return nil
        }
        return super.hitTest(point)
    }
}

/// What lies around the card on the page: a wide and a near shadow and the dark hairline at its edge. It takes no clicks.
@MainActor
final class PeekCardShadowView: KeelFlippedView, KeelThemeable {
    /// How far the wide shadow reaches: 24 down and 56 soft.
    private static let reach: CGFloat = 84

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func place(around card: CGRect) {
        let place = card.insetBy(dx: -Self.reach, dy: -Self.reach)
        if frame != place {
            frame = place
            needsDisplay = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var drawn: (size: CGSize, isDark: Bool, picture: CGImage)?

    /// Both shadows as a picture with one pixel for each point, which is enough for something this soft. A shadow set in the
    /// context of a view falls down or up depending on what the view is drawn into; in a bitmap of its own it always falls down.
    private func shadows(of card: CGRect, isDark: Bool) -> CGImage? {
        if let drawn, drawn.size == bounds.size, drawn.isDark == isDark { return drawn.picture }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil, width: Int(bounds.width.rounded(.up)), height: Int(bounds.height.rounded(.up)), bitsPerComponent: 8,
                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let radius = PeekCardSurfaceView.cornerRadius
        let outline = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // Cast the shadow from an off-canvas copy of `outline` so no solid black fill pixels ever touch the rounded
        // card edge (avoiding 1x anti-aliasing staircase blocks along curved corners at high backing scales).
        let offscreenX = bounds.width + 200
        var shift = CGAffineTransform(translationX: offscreenX, y: 0)
        let caster = outline.copy(using: &shift) ?? outline
        context.addRect(bounds)
        context.addPath(outline)
        context.clip(using: .evenOdd)
        context.setFillColor(.black)
        for (down, blur, strength) in [(24, 56, isDark ? 0.34 : 0.17), (4, 14, isDark ? 0.14 : 0.07)] as [(CGFloat, CGFloat, CGFloat)] {
            context.setShadow(offset: CGSize(width: -offscreenX, height: -down), blur: blur, color: NSColor.black.withAlphaComponent(strength).cgColor)
            context.addPath(caster)
            context.fillPath()
        }
        guard let picture = context.makeImage() else { return nil }
        drawn = (bounds.size, isDark, picture)
        return picture
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let card = bounds.insetBy(dx: Self.reach, dy: Self.reach), radius = PeekCardSurfaceView.cornerRadius
        guard card.width > 2 * radius, card.height > 2 * radius else { return }
        let outline = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let isDark = PeekThemePalette.isDarkCurrentAppearance()
        context.saveGState()
        defer { context.restoreGState() }
        // Only outside of the card, which draws itself.
        context.addRect(bounds)
        context.addPath(outline)
        context.clip(using: .evenOdd)
        if let shadows = shadows(of: card, isDark: isDark) {
            NSImage(cgImage: shadows, size: bounds.size)
                .draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        // Stroke purely outside `card` (`0..0.5 pt` outward) so the rounded curve stays smooth without even-odd clip aliasing.
        let edgePath = CGPath(
            roundedRect: card.insetBy(dx: -0.25, dy: -0.25),
            cornerWidth: radius + 0.25,
            cornerHeight: radius + 0.25,
            transform: nil
        )
        context.addPath(edgePath)
        context.setLineWidth(0.5)
        let edge = theme.increaseContrast ? theme.sheetEdge : NSColor.black.withAlphaComponent(isDark ? 0.92 : 0.28)
        context.setStrokeColor(edge.cgColor)
        context.strokePath()
    }
}

/// Opaque Graphite `--panel` card (`520 × 582` or `520 × 554`, `radius = 14 pt`, `PANEL.md` §2 "Look").
@MainActor
public final class PeekCardSurfaceView: KeelFlippedView, KeelThemeable, KeelChoiceSurface {
    public static let cornerRadius: CGFloat = 14.0

    public var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    public var onBackgroundMouseDown: (() -> Void)?

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func mouseDown(with event: NSEvent) {
        onBackgroundMouseDown?()
        super.mouseDown(with: event)
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        KeelDrawing.fillRoundedRect(rect, radius: Self.cornerRadius, color: theme.panel)
        if theme.increaseContrast || theme.showBorders {
            KeelDrawing.strokeRoundedRect(rect, radius: Self.cornerRadius, lineWidth: theme.increaseContrast ? 1.25 : 1, color: theme.line)
            return
        }
        // Light on the upper edge.
        guard let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }
        NSBezierPath(roundedRect: rect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).addClip()
        let rim = NSBezierPath(rect: rect.insetBy(dx: -4, dy: -4))
        rim.append(NSBezierPath(roundedRect: rect.offsetBy(dx: 0, dy: 0.5), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius))
        rim.windingRule = .evenOdd
        NSColor.white.withAlphaComponent(PeekThemePalette.isDarkCurrentAppearance() ? 0.1 : 0.6).setFill()
        rim.fill()
    }
}
