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
    public static let floatingHeight: CGFloat = CGFloat(PeekPanelMetrics.referenceHeightWithFoot)

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            rootHostView.theme = theme
            cardView.theme = theme
            headerAndTabsView.theme = theme
            stageCanvasView.theme = theme
            overviewLowerView.theme = theme
            bookAndNewsView.theme = theme
            detailsScrollView.theme = theme
            commandBarView.theme = theme
            moreMenuView?.theme = theme
            rootHostView.needsDisplay = true
        }
    }

    public private(set) var viewModel: PeekPanelViewModel

    public let cardView: PeekCardSurfaceView
    public let headerAndTabsView: PeekHeaderAndTabsView
    public let stageCanvasView: PeekStageCanvasView
    public let overviewLowerView: PeekOverviewLowerView
    public let bookAndNewsView: PeekBookAndNewsView
    public let detailsScrollView: PeekDetailsScrollView
    public let commandBarView: PeekCommandBarView

    public private(set) var moreMenuView: KeelMenuView?
    public private(set) var floatingPanel: PeekFloatingPanel?

    private let rootHostView: PeekRootHostView
    private let bodyContainerView = KeelFlippedView()
    private let overviewContainerView = KeelFlippedView()
    /// The middle of the panel; it scrolls when the window is too low for all of it (`PLAN.md` A30). `Details` and the news
    /// scroll by themselves.
    let middleScrollView = NSScrollView()
    private let middleView = KeelFlippedView()
    /// What the middle shows: another row or tab begins at its top.
    private var middleContent: MiddleContent?

    private struct MiddleContent: Equatable {
        let target: PeekResolvedTarget
        let tab: PeekTabId
    }

    private var observerToken: UUID?
    private var isSyncingStore = false
    /// Keeps the last picture while the next row's values are on their way.
    private let continuity = PeekPanelContinuity()
    private var continuityTask: Task<Void, Never>?
    private var ledgerTask: Task<Void, Never>?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let initialVM = store.peekPanelViewModel()
        self.viewModel = initialVM
        let loc = store.localizer

        self.rootHostView = PeekRootHostView(theme: theme)
        self.cardView = PeekCardSurfaceView(theme: theme)
        self.headerAndTabsView = PeekHeaderAndTabsView(
            titleBar: initialVM.titleBar,
            head: initialVM.head,
            tabRow: initialVM.tabRow,
            localizer: loc,
            theme: theme
        )
        self.stageCanvasView = PeekStageCanvasView(stage: initialVM.stage, theme: theme)
        self.overviewLowerView = PeekOverviewLowerView(
            optionTimeLeftStrip: initialVM.optionTimeLeftStrip,
            facts: initialVM.overviewFacts,
            severalTable: initialVM.severalTable,
            localizer: loc,
            theme: theme
        )
        self.bookAndNewsView = PeekBookAndNewsView(
            mode: initialVM.isNewsVisible ? .news : .book,
            bookTab: initialVM.bookTab,
            newsItems: initialVM.newsItems,
            newsSourceCaption: initialVM.newsSourceCaption,
            localizer: loc,
            theme: theme
        )
        self.detailsScrollView = PeekDetailsScrollView(
            groups: initialVM.detailGroups,
            theme: theme
        )
        self.commandBarView = PeekCommandBarView(
            commandBar: initialVM.commandBar,
            footer: initialVM.footer,
            localizer: loc,
            theme: theme
        )

        super.init(nibName: nil, bundle: nil)

        assembleHierarchy()
        wireInteractions()
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let open = !store.isLocked && store.overlays.isPeekOpen
            // A panel of its own hears of everything, also while macOS hides it: the lock has to take it away.
            return open && store.isMainWindowSeen || self?.floatingPanel?.parent != nil
        }, restsWithMainWindow: false) { [weak self] in
            self?.syncFromStore()
        }
        readLedger()
        if store.overlays.isPeekOpen {
            syncFromStore()
        }
    }

    /// Reads the fills on record, so that a past fill or day can be previewed.
    private func readLedger() {
        guard ledgerTask == nil, !store.isPeekLedgerCurrent else { return }
        ledgerTask = Task { @MainActor [weak self, store] in
            await store.loadPeekLedger()
            self?.ledgerTask = nil
        }
    }

    /// Asks for what the open tab shows and gives everything back when the panel cannot be seen.
    private func syncNeeds() {
        store.updatePeekMarketNeeds()
        if store.overlays.isPeekOpen { readLedger() }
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

    /// Exact card height (`582 pt` with footer, `554 pt` without footer; invariant across all tabs of a kind per `PANEL.md` R9).
    public var preferredPanelHeight: CGFloat {
        CGFloat(viewModel.panelHeight)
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
        // Allow 20 pt bottom margin inside transparent `rootHostView` so the floating card's drop shadow renders cleanly.
        let shadowAllowance: CGFloat = 20.0
        return CGRect(
            x: CGFloat(rect.x),
            y: CGFloat(rect.y),
            width: CGFloat(rect.width),
            height: min(
                CGFloat(rect.height) + shadowAllowance,
                max(CGFloat(rect.height), workspaceBounds.height - CGFloat(rect.y))
            )
        )
    }

    /// Creates or returns the detached `PeekFloatingPanel` (`NSPanel`, `defer: true`, never ordered on screen in headless mode per Rule 15).
    @discardableResult
    public func ensureFloatingPanel(inHostWindow hostWindow: NSWindow? = nil) -> PeekFloatingPanel {
        let rect = CGRect(
            x: CGFloat(viewModel.layout.panelRect.x),
            y: CGFloat(viewModel.layout.panelRect.y),
            width: Self.dockedWidth,
            height: fittedPanelHeight
        )
        let panel: PeekFloatingPanel
        if let existing = floatingPanel {
            panel = existing
        } else {
            let created = PeekFloatingPanel(contentRect: rect)
            created.onDoubleClickHome = { [weak self] in
                self?.store.dockPeekHome()
            }
            floatingPanel = created
            panel = created
        }

        panel.appearance = AppearanceAndAccessibilityApplier.resolveAppearance(
            for: store.settings.theme,
            increaseContrast: theme.increaseContrast
        )
        if let hostWindow {
            panel.syncPlacement(workspacePanelRect: rect, inHostWindow: hostWindow)
        } else {
            panel.setContentSize(NSSize(width: Self.dockedWidth, height: fittedPanelHeight))
        }
        return panel
    }

    /// The dragged preview is a window of its own only while the page behind it can be used. The lock, a sheet, a question, a
    /// popover or a menu lies over it as over the page: then the card is drawn inside the main window, at the same place.
    var isWindowOfItsOwn: Bool {
        let overlays = store.overlays
        return overlays.isPeekOpen && overlays.isPeekFloating && !store.isLocked
            && overlays.sheet == nil && overlays.confirmationAlert == nil && !store.isOrderReviewOpen
            && overlays.popover == nil && overlays.openMenuId == nil && overlays.contextMenu == nil
    }

    /// Synchronizes live `NSPanel` detachment when running inside a visible interactive `NSWindow`
    /// (strictly a no-op during headless unit tests and `--snapshot` runs per `RULES.md` Rule 15).
    public func syncLiveFloatingWindowIfApplicable(hostWindow: NSWindow?) {
        let isLiveVisibleHost = (
            hostWindow != nil
                && hostWindow?.isVisible == true
                && !OffscreenRenderer.isRenderingOffscreen
                && NSApplication.shared.activationPolicy() != .prohibited
        )

        guard isLiveVisibleHost, let liveHost = hostWindow else {
            if cardView.superview !== rootHostView {
                cardView.removeFromSuperview()
                rootHostView.addSubview(cardView)
            }
            if let fp = floatingPanel, fp.parent != nil {
                liveHostSafeDetach(fp)
            }
            return
        }

        if isWindowOfItsOwn {
            let panel = ensureFloatingPanel(inHostWindow: liveHost)
            if cardView.superview !== panel.contentView {
                cardView.removeFromSuperview()
                panel.contentView?.addSubview(cardView)
                cardView.frame = CGRect(x: 0, y: 0, width: Self.dockedWidth, height: fittedPanelHeight)
            }
            if panel.parent !== liveHost {
                liveHost.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)
        } else {
            if let fp = floatingPanel {
                liveHostSafeDetach(fp)
            }
            if cardView.superview !== rootHostView {
                cardView.removeFromSuperview()
                rootHostView.addSubview(cardView)
            }
        }
    }

    private func liveHostSafeDetach(_ panel: PeekFloatingPanel) {
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    // MARK: - Hierarchy & Wiring

    private func assembleHierarchy() {
        rootHostView.addSubview(cardView)
        rootHostView.onLayout = { [weak self] in
            self?.layoutPeekSurface()
        }

        cardView.addSubview(headerAndTabsView)
        cardView.addSubview(bodyContainerView)
        cardView.addSubview(commandBarView)

        middleScrollView.drawsBackground = false
        middleScrollView.borderType = .noBorder
        middleScrollView.hasVerticalScroller = true
        middleScrollView.autohidesScrollers = true
        middleScrollView.scrollerStyle = .overlay
        middleScrollView.verticalScrollElasticity = .none
        middleScrollView.horizontalScrollElasticity = .none
        middleScrollView.documentView = middleView
        bodyContainerView.addSubview(middleScrollView)

        middleView.addSubview(overviewContainerView)
        overviewContainerView.addSubview(stageCanvasView)
        overviewContainerView.addSubview(overviewLowerView)

        middleView.addSubview(bookAndNewsView)
        bodyContainerView.addSubview(detailsScrollView)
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
        detailsScrollView.onBackgroundInteraction = dismissClosure
        commandBarView.onBackgroundInteraction = dismissClosure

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
            self?.store.endPeekTitleBarDrag()
        }
        headerAndTabsView.onDoubleClickTitleBar = { [weak self] in
            self?.store.dockPeekHome()
        }

        commandBarView.onSelectCommand = { [weak self] btn in
            guard let self, btn.isEnabled else { return }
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
        let nextVM = continuity.shown(
            for: store.peekPanelViewModel(windowWidth: ws.width, windowHeight: ws.height),
            settings: store.peekState,
            now: store.clock.now
        )
        watchContinuity()
        viewModel = nextVM
        let loc = store.localizer

        cardView.setAccessibilityLabel(nextVM.accessibilityLabel)

        headerAndTabsView.localizer = loc
        headerAndTabsView.titleBar = nextVM.titleBar
        headerAndTabsView.head = nextVM.head
        headerAndTabsView.tabRow = nextVM.tabRow

        stageCanvasView.stage = nextVM.stage

        overviewLowerView.localizer = loc
        overviewLowerView.optionTimeLeftStrip = nextVM.optionTimeLeftStrip
        overviewLowerView.facts = nextVM.overviewFacts
        overviewLowerView.severalTable = nextVM.severalTable

        overviewContainerView.isHidden = !nextVM.isOverviewVisible

        bookAndNewsView.localizer = loc
        bookAndNewsView.mode = nextVM.isNewsVisible ? .news : .book
        bookAndNewsView.bookTab = nextVM.bookTab
        bookAndNewsView.newsItems = nextVM.newsItems
        bookAndNewsView.newsSourceCaption = nextVM.newsSourceCaption
        bookAndNewsView.isHidden = !(nextVM.isBookVisible || nextVM.isNewsVisible)

        detailsScrollView.groups = nextVM.detailGroups
        detailsScrollView.isHidden = !nextVM.isDetailsVisible

        commandBarView.localizer = loc
        commandBarView.commandBar = nextVM.commandBar
        commandBarView.footer = nextVM.footer

        syncMoreMenuOverlay(commandBar: nextVM.commandBar)

        middleScrollView.isHidden = nextVM.isDetailsVisible
        rootHostView.cardHeight = fittedPanelHeight
        rootHostView.needsLayout = true
        rootHostView.needsDisplay = true
        cardView.needsDisplay = true
        // Not left to the next layout of the main window: behind another window it may have none.
        if floatingPanel?.parent != nil { syncLiveFloatingWindowIfApplicable(hostWindow: rootHostView.window) }
    }

    private func syncMoreMenuOverlay(commandBar: PeekCommandBarViewModel) {
        guard commandBar.isMoreMenuOpen, !commandBar.moreItems.isEmpty else {
            moreMenuView?.removeFromSuperview()
            moreMenuView = nil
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
        let menu = KeelMenuView(
            rows: rows,
            theme: activeTheme,
            onSelectItem: { [weak self] itemId in
                guard let self,
                      let chosen = self.viewModel.commandBar.moreItems.first(where: { $0.id == itemId }), chosen.isEnabled else { return }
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
    }

    private func layoutPeekSurface() {
        let panelW = Self.dockedWidth
        let panelH = fittedPanelHeight
        rootHostView.cardHeight = panelH

        // The live panel is a window of its own.
        cardView.frame = CGRect(x: 0, y: 0, width: panelW, height: panelH)

        let headerH = headerAndTabsView.preferredHeight
        headerAndTabsView.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)

        // The buttons and the foot keep their height; the middle gets what is left.
        let cmdAndFootH = commandBarView.preferredHeight
        let fullBodyH = CGFloat(viewModel.bodyHeight)
        let bodyH = panelH < preferredPanelHeight ? max(0, min(fullBodyH, panelH - headerH - cmdAndFootH)) : fullBodyH
        bodyContainerView.frame = CGRect(x: 0, y: headerH, width: panelW, height: bodyH)
        detailsScrollView.frame = bodyContainerView.bounds
        middleScrollView.frame = bodyContainerView.bounds

        let middleH = viewModel.isNewsVisible ? bodyH : fullBodyH
        middleScrollView.fitDocument { _ in middleH }
        let middleW = middleView.frame.width
        let content = MiddleContent(target: viewModel.target, tab: viewModel.tabRow.activeTab)
        if content != middleContent {
            middleContent = content
            middleView.scroll(.zero)
        }

        overviewContainerView.frame = middleView.bounds
        // The drawing has the measures of the whole panel: beside a scroll bar it is there whole and a little smaller.
        let stage = CGSize(width: panelW, height: PeekStageCanvasView.stageHeight)
        let stageH = stage.height * middleW / panelW
        stageCanvasView.frame = CGRect(x: 0, y: 0, width: middleW, height: stageH)
        if stageCanvasView.bounds.size != stage { stageCanvasView.setBoundsSize(stage) }
        overviewLowerView.frame = CGRect(
            x: 0,
            y: stageH,
            width: middleW,
            height: max(0, middleH - stageH)
        )
        bookAndNewsView.frame = middleView.bounds

        let cmdY = headerH + bodyH
        commandBarView.frame = CGRect(x: 0, y: cmdY, width: panelW, height: cmdAndFootH)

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
    }
}

// MARK: - Root Host View & Opaque Graphite Card Surface (`panel.css` `.qp-panel`)

/// Transparent host container allowing `PeekCardSurfaceView` to hold its exact `582 pt` / `554 pt` height
/// and cast a soft drop shadow below `cardHeight` without painting below the card (`peek-stock-position-*.png`).
@MainActor
internal final class PeekRootHostView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var cardHeight: CGFloat = CGFloat(PeekPanelMetrics.referenceHeightWithFoot) {
        didSet {
            if cardHeight != oldValue {
                needsDisplay = true
            }
        }
    }

    var onLayout: (() -> Void)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, cardHeight > 0 else { return }
        let cardRect = CGRect(x: 0, y: 0, width: min(bounds.width, PeekContainerController.dockedWidth), height: cardHeight)
        guard bounds.height > cardHeight + 2.0,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        // Subtle lower drop shadow when there is room below the card inside `rootHostView`.
        let isDark = PeekThemePalette.isDarkCurrentAppearance()
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: 6),
            blur: 16,
            color: NSColor.black.withAlphaComponent(isDark ? 0.28 : 0.14).cgColor
        )
        let cgPath = CGPath(roundedRect: cardRect.insetBy(dx: 1, dy: 1), cornerWidth: 14.0, cornerHeight: 14.0, transform: nil)
        ctx.addPath(cgPath)
        ctx.setFillColor(theme.panel.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }
}

/// Opaque Graphite `--panel` card (`520 × 582` or `520 × 554`, `radius = 14 pt`, `PANEL.md` §2 "Look").
@MainActor
public final class PeekCardSurfaceView: KeelFlippedView, KeelThemeable {
    public static let cornerRadius: CGFloat = 14.0

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public var onBackgroundMouseDown: (() -> Void)?

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
        KeelDrawing.strokeRoundedRect(
            rect,
            radius: Self.cornerRadius,
            lineWidth: theme.increaseContrast ? 1.25 : 1.0,
            color: theme.line
        )
    }
}
