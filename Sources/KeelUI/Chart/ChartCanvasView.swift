import AppKit
import CoreGraphics
import Foundation
import KeelDomain
import QuartzCore

// MARK: - Incremental Update Telemetry

/// Describes how `ChartCanvasView` scheduled its most recent display pass (`PLAN.md` A12: "a tick redraws the last bar and the labels, not the whole chart").
public enum ChartUpdateMode: Sendable, Hashable {
    /// Full layout and static historical base layer redraw.
    case full
    /// Incremental live-tick update preserving the cached historical layer and invalidating only `dirtyRects`.
    case incrementalTick(dirtyRects: [CGRect])
}

// MARK: - Static Layer Cache Key

/// What the stored picture was drawn for: everything `ChartDrawing` drew it from, and how it was put on the screen.
private struct StaticHistoricalCacheKey: Equatable {
    let content: ChartStaticLayerContent
    let scaleTimes100: Int
    let appearanceName: String
    let theme: KeelTheme
    let colorSpace: CGColorSpace?
}

// MARK: - ChartCanvasView

/// Single programmatic Core Graphics + `CALayer`-backed chart view used across Trade, Charts grid, Space Quick Look (`Peek`),
/// Order Window, New Alert Window, and Lock Screen (`Q-L6-Stock`) (`PLAN.md` A12, Rules 2, 14, 15, 16).
@MainActor
public final class ChartCanvasView: NSView, KeelThemeable {
    // MARK: - Public Configuration Properties

    public var model: ChartCanvasModel {
        didSet {
            handleModelTransition(from: oldValue, to: model)
        }
    }

    public var style: ChartStyle {
        didSet {
            guard style != oldValue else { return }
            invalidateFullChart()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            invalidateFullChart()
        }
    }

    // MARK: - Interaction Closures (Zero App State Inside KeelUI)

    public var onHover: ((ChartHoverEvent?) -> Void)?
    public var onPinBar: ((ChartPinEvent?) -> Void)?
    public var onLineDragChanged: ((ChartLineDragEvent) -> Void)?
    public var onLineDragEnded: ((ChartLineDragEvent) -> Void)?
    public var onLineSelected: ((String) -> Void)?
    public var onLinePendingDrop: ((String) -> Void)?
    public var onRightClick: ((ChartContextPriceEvent) -> Void)?
    public var onOptionClick: ((ChartContextPriceEvent) -> Void)?
    public var onToolUpdate: ((ChartToolUpdateEvent?) -> Void)?
    /// Esc leaves the tool, and what it has drawn goes with it.
    public var onLeaveTool: (() -> Void)?
    public var onViewportChange: ((ChartViewportEvent) -> Void)?
    public var onEmptyStateAction: (() -> Void)?

    /// The bars in sight now: those the user went to, or those of the model.
    public var shownBars: ClosedRange<Int>? {
        let frame = currentLayout.frame
        return frame.visibleCount > 0 ? frame.fromIndex...frame.toIndex : nil
    }

    /// The part in view, with fractions of a candle.
    public var shownPart: ChartPart { currentLayout.frame.part }

    /// Fingers, or a held button, move the chart, and whoever keeps its place has not heard of it yet.
    public var isUnderGesture: Bool { interaction.isMoving }

    /// A double click on the plot of a chart that somebody keeps the place of. Without it the chart goes back to its beginning itself.
    public var onBackToNewest: (() -> Void)?

    /// Whether the part of the chart the user scrolled or zoomed to stays when new bars arrive.
    public var keepsUserViewport: Bool {
        get { interaction.keepsUserViewport }
        set { interaction.keepsUserViewport = newValue }
    }

    /// When `false`, hover readout stays active while panning, zooming, pinning, and line dragging are disabled (`A164`).
    public var allowsDraggingAndZooming: Bool = true

    /// The next model shows its own range again (another symbol, interval or zoom step).
    public func resetViewport() {
        let wasMoved = interaction.livePart != nil
        restTask?.cancel()
        interaction.resetViewport()
        guard wasMoved else { return }
        invalidateFullChart()
        viewportMoved()
    }

    /// The model's crosshair is shown until the pointer moves again (the arrow keys took over).
    public func releaseHover() {
        pointerPlace = nil
        pointerIsLate = false
        lastReportedHoverBar = nil
        guard interaction.liveHoverPoint != nil else { return }
        interaction.releaseHover()
        pointerMoved()
    }

    // MARK: - Inspection & Performance Telemetry

    public private(set) var lastUpdateMode: ChartUpdateMode = .full
    public private(set) var staticLayerRebuildCount: Int = 0

    // MARK: - Private State & Caches

    /// Runs out when a gesture has come to rest.
    private var restTask: Task<Void, Never>?
    /// The chart has moved under a pointer that rests: what it says is worked out once for each frame of the display.
    private var pointerIsLate = false
    private var pinnedByClick = false
    private lazy var fitButton: ChartFitButton = {
        let button = ChartFitButton()
        button.onPress = { [weak self] in self?.fitPrices() }
        addSubview(button)
        return button
    }()
    private var showsFitButton = false

    private lazy var clearToolButton: ChartOverlayGlassButton = {
        let button = ChartOverlayGlassButton(theme: theme)
        button.onPress = { [weak self] in self?.clearToolOverlay() }
        button.onHoverChanged = { [weak self] hovered in
            guard let self else { return }
            let tip = hovered ? self.model.clearToolTooltip : nil
            if self.toolTip != tip { self.toolTip = tip }
        }
        addSubview(button)
        return button
    }()
    private var showsClearToolButton = false

    private lazy var emptyActionButton: ChartOverlayGlassButton = {
        let button = ChartOverlayGlassButton(theme: theme)
        button.onPress = { [weak self] in self?.onEmptyStateAction?() }
        addSubview(button)
        return button
    }()
    private var showsEmptyActionButton = false

    private let interaction = ChartInteractionController()
    private var trackingAreaRef: NSTrackingArea?

    private struct OverlayPlanCacheKey: Equatable {
        let size: CGSize
        let withPointer: Bool
        let hoverPoint: CGPoint?
        let dragPrices: [String: Double]
        let hotSpot: ChartHotSpot?
    }

    private var cachedLayout: ChartResolvedLayout?
    private var cachedLayoutSize: CGSize = .zero
    private var cachedEffectiveModel: ChartCanvasModel?
    private var cachedOverlayPlan: ChartOverlayPlan?
    private var cachedOverlayPlanKey: OverlayPlanCacheKey?
    private var cachedPointerOverlayPlan: ChartOverlayPlan?
    private var cachedPointerOverlayPlanKey: OverlayPlanCacheKey?

    private var staticCacheKey: StaticHistoricalCacheKey?
    private var staticCacheImage: CGImage?
    private var staticCacheLayoutSize: CGSize = .zero
    private var cachedStaticContent: ChartStaticLayerContent?

    private let liveTickViews = ChartLiveTickViews()
    private var lastSyncedLiveTickBoundsSize: CGSize = .zero
    private var needsLiveTickSync = true
    private var needsFullLiveTickSync = true
    internal var backingScaleOverrideForTests: CGFloat?
    private let pointerViews = ChartPointerViews()
    private var pointerWasShown = false
    /// The crosshair of the pointer lies in views of its own.
    private var isPointerApart: Bool { interaction.liveHoverPoint != nil }
    /// Where the pointer is, on the axes too.
    private var pointerPlace: CGPoint?
    /// The candle last reported through `onHover`, so a new bar or axis shift under a resting pointer notifies its owner.
    private var lastReportedHoverBar: (index: Int, timestamp: Date)?

    // MARK: - Initialization

    public init(
        frame frameRect: NSRect = .zero,
        model: ChartCanvasModel = ChartCanvasModel(),
        style: ChartStyle = .full,
        theme: KeelTheme = .default
    ) {
        self.model = model
        self.style = style
        self.theme = theme
        super.init(frame: frameRect)

        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay

        interaction.syncWithModel(model)
        configureAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only (Rule 14)")
    }

    override public var isFlipped: Bool { true }
    override public var isOpaque: Bool { true }
    override public var acceptsFirstResponder: Bool { style != .lock }

    override public func setFrameSize(_ newSize: NSSize) {
        let oldSize = frame.size
        super.setFrameSize(newSize)
        if oldSize != newSize {
            invalidateFullChart()
            if isPointerApart { syncRestingHoverIfNeeded() }
        }
    }

    // MARK: - Public Incremental Tick Entry Point

    /// Updates the forming last bar and price/countdown readout incrementally, redrawing only the last-bar column and label regions.
    public func applyLiveTick(
        price: Double,
        volume: Int? = nil,
        countdownText: String? = nil
    ) {
        self.model = model.applyingLiveTick(
            price: price,
            volume: volume,
            countdownText: countdownText
        )
    }

    // MARK: - Public Layout & Tag Inspection

    /// Current resolved geometry for `bounds.size`.
    public var currentLayout: ChartResolvedLayout {
        ensureLayoutAndPlan().layout
    }

    /// Current de-collided overlay plan for `bounds.size`.
    public var currentOverlayPlan: ChartOverlayPlan {
        ensureLayoutAndPlan().plan
    }

    /// All currently placed non-overlapping tags and labels on the canvas.
    public var placedTags: [ChartPlacedTag] {
        currentOverlayPlan.placedTags
    }

    // MARK: - Programmatic Interaction Entry Points (Headless Testing & Accessibility)

    /// Puts the words of the user's language on a drawing while it is being drawn.
    public var wordsOfTool: ((ChartToolUpdateEvent) -> ChartToolOverlay)? {
        get { interaction.wordsOfTool }
        set { interaction.wordsOfTool = newValue }
    }

    public func simulateHover(at point: CGPoint) {
        pointerPlace = point
        defer {
            showHotSpot()
            showToolTip()
        }
        let current = ensureLayoutAndPlan()
        interaction.handleHover(
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onHover: { [weak self] event in self?.reportHover(event) },
            requestRedraw: { [weak self] in self?.pointerMoved() }
        )
    }

    public func simulateHoverExit() {
        pointerPlace = nil
        defer {
            showHotSpot()
            showToolTip()
        }
        interaction.handleHoverExit(
            onHover: { [weak self] event in self?.reportHover(event) },
            requestRedraw: { [weak self] in self?.pointerMoved() }
        )
    }

    public func simulateClick(at point: CGPoint, modifiers: NSEvent.ModifierFlags = []) {
        let current = ensureLayoutAndPlan()
        interaction.handlePrimaryDown(
            at: point,
            modifiers: modifiers,
            model: current.effectiveModel,
            layout: current.layout,
            plan: current.plan,
            onOptionClick: onOptionClick,
            onLineSelected: onLineSelected,
            requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
        )
        let afterDown = ensureLayoutAndPlan()
        interaction.handlePrimaryUp(
            at: point,
            model: afterDown.effectiveModel,
            layout: afterDown.layout,
            plan: afterDown.plan,
            onPinBar: onPinBar,
            onLineDragEnded: onLineDragEnded,
            onLineSelected: onLineSelected,
            onLinePendingDrop: onLinePendingDrop,
            onToolUpdate: onToolUpdate,
            onEmptyStateAction: onEmptyStateAction,
            requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
        )
    }

    public func simulateDrag(
        from startPoint: CGPoint,
        to endPoint: CGPoint,
        steps: Int = 4,
        modifiers: NSEvent.ModifierFlags = [],
        releaseOnEnd: Bool = true
    ) {
        let initial = ensureLayoutAndPlan()
        interaction.handlePrimaryDown(
            at: startPoint,
            modifiers: modifiers,
            model: initial.effectiveModel,
            layout: initial.layout,
            plan: initial.plan,
            onOptionClick: onOptionClick,
            onLineSelected: onLineSelected,
            requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
        )

        let totalSteps = max(1, steps)
        for step in 1...totalSteps {
            let t = CGFloat(step) / CGFloat(totalSteps)
            let intermediate = CGPoint(
                x: startPoint.x + (endPoint.x - startPoint.x) * t,
                y: startPoint.y + (endPoint.y - startPoint.y) * t
            )
            let latest = ensureLayoutAndPlan()
            interaction.handlePrimaryDrag(
                to: intermediate,
                model: latest.effectiveModel,
                layout: latest.layout,
                onLineDragChanged: onLineDragChanged,
                onToolUpdate: onToolUpdate,
                onViewportChange: onViewportChange,
                requestRedraw: { [weak self] in self?.invalidateViewportOrOverlays() }
            )
        }

        if releaseOnEnd {
            let finalState = ensureLayoutAndPlan()
            interaction.handlePrimaryUp(
                at: endPoint,
                model: finalState.effectiveModel,
                layout: finalState.layout,
                plan: finalState.plan,
                onPinBar: onPinBar,
                onLineDragEnded: onLineDragEnded,
                onLineSelected: onLineSelected,
                onLinePendingDrop: onLinePendingDrop,
                onToolUpdate: onToolUpdate,
                onEmptyStateAction: onEmptyStateAction,
                requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
            )
            settleViewport()
        }
    }

    public func simulateRightClick(at point: CGPoint) {
        let current = ensureLayoutAndPlan()
        interaction.handleRightClick(
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onRightClick: { [weak self] event in
                self?.invalidateOverlaysOnly()
                self?.pointerMoved()
                self?.onRightClick?(event)
            }
        )
    }

    public func simulateScroll(deltaX: Double, deltaY: Double, at point: CGPoint) {
        scroll(ChartScroll(deltaX: deltaX, deltaY: deltaY), at: point)
        settleViewport()
    }

    private func scroll(_ scroll: ChartScroll, at point: CGPoint) {
        let current = layoutForMoving()
        interaction.handleScroll(
            scroll,
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onViewportChange: onViewportChange,
            requestRedraw: { [weak self] in self?.viewportMoved() }
        )
        gestureWentOn(isOver: scroll.isOver)
    }

    public func simulateMagnify(_ magnification: Double, at point: CGPoint) {
        pinch(magnification, at: point)
        settleViewport()
    }

    private func pinch(_ magnification: Double, at point: CGPoint) {
        let current = layoutForMoving()
        interaction.handleMagnify(
            magnification: magnification,
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onViewportChange: onViewportChange,
            requestRedraw: { [weak self] in self?.viewportMoved() }
        )
        gestureWentOn(isOver: false)
    }

    // MARK: - Moving the Chart (`PLAN.md` A119)

    /// What an event that moves the chart starts from. While it moves nothing is worked out for an event, only for a drawing.
    private func layoutForMoving() -> (effectiveModel: ChartCanvasModel, layout: ChartResolvedLayout) {
        if let cachedLayout, cachedLayoutSize == resolvedCanvasSize(), interaction.livePart != nil || cachedEffectiveModel?.part == model.part {
            return (model, cachedLayout)
        }
        let now = ensureLayoutAndPlan()
        return (now.effectiveModel, now.layout)
    }

    private func viewportMoved() {
        cachedStaticContent = nil
        needsLiveTickSync = true
        lastUpdateMode = .full
        pointerIsLate = pointerPlace != nil || isPointerApart
        needsDisplay = true
    }

    private func gestureWentOn(isOver: Bool) {
        restTask?.cancel()
        restTask = nil
        guard interaction.isMoving else { return }
        guard !isOver else { return settleViewport() }
        restTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            self?.settleViewport()
        }
    }

    /// The gesture rests: whoever keeps the place of the chart hears of it, once.
    public func settleViewport() {
        restTask?.cancel()
        restTask = nil
        guard !interaction.isDragging else { return }
        let event = interaction.rest(model: model)
        if event != nil || !liveTickViews.isActive {
            needsLiveTickSync = true
            needsDisplay = true
        }
        if let event {
            onViewportChange?(event)
        }
    }

    /// A step of the commands Zoom In and Zoom Out and of the keys + and -: a quarter of the candles, about the newest one while it is in
    /// sight, else about the middle.
    public func zoomStep(isIn: Bool) {
        let frame = currentLayout.frame
        let seesNewest = frame.visibleCount > 0 && frame.toIndex >= model.bars.count - 1
        let x = seesNewest ? min(frame.x(forBarAt: frame.toIndex), frame.plot.maxX) : (frame.plot.minX + frame.plot.maxX) / 2
        simulateMagnify(isIn ? 0.25 : -0.2, at: CGPoint(x: x, y: Double(bounds.midY)))
    }

    /// Whether such a step changes anything.
    public func canZoomStep(isIn: Bool) -> Bool {
        let frame = currentLayout.frame
        return frame.visibleCount > 0 && (isIn ? frame.part.count > frame.countLimits.lowerBound : frame.part.count < frame.countLimits.upperBound)
    }

    /// Presses the plot or an axis for somebody who takes the pointer for this chart. False where there is nothing to move.
    public func beginMoving(at point: CGPoint) -> Bool {
        guard allowsDraggingAndZooming else { return false }
        let current = ensureLayoutAndPlan()
        return interaction.beginMoving(at: point, model: current.effectiveModel, layout: current.layout)
    }

    /// The button that stands over the chart at `point`.
    public func control(at point: CGPoint) -> NSView? {
        if showsEmptyActionButton, emptyActionButton.frame.contains(point) { return emptyActionButton }
        if showsClearToolButton, clearToolButton.frame.contains(point) { return clearToolButton }
        return showsFitButton && fitButton.frame.contains(point) ? fitButton : nil
    }

    private func clearToolOverlay() {
        interaction.clearToolOverlay()
        onToolUpdate?(nil)
        invalidateOverlaysOnly()
    }

    private func fitPrices() {
        let current = layoutForMoving()
        interaction.fitPrices(model: current.effectiveModel, layout: current.layout, onViewportChange: onViewportChange, requestRedraw: { viewportMoved() })
        settleViewport()
    }

    /// A double click on an axis fits what stands on it, one on the plot gives the newest candles back. False where it means nothing.
    private func doubleClick(at point: CGPoint) -> Bool {
        let current = ensureLayoutAndPlan()
        let (model, layout) = (current.effectiveModel, current.layout)
        guard layout.frame.visibleCount > 0, interaction.line(at: point, model: model, plan: current.plan) == nil else { return false }
        if let isOfPrices = interaction.axis(at: point, layout: layout) {
            if isOfPrices {
                fitPrices()
            } else {
                let count = model.automaticCount ?? Double(model.visibleRange?.count ?? model.bars.count) + (model.gapRightBars ?? 3)
                interaction.fitWidth(to: count, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: { viewportMoved() })
                settleViewport()
            }
            return true
        }
        guard style != .tile, style != .lock, style != .stage, model.activeTool == nil,
              ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y)).isInsidePlot,
              current.plan.dropButtonLineId(at: point) == nil,
              !current.plan.isInDropGap(at: point),
              current.plan.toolResultCardRect?.contains(point) != true else { return false }
        if pinnedByClick, interaction.livePinnedBarIndex != nil {
            interaction.takeBackPin()
            onPinBar?(nil)
        }
        pinnedByClick = false
        restTask?.cancel()
        interaction.resetViewport()
        onBackToNewest?()
        invalidateFullChart()
        viewportMoved()
        return true
    }

    override public func layout() {
        super.layout()
        let resized = bounds.size != lastSyncedLiveTickBoundsSize
        if resized || needsLiveTickSync || needsFullLiveTickSync {
            lastSyncedLiveTickBoundsSize = bounds.size
            let forceSync = resized || needsFullLiveTickSync
            needsLiveTickSync = false
            needsFullLiveTickSync = false
            syncLiveTickViewsIfReady(forceAll: forceSync)
        }
        placeOverlayButtons()
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if pointerIsLate { catchUpWithPointer() }
        if needsLiveTickSync || needsFullLiveTickSync {
            let forceSync = needsFullLiveTickSync
            needsLiveTickSync = false
            needsFullLiveTickSync = false
            syncLiveTickViewsIfReady(forceAll: forceSync)
        }
        placeFitButton()
        placeOverlayButtons()
    }

    private func placeOverlayButtons() {
        let mayNeedClear = model.toolOverlay != nil || interaction.liveToolOverlay != nil
        let mayNeedEmpty = model.bars.isEmpty && model.emptyState?.actionTitle?.isEmpty == false
        guard mayNeedClear || mayNeedEmpty || showsClearToolButton || showsEmptyActionButton else { return }
        let state = ensureLayoutAndPlan()
        if let tool = state.plan.toolDrawing, let rect = tool.clearButtonRect {
            showsClearToolButton = true
            clearToolButton.isHidden = false
            clearToolButton.show(title: tool.clearButtonTitle, fontSize: 11, toolTip: model.clearToolTooltip, theme: theme)
            if clearToolButton.frame != rect { clearToolButton.frame = rect }
        } else if showsClearToolButton {
            showsClearToolButton = false
            clearToolButton.isHidden = true
        }
        if model.bars.isEmpty, let empty = model.emptyState, let title = empty.actionTitle, !title.isEmpty, let rect = state.plan.emptyStateActionRect {
            showsEmptyActionButton = true
            emptyActionButton.isHidden = false
            emptyActionButton.show(title: title, fontSize: ChartButtonLook.fontSize, toolTip: nil, theme: theme)
            if emptyActionButton.frame != rect { emptyActionButton.frame = rect }
        } else if showsEmptyActionButton {
            showsEmptyActionButton = false
            emptyActionButton.isHidden = true
        }
    }

    private func syncLiveTickViewsIfReady(forceAll: Bool) {
        guard bounds.width >= 2, bounds.height >= 2 else {
            if liveTickViews.hide() { needsDisplay = true }
            return
        }
        let state = ensureLayoutAndPlan(withPointer: !isPointerApart)
        if ChartLiveTickViews.supports(model: state.effectiveModel, layout: state.layout, isMoving: interaction.isMoving) {
            let activated = liveTickViews.sync(
                model: state.effectiveModel,
                layout: state.layout,
                plan: state.plan,
                theme: theme,
                hotSpot: interaction.hotSpot,
                pressed: interaction.pressedButton,
                in: self,
                forceAll: forceAll,
                drawStaticHistory: { [weak self] ctx in
                    self?.drawHistory(in: ctx, effectiveModel: state.effectiveModel, layout: state.layout)
                }
            )
            if activated { needsDisplay = true }
        } else {
            if liveTickViews.hide() { needsDisplay = true }
        }
    }

    /// The candle under the pointer is another one now.
    private func catchUpWithPointer() {
        pointerIsLate = false
        if let pointerPlace { simulateHover(at: pointerPlace) } else if isPointerApart { showPointer(isChartNew: true) }
    }

    private func placeFitButton() {
        let layout = cachedLayout ?? ensureLayoutAndPlan(withPointer: !isPointerApart).layout
        let axis = layout.priceAxisRect
        let isNeeded = style != .lock && style != .stage && axis.width > 0 && layout.timeAxisRect.height > 0 && layout.frame.part.prices != nil
        guard isNeeded || showsFitButton else { return }
        showsFitButton = isNeeded
        fitButton.isHidden = !isNeeded
        guard isNeeded else { return }
        fitButton.show(title: model.fitPricesTitle, toolTip: model.fitPricesTooltip, theme: theme)
        let row = layout.timeAxisRect
        let height = min(16, row.height)
        let width = min(axis.width - 4, fitButton.widthNeeded)
        fitButton.frame = CGRect(x: axis.minX + (axis.width - width) / 2, y: row.minY + (row.height - height) / 2, width: width, height: height)
    }

    @discardableResult
    public func simulateEscape() -> Bool {
        let current = ensureLayoutAndPlan()
        return interaction.handleEscape(
            model: current.effectiveModel,
            onPinBar: onPinBar,
            onLineDragEnded: onLineDragEnded,
            onToolUpdate: onToolUpdate,
            onHover: { [weak self] event in self?.reportHover(event) },
            requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
        )
    }

    // MARK: - AppKit Event Responders

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        simulateHover(at: pt)
    }

    override public func mouseExited(with event: NSEvent) {
        simulateHoverExit()
    }

    override public func mouseDown(with event: NSEvent) {
        guard allowsDraggingAndZooming else {
            super.mouseDown(with: event)
            return
        }
        takeKeyboard()
        let pt = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.control) {
            simulateRightClick(at: pt)
            return
        }
        if event.clickCount == 2, !event.modifierFlags.contains(.option), doubleClick(at: pt) { return }
        let current = ensureLayoutAndPlan()
        interaction.handlePrimaryDown(
            at: pt,
            modifiers: event.modifierFlags,
            model: current.effectiveModel,
            layout: current.layout,
            plan: current.plan,
            onOptionClick: onOptionClick,
            onLineSelected: onLineSelected,
            requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
        )
    }

    override public func mouseDragged(with event: NSEvent) {
        guard allowsDraggingAndZooming else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if interaction.movesChart {
            let current = layoutForMoving()
            interaction.handlePrimaryDrag(
                to: pt, model: current.effectiveModel, layout: current.layout,
                onLineDragChanged: nil, onToolUpdate: nil, onViewportChange: onViewportChange,
                requestRedraw: { [weak self] in self?.viewportMoved() }
            )
            // The crosshair and its price go along with the pointer, once for each drawing.
            pointerPlace = pt
            pointerIsLate = true
            needsDisplay = true
            return
        }
        let current = ensureLayoutAndPlan()
        interaction.handlePrimaryDrag(
            to: pt,
            model: current.effectiveModel,
            layout: current.layout,
            onLineDragChanged: onLineDragChanged,
            onToolUpdate: onToolUpdate,
            onViewportChange: onViewportChange,
            requestRedraw: { [weak self] in self?.invalidateViewportOrOverlays() }
        )
        // The crosshair and its price go along with the pointer.
        simulateHover(at: pt)
    }

    override public func mouseUp(with event: NSEvent) {
        guard allowsDraggingAndZooming else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let current = ensureLayoutAndPlan()
        interaction.handlePrimaryUp(
            at: pt,
            model: current.effectiveModel,
            layout: current.layout,
            plan: current.plan,
            onPinBar: onPinBar,
            onLineDragEnded: onLineDragEnded,
            onLineSelected: onLineSelected,
            onLinePendingDrop: onLinePendingDrop,
            onToolUpdate: onToolUpdate,
            onEmptyStateAction: onEmptyStateAction,
            requestRedraw: { [weak self] in self?.invalidateOverlaysOnly() }
        )
        pinnedByClick = event.clickCount == 1 && interaction.livePinnedBarIndex != nil
        settleViewport()
        showHotSpot()
    }

    override public func rightMouseDown(with event: NSEvent) {
        guard allowsDraggingAndZooming else { return }
        let pt = convert(event.locationInWindow, from: nil)
        simulateRightClick(at: pt)
    }

    override public func scrollWheel(with event: NSEvent) {
        guard allowsDraggingAndZooming else {
            super.scrollWheel(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        scroll(ChartScroll(event), at: pt)
    }

    override public func magnify(with event: NSEvent) {
        guard allowsDraggingAndZooming else { return }
        let pt = convert(event.locationInWindow, from: nil)
        pinch(Double(event.magnification), at: pt)
    }

    override public func keyDown(with event: NSEvent) {
        guard allowsDraggingAndZooming else {
            super.keyDown(with: event)
            return
        }
        // KeyCode 53 = Escape
        if event.keyCode == 53, leaveWithEscape() { return }
        switch event.charactersIgnoringModifiers {
        case "+", "=":
            zoomStep(isIn: true)
        case "-":
            zoomStep(isIn: false)
        default:
            super.keyDown(with: event)
        }
    }

    override public func cancelOperation(_ sender: Any?) {
        _ = leaveWithEscape()
    }

    /// Esc drops a dragged line, leaves the tool or frees the pinned bar. The crosshair under the pointer alone does not use
    /// the key: what lies over the chart closes then.
    public func leaveWithEscape() -> Bool {
        let model = ensureLayoutAndPlan().effectiveModel
        let hasTool = model.activeTool != nil || model.toolOverlay != nil || interaction.liveToolOverlay != nil
        let hasPin = model.pinnedBar != nil || interaction.livePinnedBarIndex != nil
        guard hasTool || hasPin || interaction.isDragging else { return false }
        _ = simulateEscape()
        if hasTool { onLeaveTool?() }
        return true
    }

    // MARK: - Core Graphics Drawing (`draw(_:)`)

    override public func draw(_ dirtyRect: NSRect) {
        guard let cgCtx = NSGraphicsContext.current?.cgContext else { return }
        let targetRect = dirtyRect.intersection(bounds)
        guard targetRect.width > 0, targetRect.height > 0 else { return }

        let state = ensureLayoutAndPlan(withPointer: !isPointerApart)
        let separatedLiveTick = ChartLiveTickViews.supports(
            model: state.effectiveModel,
            layout: state.layout,
            isMoving: interaction.isMoving
        )

        cgCtx.saveGState()
        if separatedLiveTick {
            let barRect = ChartLiveTickViews.lastBarColumnRect(in: state.layout, bounds: bounds)
            let hole = barRect.intersection(targetRect)
            if !hole.isEmpty {
                // `lastBarView` is the sole painter inside `barRect`: exclude it via disjoint rectangles (keeping CG's fast rect-clip path, `A138`).
                var keep: [CGRect] = []
                keep.reserveCapacity(4)
                if hole.minX > targetRect.minX {
                    keep.append(CGRect(x: targetRect.minX, y: targetRect.minY, width: hole.minX - targetRect.minX, height: targetRect.height))
                }
                if hole.maxX < targetRect.maxX {
                    keep.append(CGRect(x: hole.maxX, y: targetRect.minY, width: targetRect.maxX - hole.maxX, height: targetRect.height))
                }
                if hole.minY > targetRect.minY {
                    keep.append(CGRect(x: hole.minX, y: targetRect.minY, width: hole.width, height: hole.minY - targetRect.minY))
                }
                if hole.maxY < targetRect.maxY {
                    keep.append(CGRect(x: hole.minX, y: hole.maxY, width: hole.width, height: targetRect.maxY - hole.maxY))
                }
                cgCtx.clip(to: keep)
            } else {
                cgCtx.clip(to: targetRect)
            }
        } else {
            cgCtx.clip(to: targetRect)
        }

        // 1. The static historical bitmap (`bars[fromIndex ..< toIndex]`, grid, bands, VAP, MAs)
        drawHistory(in: cgCtx, effectiveModel: state.effectiveModel, layout: state.layout)

        // 2. Draw forming last bar (`toIndex`) and its final indicator segment (`toIndex - 1 ... toIndex`)
        if !separatedLiveTick {
            ChartDrawing.drawLiveLastBarLayer(
                in: cgCtx,
                model: state.effectiveModel,
                layout: state.layout,
                theme: theme
            )
        }

        // 3. Draw de-collided overlays, lines, tags, leader rail, callouts, ruler/patterns, marks, and crosshair
        ChartOverlays.draw(
            in: cgCtx,
            model: state.effectiveModel,
            layout: state.layout,
            plan: state.plan,
            theme: theme,
            hotSpot: interaction.hotSpot,
            pressed: interaction.pressedButton,
            skipLiveTickOverlays: separatedLiveTick
        )

        cgCtx.restoreGState()
    }

    /// Set while a parent divider is dragging the chart's height so no throwaway offscreen historical bitmap is allocated per frame.
    public var isLiveResizing = false

    private func drawHistory(in cgCtx: CGContext, effectiveModel: ChartCanvasModel, layout: ChartResolvedLayout) {
        // Under a gesture no picture is good for a second time, so none is kept.
        guard !interaction.isMoving && !isLiveResizing else {
            ChartDrawing.drawStaticHistoricalLayer(in: cgCtx, model: effectiveModel, layout: layout, theme: theme)
            return
        }
        let staticImage = resolveStaticHistoricalImage(
            effectiveModel: effectiveModel,
            layout: layout,
            scale: resolvedBackingScale(),
            appearanceSignature: currentAppearanceSignature()
        )
        guard let staticImage else {
            ChartDrawing.drawStaticHistoricalLayer(in: cgCtx, model: effectiveModel, layout: layout, theme: theme)
            return
        }
        Self.drawPart(of: staticImage, size: layout.viewSize, in: cgCtx)
    }

    private static func drawPart(of staticImage: CGImage, size: CGSize, in cgCtx: CGContext) {
        // Only the part that is drawn: Core Graphics works through all of a picture, however small the clip is.
        let scaleX = CGFloat(staticImage.width) / size.width
        let scaleY = CGFloat(staticImage.height) / size.height
        let wanted = cgCtx.boundingBoxOfClipPath.intersection(CGRect(origin: .zero, size: size))
        let pixels = CGRect(x: wanted.minX * scaleX, y: wanted.minY * scaleY, width: wanted.width * scaleX, height: wanted.height * scaleY)
            .integral.intersection(CGRect(x: 0, y: 0, width: staticImage.width, height: staticImage.height))
        guard !pixels.isEmpty, let part = staticImage.cropping(to: pixels) else { return }
        // Blit it right-side-up inside flipped `NSView` coordinates
        cgCtx.saveGState()
        cgCtx.translateBy(x: pixels.minX / scaleX, y: pixels.maxY / scaleY)
        cgCtx.scaleBy(x: 1.0, y: -1.0)
        cgCtx.draw(part, in: CGRect(x: 0, y: 0, width: pixels.width / scaleX, height: pixels.height / scaleY))
        cgCtx.restoreGState()
    }

    // MARK: - The Pointer

    /// The pointer moved, came or left: only its own views follow, and the chart when it had a crosshair of its own to show or to hide.
    private func pointerMoved() {
        if model.crosshair != nil, pointerWasShown != isPointerApart { invalidateOverlaysOnly() }
        showPointer(isChartNew: false)
    }

    private func reportHover(_ event: ChartHoverEvent?) {
        lastReportedHoverBar = event.map { ($0.barIndex, $0.bar.timestamp) }
        onHover?(event)
    }

    /// Re-evaluates the resting pointer after a new candle, axis width change, or resize shifts what candle lies under it.
    private func syncRestingHoverIfNeeded() {
        guard !interaction.isDragging, let pt = interaction.liveHoverPoint else { return }
        let effective: ChartCanvasModel
        let layout: ChartResolvedLayout
        if let existingLayout = cachedLayout,
           let existingModel = cachedEffectiveModel,
           cachedLayoutSize == resolvedCanvasSize() {
            effective = existingModel
            layout = existingLayout
        } else {
            let current = ensureLayoutAndPlan()
            effective = current.effectiveModel
            layout = current.layout
        }
        guard layout.style != .lock, !effective.bars.isEmpty, layout.frame.visibleCount > 0 else {
            interaction.releaseHover()
            showPointer(isChartNew: true)
            reportHover(nil)
            return
        }
        let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(pt.x), py: Double(pt.y))
        guard (cross.isInsidePlot || cross.isInsideVolume), effective.bars.indices.contains(cross.barIndex) else {
            interaction.releaseHover()
            showPointer(isChartNew: true)
            reportHover(nil)
            return
        }
        let nextBar = effective.bars[cross.barIndex]
        if lastReportedHoverBar?.index != cross.barIndex || lastReportedHoverBar?.timestamp != nextBar.timestamp {
            let snapped = ChartGeometry.snap(cross.price, to: effective.priceStep)
            reportHover(
                ChartHoverEvent(
                    barIndex: cross.barIndex,
                    bar: nextBar,
                    price: cross.price,
                    snappedPrice: snapped,
                    locationInView: pt,
                    isInsidePlot: cross.isInsidePlot,
                    isInsideVolume: cross.isInsideVolume
                )
            )
        }
    }

    private func showPointer(isChartNew: Bool) {
        pointerWasShown = isPointerApart
        guard isPointerApart else {
            pointerViews.hide()
            return
        }
        let state = ensureLayoutAndPlan()
        pointerViews.show(state.plan, layout: state.layout, theme: theme, in: self, isChartNew: isChartNew, showsAxes: style != .stage) { [weak self] ctx, plan in
            guard let self else { return }
            // The chart below is as it was, unless it is drawn anew itself.
            if let image = self.staticCacheImage, self.staticCacheLayoutSize == state.layout.viewSize, !self.needsDisplay, !self.interaction.isMoving, !self.isLiveResizing {
                Self.drawPart(of: image, size: state.layout.viewSize, in: ctx)
            } else {
                self.drawHistory(in: ctx, effectiveModel: state.effectiveModel, layout: state.layout)
            }
            ChartOverlays.drawAxes(in: ctx, plan: plan, theme: self.theme)
        }
    }

    /// A label that can be dragged shows its grip and the cursor for it; a button drawn on the chart lights up.
    private func showHotSpot() {
        let before = interaction.hotSpot
        let isChanged = interaction.updateHotSpot(at: pointerPlace, model: model, plan: cachedOverlayPlan ?? ensureLayoutAndPlan().plan)
        // The cursor is put back only where this chart has changed it.
        switch (interaction.hotSpot, before) {
        case (.label, _): NSCursor.resizeUpDown.set()
        case (_, .label): NSCursor.arrow.set()
        default: break
        }
        if isChanged { invalidateOverlaysOnly() }
    }

    /// The text of the line or label under the pointer goes to macOS, which shows it after its usual wait; none while something is dragged.
    private func showToolTip() {
        let text = pointerPlace.flatMap { interaction.isDragging ? nil : toolTipText(at: $0) }
        if toolTip != text { toolTip = text }
    }

    /// What stands at `point` says about itself: a label, a small button, or the line itself where no label is.
    public func toolTipText(at point: CGPoint) -> String? {
        let plan = cachedOverlayPlan ?? cachedPointerOverlayPlan ?? ensureLayoutAndPlan().plan
        if plan.toolClearButtonRect?.contains(point) == true { return model.clearToolTooltip }
        if plan.dropButtonLineId(at: point) != nil { return model.dropChangeTooltip }
        if plan.isInDropGap(at: point) { return nil }
        if let line = interaction.line(at: point, model: model, plan: plan) {
            return fullLineTooltip(for: line, plan: plan)
        }
        if plan.lastPriceTagRect?.contains(point) == true { return model.lastPriceTooltip }
        guard model.lines.contains(where: { $0.tooltip != nil }) else { return nil }
        let frame = currentLayout.frame
        guard frame.visibleCount > 0, point.x >= CGFloat(frame.plot.minX), point.x <= CGFloat(frame.plot.maxX),
              point.y >= CGFloat(frame.plot.minY), point.y <= CGFloat(frame.plot.maxY) else { return nil }
        let near = model.lines.filter { $0.tooltip != nil && $0.price.isFinite }
            .map { (line: $0, distance: abs(frame.y(forPrice: $0.price) - Double(point.y))) }
            .min { $0.distance < $1.distance }
        return near.flatMap { $0.distance <= 5.5 ? $0.line.tooltip : nil }
    }

    private func fullLineTooltip(for line: ChartTaggedLine, plan: ChartOverlayPlan) -> String? {
        let entry = plan.plotLineEntries.first(where: { $0.line.id == line.id })
        let wasShortened = entry.map { !$0.displayText.hasSuffix(line.label) } ?? false
        if let tip = line.tooltip, !tip.isEmpty {
            guard wasShortened, !tip.contains(line.label) else { return tip }
            return "\(line.label) \u{00B7} \(tip)"
        }
        return wasShortened ? line.label : nil
    }

    // MARK: - Incremental Tick Diffing & Cache Management

    private func handleModelTransition(from oldModel: ChartCanvasModel, to newModel: ChartCanvasModel) {
        if newModel == oldModel {
            // The same chart again. What the user moved may go back to it, and nothing else has to be drawn.
            guard !interaction.isDraggingLine else { return }
            let before = (interaction.livePart, interaction.livePinnedBarIndex, interaction.liveToolOverlay)
            interaction.syncWithModel(newModel, from: oldModel)
            if before != (interaction.livePart, interaction.livePinnedBarIndex, interaction.liveToolOverlay) { invalidateFullChart() }
            return
        }
        defer {
            if isPointerApart {
                showPointer(isChartNew: true)
                syncRestingHoverIfNeeded()
            }
            // A line can move away under a pointer that rests.
            if pointerPlace != nil {
                showHotSpot()
                showToolTip()
            }
        }
        if !interaction.isDraggingLine {
            if interaction.syncWithModel(newModel, from: oldModel) { gestureWentOn(isOver: false) }
        }
        configureAccessibility()
        // Another part under a pointer that rests: whoever prints its candle hears of it.
        if newModel.part != oldModel.part, pointerPlace != nil { pointerIsLate = true }

        let currentSize = resolvedCanvasSize()
        guard currentSize.width >= 2,
              currentSize.height >= 2,
              let prevLayout = cachedLayout,
              let prevPlan = cachedOverlayPlan,
              cachedLayoutSize == currentSize,
              !newModel.bars.isEmpty,
              oldModel.bars.count == newModel.bars.count,
              withoutTick(oldModel) == withoutTick(newModel) else {
            invalidateFullChart()
            return
        }

        let nextEffective = buildEffectiveModel(base: newModel)
        let nextLayout = ChartResolvedLayout.build(model: nextEffective, style: style, size: currentSize)
        let nextPlan = ChartOverlays.plan(
            model: nextEffective,
            layout: nextLayout,
            activeDragPriceByLineId: interaction.activeDragPrices,
            hoverCrosshairOverride: isPointerApart ? nil : liveHoverCrosshairState(),
            hotSpot: interaction.hotSpot
        )

        let nextPlanKey = OverlayPlanCacheKey(
            size: currentSize,
            withPointer: !isPointerApart,
            hoverPoint: isPointerApart ? nil : interaction.liveHoverPoint,
            dragPrices: interaction.activeDragPrices,
            hotSpot: interaction.hotSpot
        )

        if let dirtyRects = computeIncrementalTickDirtyRects(
            oldModel: cachedEffectiveModel ?? oldModel,
            oldLayout: prevLayout,
            oldPlan: prevPlan,
            newModel: nextEffective,
            newLayout: nextLayout,
            newPlan: nextPlan
        ) {
            cachedEffectiveModel = nextEffective
            cachedLayout = nextLayout
            cachedOverlayPlan = nextPlan
            cachedOverlayPlanKey = nextPlanKey
            cachedPointerOverlayPlan = nil
            cachedPointerOverlayPlanKey = nil
            lastUpdateMode = .incrementalTick(dirtyRects: dirtyRects)
            let canKeepCanvasClean = liveTickViews.isActive
                && ChartLiveTickViews.supports(model: nextEffective, layout: nextLayout, isMoving: interaction.isMoving)
                && prevPlan.extremeCallouts == nextPlan.extremeCallouts
            if canKeepCanvasClean {
                liveTickViews.sync(
                    model: nextEffective,
                    layout: nextLayout,
                    plan: nextPlan,
                    theme: theme,
                    hotSpot: interaction.hotSpot,
                    pressed: interaction.pressedButton,
                    in: self,
                    forceAll: false,
                    drawStaticHistory: { [weak self] ctx in
                        self?.drawHistory(in: ctx, effectiveModel: nextEffective, layout: nextLayout)
                    }
                )
            } else {
                for rect in dirtyRects where rect.width > 0 && rect.height > 0 {
                    setNeedsDisplay(rect)
                }
                syncLiveTickViewsIfReady(forceAll: true)
            }
        } else {
            cachedEffectiveModel = nextEffective
            cachedLayout = nextLayout
            cachedOverlayPlan = nextPlan
            cachedOverlayPlanKey = nextPlanKey
            cachedPointerOverlayPlan = nil
            cachedPointerOverlayPlanKey = nil
            cachedLayoutSize = currentSize
            cachedStaticContent = nil
            needsLiveTickSync = true
            needsFullLiveTickSync = true
            if !liveTickViews.isActive && !newModel.bars.isEmpty {
                needsLayout = true
            }
            lastUpdateMode = .full
            needsDisplay = true
        }
    }

    private func withoutTick(_ model: ChartCanvasModel) -> ChartCanvasModel {
        var rest = model
        rest.bars = []
        // A live tick may update the forming bar's precomputed moving-average tail (`customValues.last`);
        // all historical values (`dropLast()`) still participate in equality and `ChartStaticLayerContent`.
        rest.averages = rest.averages.map { spec in
            guard let values = spec.customValues, !values.isEmpty else { return spec }
            var copy = spec
            copy.customValues = Array(values.dropLast())
            return copy
        }
        rest.lastPrice = nil
        rest.lastPriceIsUp = nil
        rest.lastPriceHasNoDirection = false
        rest.countdownText = nil
        rest.accessibilitySummary = nil
        return rest
    }

    private func computeIncrementalTickDirtyRects(
        oldModel: ChartCanvasModel,
        oldLayout: ChartResolvedLayout,
        oldPlan: ChartOverlayPlan,
        newModel: ChartCanvasModel,
        newLayout: ChartResolvedLayout,
        newPlan: ChartOverlayPlan
    ) -> [CGRect]? {
        // A tick may change the last bar and what is said of the last price, and nothing that another part of the chart is drawn from.
        // A last bar that becomes the largest, for one, gives every volume bar another height.
        guard !newModel.bars.isEmpty,
              oldModel.bars.count == newModel.bars.count,
              withoutTick(oldModel) == withoutTick(newModel),
              oldModel.bars.dropLast() == newModel.bars.dropLast(),
              oldLayout.priceAxisRect == newLayout.priceAxisRect,
              oldLayout.timeAxisRect == newLayout.timeAxisRect,
              oldLayout.frame.xTicks == newLayout.frame.xTicks
        else { return nil }
        let oldStatic = cachedStaticContent ?? staticCacheKey?.content ?? ChartStaticLayerContent(model: oldModel, layout: oldLayout)
        let newStatic = ChartStaticLayerContent(model: newModel, layout: newLayout)
        guard oldStatic == newStatic else { return nil }
        cachedStaticContent = newStatic

        let frame = newLayout.frame
        let toIdx = frame.toIndex
        let prevIdx = max(frame.fromIndex, toIdx - 1)

        var rects: [CGRect] = []

        // 1. Forming bar column (`prevIdx...toIdx` covering candle body/wick, volume bar, last MA/BOLL/subPane segment, and `.stage` 7.5 pt now-dot halo)
        let haloPad: CGFloat = newLayout.style == .stage ? 9.0 : 2.0
        let colMinX = max(
            CGFloat(frame.plot.minX),
            min(
                ChartMath.cg(frame.x(forBarAt: prevIdx)) - max(2.0, ChartMath.cg(frame.barWidth) * 0.5 + 2.0),
                ChartMath.cg(frame.x(forBarAt: toIdx)) - haloPad
            )
        )
        let colMaxX = min(
            CGFloat(frame.plot.maxX),
            ChartMath.cg(frame.x(forBarAt: toIdx)) + max(ChartMath.cg(frame.step), ChartMath.cg(frame.barWidth)) + 3.0
        )
        let colMaxY: CGFloat
        if let sub = newLayout.subPane {
            colMaxY = sub.plotRect.maxY
        } else if let vol = frame.volumeBox {
            colMaxY = ChartMath.cg(vol.maxY)
        } else {
            colMaxY = ChartMath.cg(frame.plot.maxY)
        }
        let barColumnRect = CGRect(
            x: colMinX,
            y: ChartMath.cg(frame.plot.minY),
            width: max(4.0, colMaxX - colMinX),
            height: max(4.0, colMaxY - ChartMath.cg(frame.plot.minY))
        )
        rects.append(barColumnRect)

        // 2. Last-price label pill in right gutter / Peek rail
        if oldPlan.lastPriceTagRect != newPlan.lastPriceTagRect
            || oldModel.lastPrice != newModel.lastPrice
            || oldModel.lastPriceIsUp != newModel.lastPriceIsUp
            || oldModel.lastPriceHasNoDirection != newModel.lastPriceHasNoDirection
            || oldModel.countdownText != newModel.countdownText
            || oldModel.bars[toIdx].close != newModel.bars[toIdx].close {
            if let rOld = oldPlan.lastPriceTagRect, let rNew = newPlan.lastPriceTagRect {
                rects.append(rOld.union(rNew).insetBy(dx: -2.0, dy: -16.0).intersection(bounds))
            } else if let rOnly = newPlan.lastPriceTagRect ?? oldPlan.lastPriceTagRect {
                rects.append(rOnly.insetBy(dx: -2.0, dy: -16.0).intersection(bounds))
            }
        }

        // 3. Thin 3 pt horizontal hairlines at old/new last-price dotted line Y when close moved vertically
        if oldPlan.lastPriceLineY != newPlan.lastPriceLineY {
            let lineStartX: CGFloat = (newLayout.style == .stage)
                ? ChartMath.cg(frame.x(forBarAt: toIdx))
                : ChartMath.cg(frame.plot.minX)
            let lineEndX: CGFloat = (newLayout.style == .stage)
                ? ChartMath.cg(newLayout.stageGeometry?.knotX ?? frame.plot.maxX)
                : ChartMath.cg(frame.plot.maxX)
            let lineW = max(0, lineEndX - lineStartX)
            if lineW > 0 {
                if let yOld = oldPlan.lastPriceLineY {
                    rects.append(CGRect(x: lineStartX, y: yOld - 1.5, width: lineW, height: 3.0))
                }
                if let yNew = newPlan.lastPriceLineY, yNew != oldPlan.lastPriceLineY {
                    rects.append(CGRect(x: lineStartX, y: yNew - 1.5, width: lineW, height: 3.0))
                }
            }
        }

        // 4. Visible high/low callout boxes if the forming bar touched a new extreme text position
        if oldPlan.extremeCallouts != newPlan.extremeCallouts {
            for c in oldPlan.extremeCallouts {
                rects.append(c.drawnRect.intersection(bounds))
            }
            for c in newPlan.extremeCallouts {
                rects.append(c.drawnRect.intersection(bounds))
            }
        }

        return rects
    }

    private func resolveStaticHistoricalImage(
        effectiveModel: ChartCanvasModel,
        layout: ChartResolvedLayout,
        scale: CGFloat,
        appearanceSignature: String
    ) -> CGImage? {
        let pixelW = max(1, Int((layout.viewSize.width * scale).rounded()))
        let pixelH = max(1, Int((layout.viewSize.height * scale).rounded()))

        let content = cachedStaticContent ?? ChartStaticLayerContent(model: effectiveModel, layout: layout)
        cachedStaticContent = content

        let key = StaticHistoricalCacheKey(
            content: content,
            scaleTimes100: Int((scale * 100.0).rounded()),
            appearanceName: appearanceSignature,
            theme: theme,
            // That of the screen: a picture in another one is converted at every draw.
            colorSpace: window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        )

        if key == staticCacheKey, let cached = staticCacheImage {
            return cached
        }

        guard let colorSpace = key.colorSpace,
              let bitmapCtx = CGContext(
                  data: nil,
                  width: pixelW,
                  height: pixelH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: colorSpace,
                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
              ) else {
            return nil
        }

        // Flip offscreen bitmap context to top-left origin matching `isFlipped == true`
        bitmapCtx.translateBy(x: 0.0, y: CGFloat(pixelH))
        bitmapCtx.scaleBy(x: scale, y: -scale)

        let activeAppearance = NSAppearance.currentDrawing()
        activeAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmapCtx, flipped: true)
            ChartDrawing.drawStaticHistoricalLayer(
                in: bitmapCtx,
                model: effectiveModel,
                layout: layout,
                theme: theme
            )
            NSGraphicsContext.restoreGraphicsState()
        }

        guard let builtImage = bitmapCtx.makeImage() else {
            return nil
        }

        staticCacheKey = key
        staticCacheImage = builtImage
        staticCacheLayoutSize = layout.viewSize
        staticLayerRebuildCount += 1
        return builtImage
    }

    // MARK: - Layout & Invalidation Helpers

    private func ensureLayoutAndPlan(withPointer: Bool = true) -> (
        effectiveModel: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan
    ) {
        let size = resolvedCanvasSize()
        let effective = buildEffectiveModel(base: model)

        let resolvedLayout: ChartResolvedLayout
        let layoutHit: Bool
        if let existing = cachedLayout,
           cachedLayoutSize == size,
           cachedEffectiveModel == effective {
            resolvedLayout = existing
            layoutHit = true
        } else {
            resolvedLayout = ChartResolvedLayout.build(model: effective, style: style, size: size)
            cachedLayout = resolvedLayout
            cachedLayoutSize = size
            cachedEffectiveModel = effective
            cachedOverlayPlan = nil
            cachedOverlayPlanKey = nil
            cachedPointerOverlayPlan = nil
            cachedPointerOverlayPlanKey = nil
            cachedStaticContent = nil
            layoutHit = false
        }

        let planKey = OverlayPlanCacheKey(
            size: size,
            withPointer: withPointer,
            hoverPoint: withPointer ? interaction.liveHoverPoint : nil,
            dragPrices: interaction.activeDragPrices,
            hotSpot: interaction.hotSpot
        )
        let isApartPointerPlan = withPointer && interaction.liveHoverPoint != nil && isPointerApart
        if layoutHit {
            if isApartPointerPlan {
                if let existingPlan = cachedPointerOverlayPlan, cachedPointerOverlayPlanKey == planKey {
                    return (effective, resolvedLayout, existingPlan)
                }
            } else if let existingPlan = cachedOverlayPlan, cachedOverlayPlanKey == planKey {
                return (effective, resolvedLayout, existingPlan)
            }
        }

        let plan = ChartOverlays.plan(
            model: effective,
            layout: resolvedLayout,
            activeDragPriceByLineId: interaction.activeDragPrices,
            hoverCrosshairOverride: withPointer ? liveHoverCrosshairState() : nil,
            hotSpot: interaction.hotSpot
        )
        if isApartPointerPlan {
            cachedPointerOverlayPlan = plan
            cachedPointerOverlayPlanKey = planKey
        } else {
            cachedOverlayPlan = plan
            cachedOverlayPlanKey = planKey
        }
        return (effective, resolvedLayout, plan)
    }

    private func buildEffectiveModel(base: ChartCanvasModel) -> ChartCanvasModel {
        var copy = base
        if isPointerApart { copy.crosshair = nil }
        if let part = interaction.livePart { copy.part = part }
        if let liveTool = interaction.liveToolOverlay {
            copy.toolOverlay = liveTool
        }
        if let livePin = interaction.livePinnedBarIndex {
            if copy.pinnedBar?.barIndex != livePin {
                copy.pinnedBar = ChartPinnedBar(
                    barIndex: livePin,
                    volumeBadgeText: copy.pinnedBar?.volumeBadgeText
                )
            }
        }
        return copy
    }

    private func liveHoverCrosshairState() -> ChartCrosshairState? {
        guard let pt = interaction.liveHoverPoint else { return nil }
        return .pointer(x: Double(pt.x), y: Double(pt.y), timeText: nil)
    }

    private func invalidateFullChart() {
        cachedLayout = nil
        cachedOverlayPlan = nil
        cachedOverlayPlanKey = nil
        cachedPointerOverlayPlan = nil
        cachedPointerOverlayPlanKey = nil
        cachedEffectiveModel = nil
        cachedStaticContent = nil
        needsLiveTickSync = true
        needsFullLiveTickSync = true
        if !liveTickViews.isActive && !model.bars.isEmpty {
            needsLayout = true
        }
        lastUpdateMode = .full
        needsDisplay = true
        placeOverlayButtons()
        if isPointerApart { showPointer(isChartNew: true) }
    }

    private func invalidateViewportOrOverlays() {
        cachedLayout = nil
        cachedOverlayPlan = nil
        cachedOverlayPlanKey = nil
        cachedPointerOverlayPlan = nil
        cachedPointerOverlayPlanKey = nil
        cachedEffectiveModel = nil
        cachedStaticContent = nil
        needsLiveTickSync = true
        needsDisplay = true
        placeOverlayButtons()
        if isPointerApart { showPointer(isChartNew: true) }
    }

    private func invalidateOverlaysOnly() {
        cachedOverlayPlan = nil
        cachedOverlayPlanKey = nil
        cachedPointerOverlayPlan = nil
        cachedPointerOverlayPlanKey = nil
        needsLiveTickSync = true
        needsFullLiveTickSync = true
        needsDisplay = true
        placeOverlayButtons()
        if isPointerApart { showPointer(isChartNew: true) }
        syncLiveTickViewsIfReady(forceAll: true)
    }

    private func resolvedCanvasSize() -> CGSize {
        let w = bounds.width > 0 ? bounds.width : 640.0
        let h = bounds.height > 0 ? bounds.height : 360.0
        return CGSize(width: w, height: h)
    }

    private func resolvedBackingScale() -> CGFloat {
        if let override = backingScaleOverrideForTests, override >= 1.0 {
            return override
        }
        if let winScale = window?.backingScaleFactor, winScale >= 1.0 {
            return winScale
        }
        return 2.0
    }

    private func currentAppearanceSignature() -> String {
        let active = NSAppearance.currentDrawing()
        let matched = active.bestMatch(from: [
            .accessibilityHighContrastDarkAqua,
            .darkAqua,
            .accessibilityHighContrastAqua,
            .aqua
        ])
        return matched?.rawValue ?? active.name.rawValue
    }

    private func configureAccessibility() {
        if style == .lock {
            setAccessibilityElement(false)
            setAccessibilityHidden(true)
            return
        }
        setAccessibilityHidden(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        if let summary = model.accessibilitySummary, !summary.isEmpty {
            // An empty chart says aloud why it is empty (`A102`).
            let why = model.bars.isEmpty ? model.emptyState?.message : nil
            setAccessibilityLabel(why.map { "\(summary), \($0)" } ?? summary)
        }
    }

    override public func accessibilityChildren() -> [Any]? {
        var kids: [Any] = (super.accessibilityChildren() ?? []).filter { child in
            guard let view = child as? NSView else { return true }
            return !view.isHidden
        }
        guard style != .lock, !model.bars.isEmpty else { return kids }
        let plan = cachedOverlayPlan ?? ensureLayoutAndPlan(withPointer: false).plan
        for entry in plan.plotLineEntries {
            guard let rect = entry.pillRect, !entry.line.label.isEmpty else { continue }
            kids.append(
                KeelChoiceElement.text(
                    entry.line.label,
                    help: fullLineTooltip(for: entry.line, plan: plan),
                    rect: rect,
                    in: self
                )
            )
            if let dropRect = entry.dropButtonRect {
                let dropLabel = (model.dropChangeTooltip?.isEmpty == false ? model.dropChangeTooltip : nil) ?? entry.line.label
                let lineId = entry.line.id
                kids.append(
                    KeelChoiceElement.make(
                        label: dropLabel,
                        help: model.dropChangeTooltip,
                        role: .button,
                        rect: dropRect,
                        in: self,
                        isSelected: nil,
                        onPress: { [weak self] in self?.onLinePendingDrop?(lineId) }
                    )
                )
            }
        }
        return kids
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? ChartCanvasView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    private func keelAccessibilityChild(at point: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for child in kids.reversed() {
            if let el = child as? NSAccessibilityElement, el.accessibilityFrame().contains(point) { return el }
            if let sub = child as? NSView,
               !sub.isHidden,
               sub.isAccessibilityElement() || !(sub.accessibilityChildren() ?? []).isEmpty,
               sub.accessibilityFrame().contains(point) {
                return sub.accessibilityHitTest(point) ?? sub
            }
        }
        return nil
    }
}
