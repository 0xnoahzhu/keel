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
///   `ReplayTimelineBarView` (`A04`), and `TradeDetailViewController` (`A04`, `⇧⌘Y`),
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
    public let detailResizeDividerView: KeelSplitDividerView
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
            replayTimelineBarView.theme = theme
            detailResizeDividerView.theme = theme
            detailViewController.theme = theme
            galleryView.theme = theme
            optionChainViewController.theme = theme
        }
    }

    private let containerView: TradeHostContainerView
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
        self.detailResizeDividerView = KeelSplitDividerView(orientation: .horizontal, theme: theme)
        self.detailViewController = TradeDetailViewController(store: store, theme: theme)
        self.galleryView = TradeGalleryView(store: store, theme: theme)
        self.optionChainViewController = OptionChainViewController(store: store, theme: theme)
        self.containerView = TradeHostContainerView(theme: theme)
        super.init(nibName: nil, bundle: nil)

        addChild(detailViewController)
        addChild(optionChainViewController)
        wireChartCanvasClosures()
        wireDetailResizeDivider()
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
        containerView.addSubview(detailResizeDividerView)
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

    private struct TradeLayoutKey: Equatable {
        let isPageVisible: Bool
        let isOptions: Bool
        let isGallery: Bool
        let showInPageList: Bool
        let showDetails: Bool
        let isDockedPeekOpen: Bool
        let isReplayCollapsed: Bool
        let detailHeight: Int
    }

    private var lastSyncedTradeLayoutKey: TradeLayoutKey?

    public func syncModeAndLayout() {
        let isOptions = (store.navigation.tradeSubView == .optionChain)
        let isGallery = (!isOptions && store.navigation.tradeDisplayMode == .gallery)
        let isChartList = (!isOptions && !isGallery)
        let showInPageList = isChartList && !store.settings.showSidebar && !store.isSidebarCrowdedOut
        let showDetails = isChartList && store.settings.showTradeDetails
        let isDockedPeek = store.overlays.isPeekOpen && !store.overlays.isPeekFloating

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
        detailResizeDividerView.accessibilityTitle = store.localizer.string("tradeDetail.divider.label")
        if !isChartList || !showDetails {
            _ = detailResizeDividerView.cancelDrag()
            detailResizeDividerView.hide(true)
        }
        quoteHeaderView.isDockedPeekOpen = isDockedPeek

        if !isChartList {
            store.setTradeChartVisible(nil)
        } else if !isPageVisible {
            store.setTradeChartVisible(nil)
        } else {
            syncChartProjectionSynchronously(forBox: lastProjectedBox)
        }

        let nextKey = TradeLayoutKey(
            isPageVisible: isPageVisible,
            isOptions: isOptions,
            isGallery: isGallery,
            showInPageList: showInPageList,
            showDetails: showDetails,
            isDockedPeekOpen: isDockedPeek,
            isReplayCollapsed: store.replayEngine.isCollapsed,
            detailHeight: store.tradeDetailHeight
        )
        let layoutChanged: Bool
        if let prev = lastSyncedTradeLayoutKey {
            layoutChanged = prev != nextKey || isFolding || (isPageVisible && isChartList && lastProjectedWidth <= 0)
        } else {
            layoutChanged = true
        }
        lastSyncedTradeLayoutKey = nextKey
        if layoutChanged {
            containerView.needsLayout = true
            containerView.needsDisplay = true
        }
    }

    /// The height of the chart while the lower half folds or opens: the chart, the bar and the lower half are laid out from it.
    let fold = PageFold()
    /// True while `fold` animates a double-click reset of the lower-half height (so the lower half resizes with the edge).
    private var isHeightResetFold = false
    /// Active drag height of the lower half while the user drags `detailResizeDividerView`.
    private var draggingDetailHeight: CGFloat?
    /// Displayed lower-half height when the current drag began, so a clamped no-op drag does not overwrite a taller wish.
    private var dragStartDisplayedHeight: CGFloat = 0
    /// What stood here at the last layout: a fold begins from this height, and only in a page of the same size.
    private var laidOut: (size: CGSize, showsDetails: Bool, chartHeight: CGFloat)?

    private static let minChartWithBarsHeight: CGFloat = 240

    /// The column of the chart, and the list beside it where the side bar is away.
    private func mainColumn(for size: CGSize) -> (listWidth: CGFloat, x: CGFloat, width: CGFloat) {
        let showsList = !store.settings.showSidebar && !store.isSidebarCrowdedOut
        let listW: CGFloat = showsList ? min(300, max(212, size.width * 0.32)) : 0
        let gutter: CGFloat = showsList ? 0 : 14
        return (listW, listW + gutter, max(0, size.width - listW - gutter * 2))
    }

    private func detailAvailableHeight(for size: CGSize) -> CGFloat {
        let totalH = size.height
        let headH = min(quoteHeaderView.preferredHeight(forWidth: mainColumn(for: size).width), totalH)
        let tlH = min(store.replayEngine.isCollapsed ? ReplayTimelineBarView.collapsedHeight : ReplayTimelineBarView.expandedHeight, max(0, totalH - headH))
        return max(0, totalH - headH - tlH)
    }

    func detailHeightRange(for size: CGSize) -> ClosedRange<CGFloat> {
        let available = detailAvailableHeight(for: size)
        let maxDetailH = max(0, available - Self.minChartWithBarsHeight)
        let minDetailH = min(CGFloat(KeelStore.minTradeDetailHeight), maxDetailH)
        return minDetailH...maxDetailH
    }

    private func clampedDetailHeight(_ proposed: CGFloat, for size: CGSize) -> CGFloat {
        let range = detailHeightRange(for: size)
        return min(range.upperBound, max(range.lowerBound, proposed.rounded()))
    }

    private var currentDisplayedDetailHeight: CGFloat {
        if let draggingDetailHeight { return draggingDetailHeight }
        let size = containerView.bounds.size
        if size.height > 0, detailViewController.view.frame.height > 0, !detailViewController.view.isHidden {
            return detailViewController.view.frame.height
        }
        return clampedDetailHeight(CGFloat(store.tradeDetailHeight), for: size)
    }

    private func wireDetailResizeDivider() {
        detailResizeDividerView.accessibilityTitle = store.localizer.string("tradeDetail.divider.label")
        detailResizeDividerView.valueProvider = { [weak self] in
            self?.currentDisplayedDetailHeight ?? CGFloat(KeelStore.defaultTradeDetailHeight)
        }
        detailResizeDividerView.boundsProvider = { [weak self] in
            guard let self else { return CGFloat(KeelStore.minTradeDetailHeight)...CGFloat(KeelStore.defaultTradeDetailHeight) }
            return self.detailHeightRange(for: self.containerView.bounds.size)
        }
        detailResizeDividerView.onBeginDrag = { [weak self] in
            guard let self else { return }
            self.fold.stop()
            self.isHeightResetFold = false
            let size = self.containerView.bounds.size
            let current = self.currentDisplayedDetailHeight
            self.dragStartDisplayedHeight = current
            self.draggingDetailHeight = current
            self.chartCanvasView.isLiveResizing = true
            self.detailViewController.setLiveDragCeilingHeight(self.detailHeightRange(for: size).upperBound)
        }
        detailResizeDividerView.onDrag = { [weak self] proposed in
            guard let self else { return }
            self.draggingDetailHeight = self.clampedDetailHeight(proposed, for: self.containerView.bounds.size)
            self.layoutRegions()
            self.detailViewController.view.layoutSubtreeIfNeeded()
        }
        detailResizeDividerView.onEndDrag = { [weak self] cancelled, didMove, finalValue in
            guard let self else { return }
            let size = self.containerView.bounds.size
            self.draggingDetailHeight = nil
            self.chartCanvasView.isLiveResizing = false
            if !cancelled, didMove {
                let committed = self.clampedDetailHeight(finalValue, for: size)
                if abs(committed - self.dragStartDisplayedHeight) > 0.5 {
                    self.store.setTradeDetailHeight(Int(committed.rounded()))
                }
            }
            self.containerView.needsLayout = true
            self.containerView.layoutSubtreeIfNeeded()
            self.detailViewController.setLiveDragCeilingHeight(nil)
        }
        detailResizeDividerView.onReset = { [weak self] in
            self?.resetDetailHeightToStandard()
        }
        detailResizeDividerView.onStep = { [weak self] delta in
            guard let self, self.store.settings.showTradeDetails else { return }
            let size = self.containerView.bounds.size
            let current = self.currentDisplayedDetailHeight
            let next = self.clampedDetailHeight(current + delta, for: size)
            guard abs(next - current) > 0.5 else { return }
            self.fold.stop()
            self.isHeightResetFold = false
            self.store.setTradeDetailHeight(Int(next.rounded()))
            self.containerView.needsLayout = true
            self.containerView.layoutSubtreeIfNeeded()
        }
        detailResizeDividerView.onJumpToLimit = { [weak self] limit in
            guard let self, self.store.settings.showTradeDetails else { return }
            let range = self.detailHeightRange(for: self.containerView.bounds.size)
            let current = self.currentDisplayedDetailHeight
            let target = (limit == .low ? range.lowerBound : range.upperBound).rounded()
            guard abs(target - current) > 0.5 else { return }
            self.fold.stop()
            self.isHeightResetFold = false
            self.store.setTradeDetailHeight(Int(target))
            self.containerView.needsLayout = true
            self.containerView.layoutSubtreeIfNeeded()
        }
    }

    private func resetDetailHeightToStandard() {
        guard store.settings.showTradeDetails else { return }
        let size = containerView.bounds.size
        let available = detailAvailableHeight(for: size)
        let currentChartH = laidOut?.chartHeight ?? max(0, available - currentDisplayedDetailHeight)
        let targetDetailH = clampedDetailHeight(CGFloat(KeelStore.defaultTradeDetailHeight), for: size)
        let targetChartH = max(0, available - targetDetailH)
        if fold.isWanted(containerView, theme), abs(targetChartH - currentChartH) > 0.5 {
            isHeightResetFold = true
            detailViewController.setLiveDragCeilingHeight(max(currentDisplayedDetailHeight, targetDetailH))
            fold.begin(from: currentChartH, to: targetChartH, in: containerView)
        } else {
            fold.stop()
            isHeightResetFold = false
            detailViewController.setLiveDragCeilingHeight(nil)
        }
        store.setTradeDetailHeight(KeelStore.defaultTradeDetailHeight)
        containerView.needsLayout = true
        containerView.layoutSubtreeIfNeeded()
    }

    private func layoutRegions() {
        let bounds = containerView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        if optionChainViewController.view.frame != bounds {
            optionChainViewController.view.frame = bounds
        }
        if galleryView.frame != bounds {
            galleryView.frame = bounds
        }

        guard store.navigation.tradeSubView == .chart,
              store.navigation.tradeDisplayMode == .list else {
            fold.stop()
            isHeightResetFold = false
            laidOut = nil
            detailResizeDividerView.hide(true)
            return
        }

        let showListCol = !store.settings.showSidebar && !store.isSidebarCrowdedOut
        let (listW, mainX, mainW) = mainColumn(for: bounds.size)
        if showListCol {
            let listRect = CGRect(x: 0, y: 0, width: listW, height: bounds.height)
            if listPaneView.frame != listRect { listPaneView.frame = listRect }
        }

        let totalH = bounds.height

        let headH: CGFloat = min(quoteHeaderView.preferredHeight(forWidth: mainW), totalH)
        let tlH: CGFloat = min(store.replayEngine.isCollapsed ? ReplayTimelineBarView.collapsedHeight : ReplayTimelineBarView.expandedHeight, max(0, totalH - headH))
        let available = max(0, totalH - headH - tlH)
        let range = detailHeightRange(for: bounds.size)
        let showDetails = store.settings.showTradeDetails
        let openDetailH = min(range.upperBound, max(range.lowerBound, CGFloat(store.tradeDetailHeight)))
        // The chart at rest, with the lower half and without it.
        let openH = max(0, available - openDetailH)
        let foldedH = available
        let restingH = showDetails ? openH : foldedH

        let chartH: CGFloat
        let detailH: CGFloat
        if let dragged = draggingDetailHeight, showDetails {
            fold.stop()
            isHeightResetFold = false
            let clamped = min(range.upperBound, max(range.lowerBound, dragged.rounded()))
            draggingDetailHeight = clamped
            detailH = clamped
            chartH = max(0, available - clamped)
        } else {
            if let laidOut, laidOut.size == bounds.size, fold.isWanted(containerView, theme) {
                if laidOut.showsDetails != showDetails {
                    if isHeightResetFold {
                        isHeightResetFold = false
                        detailViewController.setLiveDragCeilingHeight(nil)
                    }
                    fold.begin(from: laidOut.chartHeight, to: restingH, in: containerView)
                }
            } else {
                fold.stop()
                if isHeightResetFold {
                    isHeightResetFold = false
                    detailViewController.setLiveDragCeilingHeight(nil)
                }
            }
            if let movingChartH = fold.value() {
                chartH = movingChartH
                detailH = isHeightResetFold ? max(0, available - movingChartH) : openDetailH
            } else {
                if isHeightResetFold {
                    isHeightResetFold = false
                    detailViewController.setLiveDragCeilingHeight(nil)
                }
                chartH = restingH
                detailH = openDetailH
            }
        }

        let headRect = CGRect(x: mainX, y: 0, width: mainW, height: headH)
        if quoteHeaderView.frame != headRect { quoteHeaderView.frame = headRect }

        let toolbarH = min(ChartToolbarView.barHeight, chartH)
        let readoutH = min(ChartReadoutView.barHeight, max(0, chartH - toolbarH))
        let canvasH = max(0, chartH - toolbarH - readoutH)

        let toolbarRect = CGRect(x: mainX, y: headH, width: mainW, height: toolbarH)
        if chartToolbarView.frame != toolbarRect { chartToolbarView.frame = toolbarRect }
        let readoutRect = CGRect(x: mainX, y: headH + toolbarH, width: mainW, height: readoutH)
        if chartReadoutView.frame != readoutRect { chartReadoutView.frame = readoutRect }
        let canvasRect = CGRect(x: mainX, y: headH + toolbarH + readoutH, width: mainW, height: canvasH)
        if chartCanvasView.frame != canvasRect { chartCanvasView.frame = canvasRect }

        let tlRect = CGRect(x: mainX, y: headH + chartH, width: mainW, height: tlH)
        if replayTimelineBarView.frame != tlRect { replayTimelineBarView.frame = tlRect }
        // It keeps its height on the way and leaves over the lower edge of the window.
        if showDetails || fold.isMoving {
            let detailRect = CGRect(x: mainX, y: headH + chartH + tlH, width: mainW, height: detailH)
            if detailViewController.view.frame != detailRect { detailViewController.view.frame = detailRect }
        }
        detailViewController.view.hide(!showDetails && !fold.isMoving)
        let showDivider = showDetails && (!fold.isMoving || isHeightResetFold)
        detailResizeDividerView.hide(!showDivider)
        if showDivider {
            let stripH = KeelSplitDividerView.stripThickness
            let divRect = CGRect(
                x: mainX,
                y: headH + chartH + tlH - stripH * 0.5,
                width: mainW,
                height: stripH
            )
            if detailResizeDividerView.frame != divRect { detailResizeDividerView.frame = divRect }
        }
        laidOut = (bounds.size, showDetails, chartH)

        // What the page knows about the chart follows when it stands; the canvas draws itself at every height.
        if mainW >= 200, chartH >= 120, !fold.isMoving, draggingDetailHeight == nil {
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
                    x: Double(ev.locationInView.x),
                    y: Double(ev.locationInView.y),
                    barIndex: ev.barIndex,
                    price: ev.price,
                    isInsidePlot: ev.isInsidePlot,
                    isInsideVolume: ev.isInsideVolume,
                    in: shown
                )
                self.currentChartViewModel = next
                if next.readout != shown.readout { self.chartReadoutView.displayModel = ChartReadoutDisplayModel(next.readout) }
            } else {
                self.store.clearTradeChartHover()
                if self.chartCanvasView.model.crosshair != nil {
                    self.chartCanvasView.model.crosshair = nil
                }
            }
        }

        chartCanvasView.onPinBar = { [weak self] pinEvent in
            guard let self else { return }
            if let ev = pinEvent {
                // Keep a pinned candle inside its viewport without putting an active range out (`A157`).
                if self.store.tradeChartState.instance().rangeId == nil {
                    self.store.viewTradeChart(
                        self.chartCanvasView.shownPart, of: self.chartCanvasView.model.bars, in: self.lastProjectedBox, clearsRange: false
                    )
                }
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
                isAtRest: viewport.isAtRest, needsOlder: viewport.needsOlder, clearsRange: viewport.changedTime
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
            } else if lineId.hasPrefix("a:") {
                let alertId = String(lineId.dropFirst(2))
                self.store.setSelection(.alert(id: alertId))
            }
        }

        chartCanvasView.onLinePendingDrop = { [weak self] lineId in
            guard let store = self?.store, lineId.hasPrefix("o:") else { return }
            // A key that comes at once, such as ⌘Z, waits until it stands on the list for Undo.
            store.keyAnswers.answer { await store.discardChange(ofOrder: String(lineId.dropFirst(2))) }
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
        let extContract = store.chartContract(forSymbol: sym)
        let extAvailable = store.isChartExtendedHoursAvailable(for: extContract)
        items.append(
            TradeMenuSpecCodec.checkable(
                actionId: "ch-ext",
                title: loc.string("trade.extendedHours"),
                isChecked: store.effectiveChartExtendedHours(for: extContract),
                isEnabled: extAvailable,
                disabledReason: extAvailable ? nil : store.chartExtendedHoursTooltip(for: extContract)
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
                return store.stepTradeChartHoverBar(direction: -1, in: lastProjectedBox, visibleBars: chartCanvasView.shownBars)
            }
            if event.keyCode == 124 {
                chartCanvasView.releaseHover()
                return store.stepTradeChartHoverBar(direction: 1, in: lastProjectedBox, visibleBars: chartCanvasView.shownBars)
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
        chartToolbarView.rangeGroupLabel = store.localizer.string("a11y.group.range")
        chartToolbarView.intervalGroupLabel = store.localizer.string("a11y.group.interval")
        chartToolbarView.toolsGroupLabel = store.localizer.string("a11y.group.tools")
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
                leadingWord: lvl.kind == .draft || lvl.kind == .mark
                    ? store.localizer.string(lvl.side == .sell ? "ticket.side.sell" : "ticket.side.buy") : nil,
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
            let lo = zone.lowPrice ?? vm.frame.price(atY: zone.y + zone.height)
            let hi = zone.highPrice ?? vm.frame.price(atY: zone.y)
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
            // The canvas places the vertical line at the candle's center and the horizontal line at its exact price.
            crosshair = .barAndPrice(barIndex: ch.barIndex, price: ch.price)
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

        let lastPx = vm.lastPriceTag?.price ?? quote?.last ?? vm.runningPrice

        let emptySpec = vm.emptyState.map {
            ChartEmptyStateSpec(message: $0.message, actionTitle: $0.actionTitle)
        }

        var model = ChartCanvasModel(
            bars: vm.bars,
            interval: spec.barInterval,
            decimals: store.chartDecimals(forSymbol: vm.symbol),
            priceStep: store.chartPriceStep(forSymbol: vm.symbol, at: quote?.last ?? vm.levelWithoutQuote),
            seriesMode: store.tradeChartState.chartMode == .line ? .line : .candles,
            candleFillStyle: vm.toolbar.isHollowRisingCandles ? .hollow : .filled,
            showsSessionBands: vm.toolbar.isExtendedHoursEnabled,
            sessionLabels: sessionLabels,
            schedule: schedule,
            dayLabelStyle: .shortDate,
            previousClose: quote?.previousClose,
            lastPrice: lastPx,
            lastPriceIsUp: SemanticValueTone.forChange(quote?.change ?? 0, ofSymbol: vm.symbol) == .positive,
            countdownText: vm.lastPriceTag?.countdownOrStatusText ?? vm.countdownRoomText,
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
        model.lacksPrice = vm.lacksPrice
        model.lastPriceHasNoDirection = SemanticValueTone.forChange(quote?.change, ofSymbol: vm.symbol) == .neutral
        model.barsBefore = vm.barsBefore
        model.extendedHours = vm.toolbar.isExtendedHoursEnabled
        model.part = vm.part
        model.automaticCount = store.automaticTradeChartCount(in: lastProjectedBox)
        model.today = store.chartToday(schedule)
        model.fitPricesTitle = loc.string("chart.fitPrices")
        model.fitPricesTooltip = loc.string("chart.tip.fitPrices")
        model.clearToolTooltip = loc.string("chart.tip.clearDrawing")
        model.dropChangeTooltip = loc.string("chart.tip.dropChange")
        return model.withDates(inLocale: loc.language.localeIdentifier, clock: loc.clock)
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
            return .draftEntry
        case .mark, .last:
            return .neutral
        }
    }
}

@MainActor
private final class TradeHostContainerView: KeelGroundView, KeelThemeable {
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

    override var ground: NSColor { theme.background }
}
