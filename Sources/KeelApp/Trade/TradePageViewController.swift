import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// `Trade` page view controller (`⌘2`; `PLAN.md` A03 & "Working at the same time").
///
/// Hosts and switches cleanly between:
/// - Chart `List` layout: leading `300 pt` `ListPaneView` (when sidebar is hidden), `44 pt` `TradeQuoteHeaderView`,
///   `32 pt` `ChartToolbarView`, `22 pt` `ChartReadoutView`, Core Graphics / `CALayer` `ChartCanvasView` (`A12`),
///   floating `.alerts` Undo `KeelNoteBarView`, `ReplayTimelineBarView` (`A04`), and `TradeDetailViewController` (`A04`, `⇧⌘Y`),
/// - `TradeGalleryView` (`A04`, `⌥⌘2`), and
/// - `OptionChainViewController` (`A07`, `Trade › Option Chain`).
@MainActor
public final class TradePageViewController: NSViewController {
    public let store: KeelStore
    public let listPaneView: ListPaneView
    public let quoteHeaderView: TradeQuoteHeaderView
    public let chartToolbarView: ChartToolbarView
    public let chartReadoutView: ChartReadoutView
    public let chartCanvasView: ChartCanvasView
    public let replayTimelineBarView: ReplayTimelineBarView
    public let detailViewController: TradeDetailViewController
    public let galleryView: TradeGalleryView
    public let optionChainViewController: OptionChainViewController
    var mainView: NSView {
        if !optionChainViewController.view.isHidden { return optionChainViewController.chainTableView.keyboardView }
        return galleryView.isHidden ? chartCanvasView : galleryView.tilesView
    }

    public private(set) var currentChartViewModel: TradeChartViewModel?

    public var theme: KeelTheme {
        didSet {
            containerView.theme = theme
            listPaneView.theme = theme
            quoteHeaderView.theme = theme
            chartToolbarView.theme = theme
            chartReadoutView.theme = theme
            chartCanvasView.theme = theme
            chartAlertsNoteView?.theme = theme
            replayTimelineBarView.theme = theme
            detailViewController.theme = theme
            galleryView.theme = theme
            optionChainViewController.theme = theme
        }
    }

    private let containerView: TradeHostContainerView
    private var chartAlertsNoteView: KeelNoteBarView?
    private var dragTargetsByLineId: [String: ChartDraggableTagTarget] = [:]
    private var observerToken: UUID?
    private var isUpdatingFromCanvasHover = false
    private(set) var lastProjectedBox: ChartBox = ChartBox(x: 0, y: 0, width: 860, height: 420)
    private var lastProjectedStoreVersion: UInt64 = .max
    private var lastProjectedWidth: CGFloat = -1
    private var lastProjectedHeight: CGFloat = -1
    private var pendingInteractionTask: Task<Void, Never>?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.listPaneView = ListPaneView(store: store, isEmbeddedInSidebar: false, theme: theme)
        self.quoteHeaderView = TradeQuoteHeaderView(store: store, theme: theme)
        self.chartToolbarView = ChartToolbarView(store: store, theme: theme)
        self.chartReadoutView = ChartReadoutView(theme: theme)
        self.chartCanvasView = ChartCanvasView(style: .full, theme: theme)
        self.replayTimelineBarView = ReplayTimelineBarView(store: store, theme: theme)
        self.detailViewController = TradeDetailViewController(store: store, theme: theme)
        self.galleryView = TradeGalleryView(store: store, theme: theme)
        self.optionChainViewController = OptionChainViewController(store: store, theme: theme)
        self.containerView = TradeHostContainerView(theme: theme)
        super.init(nibName: nil, bundle: nil)

        addChild(detailViewController)
        addChild(optionChainViewController)
        wireChartCanvasClosures()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        containerView.addSubview(listPaneView)
        containerView.addSubview(quoteHeaderView)
        containerView.addSubview(chartToolbarView)
        containerView.addSubview(chartReadoutView)
        containerView.addSubview(chartCanvasView)
        containerView.addSubview(replayTimelineBarView)
        containerView.addSubview(detailViewController.view)
        containerView.addSubview(galleryView)
        containerView.addSubview(optionChainViewController.view)
        containerView.onLayout = { [weak self] in
            self?.layoutRegions()
        }
        fold.onFrame = { [weak self] in
            self?.containerView.needsLayout = true
            self?.containerView.layoutSubtreeIfNeeded()
        }
        containerView.onKeyDown = { [weak self] event in
            self?.handleChartKeyEvent(event) ?? false
        }
        view = containerView

        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return Self.isPageVisible(in: store)
        }) { [weak self] in
            guard let self else { return }
            self.lastProjectedStoreVersion = .max
            self.syncModeAndLayout()
        }
        syncModeAndLayout()
    }

    private static func isPageVisible(in store: KeelStore) -> Bool {
        !store.isLocked && store.navigation.page == .trade
    }

    private var isPageVisible: Bool { Self.isPageVisible(in: store) }

    public var currentChartBox: ChartBox {
        lastProjectedBox
    }

    /// Cancels in-flight interaction/watchlist/option-chain tasks and unregisters the store observer on teardown.
    public func stop() {
        pendingInteractionTask?.cancel()
        pendingInteractionTask = nil
        store.setTradeChartVisible(nil)
        listPaneView.stop()
        optionChainViewController.stop()
        if let token = observerToken {
            store.removeObserver(token)
            observerToken = nil
        }
    }

    /// Asynchronously refreshes `currentChartViewModel` and `listPaneView` against `store`.
    public func refreshAsyncState() async {
        await pendingInteractionTask?.value
        await listPaneView.refreshAsyncState()
        let vm = await store.tradeChartViewModel(
            box: lastProjectedBox,
            viewportHeight: Double(max(240, containerView.bounds.height))
        )
        applyProjectedViewModel(vm)
    }

    public func syncModeAndLayout() {
        let isOptions = (store.navigation.tradeSubView == .optionChain)
        let isGallery = (!isOptions && store.navigation.tradeDisplayMode == .gallery)
        let isChartList = (!isOptions && !isGallery)
        let showInPageList = isChartList && !store.settings.showSidebar && !store.isSidebarCrowdedOut
        let showDetails = isChartList && store.settings.showTradeDetails

        optionChainViewController.view.hide(!isOptions)
        galleryView.hide(!isGallery)
        listPaneView.hide(!showInPageList)
        quoteHeaderView.hide(!isChartList)
        chartToolbarView.hide(!isChartList)
        chartReadoutView.hide(!isChartList)
        chartCanvasView.hide(!isChartList)
        replayTimelineBarView.hide(!isChartList)
        if !isChartList { fold.stop() }
        // While it folds the lower half is still seen; the layout after the last frame hides it.
        let isFolding = isChartList && (fold.isMoving || laidOut?.showsDetails == true && fold.isWanted(containerView, theme))
        if showDetails || !isFolding { detailViewController.view.hide(!showDetails) }
        quoteHeaderView.isDockedPeekOpen = store.overlays.isPeekOpen && !store.overlays.isPeekFloating

        if !isChartList {
            chartAlertsNoteView?.isHidden = true
            store.setTradeChartVisible(nil)
        } else if !isPageVisible {
            store.setTradeChartVisible(nil)
        } else {
            chartAlertsNoteView?.isHidden = false
            syncChartProjectionSynchronously(forBox: lastProjectedBox)
        }

        containerView.needsLayout = true
        containerView.needsDisplay = true
    }

    /// The height of the chart while the lower half folds or opens: the chart, the bar and the lower half are laid out from it.
    let fold = PageFold()
    /// What stood here at the last layout: a fold begins from this height, and only in a page of the same size.
    private var laidOut: (size: CGSize, showsDetails: Bool, chartHeight: CGFloat)?

    private func layoutRegions() {
        let bounds = containerView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        optionChainViewController.view.frame = bounds
        galleryView.frame = bounds

        guard store.navigation.tradeSubView == .chart,
              store.navigation.tradeDisplayMode == .list else {
            fold.stop()
            laidOut = nil
            return
        }

        let showListCol = !store.settings.showSidebar && !store.isSidebarCrowdedOut
        let listW: CGFloat = showListCol ? min(300, max(212, bounds.width * 0.32)) : 0
        if showListCol {
            listPaneView.frame = CGRect(x: 0, y: 0, width: listW, height: bounds.height)
        }

        let gutter: CGFloat = showListCol ? 0 : 14
        let mainX = listW + gutter
        let mainW = max(0, bounds.width - listW - gutter * 2)
        let totalH = bounds.height

        let headH: CGFloat = min(TradeQuoteHeaderView.headerHeight, totalH)
        let tlH: CGFloat = min(store.replayEngine.isCollapsed ? 28 : 40, max(0, totalH - headH))
        let showDetails = store.settings.showTradeDetails
        // The chart at rest, with the lower half and without it.
        let openH = min(max(240, totalH - headH - tlH - 312), max(0, totalH - headH - tlH))
        let foldedH = max(0, totalH - headH - tlH)
        let restingH = showDetails ? openH : foldedH
        if let laidOut, laidOut.size == bounds.size, fold.isWanted(containerView, theme) {
            if laidOut.showsDetails != showDetails { fold.begin(from: laidOut.chartHeight, to: restingH, in: containerView) }
        } else {
            fold.stop()
        }
        let chartH = fold.value() ?? restingH
        let detailH = max(0, totalH - headH - tlH - openH)

        quoteHeaderView.frame = CGRect(x: mainX, y: 0, width: mainW, height: headH)

        let toolbarH = min(ChartToolbarView.barHeight, chartH)
        let readoutH = min(ChartReadoutView.barHeight, max(0, chartH - toolbarH))
        let canvasH = max(0, chartH - toolbarH - readoutH)

        chartToolbarView.frame = CGRect(x: mainX, y: headH, width: mainW, height: toolbarH)
        chartReadoutView.frame = CGRect(x: mainX, y: headH + toolbarH, width: mainW, height: readoutH)
        chartCanvasView.frame = CGRect(x: mainX, y: headH + toolbarH + readoutH, width: mainW, height: canvasH)

        if let noteBar = chartAlertsNoteView {
            let noteW = min(max(220, mainW * 0.58), 440)
            noteBar.frame = CGRect(
                x: chartCanvasView.frame.minX + 10,
                y: chartCanvasView.frame.minY + 6,
                width: noteW,
                height: 28
            )
        }

        replayTimelineBarView.frame = CGRect(x: mainX, y: headH + chartH, width: mainW, height: tlH)
        // It keeps its height on the way and leaves over the lower edge of the window.
        if showDetails || fold.isMoving {
            detailViewController.view.frame = CGRect(x: mainX, y: headH + chartH + tlH, width: mainW, height: detailH)
        }
        detailViewController.view.hide(!showDetails && !fold.isMoving)
        laidOut = (bounds.size, showDetails, chartH)

        // What the page knows about the chart follows when it stands; the canvas draws itself at every height.
        if mainW >= 200, chartH >= 120, !fold.isMoving {
            let newBox = ChartBox(x: 0, y: 0, width: Double(mainW), height: Double(chartH))
            if abs(mainW - lastProjectedWidth) > 0.5
                || abs(chartH - lastProjectedHeight) > 0.5
                || lastProjectedStoreVersion != store.stateVersion {
                guard isPageVisible else { return }
                lastProjectedBox = newBox
                lastProjectedWidth = mainW
                lastProjectedHeight = chartH
                syncChartProjectionSynchronously(forBox: newBox)
            }
        }
    }

    // MARK: - ChartCanvasView Closure Wiring

    private func wireChartCanvasClosures() {
        chartCanvasView.onHover = { [weak self] hoverEvent in
            guard let self, !self.isUpdatingFromCanvasHover else { return }
            self.isUpdatingFromCanvasHover = true
            defer { self.isUpdatingFromCanvasHover = false }
            if let ev = hoverEvent {
                // The canvas moves its crosshair itself; of everything else only the readout follows.
                guard let shown = self.currentChartViewModel else { return }
                let next = self.store.pointAtTradeChart(
                    x: Double(ev.locationInView.x), y: Double(ev.locationInView.y), barIndex: ev.barIndex, in: shown
                )
                self.currentChartViewModel = next
                if next.readout != shown.readout { self.chartReadoutView.displayModel = ChartReadoutDisplayModel(next.readout) }
            } else {
                self.store.clearTradeChartHover()
                self.chartCanvasView.model.crosshair = nil
            }
        }

        chartCanvasView.onPinBar = { [weak self] pinEvent in
            guard let self else { return }
            if let ev = pinEvent {
                // The chart stays where it is, also when the pinned bar leaves on the left one day.
                self.store.viewTradeChart(self.chartCanvasView.shownPart, of: self.chartCanvasView.model.bars, in: self.lastProjectedBox)
                var inst = self.store.tradeChartState.instance()
                inst.pinnedBar = PinnedBarAnchor(bar: ev.bar)
                self.store.tradeChartState.instancesById[ChartInstanceState.mainInstanceId] = inst
                self.lastProjectedStoreVersion = .max
                self.syncChartProjectionSynchronously(forBox: self.lastProjectedBox)
            } else {
                self.store.unpinTradeChartBar()
            }
        }

        chartCanvasView.onViewportChange = { [weak self] viewport in
            guard let self else { return }
            self.store.viewTradeChart(
                viewport.part, of: self.chartCanvasView.model.bars, in: self.lastProjectedBox,
                isAtRest: viewport.isAtRest, needsOlder: viewport.needsOlder
            )
        }

        chartCanvasView.onBackToNewest = { [weak self] in self?.store.showNewestTradeChartBars() }

        chartCanvasView.onLineDragChanged = { [weak self] dragEvent in
            guard let self, let target = self.dragTargetsByLineId[dragEvent.lineId] else { return }
            self.store.moveTradeChartTag(target, from: dragEvent.originalPrice, to: dragEvent.price)
        }

        chartCanvasView.onLineDragEnded = { [weak self] dragEvent in
            guard let self else { return }
            guard let target = self.dragTargetsByLineId[dragEvent.lineId] else { return }
            self.store.moveTradeChartTag(target, from: dragEvent.originalPrice, to: dragEvent.price)
            self.pendingInteractionTask = Task { @MainActor in
                await self.store.endTradeChartTagDrag(cancelled: dragEvent.isCancelled)
            }
        }

        chartCanvasView.onLineSelected = { [weak self] lineId in
            guard let self else { return }
            if lineId.hasPrefix("o:") {
                let orderId = String(lineId.dropFirst(2))
                self.store.setSelection(.order(id: orderId))
                if self.store.portfolioState.pendingModificationsByOrderId[orderId] != nil && self.store.tradeGate.isAllowed {
                    _ = self.store.openModifyOrderReview(orderId: orderId)
                }
            }
        }

        chartCanvasView.onLinePendingDrop = { [weak self] lineId in
            guard let self, lineId.hasPrefix("o:") else { return }
            let orderId = String(lineId.dropFirst(2))
            self.store.discardPendingOrderModification(orderId: orderId)
        }

        chartCanvasView.onRightClick = { [weak self] ctxEvent in
            self?.presentChartContextMenu(for: ctxEvent)
        }

        chartCanvasView.onOptionClick = { [weak self] ctxEvent in
            guard let self else { return }
            self.pendingInteractionTask = Task { @MainActor in
                _ = await self.store.createInstantPriceAlert(atRawPrice: ctxEvent.alertSnappedPrice)
            }
        }

        chartCanvasView.onLeaveTool = { [weak self] in _ = self?.store.handleTradeChartEscape() }

        // The card has its title and its words while the drawing is still being made.
        chartCanvasView.wordsOfTool = { [weak self] event in
            var overlay = event.overlay
            guard let self else { return overlay }
            switch overlay.tool {
            case .measure(let kind): overlay.titleOverride = kind.localizedTitle(using: self.store.localizer)
            case .pattern(let kind): overlay.titleOverride = kind.localizedTitle(using: self.store.localizer)
            }
            self.putWordsOnTool(&overlay)
            overlay.ruleTexts = (event.measurement?.summaryLines ?? event.pattern?.displayRules ?? []).map { self.store.explained($0) }
            return overlay
        }

        chartCanvasView.onToolUpdate = { [weak self] toolEvent in
            guard let self else { return }
            guard let toolEvent else {
                self.store.clearTradeChartToolDrawing(leaveTool: false)
                return
            }
            guard toolEvent.isCompleted else { return }
            let activeTool: ActiveChartTool
            switch toolEvent.overlay.tool {
            case .measure(let m): activeTool = .measure(m)
            case .pattern(let p): activeTool = .pattern(p)
            }
            let (start, end) = (toolEvent.overlay.start, toolEvent.overlay.end)
            self.store.drawOnTradeChart(
                activeTool, from: (start.barIndex, start.price), to: (end.barIndex, end.price), of: self.chartCanvasView.model.bars
            )
            self.lastProjectedStoreVersion = .max
            self.syncChartProjectionSynchronously(forBox: self.lastProjectedBox)
        }

        chartCanvasView.onEmptyStateAction = { [weak self] in
            guard let self, let action = self.currentChartViewModel?.emptyState?.action else { return }
            switch action {
            case .showExtendedHours: self.store.setTradeChartExtendedHours(true)
            case .showDailyBars: self.store.selectTradeChartInterval("D")
            case .showHourBars: self.store.selectTradeChartInterval("1h")
            case .none: break
            }
        }
    }

    public func presentChartContextMenu(for ctxEvent: ChartContextPriceEvent) {
        let sym = store.navigation.activeSymbol
        let loc = store.localizer
        let pb = store.phraseBook
        let isIndex = store.chartContract(forSymbol: sym)?.kind == .index
        let gate = store.currentTradeGate(forSymbol: sym)
        let chartInst = store.tradeChartState.instance()
        let formattedAlertPx = KeelFormat.price(ctxEvent.alertSnappedPrice, upTo: store.chartDecimals(forSymbol: sym))

        var items: [ContextMenuItemSpec] = []
        if !isIndex {
            items.append(
                ContextMenuItemSpec(
                    id: "ch-buy:\(sym)",
                    title: loc.format("trade.buySymbolEllipsis", sym),
                    commandId: .buy,
                    isEnabled: gate.isAllowed,
                    disabledReason: gate.isAllowed ? nil : gate.reason
                )
            )
            items.append(
                ContextMenuItemSpec(
                    id: "ch-sell:\(sym)",
                    title: loc.format("trade.sellSymbolEllipsis", sym),
                    commandId: .sell,
                    isEnabled: gate.isAllowed,
                    disabledReason: gate.isAllowed ? nil : gate.reason
                )
            )
            items.append(TradeMenuSpecCodec.separator(1))
            if ctxEvent.alertSnappedPrice > 0 {
                items.append(
                    ContextMenuItemSpec(
                        id: "ch-alertAt:\(formattedAlertPx)",
                        title: loc.format("trade.alertAtPrice", formattedAlertPx),
                        isEnabled: true
                    )
                )
            }
        }

        let canCarryAlert = !isIndex || store.settings.alertConfiguration.allowIndexAlerts
        items.append(
            ContextMenuItemSpec(
                id: "ch-addAlert",
                title: loc.string("watchlist.addAlertEllipsis"),
                commandId: .alert,
                isEnabled: canCarryAlert,
                disabledReason: canCarryAlert ? nil : pb.indexNoAlerts
            )
        )
        items.append(
            ContextMenuItemSpec(
                id: "ch-chain",
                title: loc.string("trade.showOptionChain"),
                commandId: .chain,
                isEnabled: !isIndex,
                disabledReason: isIndex ? pb.indexNotTradable : nil
            )
        )
        items.append(TradeMenuSpecCodec.separator(2))
        items.append(ContextMenuItemSpec(id: "ch-zoomIn", title: loc.string("trade.zoomIn"), isEnabled: store.canZoomTradeChart(by: 1)))
        items.append(ContextMenuItemSpec(id: "ch-zoomOut", title: loc.string("trade.zoomOut"), isEnabled: store.canZoomTradeChart(by: -1)))
        items.append(
            TradeMenuSpecCodec.checkable(
                actionId: "ch-ext",
                title: loc.string("trade.extendedHours"),
                isChecked: store.tradeChartState.showExtendedHours
            )
        )
        items.append(
            ContextMenuItemSpec(
                id: "ch-unpin",
                title: loc.string("trade.unpinBar"),
                isEnabled: chartInst.pinnedBar != nil
            )
        )

        let winPt = chartCanvasView.convert(ctxEvent.locationInView, to: PageOverlaySupport.rootView(of: chartCanvasView))
        store.presentContextMenu(ContextMenuOverlay(x: Double(winPt.x), y: Double(winPt.y), items: items))
    }

    private func handleChartKeyEvent(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if chartCanvasView.leaveWithEscape() {
                return true
            }
            if store.handleTradeChartEscape() {
                return true
            }
            return false
        }
        let chars = event.charactersIgnoringModifiers ?? ""
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if chars == "+" || chars == "=" {
                store.zoomTradeChart(by: 1)
                return true
            }
            if chars == "-" {
                store.zoomTradeChart(by: -1)
                return true
            }
            // On the timeline the arrows move the playhead, also while the pointer rests on the chart.
            guard !MainWindowController.isReplayTimelineFocused(in: view.window) else { return false }
            if event.keyCode == 123 {
                chartCanvasView.releaseHover()
                return store.stepTradeChartHoverBar(direction: -1, in: lastProjectedBox)
            }
            if event.keyCode == 124 {
                chartCanvasView.releaseHover()
                return store.stepTradeChartHoverBar(direction: 1, in: lastProjectedBox)
            }
        }
        return false
    }

    // MARK: - Synchronous & Async Chart Projection Into Views

    /// `O H L C`, in the words of the language.
    static func priceLabels(_ localizer: Localizer) -> [String] {
        ["open", "high", "low", "close"].map { localizer.string("chart.letter.\($0)") }
    }

    /// Says which of the two shapes of the page can be seen, builds the chart from what the store has and draws it.
    private func syncChartProjectionSynchronously(forBox box: ChartBox) {
        lastProjectedStoreVersion = store.stateVersion
        store.setTradeChartVisible(box)
        applyProjectedViewModel(store.tradeChartViewModelImmediate(box: box))
    }

    private func applyProjectedViewModel(_ vm: TradeChartViewModel) {
        currentChartViewModel = vm
        quoteHeaderView.displayModel = TradeQuoteHeaderDisplayModel(vm.quoteHeader)
        chartToolbarView.intervalGroupLabel = store.localizer.string("a11y.group.interval")
        chartToolbarView.displayModel = ChartToolbarDisplayModel(vm.toolbar)
        chartReadoutView.priceLabels = Self.priceLabels(store.localizer)
        chartReadoutView.volPrefixLabel = store.localizer.string("trade.volLabel")
        chartReadoutView.displayModel = ChartReadoutDisplayModel(vm.readout)

        var targets: [String: ChartDraggableTagTarget] = [:]
        for line in vm.horizontalLevels {
            if let t = line.dragTarget {
                targets[line.id] = t
            }
        }
        dragTargetsByLineId = targets

        if !isUpdatingFromCanvasHover {
            chartCanvasView.model = makeCanvasModel(from: vm)
        }
        syncAlertsNoteBar(note: vm.alertsUndoBanner)
    }

    private func syncAlertsNoteBar(note: InlineNote?) {
        guard let note, store.navigation.tradeSubView == .chart, store.navigation.tradeDisplayMode == .list else {
            chartAlertsNoteView?.removeFromSuperview()
            chartAlertsNoteView = nil
            return
        }
        let tone: KeelNoteTone = note.kind == .warning ? .warning : (note.kind == .error ? .error : .neutral)
        let model = KeelNoteBarModel(
            text: note.text,
            tone: tone,
            undoTitle: note.canUndo ? store.phraseBook.undo : nil,
            dismissAccessibilityLabel: store.accessibilityLabels.dismissButtonLabel()
        )
        let bar = chartAlertsNoteView ?? KeelNoteBarView(model: model, theme: theme)
        bar.model = model
        bar.onUndo = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.performUndo(entryId: note.undoEntryId)
            }
        }
        bar.onDismiss = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.store.dismissInlineNote(in: .alerts)
            }
        }
        if chartAlertsNoteView == nil {
            containerView.addSubview(bar)
            chartAlertsNoteView = bar
            containerView.needsLayout = true
        }
    }

    private func makeCanvasModel(from vm: TradeChartViewModel) -> ChartCanvasModel {
        let loc = store.localizer
        let spec = ChartIntervalCatalog.spec(for: vm.toolbar.activeIntervalId)
        let schedule = store.chartSchedule(forSymbol: vm.symbol)
        let quote = store.chartQuote(forSymbol: vm.symbol)

        let sessionLabels: [SessionKind: String] = vm.toolbar.isExtendedHoursEnabled
            ? [
                .weekend: loc.string("trade.session.weekend"),
                .early: loc.string("trade.session.early"),
                .overnight: loc.string("trade.session.overnight"),
                .preMarket: loc.string("trade.session.preMarket"),
                .afterHours: loc.string("trade.session.afterHours")
            ]
            : [:]

        let mas: [ChartAverageSpec] = store.settings.showMovingAverages
            ? store.tradeChartState.enabledMovingAverages.map { .ma($0) }
            : []

        let vpSpec: ChartVolumeProfileSpec?
        if store.settings.showVolumeProfile, let vp = vm.volumeProfile {
            vpSpec = ChartVolumeProfileSpec(bins: vp.bins, maxWidthFraction: 0.18, caption: vp.caption)
        } else {
            vpSpec = nil
        }

        let taggedLines: [ChartTaggedLine] = vm.horizontalLevels.map { lvl in
            var cleanLabel = lvl.displayText
            if cleanLabel.hasPrefix("\u{2191} ") || cleanLabel.hasPrefix("\u{2193} ") {
                cleanLabel = String(cleanLabel.dropFirst(2))
            }
            let tone = Self.mapLineTone(level: lvl)
            return ChartTaggedLine(
                id: lvl.id,
                price: lvl.price,
                label: cleanLabel,
                tone: tone,
                tagPlacement: .plotTrailing,
                isDraggable: lvl.isDraggable,
                isSelected: lvl.isSelectedOrder,
                showsBellIcon: lvl.hasBellIcon,
                showsPendingDropButton: lvl.isPendingModification,
                // `vm.scalePrices` says which lines the scale takes in.
                includeInAutoScale: false,
                tooltip: lvl.tooltip
            )
        }

        var shadedZones: [ChartShadedZone] = []
        var cornerNote: String?
        for zone in vm.zones {
            if zone.kind == .cornerNote {
                cornerNote = zone.labelText
                continue
            }
            let lo = vm.frame.price(atY: zone.y + zone.height)
            let hi = vm.frame.price(atY: zone.y)
            let zTone: ChartZoneTone
            switch zone.kind {
            case .bracketGain: zTone = .gain
            case .bracketLoss: zTone = .loss
            case .trailingBand: zTone = .trail
            case .cornerNote: zTone = .accent
            }
            shadedZones.append(
                ChartShadedZone(
                    id: zone.id,
                    lowPrice: min(lo, hi),
                    highPrice: max(lo, hi),
                    tone: zTone,
                    label: zone.labelText
                )
            )
        }

        let pinnedBar: ChartPinnedBar? = vm.pinnedVolumeHighlight.map {
            ChartPinnedBar(barIndex: $0.barIndex, volumeBadgeText: $0.calloutLabel)
        }

        let crosshair: ChartCrosshairState?
        if let ch = vm.crosshair {
            // The label at the time axis leaves "ET" out; the values line above the chart says it.
            crosshair = .pointer(x: ch.x, y: ch.y)
        } else {
            crosshair = nil
        }

        let activeToolSelection: ChartToolSelection? = vm.toolbar.activeTool.map { t in
            switch t {
            case .measure(let m): return .measure(m)
            case .pattern(let p): return .pattern(p)
            }
        }

        var toolOverlay: ChartToolOverlay?
        if let drawn = vm.toolOverlay {
            let sel: ChartToolSelection
            switch drawn.tool {
            case .measure(let m): sel = .measure(m)
            case .pattern(let p): sel = .pattern(p)
            }
            toolOverlay = ChartToolOverlay(
                tool: sel,
                start: KeelUI.ChartToolAnchor(barIndex: drawn.place.startBar, price: drawn.place.startPrice),
                end: KeelUI.ChartToolAnchor(barIndex: drawn.place.endBar, price: drawn.place.endPrice),
                titleOverride: drawn.title,
                ruleTexts: drawn.ruleLines.map(\.text)
            )
            if var worded = toolOverlay {
                putWordsOnTool(&worded)
                toolOverlay = worded
            }
        }

        let visibleRange: ClosedRange<Int>? = !vm.bars.isEmpty
            ? (max(0, vm.frame.fromIndex)...min(vm.bars.count - 1, max(0, vm.frame.toIndex)))
            : nil

        let lastPx = vm.lastPriceTag?.price ?? quote?.last

        let emptySpec = vm.emptyState.map {
            ChartEmptyStateSpec(message: $0.message, actionTitle: $0.actionTitle)
        }

        var model = ChartCanvasModel(
            bars: vm.bars,
            interval: spec.barInterval,
            decimals: store.chartDecimals(forSymbol: vm.symbol),
            priceStep: store.chartPriceStep(forSymbol: vm.symbol, at: quote?.last),
            seriesMode: store.tradeChartState.chartMode == .line ? .line : .candles,
            candleFillStyle: vm.toolbar.isHollowRisingCandles ? .hollow : .filled,
            showsSessionBands: vm.toolbar.isExtendedHoursEnabled,
            sessionLabels: sessionLabels,
            schedule: schedule,
            dayLabelStyle: .shortDate,
            previousClose: quote?.previousClose,
            lastPrice: lastPx,
            lastPriceIsUp: SemanticValueTone.forChange(quote?.change ?? 0, ofSymbol: vm.symbol) == .positive,
            countdownText: vm.lastPriceTag?.countdownOrStatusText,
            isFrozen: vm.quoteHeader.isFrozen,
            averages: mas,
            showsVolume: store.showsChartVolume(forSymbol: vm.symbol),
            volumeProfile: vpSpec,
            lines: taggedLines,
            shadedZones: shadedZones,
            pinnedBar: pinnedBar,
            crosshair: crosshair,
            activeTool: activeToolSelection,
            toolOverlay: toolOverlay,
            visibleRange: visibleRange,
            gapRightBars: 3.0,
            includePrices: vm.scalePrices,
            cornerNote: vm.historyNote ?? cornerNote ?? vm.volumeProfileNote,
            emptyState: emptySpec,
            accessibilitySummary: "\(vm.symbol) \(vm.toolbar.activeIntervalShortLabel)"
        )
        model.lastPriceTooltip = vm.lastPriceTag?.tooltip
        model.barsBefore = vm.barsBefore
        model.part = vm.part
        model.automaticCount = store.automaticTradeChartCount(in: lastProjectedBox)
        model.today = store.chartToday(schedule)
        model.fitPricesTitle = loc.string("chart.fitPrices")
        model.fitPricesTooltip = loc.string("chart.tip.fitPrices")
        model.clearToolTooltip = loc.string("chart.tip.clearDrawing")
        model.dropChangeTooltip = loc.string("chart.tip.dropChange")
        return model.withDates(inLocale: loc.language.localeIdentifier)
    }

    private func putWordsOnTool(_ overlay: inout ChartToolOverlay) {
        overlay.clearActionTitle = store.localizer.string("trade.clear")
        overlay.necklinePrefix = store.localizer.string("trade.necklinePrefix")
        overlay.targetPrefix = store.localizer.string("trade.targetPrefix")
    }

    private static func mapLineTone(level: TradeChartHorizontalLineViewModel) -> ChartLineTone {
        switch level.kind {
        case .averageCost:
            return .averageCost
        case .order:
            return level.side == .buy ? .buyOrder : .sellOrder
        case .alert:
            return .alert
        case .draft:
            if level.isFixedQuoteMark { return .draftPegged }
            if level.id == "d:target" { return .draftTarget }
            if level.id == "d:stop" { return .draftStop }
            return level.side == .sell ? .draftSell : .draftBuy
        case .mark, .last:
            return .neutral
        }
    }
}

@MainActor
private final class TradeHostContainerView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func keyDown(with event: NSEvent) {
        if let onKeyDown, onKeyDown(event) {
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}
