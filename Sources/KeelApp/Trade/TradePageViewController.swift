import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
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
    private var lastProjectedBox: ChartBox = ChartBox(x: 0, y: 0, width: 860, height: 420)
    private var lastProjectedStoreVersion: UInt64 = .max
    private var lastProjectedWidth: CGFloat = -1
    private var lastProjectedHeight: CGFloat = -1
    private var pendingInteractionTask: Task<Void, Never>?
    private var chartProjectionTask: Task<Void, Never>?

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
        containerView.onKeyDown = { [weak self] event in
            self?.handleChartKeyEvent(event) ?? false
        }
        view = containerView

        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.navigation.page == .trade
        }) { [weak self] in
            guard let self else { return }
            self.lastProjectedStoreVersion = .max
            self.syncModeAndLayout()
        }
        syncModeAndLayout()
    }

    public var currentChartBox: ChartBox {
        lastProjectedBox
    }

    /// Cancels in-flight interaction/watchlist/option-chain tasks and unregisters the store observer on teardown.
    public func stop() {
        pendingInteractionTask?.cancel()
        pendingInteractionTask = nil
        chartProjectionTask?.cancel()
        chartProjectionTask = nil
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
        let showInPageList = isChartList && !store.settings.showSidebar
        let showDetails = isChartList && store.settings.showTradeDetails

        optionChainViewController.view.isHidden = !isOptions
        galleryView.isHidden = !isGallery
        listPaneView.isHidden = !showInPageList
        quoteHeaderView.isHidden = !isChartList
        chartToolbarView.isHidden = !isChartList
        chartReadoutView.isHidden = !isChartList
        chartCanvasView.isHidden = !isChartList
        replayTimelineBarView.isHidden = !isChartList
        detailViewController.view.isHidden = !showDetails
        quoteHeaderView.isDockedPeekOpen = store.overlays.isPeekOpen && !store.overlays.isPeekFloating

        if !isChartList {
            chartAlertsNoteView?.isHidden = true
        } else {
            chartAlertsNoteView?.isHidden = false
            syncChartProjectionSynchronously(forBox: lastProjectedBox)
        }

        containerView.needsLayout = true
        containerView.needsDisplay = true
    }

    private func layoutRegions() {
        let bounds = containerView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        optionChainViewController.view.frame = bounds
        galleryView.frame = bounds

        guard store.navigation.tradeSubView == .chart,
              store.navigation.tradeDisplayMode == .list else {
            return
        }

        let showListCol = !store.settings.showSidebar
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
        let chartH: CGFloat
        if showDetails {
            let candidate = totalH - headH - tlH - 312
            chartH = min(max(240, candidate), max(0, totalH - headH - tlH))
        } else {
            chartH = max(0, totalH - headH - tlH)
        }
        let detailH = showDetails ? max(0, totalH - headH - tlH - chartH) : 0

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
        if showDetails {
            detailViewController.view.frame = CGRect(x: mainX, y: headH + chartH + tlH, width: mainW, height: detailH)
        }

        if mainW >= 200, chartH >= 120 {
            let newBox = ChartBox(x: 0, y: 0, width: Double(mainW), height: Double(chartH))
            if abs(mainW - lastProjectedWidth) > 0.5
                || abs(chartH - lastProjectedHeight) > 0.5
                || lastProjectedStoreVersion != store.stateVersion {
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
                self.store.hoverTradeChart(
                    x: Double(ev.locationInView.x),
                    y: Double(ev.locationInView.y),
                    in: self.lastProjectedBox
                )
            } else {
                self.store.clearTradeChartHover()
            }
        }

        chartCanvasView.onPinBar = { [weak self] pinEvent in
            guard let self else { return }
            if let ev = pinEvent {
                var inst = self.store.tradeChartState.instance()
                let anchor = PinnedBarAnchor(bar: ev.bar)
                inst.pinnedBar = anchor
                self.store.tradeChartState.instancesById[ChartInstanceState.mainInstanceId] = inst
                self.lastProjectedStoreVersion = .max
                self.syncChartProjectionSynchronously(forBox: self.lastProjectedBox)
            } else {
                self.store.unpinTradeChartBar()
            }
        }

        chartCanvasView.onLineDragEnded = { [weak self] dragEvent in
            guard let self else { return }
            let moved = !dragEvent.isCancelled && abs(dragEvent.price - dragEvent.originalPrice) >= 1e-6
            guard let target = self.dragTargetsByLineId[dragEvent.lineId] else { return }
            self.store.tradeChartState.tagDrag = ChartTagDragState(
                instanceId: ChartInstanceState.mainInstanceId,
                target: target,
                initialPrice: dragEvent.originalPrice,
                startY: 0,
                currentY: moved ? 12 : 0,
                currentPrice: dragEvent.price,
                hasMoved: moved
            )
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

        chartCanvasView.onToolUpdate = { [weak self] toolEvent in
            guard let self else { return }
            guard let toolEvent else {
                self.store.clearTradeChartToolDrawing(leaveTool: false)
                return
            }
            guard toolEvent.isCompleted else { return }
            var inst = self.store.tradeChartState.instance()
            let activeTool: ActiveChartTool
            switch toolEvent.overlay.tool {
            case .measure(let m): activeTool = .measure(m)
            case .pattern(let p): activeTool = .pattern(p)
            }
            inst.activeTool = activeTool
            inst.toolDrawing = ChartToolDragState(
                tool: activeTool,
                start: KeelCore.ChartToolAnchor(
                    barIndex: toolEvent.overlay.start.barIndex,
                    price: toolEvent.overlay.start.price
                ),
                end: KeelCore.ChartToolAnchor(
                    barIndex: toolEvent.overlay.end.barIndex,
                    price: toolEvent.overlay.end.price
                ),
                isActivelyDragging: false
            )
            self.store.tradeChartState.instancesById[ChartInstanceState.mainInstanceId] = inst
            self.lastProjectedStoreVersion = .max
            self.syncChartProjectionSynchronously(forBox: self.lastProjectedBox)
        }

        chartCanvasView.onEmptyStateAction = { [weak self] in
            guard let self else { return }
            if !self.store.tradeChartState.showExtendedHours {
                self.store.setTradeChartExtendedHours(true)
            } else {
                self.store.selectTradeChartInterval("D")
            }
        }
    }

    public func presentChartContextMenu(for ctxEvent: ChartContextPriceEvent) {
        let sym = store.navigation.activeSymbol
        let loc = store.localizer
        let pb = store.phraseBook
        let instSpec = CanonicalMarket.instrument(for: sym)
        let isIndex = (instSpec?.kind == .index)
        let gate = store.currentTradeGate(forSymbol: sym)
        let chartInst = store.tradeChartState.instance()
        let formattedAlertPx = KeelFormat.decimal(ctxEvent.alertSnappedPrice, decimals: 2)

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
        items.append(ContextMenuItemSpec(id: "ch-zoomIn", title: loc.string("trade.zoomIn")))
        items.append(ContextMenuItemSpec(id: "ch-zoomOut", title: loc.string("trade.zoomOut")))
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

        var rootView: NSView = chartCanvasView
        while let next = rootView.superview {
            rootView = next
        }
        let winPt = chartCanvasView.convert(ctxEvent.locationInView, to: rootView)
        store.presentContextMenu(ContextMenuOverlay(x: Double(winPt.x), y: Double(winPt.y), items: items))
    }

    private func handleChartKeyEvent(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if chartCanvasView.simulateEscape() {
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
            if event.keyCode == 123 {
                return store.stepTradeChartHoverBar(direction: -1, in: lastProjectedBox)
            }
            if event.keyCode == 124 {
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

    private func syncChartProjectionSynchronously(forBox box: ChartBox) {
        lastProjectedStoreVersion = store.stateVersion
        chartProjectionTask?.cancel()
        chartProjectionTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let vm = await self.store.tradeChartViewModel(
                box: box,
                viewportHeight: Double(max(240, self.containerView.bounds.height))
            )
            guard !Task.isCancelled else { return }
            self.applyProjectedViewModel(vm)
        }
        // Immediate synchronous projection so first-frame offscreen snapshots & symbol/layout switches render with zero async lag.
        let needsImmediateFallback: Bool
        if let cached = currentChartViewModel,
           cached.symbol == store.navigation.activeSymbol,
           abs(cached.box.width - box.width) < 1.0,
           abs(cached.box.height - box.height) < 1.0 {
            needsImmediateFallback = false
        } else {
            needsImmediateFallback = true
        }
        if needsImmediateFallback {
            let syncProjection = buildImmediateProjection(forBox: box)
            quoteHeaderView.displayModel = syncProjection.header
            chartToolbarView.intervalGroupLabel = store.localizer.string("a11y.group.interval")
            chartToolbarView.displayModel = syncProjection.toolbar
            chartReadoutView.priceLabels = Self.priceLabels(store.localizer)
            chartReadoutView.volPrefixLabel = store.localizer.string("trade.volLabel")
            chartReadoutView.displayModel = syncProjection.readout
            dragTargetsByLineId = syncProjection.dragTargets
            if !isUpdatingFromCanvasHover {
                chartCanvasView.model = syncProjection.canvasModel
            } else {
                chartReadoutView.needsDisplay = true
            }
        }
        syncAlertsNoteBar(note: store.shownNote(for: .alerts))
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
        if let existing = chartAlertsNoteView {
            existing.model = model
        } else {
            let bar = KeelNoteBarView(
                model: model,
                theme: theme,
                onUndo: { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        _ = await self.store.performUndo(entryId: note.undoEntryId)
                    }
                },
                onDismiss: { [weak self] in
                    guard let self else { return }
                    Task { @MainActor in
                        await self.store.dismissInlineNote(in: .alerts)
                    }
                }
            )
            containerView.addSubview(bar)
            chartAlertsNoteView = bar
            containerView.needsLayout = true
        }
    }

    private func makeCanvasModel(from vm: TradeChartViewModel) -> ChartCanvasModel {
        let loc = store.localizer
        let spec = ChartIntervalCatalog.spec(for: vm.toolbar.activeIntervalId)
        let contract = CanonicalMarket.contract(for: vm.symbol)
        let schedule = contract.map { BarGenerator.sessionSchedule(for: $0) } ?? .usEquities
        let quote = store.equityOrIndexQuote(forSymbol: vm.symbol)
            ?? BarGenerator.quote(symbol: vm.symbol, tick: 0)
        let minTick = contract?.minTick ?? 0.01

        let sessionLabels: [SessionKind: String] = vm.toolbar.isExtendedHoursEnabled
            ? [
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
            let dayOff = store.replayEngine.isReplaying ? store.replayEngine.moment.tradeDayOffset : 0
            let bins = BarGenerator.volumeProfile(symbol: vm.symbol, dayOffset: dayOff).map {
                VolumeProfileBin(price: $0.price, size: $0.size)
            }
            vpSpec = ChartVolumeProfileSpec(bins: bins, maxWidthFraction: 0.18, caption: vp.caption)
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
            crosshair = .pointer(x: ch.x, y: ch.y, timeText: ch.timeLabel)
        } else {
            crosshair = nil
        }

        let activeToolSelection: ChartToolSelection? = vm.toolbar.activeTool.map { t in
            switch t {
            case .measure(let m): return .measure(m)
            case .pattern(let p): return .pattern(p)
            }
        }

        let toolOverlay: ChartToolOverlay?
        if let drawing = store.tradeChartState.instance().toolDrawing, let end = drawing.end {
            let sel: ChartToolSelection
            switch drawing.tool {
            case .measure(let m): sel = .measure(m)
            case .pattern(let p): sel = .pattern(p)
            }
            toolOverlay = ChartToolOverlay(
                tool: sel,
                start: KeelUI.ChartToolAnchor(barIndex: drawing.start.barIndex, price: drawing.start.price),
                end: KeelUI.ChartToolAnchor(barIndex: end.barIndex, price: end.price),
                titleOverride: vm.toolOverlay?.title,
                clearActionTitle: loc.string("trade.clear"),
                necklinePrefix: loc.string("trade.necklinePrefix"),
                targetPrefix: loc.string("trade.targetPrefix"),
                ruleTexts: vm.toolOverlay?.ruleLines.map(\.text)
            )
        } else {
            toolOverlay = nil
        }

        let visibleRange: ClosedRange<Int>? = !vm.bars.isEmpty
            ? (max(0, vm.frame.fromIndex)...min(vm.bars.count - 1, max(0, vm.frame.toIndex)))
            : nil

        let lastPx = vm.lastPriceTag?.price ?? quote?.last
        let nearInclude: [Double] = vm.horizontalLevels.compactMap { item in
            if item.kind == .draft || item.isFixedQuoteMark { return item.price }
            if item.kind == .order && abs(item.price - item.basePrice) > 1e-6 { return item.price }
            if let lp = lastPx, lp > 0, abs(item.price - lp) / lp < 0.035 { return item.price }
            return nil
        }

        let emptySpec = vm.emptyState.map {
            ChartEmptyStateSpec(message: $0.message, actionTitle: $0.actionTitle)
        }

        return ChartCanvasModel(
            bars: vm.bars,
            interval: spec.barInterval,
            decimals: 2,
            priceStep: minTick,
            seriesMode: store.tradeChartState.chartMode == .line ? .line : .candles,
            candleFillStyle: vm.toolbar.isHollowRisingCandles ? .hollow : .filled,
            showsSessionBands: vm.toolbar.isExtendedHoursEnabled,
            sessionLabels: sessionLabels,
            schedule: schedule,
            dayLabelStyle: .shortDate,
            previousClose: quote?.previousClose,
            lastPrice: lastPx,
            lastPriceIsUp: (quote?.change ?? 0) >= 0,
            countdownText: vm.lastPriceTag?.countdownOrStatusText,
            isFrozen: vm.quoteHeader.isFrozen,
            averages: mas,
            showsVolume: store.tradeChartState.showVolume,
            volumeProfile: vpSpec,
            lines: taggedLines,
            shadedZones: shadedZones,
            pinnedBar: pinnedBar,
            crosshair: crosshair,
            activeTool: activeToolSelection,
            toolOverlay: toolOverlay,
            visibleRange: visibleRange,
            gapRightBars: 3.0,
            includePrices: nearInclude,
            cornerNote: cornerNote,
            emptyState: emptySpec,
            accessibilitySummary: "\(vm.symbol) \(vm.toolbar.activeIntervalShortLabel)"
        ).withDates(inLocale: loc.language.localeIdentifier)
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
            if level.id == "d:stop" || level.id == "d:stopPrice" || level.id == "d:trigger" || level.id == "d:trail" {
                return .draftStop
            }
            return .draftEntry
        case .mark, .last:
            return .neutral
        }
    }

    // MARK: - Immediate Synchronous `@MainActor` Projection (Zero First-Frame Async Lag)

    private struct ImmediateChartProjection {
        let header: TradeQuoteHeaderDisplayModel
        let toolbar: ChartToolbarDisplayModel
        let readout: ChartReadoutDisplayModel
        let canvasModel: ChartCanvasModel
        let dragTargets: [String: ChartDraggableTagTarget]
    }

    private func buildImmediateProjection(forBox box: ChartBox) -> ImmediateChartProjection {
        if let cached = currentChartViewModel,
           cached.symbol == store.navigation.activeSymbol,
           abs(cached.box.width - box.width) < 1.0,
           abs(cached.box.height - box.height) < 1.0 {
            var targets: [String: ChartDraggableTagTarget] = [:]
            for l in cached.horizontalLevels {
                if let t = l.dragTarget { targets[l.id] = t }
            }
            return ImmediateChartProjection(
                header: TradeQuoteHeaderDisplayModel(cached.quoteHeader),
                toolbar: ChartToolbarDisplayModel(cached.toolbar),
                readout: ChartReadoutDisplayModel(cached.readout),
                canvasModel: makeCanvasModel(from: cached),
                dragTargets: targets
            )
        }

        let loc = store.localizer
        let sym = store.navigation.activeSymbol
        let inst = store.tradeChartState.instance()
        let spec = ChartIntervalCatalog.spec(for: inst.intervalId)
        let instSpec = CanonicalMarket.instrument(for: sym)
        let contract = CanonicalMarket.contract(for: sym)
        let schedule = contract.map { BarGenerator.sessionSchedule(for: $0) } ?? .usEquities
        let quote = store.equityOrIndexQuote(forSymbol: sym) ?? BarGenerator.quote(symbol: sym, tick: 0)
        let dp = 2
        let minTick = contract?.minTick ?? 0.01
        let isReplaying = store.replayEngine.isReplaying
        let m = store.replayEngine.moment
        let isFrozen = (quote?.feedKind.isFrozen == true) || (!store.connectionState.isConnected && !isReplaying)
        let ext = store.tradeChartState.showExtendedHours

        // Bars
        var bars: [Bar]
        if spec.barInterval.isIntraday || (spec.barInterval.durationSeconds ?? 60) < 60 {
            bars = BarGenerator.bars(
                symbol: sym,
                interval: spec.barInterval,
                dayOffset: isReplaying ? m.tradeDayOffset : nil,
                untilMinuteET: isReplaying ? m.relativeMinuteET : nil,
                count: spec.defaultIntradayBarCount,
                extendedHours: ext
            )
            if !ext {
                bars = bars.filter { $0.session == SessionKind.regular.rawValue }
            }
        } else {
            bars = BarGenerator.bars(symbol: sym, interval: spec.barInterval, extendedHours: false)
            if isReplaying {
                bars = bars.filter { ($0.tradeDayOffset ?? 0) <= m.tradeDayOffset }
            }
            if spec.isYearToDateRange {
                bars = bars.filter { ($0.tradeDayOffset ?? 0) >= -337 }
            } else if let limit = spec.rangeDailyBarCount, bars.count > limit {
                bars = Array(bars.suffix(limit))
            }
        }
        if !isReplaying, let lastPx = quote?.last, lastPx.isFinite, !bars.isEmpty {
            let tailIdx = bars.count - 1
            let tail = bars[tailIdx]
            if abs(tail.close - lastPx) > 1e-9 {
                bars[tailIdx] = Bar(
                    timestamp: tail.timestamp,
                    open: tail.open,
                    high: max(tail.high, lastPx),
                    low: min(tail.low, lastPx),
                    close: lastPx,
                    volume: tail.volume,
                    vwap: tail.vwap,
                    interval: tail.interval,
                    session: tail.session,
                    tradeDayOffset: tail.tradeDayOffset
                )
            }
        }

        let lastVal = quote?.last ?? instSpec?.last ?? 0
        let chgVal = quote?.change ?? 0
        let pctVal = quote?.changePercent ?? 0
        let isIdx = (instSpec?.kind == .index)
        let gate = store.currentTradeGate(forSymbol: sym)
        let activeAlerts = store.alertEngineState.rules.filter { $0.isEnabled && $0.subject.underlyingSymbol == sym }

        // Lines (Avg cost, working orders, price-level alerts)
        var taggedLines: [ChartTaggedLine] = []
        var dragTargets: [String: ChartDraggableTagTarget] = [:]
        var nearInclude: [Double] = []

        if let pos = store.effectivePositions.first(where: { $0.contract.symbol == sym && $0.contract.kind != .option && $0.quantity != 0 }) {
            let avgLabel = loc.format(
                "trade.chartAvgQty",
                KeelFormat.decimal(pos.averagePrice, decimals: dp),
                KeelFormat.integer(pos.quantity)
            )
            taggedLines.append(ChartTaggedLine(id: "avg", price: pos.averagePrice, label: avgLabel, tone: .averageCost, tagPlacement: .plotTrailing))
            if lastVal > 0 && abs(pos.averagePrice - lastVal) / lastVal < 0.035 {
                nearInclude.append(pos.averagePrice)
            }
        }

        let ownClientId = store.gatewayInfo?.clientId ?? 0
        for ord in store.effectiveOpenOrders where ord.contract.symbol == sym && ord.contract.kind != .option && !ord.isCombo && ord.status.isWorking {
            let upper = ord.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if upper == "MIDPRICE" || upper == "REL" || upper == "SNAP MID" || upper == "SNAP MKT" {
                continue
            }
            let isTrailing = upper.hasPrefix("TRAIL")
            let basePx = ord.relevantLimitPrice ?? ord.relevantStopPrice ?? ord.relevantTriggerPrice
            guard let base = basePx, base > 0 else { continue }
            let pending = store.portfolioState.pendingModificationsByOrderId[ord.id]
            let pendPx = pending?.displayPrice
            let effectivePx = pendPx ?? base
            let remQty = max(0, ord.totalQuantity - ord.filledQuantity)
            let baseFmt = KeelFormat.decimal(base, decimals: dp)
            let qtyFmt = KeelFormat.integer(remQty)
            let activeLineLabel: String
            switch (ord.side, upper) {
            case (.buy, "STP"):
                activeLineLabel = loc.format("trade.chartBuyStopQty", baseFmt, qtyFmt)
            case (.sell, "STP"):
                activeLineLabel = loc.format("trade.chartSellStopQty", baseFmt, qtyFmt)
            case (.buy, _):
                activeLineLabel = loc.format("trade.chartBuyLimitQty", baseFmt, qtyFmt)
            case (.sell, _):
                activeLineLabel = loc.format("trade.chartSellLimitQty", baseFmt, qtyFmt)
            }
            let label = pendPx != nil
                ? loc.format("portfolio.pendingModifyChip", KeelFormat.decimal(effectivePx, decimals: dp))
                : activeLineLabel
            let fieldKey: PortfolioModifyFieldKey = (upper == "STP") ? .stopPrice : (upper == "MIT" ? .triggerPrice : .limitPrice)
            let lineId = "o:\(ord.id)"
            let canDrag = gate.isAllowed
                && ord.clientId == ownClientId
                && ord.status != .pendingCancel
                && ord.status != .preCancelled
                && !OrderWaitingReason.hasChildHold(ord.whyHeld)
                && !isTrailing
            if canDrag {
                dragTargets[lineId] = .workingOrder(orderId: ord.id, fieldKey: fieldKey, basePrice: base)
            }
            let isSel: Bool
            if case .order(let selId) = store.selection, selId == ord.id { isSel = true } else { isSel = false }
            taggedLines.append(
                ChartTaggedLine(
                    id: lineId,
                    price: effectivePx,
                    label: label,
                    tone: ord.side == .buy ? .buyOrder : .sellOrder,
                    tagPlacement: .plotTrailing,
                    isDraggable: canDrag,
                    isSelected: isSel,
                    showsPendingDropButton: pendPx != nil
                )
            )
            if pendPx != nil || (lastVal > 0 && abs(effectivePx - lastVal) / lastVal < 0.035) {
                nearInclude.append(effectivePx)
            }
        }

        for rule in activeAlerts {
            guard let px = rule.chartLevelPrice, px > 0 else { continue }
            let lineId = "a:\(rule.id)"
            let canDrag = (rule.condition.kind == .risesAbove || rule.condition.kind == .fallsBelow)
            if canDrag {
                dragTargets[lineId] = .alert(alertId: rule.id, symbol: sym, basePrice: px)
            }
            taggedLines.append(
                ChartTaggedLine(
                    id: lineId,
                    price: px,
                    label: loc.format("trade.chartAlertPrice", KeelFormat.decimal(px, decimals: dp)),
                    tone: .alert,
                    tagPlacement: .plotTrailing,
                    isDraggable: canDrag,
                    showsBellIcon: true
                )
            )
            if lastVal > 0 && abs(px - lastVal) / lastVal < 0.035 {
                nearInclude.append(px)
            }
        }

        let fw = max(80.0, floor(box.width) - TradeChartViewModel.axisWidthPoints)
        let plotH = max(40.0, floor(box.height) - TradeChartViewModel.toolbarHeightPoints - TradeChartViewModel.readoutHeightPoints)
        let fh = max(40.0, plotH - TradeChartViewModel.timeAxisHeightPoints)
        let baseStepDivisor: Double = spec.barInterval.isIntraday ? (spec.barInterval == .minute1 ? 3.5 : 4.2) : 5.5
        let wantCount = max(12, Int(((fw / baseStepDivisor) * pow(1.5, -Double(inst.zoomLevel))).rounded()))

        let pinnedIdx: Int? = inst.pinnedBar.flatMap { anchor in
            guard !bars.isEmpty else { return nil }
            return ChartGeometry.indexAtTime(
                bars: bars,
                dayOffset: anchor.dayOffset,
                minuteOfDay: Double(anchor.minuteOfDayET) + Double(anchor.secondET) / 60.0,
                schedule: schedule
            )
        }

        let fromIdx: Int
        let toIdx: Int
        if bars.isEmpty {
            fromIdx = 0
            toIdx = 0
        } else if spec.isRangePreset || spec.isFullHistoryRange {
            fromIdx = 0
            toIdx = bars.count - 1
        } else if let pIdx = pinnedIdx, pIdx >= 0, pIdx < bars.count - wantCount {
            fromIdx = max(0, pIdx - Int((Double(wantCount) * 0.6).rounded()))
            toIdx = min(bars.count - 1, fromIdx + wantCount - 1)
        } else {
            fromIdx = max(0, bars.count - wantCount)
            toIdx = bars.count - 1
        }

        let mas: [Int] = store.settings.showMovingAverages ? store.tradeChartState.enabledMovingAverages : []
        let frame = ChartGeometry.frame(
            bars: bars,
            box: ChartBox(x: 0, y: 0, width: fw, height: fh),
            options: ChartFrameOptions(
                showVolume: store.tradeChartState.showVolume,
                movingAverages: mas,
                includePrices: nearInclude,
                fromIndex: fromIdx,
                toIndex: bars.isEmpty ? nil : toIdx,
                gapRight: 3.0,
                decimals: dp,
                mode: store.tradeChartState.chartMode,
                previousClose: quote?.previousClose,
                targetYTicks: max(3, Int((fh / 60.0).rounded())),
                interval: spec.barInterval,
                dayLabelStyle: .shortDate,
                schedule: schedule
            )
        )

        var hoveredIdx: Int?
        var crosshairState: ChartCrosshairState?
        if let hov = store.tradeChartState.hover, hov.instanceId == ChartInstanceState.mainInstanceId, !bars.isEmpty {
            let cross = ChartGeometry.crosshair(in: frame, px: hov.x, py: hov.y)
            if bars.indices.contains(cross.barIndex) {
                hoveredIdx = cross.barIndex
                let tText = Self.formatBarTime(bars[cross.barIndex], interval: spec.barInterval, language: loc.language)
                crosshairState = .pointer(x: cross.x, y: cross.y, timeText: tText)
            }
        }

        let rIdx = hoveredIdx ?? pinnedIdx ?? max(0, bars.count - 1)
        let rIsPinned = (hoveredIdx == nil && pinnedIdx != nil)
        let rTag: String? = hoveredIdx != nil ? nil : (pinnedIdx != nil ? loc.string("trade.pinned") : loc.string("trade.latest"))
        let barRO = ChartGeometry.readout(bars: bars, at: rIdx, previousClose: quote?.previousClose, decimals: dp)
        let maItems: [ChartReadoutDisplayModel.MovingAverageItem] = mas.map { p in
            let s = Indicators.ma(bars, period: p)
            let val = s.indices.contains(rIdx) ? s[rIdx] : nil
            return ChartReadoutDisplayModel.MovingAverageItem(
                period: p,
                label: "MA \(p)",
                formattedValue: val.map { KeelFormat.decimal($0, decimals: dp) } ?? ""
            )
        }
        let readoutVM = ChartReadoutDisplayModel(
            isPinned: rIsPinned,
            tagText: rTag,
            timeLabel: bars.indices.contains(rIdx) ? Self.formatBarTime(bars[rIdx], interval: spec.barInterval, language: loc.language) : "",
            openText: barRO.open,
            highText: barRO.high,
            lowText: barRO.low,
            closeText: barRO.close,
            changeSummaryText: barRO.open == KeelFormat.emDash ? KeelFormat.emDash : "\(barRO.change) (\(barRO.changePercent))",
            volumeText: barRO.volume,
            direction: barRO.direction,
            movingAverages: maItems
        )

        let hTone: SemanticValueTone = chgVal >= 0 ? .positive : .negative
        let bidAsk: String? = (!isIdx && quote?.bid != nil && quote?.ask != nil)
            ? "\(KeelFormat.decimal(quote?.bid ?? 0, decimals: dp)) \u{00D7} \(KeelFormat.decimal(quote?.ask ?? 0, decimals: dp))"
            : nil
        let bidAskSz: String? = (!isIdx && quote?.bidSize != nil && quote?.askSize != nil)
            ? "\(KeelFormat.integer(max(0, (quote?.bidSize ?? 0) / 100))) \u{00D7} \(KeelFormat.integer(max(0, (quote?.askSize ?? 0) / 100)))"
            : nil
        let loPx = quote?.low ?? lastVal
        let hiPx = quote?.high ?? lastVal
        let frozenText: String? = isFrozen ? store.phraseBook.frozenSince("1:52 PM") : nil
        let canAlert = !isIdx || store.settings.alertConfiguration.allowIndexAlerts

        let headerVM = TradeQuoteHeaderDisplayModel(
            symbol: sym,
            name: instSpec?.name ?? sym,
            lastText: KeelFormat.decimal(lastVal, decimals: dp),
            changeText: KeelFormat.signed(chgVal, decimals: dp),
            changePercentText: KeelFormat.percent(pctVal, decimals: 2, signed: true),
            directionArrow: chgVal >= 0 ? "\u{25B2}" : "\u{25BC}",
            tone: hTone,
            sessionTag: nil,
            extendedCloseComparisonLine: nil,
            lastTradeTimestampText: (!isReplaying && box.width >= 1320) ? loc.format("trade.lastTradeAtET", "1:52 PM") : "",
            hasOrderBookQuote: !isIdx && bidAsk != nil,
            bidAskText: bidAsk,
            bidAskSizesText: bidAskSz,
            dayRangeText: "\(KeelFormat.decimal(loPx, decimals: dp)) \u{2013} \(KeelFormat.decimal(hiPx, decimals: dp))",
            volumeText: isIdx ? nil : KeelFormat.volume(quote?.volume ?? 0),
            isDelayed: quote?.feedKind.isDelayed == true || instSpec?.feedKind.isDelayed == true,
            isFrozen: isFrozen,
            frozenText: frozenText,
            isReadOnlyIndex: isIdx,
            readOnlyIndexExplanation: isIdx ? store.phraseBook.indexNotTradable : nil,
            proxyETFSymbol: instSpec?.proxyETFSymbol,
            isBuyEnabled: !isIdx && gate.isAllowed,
            buyDisabledReason: isIdx ? store.phraseBook.indexNotTradable : gate.reason,
            isSellEnabled: !isIdx && gate.isAllowed,
            sellDisabledReason: isIdx ? store.phraseBook.indexNotTradable : gate.reason,
            isOptionsEnabled: !isIdx,
            optionsDisabledReason: isIdx ? store.phraseBook.indexNotTradable : nil,
            isAlertEnabled: canAlert,
            alertDisabledReason: canAlert ? nil : store.phraseBook.indexNoAlerts,
            activeAlertCount: activeAlerts.count,
            activeAlertBadgeText: activeAlerts.isEmpty ? nil : "\(activeAlerts.count)",
            activeAlertBadgeTooltip: nil
        )

        let pinnedIds = store.tradeChartState.pinnedIntervals
        let chips: [ChartPinnedChipDisplayItem] = pinnedIds.map { pid in
            let pSpec = ChartIntervalCatalog.spec(for: pid)
            return ChartPinnedChipDisplayItem(
                id: pSpec.id,
                shortLabel: pSpec.localizedShortLabel(using: loc),
                tooltip: pSpec.localizedLongLabel(using: loc),
                isSelected: pSpec.id == spec.id
            )
        }
        let isPinnedActive = pinnedIds.contains(spec.id)

        let toolbarVM = ChartToolbarDisplayModel(
            activeIntervalId: spec.id,
            activeIntervalShortLabel: spec.localizedShortLabel(using: loc),
            pinnedChips: chips,
            moreButtonLabel: isPinnedActive ? loc.string("trade.more") : spec.localizedShortLabel(using: loc),
            isMoreIntervalActive: !isPinnedActive,
            activeTool: inst.activeTool,
            toolBannerText: inst.activeTool?.guidanceText(using: loc),
            isExtendedHoursEnabled: ext,
            extendedHoursTooltip: "",
            isReplaying: isReplaying,
            replayBadgeText: isReplaying
                ? loc.format(
                    "replay.replayingDate",
                    WorkspaceDayNames(language: loc.language).translated(
                        CanonicalMarket.dayInfo(tradeDayOffset: m.tradeDayOffset).shortLabel
                    )
                )
                : nil
        )

        let wallNow = EasternWallTime(date: store.clock.now)
        let countdown: String?
        if isReplaying {
            countdown = nil
        } else if isFrozen {
            countdown = loc.string("common.frozen")
        } else {
            let cd = ChartGeometry.countdown(
                interval: spec.barInterval,
                minuteOfDay: Double(wallNow.minuteOfDay) + Double(wallNow.second) / 60.0,
                tradeDate: schedule.tradeDate(wallTime: wallNow),
                schedule: schedule
            )
            countdown = cd.isEmpty ? nil : cd
        }

        let vpSpec: ChartVolumeProfileSpec?
        if store.settings.showVolumeProfile && !bars.isEmpty {
            let dayOff = isReplaying ? m.tradeDayOffset : 0
            let bins = BarGenerator.volumeProfile(symbol: sym, dayOffset: dayOff).map {
                VolumeProfileBin(price: $0.price, size: $0.size)
            }
            let cap = loc.string((isReplaying && dayOff != 0) ? "trade.vapComputedByKeel" : "trade.vapLastFiveDaysIB")
            vpSpec = ChartVolumeProfileSpec(bins: bins, maxWidthFraction: 0.18, caption: cap)
        } else {
            vpSpec = nil
        }

        let pinnedBarSpec: ChartPinnedBar?
        if let pIdx = pinnedIdx, pIdx >= fromIdx, pIdx <= toIdx {
            let pRO = ChartGeometry.readout(bars: bars, at: pIdx, previousClose: quote?.previousClose, decimals: dp)
            pinnedBarSpec = ChartPinnedBar(barIndex: pIdx, volumeBadgeText: loc.format("trade.pinnedVolBadge", pRO.volume))
        } else {
            pinnedBarSpec = nil
        }

        let toolOverlay: ChartToolOverlay?
        if let drawing = inst.toolDrawing, let end = drawing.end {
            let sel: ChartToolSelection = {
                switch drawing.tool {
                case .measure(let mk): return .measure(mk)
                case .pattern(let pk): return .pattern(pk)
                }
            }()
            let card = store.toolCardTexts(of: drawing, bars: bars, interval: spec.barInterval, decimals: dp)
            toolOverlay = ChartToolOverlay(
                tool: sel,
                start: KeelUI.ChartToolAnchor(barIndex: drawing.start.barIndex, price: drawing.start.price),
                end: KeelUI.ChartToolAnchor(barIndex: end.barIndex, price: end.price),
                titleOverride: card?.title,
                clearActionTitle: loc.string("trade.clear"),
                necklinePrefix: loc.string("trade.necklinePrefix"),
                targetPrefix: loc.string("trade.targetPrefix"),
                ruleTexts: card?.rules
            )
        } else {
            toolOverlay = nil
        }

        let sessionLabels: [SessionKind: String] = ext
            ? [
                .early: loc.string("trade.session.early"),
                .overnight: loc.string("trade.session.overnight"),
                .preMarket: loc.string("trade.session.preMarket"),
                .afterHours: loc.string("trade.session.afterHours")
            ]
            : [:]

        let canvasModel = ChartCanvasModel(
            bars: bars,
            interval: spec.barInterval,
            decimals: dp,
            priceStep: minTick,
            seriesMode: store.tradeChartState.chartMode == .line ? .line : .candles,
            candleFillStyle: store.settings.candleStyle == .hollowRising ? .hollow : .filled,
            showsSessionBands: ext,
            sessionLabels: sessionLabels,
            schedule: schedule,
            dayLabelStyle: .shortDate,
            previousClose: quote?.previousClose,
            lastPrice: lastVal > 0 ? lastVal : nil,
            lastPriceIsUp: chgVal >= 0,
            countdownText: countdown,
            isFrozen: isFrozen,
            averages: mas.map { .ma($0) },
            showsVolume: store.tradeChartState.showVolume,
            volumeProfile: vpSpec,
            lines: taggedLines,
            pinnedBar: pinnedBarSpec,
            crosshair: crosshairState,
            activeTool: inst.activeTool.map { t in
                switch t {
                case .measure(let mk): return .measure(mk)
                case .pattern(let pk): return .pattern(pk)
                }
            },
            toolOverlay: toolOverlay,
            visibleRange: bars.isEmpty ? nil : (fromIdx...toIdx),
            gapRightBars: 3.0,
            includePrices: nearInclude,
            accessibilitySummary: "\(sym) \(spec.localizedShortLabel(using: loc))"
        ).withDates(inLocale: loc.language.localeIdentifier)

        return ImmediateChartProjection(
            header: headerVM,
            toolbar: toolbarVM,
            readout: readoutVM,
            canvasModel: canvasModel,
            dragTargets: dragTargets
        )
    }

    private static func formatBarTime(_ bar: Bar, interval: BarInterval, language: SupportedLanguage = .english) -> String {
        let wall = EasternWallTime(date: bar.timestamp)
        let dayStr = WorkspaceDayNames(language: language).translated(
            CanonicalMarket.dayInfo(tradeDayOffset: wall.calendarDate.mockDayOffset).label
        )
        if interval.isIntraday || (interval.durationSeconds ?? 60) < 60 {
            return "\(dayStr) \u{00B7} \(KeelFormat.timeOfDay(minute: wall.minuteOfDay)) ET"
        }
        return dayStr
    }
}

@MainActor
private final class TradeHostContainerView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
