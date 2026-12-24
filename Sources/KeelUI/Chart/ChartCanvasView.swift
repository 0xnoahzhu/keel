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
    public var shownBars: ClosedRange<Int>? { interaction.liveVisibleRange ?? model.visibleRange }

    /// Whether the part of the chart the user scrolled or zoomed to stays when new bars arrive.
    public var keepsUserViewport: Bool {
        get { interaction.keepsUserViewport }
        set { interaction.keepsUserViewport = newValue }
    }

    /// The next model shows its own range again (another symbol, interval or zoom step).
    public func resetViewport() {
        interaction.resetViewport()
    }

    /// The model's crosshair is shown until the pointer moves again (the arrow keys took over).
    public func releaseHover() {
        guard interaction.liveHoverPoint != nil else { return }
        interaction.releaseHover()
        pointerMoved()
    }

    // MARK: - Inspection & Performance Telemetry

    public private(set) var lastUpdateMode: ChartUpdateMode = .full
    public private(set) var staticLayerRebuildCount: Int = 0

    // MARK: - Private State & Caches

    private let interaction = ChartInteractionController()
    private var trackingAreaRef: NSTrackingArea?

    private var cachedLayout: ChartResolvedLayout?
    private var cachedLayoutSize: CGSize = .zero
    private var cachedEffectiveModel: ChartCanvasModel?
    private var cachedOverlayPlan: ChartOverlayPlan?

    private var staticCacheKey: StaticHistoricalCacheKey?
    private var staticCacheImage: CGImage?
    private var staticCacheLayoutSize: CGSize = .zero

    private let pointerViews = ChartPointerViews()
    private var pointerWasShown = false
    /// The crosshair of the pointer lies in views of its own.
    private var isPointerApart: Bool { interaction.liveHoverPoint != nil }
    /// Where the pointer is, on the axes too.
    private var pointerPlace: CGPoint?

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
            onHover: onHover,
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
            onHover: onHover,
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
        }
    }

    public func simulateRightClick(at point: CGPoint) {
        let current = ensureLayoutAndPlan()
        interaction.handleRightClick(
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onRightClick: onRightClick
        )
    }

    public func simulateScroll(deltaX: Double, deltaY: Double, at point: CGPoint) {
        scroll(ChartScroll(deltaX: deltaX, deltaY: deltaY), at: point)
    }

    private func scroll(_ scroll: ChartScroll, at point: CGPoint) {
        let current = ensureLayoutAndPlan()
        interaction.handleScroll(
            scroll,
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onViewportChange: onViewportChange,
            requestRedraw: { [weak self] in self?.invalidateFullChart() }
        )
    }

    public func simulateMagnify(_ magnification: Double, at point: CGPoint) {
        let current = ensureLayoutAndPlan()
        interaction.handleMagnify(
            magnification: magnification,
            at: point,
            model: current.effectiveModel,
            layout: current.layout,
            onViewportChange: onViewportChange,
            requestRedraw: { [weak self] in self?.invalidateFullChart() }
        )
    }

    @discardableResult
    public func simulateEscape() -> Bool {
        let current = ensureLayoutAndPlan()
        return interaction.handleEscape(
            model: current.effectiveModel,
            onPinBar: onPinBar,
            onLineDragEnded: onLineDragEnded,
            onToolUpdate: onToolUpdate,
            onHover: onHover,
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
        takeKeyboard()
        let pt = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.control) {
            simulateRightClick(at: pt)
            return
        }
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
        let pt = convert(event.locationInWindow, from: nil)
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
        showHotSpot()
    }

    override public func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        simulateRightClick(at: pt)
    }

    override public func scrollWheel(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        scroll(ChartScroll(event), at: pt)
    }

    override public func magnify(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        simulateMagnify(Double(event.magnification), at: pt)
    }

    override public func keyDown(with event: NSEvent) {
        // KeyCode 53 = Escape
        if event.keyCode == 53, leaveWithEscape() { return }
        // About the newest bar while it is in sight, else about the middle.
        let frame = ensureLayoutAndPlan().layout.frame
        let seesNewest = frame.visibleCount > 0 && frame.toIndex >= model.bars.count - 1
        let mid = CGPoint(x: seesNewest ? CGFloat(frame.x(forBarAt: frame.toIndex)) : bounds.midX, y: bounds.midY)
        switch event.charactersIgnoringModifiers {
        case "+", "=":
            simulateMagnify(0.25, at: mid)
        case "-":
            simulateMagnify(-0.25, at: mid)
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

        cgCtx.saveGState()
        cgCtx.clip(to: targetRect)

        // 1. The 2x static historical bitmap (`bars[fromIndex ..< toIndex]`, grid, bands, VAP, MAs)
        drawHistory(in: cgCtx, effectiveModel: state.effectiveModel, layout: state.layout)

        // 2. Draw forming last bar (`toIndex`) and its final indicator segment (`toIndex - 1 ... toIndex`)
        ChartDrawing.drawLiveLastBarLayer(
            in: cgCtx,
            model: state.effectiveModel,
            layout: state.layout,
            theme: theme
        )

        // 3. Draw de-collided overlays, lines, tags, leader rail, callouts, ruler/patterns, marks, and crosshair
        ChartOverlays.draw(
            in: cgCtx,
            model: state.effectiveModel,
            layout: state.layout,
            plan: state.plan,
            theme: theme,
            hotSpot: interaction.hotSpot,
            pressed: interaction.pressedButton
        )

        cgCtx.restoreGState()
    }

    private func drawHistory(in cgCtx: CGContext, effectiveModel: ChartCanvasModel, layout: ChartResolvedLayout) {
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
            if let image = self.staticCacheImage, self.staticCacheLayoutSize == state.layout.viewSize, !self.needsDisplay {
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
        let plan = cachedOverlayPlan ?? ensureLayoutAndPlan().plan
        if plan.toolClearButtonRect?.contains(point) == true { return model.clearToolTooltip }
        if plan.placedTags.contains(where: { $0.dropButtonFrame?.contains(point) == true }) { return model.dropChangeTooltip }
        guard model.lastPriceTooltip != nil || model.lines.contains(where: { $0.tooltip != nil }) else { return nil }
        if let line = interaction.line(at: point, model: model, plan: plan) { return line.tooltip }
        if plan.lastPriceTagRect?.contains(point) == true { return model.lastPriceTooltip }
        let frame = currentLayout.frame
        guard frame.visibleCount > 0, point.x >= CGFloat(frame.plot.minX), point.x <= CGFloat(frame.plot.maxX),
              point.y >= CGFloat(frame.plot.minY), point.y <= CGFloat(frame.plot.maxY) else { return nil }
        let near = model.lines.filter { $0.tooltip != nil && $0.price.isFinite }
            .map { (line: $0, distance: abs(frame.y(forPrice: $0.price) - Double(point.y))) }
            .min { $0.distance < $1.distance }
        return near.flatMap { $0.distance <= 5.5 ? $0.line.tooltip : nil }
    }

    // MARK: - Incremental Tick Diffing & Cache Management

    private func handleModelTransition(from oldModel: ChartCanvasModel, to newModel: ChartCanvasModel) {
        if newModel == oldModel {
            // The same chart again. What the user moved may go back to it, and nothing else has to be drawn.
            guard !interaction.isDraggingLine else { return }
            let before = (interaction.liveVisibleRange, interaction.livePinnedBarIndex, interaction.liveToolOverlay)
            interaction.syncWithModel(newModel, from: oldModel)
            if before != (interaction.liveVisibleRange, interaction.livePinnedBarIndex, interaction.liveToolOverlay) { invalidateFullChart() }
            return
        }
        defer {
            if isPointerApart { showPointer(isChartNew: true) }
            // A line can move away under a pointer that rests.
            if pointerPlace != nil {
                showHotSpot()
                showToolTip()
            }
        }
        if !interaction.isDraggingLine {
            interaction.syncWithModel(newModel, from: oldModel)
            if let range = interaction.goOnWithSwipe(from: oldModel, to: newModel) {
                // Not from here: whoever hears it hands over a new model, and may do so once more with the place of before.
                let start = newModel.bars[range.lowerBound].timestamp
                Task { @MainActor [weak self] in
                    guard let self, let from = self.model.bars.firstIndex(where: { $0.timestamp == start }),
                          self.model.bars.indices.contains(from + range.count - 1) else { return }
                    self.onViewportChange?(ChartViewportEvent(visibleRange: from...(from + range.count - 1)))
                }
            }
        }
        configureAccessibility()

        let currentSize = resolvedCanvasSize()
        guard currentSize.width >= 2,
              currentSize.height >= 2,
              let prevLayout = cachedLayout,
              let prevPlan = cachedOverlayPlan,
              cachedLayoutSize == currentSize else {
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
            lastUpdateMode = .incrementalTick(dirtyRects: dirtyRects)
            for rect in dirtyRects where rect.width > 0 && rect.height > 0 {
                setNeedsDisplay(rect)
            }
        } else {
            cachedEffectiveModel = nextEffective
            cachedLayout = nextLayout
            cachedOverlayPlan = nextPlan
            cachedLayoutSize = currentSize
            lastUpdateMode = .full
            needsDisplay = true
        }
    }

    private func withoutTick(_ model: ChartCanvasModel) -> ChartCanvasModel {
        var rest = model
        rest.bars = []
        rest.lastPrice = nil
        rest.lastPriceIsUp = nil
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
              oldLayout.frame.xTicks == newLayout.frame.xTicks,
              ChartStaticLayerContent(model: oldModel, layout: oldLayout) == ChartStaticLayerContent(model: newModel, layout: newLayout)
        else { return nil }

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

        let key = StaticHistoricalCacheKey(
            content: ChartStaticLayerContent(model: effectiveModel, layout: layout),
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
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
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
        if let existing = cachedLayout,
           cachedLayoutSize == size,
           cachedEffectiveModel == effective {
            resolvedLayout = existing
        } else {
            resolvedLayout = ChartResolvedLayout.build(model: effective, style: style, size: size)
            cachedLayout = resolvedLayout
            cachedLayoutSize = size
            cachedEffectiveModel = effective
        }

        let plan = ChartOverlays.plan(
            model: effective,
            layout: resolvedLayout,
            activeDragPriceByLineId: interaction.activeDragPrices,
            hoverCrosshairOverride: withPointer ? liveHoverCrosshairState() : nil,
            hotSpot: interaction.hotSpot
        )
        if !withPointer || interaction.liveHoverPoint == nil || !isPointerApart { cachedOverlayPlan = plan }
        return (effective, resolvedLayout, plan)
    }

    private func buildEffectiveModel(base: ChartCanvasModel) -> ChartCanvasModel {
        var copy = base
        if isPointerApart { copy.crosshair = nil }
        if let liveRange = interaction.liveVisibleRange {
            copy.visibleRange = liveRange
        }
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
        cachedEffectiveModel = nil
        lastUpdateMode = .full
        needsDisplay = true
        if isPointerApart { showPointer(isChartNew: true) }
    }

    private func invalidateViewportOrOverlays() {
        cachedLayout = nil
        cachedOverlayPlan = nil
        cachedEffectiveModel = nil
        needsDisplay = true
        if isPointerApart { showPointer(isChartNew: true) }
    }

    private func invalidateOverlaysOnly() {
        cachedOverlayPlan = nil
        needsDisplay = true
        if isPointerApart { showPointer(isChartNew: true) }
    }

    private func resolvedCanvasSize() -> CGSize {
        let w = bounds.width > 0 ? bounds.width : 640.0
        let h = bounds.height > 0 ? bounds.height : 360.0
        return CGSize(width: w, height: h)
    }

    private func resolvedBackingScale() -> CGFloat {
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
}
