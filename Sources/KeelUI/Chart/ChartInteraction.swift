import AppKit
import CoreGraphics
import Foundation
import KeelDomain

// MARK: - Interaction Event Payloads (100% Closure-Driven, Zero App State)

/// Pointer hover readout over a bar and price coordinate (`PLAN.md` A12).
public struct ChartHoverEvent: Sendable, Hashable {
    public let barIndex: Int
    public let bar: Bar
    public let price: Double
    public let snappedPrice: Double
    public let locationInView: CGPoint
    public let isInsidePlot: Bool
    public let isInsideVolume: Bool

    public init(
        barIndex: Int,
        bar: Bar,
        price: Double,
        snappedPrice: Double,
        locationInView: CGPoint,
        isInsidePlot: Bool,
        isInsideVolume: Bool
    ) {
        self.barIndex = barIndex
        self.bar = bar
        self.price = price
        self.snappedPrice = snappedPrice
        self.locationInView = locationInView
        self.isInsidePlot = isInsidePlot
        self.isInsideVolume = isInsideVolume
    }
}

/// Bar pin event emitted on click (`nil` when unpinned via second click or `Esc`).
public struct ChartPinEvent: Sendable, Hashable {
    public let barIndex: Int
    public let bar: Bar
    public let price: Double

    public init(barIndex: Int, bar: Bar, price: Double) {
        self.barIndex = barIndex
        self.bar = bar
        self.price = price
    }
}

/// Price-line drag event with automatic snapping to `ChartCanvasModel.priceStep`.
public struct ChartLineDragEvent: Sendable, Hashable {
    public let lineId: String
    public let originalPrice: Double
    public let price: Double
    public let isCancelled: Bool

    public init(
        lineId: String,
        originalPrice: Double,
        price: Double,
        isCancelled: Bool
    ) {
        self.lineId = lineId
        self.originalPrice = originalPrice
        self.price = price
        self.isCancelled = isCancelled
    }
}

/// Right-click or `⌥`-click event carrying exact, tick-snapped, and `0.05`-alert-snapped prices (`ALERTS2.md` §Choices).
public struct ChartContextPriceEvent: Sendable, Hashable {
    public let barIndex: Int?
    public let bar: Bar?
    public let rawPrice: Double
    public let snappedPrice: Double
    public let alertSnappedPrice: Double
    public let locationInView: CGPoint

    public init(
        barIndex: Int?,
        bar: Bar?,
        rawPrice: Double,
        snappedPrice: Double,
        alertSnappedPrice: Double,
        locationInView: CGPoint
    ) {
        self.barIndex = barIndex
        self.bar = bar
        self.rawPrice = rawPrice
        self.snappedPrice = snappedPrice
        self.alertSnappedPrice = alertSnappedPrice
        self.locationInView = locationInView
    }
}

/// Live or completed Measure / Pattern drawing event.
public struct ChartToolUpdateEvent: Sendable, Hashable {
    public let overlay: ChartToolOverlay
    public let measurement: ChartMeasurement?
    public let pattern: PatternAnalysis?
    public let isCompleted: Bool

    public init(
        overlay: ChartToolOverlay,
        measurement: ChartMeasurement?,
        pattern: PatternAnalysis?,
        isCompleted: Bool
    ) {
        self.overlay = overlay
        self.measurement = measurement
        self.pattern = pattern
        self.isCompleted = isCompleted
    }
}

/// Visible bar range emitted when scrolling, pinching to zoom, or dragging to pan.
public struct ChartViewportEvent: Sendable, Hashable {
    public let visibleRange: ClosedRange<Int>
    public var visibleCount: Int { visibleRange.count }

    public init(visibleRange: ClosedRange<Int>) {
        self.visibleRange = visibleRange
    }
}

// MARK: - ChartInteractionController

/// Pure `@MainActor` state machine translating pointer, wheel, magnify, and keyboard inputs into typed chart events.
@MainActor
internal final class ChartInteractionController {
    private enum ActiveDrag {
        case line(id: String, originalPrice: Double, startPoint: CGPoint, didMove: Bool)
        case tool(selection: ChartToolSelection, startAnchor: ChartToolAnchor, startPoint: CGPoint, didMove: Bool)
        case panOrClick(startPoint: CGPoint, initialRange: ClosedRange<Int>, stepWidth: Double, didPan: Bool)
        case button(ChartHotSpot)
    }

    private(set) var activeDragPrices: [String: Double] = [:]
    private(set) var liveHoverPoint: CGPoint?
    private(set) var liveToolOverlay: ChartToolOverlay?
    /// Gives a drawing the words of its card in the user's language, from the first move on.
    var wordsOfTool: ((ChartToolUpdateEvent) -> ChartToolOverlay)?
    /// The label that can be dragged or the button under the pointer.
    private(set) var hotSpot: ChartHotSpot?
    /// The button drawn on the chart that is being pressed. It acts when it is let go, as every button does.
    var pressedButton: ChartHotSpot? {
        if case .button(let spot) = activeDrag { return spot }
        return nil
    }
    private(set) var livePinnedBarIndex: Int?
    private(set) var liveVisibleRange: ClosedRange<Int>?

    private var activeDrag: ActiveDrag?
    var isDragging: Bool { activeDrag != nil }

    /// The part of the chart the user went to by scrolling or zooming stays while bars join it on either side.
    var keepsUserViewport = false
    private(set) var isUserViewport = false

    private var swipe = ChartSwipe()
    /// So many candles the person swiped on past the oldest one: the chart goes there when older ones join (`A100`).
    private var candlesOwed = 0

    func resetViewport() {
        swipe = ChartSwipe()
        candlesOwed = 0
        isUserViewport = false
        liveVisibleRange = nil
    }

    /// Where the user's part of `old` lies in `new`; nil when the two have no bars in common.
    private func movedUserRange(from old: ChartCanvasModel, to new: ChartCanvasModel) -> ClosedRange<Int>? {
        guard keepsUserViewport, isUserViewport, old.interval == new.interval, let range = liveVisibleRange,
              let first = old.bars.first, let last = old.bars.last,
              let shift = new.bars.firstIndex(where: { $0.timestamp == first.timestamp }) else { return nil }
        let appended = new.bars.reversed().prefix { $0.timestamp > last.timestamp }.count
        // At the right edge the chart goes along with the newest bar.
        let follow = range.upperBound >= old.bars.count - 1 ? appended : 0
        let upper = min(new.bars.count - 1, range.upperBound + shift + follow)
        let lower = min(upper, max(0, range.lowerBound + shift + follow))
        return lower...upper
    }

    /// Older candles have joined where a swipe had come to the oldest one: the chart goes on by what was left of it. Returns where it is
    /// now, for whoever keeps the place; `nil` when nothing was owed.
    func goOnWithSwipe(from old: ChartCanvasModel, to new: ChartCanvasModel) -> ClosedRange<Int>? {
        guard candlesOwed > 0 else { return nil }
        // The same candle, not only the same moment: another symbol has nothing to go on with.
        guard let first = old.bars.first, let joined = new.bars.firstIndex(where: { $0.timestamp == first.timestamp }),
              new.interval == old.interval, new.bars[joined].open == first.open,
              activeDrag == nil, let range = liveVisibleRange, range.lowerBound == joined else {
            candlesOwed = 0
            return nil
        }
        guard joined > 0 else { return nil }
        let way = min(candlesOwed, joined)
        candlesOwed -= way
        let moved = (range.lowerBound - way)...(range.upperBound - way)
        liveVisibleRange = moved
        isUserViewport = true
        return moved
    }

    func syncWithModel(_ model: ChartCanvasModel, from oldModel: ChartCanvasModel? = nil) {
        if let modelPin = model.pinnedBar {
            livePinnedBarIndex = modelPin.barIndex
        } else if oldModel?.pinnedBar != nil {
            livePinnedBarIndex = nil
        }
        // Candles that join on the left must not carry a drag along.
        if case .panOrClick(let start, let initial, let step, let didPan) = activeDrag,
           let oldFirst = oldModel?.bars.first, let newFirst = model.bars.first, newFirst.timestamp < oldFirst.timestamp,
           let shift = model.bars.firstIndex(where: { $0.timestamp == oldFirst.timestamp }) {
            activeDrag = .panOrClick(
                startPoint: start, initialRange: (initial.lowerBound + shift)...(initial.upperBound + shift), stepWidth: step, didPan: didPan
            )
        }
        moveToolDrag(from: oldModel, to: model)
        if let oldModel, let kept = movedUserRange(from: oldModel, to: model) {
            liveVisibleRange = kept
        } else if let modelRange = model.visibleRange {
            liveVisibleRange = modelRange
            isUserViewport = false
        } else if let liveRange = liveVisibleRange, !model.bars.isEmpty {
            let maxIdx = model.bars.count - 1
            if liveRange.upperBound > maxIdx {
                liveVisibleRange = nil
            }
        } else if model.bars.isEmpty {
            liveVisibleRange = nil
        }
        if model.toolOverlay != nil {
            liveToolOverlay = nil
        }
    }

    /// A tool that is being drawn stays on its candles when others join on the left; on other candles it is dropped.
    private func moveToolDrag(from oldModel: ChartCanvasModel?, to model: ChartCanvasModel) {
        guard case .tool(let selection, let start, let startPoint, let didMove) = activeDrag, let oldModel, oldModel.bars != model.bars,
              oldModel.bars.first?.timestamp != model.bars.first?.timestamp || oldModel.interval != model.interval else { return }
        func moved(_ anchor: ChartToolAnchor) -> ChartToolAnchor? {
            guard oldModel.interval == model.interval, oldModel.bars.indices.contains(anchor.barIndex) else { return nil }
            let moment = oldModel.bars[anchor.barIndex].timestamp
            return model.bars.firstIndex { $0.timestamp == moment }.map { ChartToolAnchor(barIndex: $0, price: anchor.price) }
        }
        guard let next = moved(start) else {
            activeDrag = nil
            liveToolOverlay = nil
            return
        }
        activeDrag = .tool(selection: selection, startAnchor: next, startPoint: startPoint, didMove: didMove)
        guard var overlay = liveToolOverlay else { return }
        guard let end = moved(overlay.end) else { return liveToolOverlay = nil }
        (overlay.start, overlay.end) = (next, end)
        liveToolOverlay = overlay
    }

    var isDraggingLine: Bool {
        if case .line = activeDrag { return true }
        return false
    }

    // MARK: - Hover

    func releaseHover() {
        liveHoverPoint = nil
    }

    func handleHover(
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onHover: ((ChartHoverEvent?) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard layout.style != .lock, !model.bars.isEmpty, layout.frame.visibleCount > 0 else { return }
        let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y))
        if (cross.isInsidePlot || cross.isInsideVolume), model.bars.indices.contains(cross.barIndex) {
            liveHoverPoint = point
            requestRedraw()
            let snapped = ChartGeometry.snap(cross.price, to: model.priceStep)
            onHover?(
                ChartHoverEvent(
                    barIndex: cross.barIndex,
                    bar: model.bars[cross.barIndex],
                    price: cross.price,
                    snappedPrice: snapped,
                    locationInView: point,
                    isInsidePlot: cross.isInsidePlot,
                    isInsideVolume: cross.isInsideVolume
                )
            )
        } else if liveHoverPoint != nil {
            liveHoverPoint = nil
            requestRedraw()
            onHover?(nil)
        }
    }

    func handleHoverExit(
        onHover: ((ChartHoverEvent?) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard liveHoverPoint != nil else { return }
        liveHoverPoint = nil
        requestRedraw()
        onHover?(nil)
    }

    // MARK: - Primary Mouse Down / Drag / Up

    func handlePrimaryDown(
        at point: CGPoint,
        modifiers: NSEvent.ModifierFlags,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan,
        onOptionClick: ((ChartContextPriceEvent) -> Void)?,
        onLineSelected: ((String) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard layout.style != .lock else { return }

        // 1. The buttons drawn on the chart
        if let button = button(at: point, plan: plan) {
            activeDrag = .button(button)
            requestRedraw()
            return
        }

        // 2. The card with the result lies over the chart: a click on it does nothing to what is below
        if plan.toolResultCardRect?.contains(point) == true { return }

        // 3. `⌥`-click with price (`ALERTS2.md` quick alert / option-click price handler)
        if modifiers.contains(.option) {
            if let ev = makeContextPriceEvent(at: point, model: model, layout: layout) {
                onOptionClick?(ev)
            }
            return
        }

        // 4. The label of a line; the line itself lets a tool and a click on the bar through
        if let hitLine = line(at: point, model: model, plan: plan) {
            if hitLine.isDraggable {
                activeDrag = .line(
                    id: hitLine.id,
                    originalPrice: hitLine.price,
                    startPoint: point,
                    didMove: false
                )
            } else {
                onLineSelected?(hitLine.id)
            }
            return
        }

        // 5. Active Measure or Pattern drawing tool
        if let toolSelection = model.activeTool, layout.frame.visibleCount > 0 {
            let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y))
            guard cross.isInsidePlot, cross.barIndex >= 0 else { return }
            let anchor = ChartToolAnchor(barIndex: cross.barIndex, price: cross.price)
            activeDrag = .tool(selection: toolSelection, startAnchor: anchor, startPoint: point, didMove: false)
            return
        }

        // 6. Click-to-pin or drag-to-pan inside plot / volume strip
        guard layout.frame.visibleCount > 0, !model.bars.isEmpty else { return }
        let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y))
        guard cross.isInsidePlot || cross.isInsideVolume else { return }
        let currentRange = layout.frame.fromIndex...layout.frame.toIndex
        activeDrag = .panOrClick(
            startPoint: point,
            initialRange: currentRange,
            stepWidth: max(1.0, layout.frame.step),
            didPan: false
        )
    }

    func handlePrimaryDrag(
        to point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onLineDragChanged: ((ChartLineDragEvent) -> Void)?,
        onToolUpdate: ((ChartToolUpdateEvent?) -> Void)?,
        onViewportChange: ((ChartViewportEvent) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard let currentDrag = activeDrag else { return }

        switch currentDrag {
        case .button:
            return

        case .line(let id, let originalPrice, let startPoint, var didMove):
            let dy = Double(point.y - startPoint.y)
            if !didMove && abs(dy) < 2.0 { return }
            didMove = true
            activeDrag = .line(id: id, originalPrice: originalPrice, startPoint: startPoint, didMove: true)

            // From where the line stands now: a new price can move the scale during the drag.
            let rawPrice = layout.frame.price(atY: layout.frame.y(forPrice: originalPrice) + dy)
            let snapped = max(model.priceStep, ChartGeometry.snap(rawPrice, to: model.priceStep))
            if activeDragPrices[id] != snapped {
                activeDragPrices[id] = snapped
                requestRedraw()
                onLineDragChanged?(
                    ChartLineDragEvent(
                        lineId: id,
                        originalPrice: originalPrice,
                        price: snapped,
                        isCancelled: false
                    )
                )
            }

        case .tool(let selection, let startAnchor, let startPoint, var didMove):
            let dist = hypot(point.x - startPoint.x, point.y - startPoint.y)
            if !didMove && dist < 2.0 { return }
            didMove = true
            activeDrag = .tool(selection: selection, startAnchor: startAnchor, startPoint: startPoint, didMove: true)

            let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y))
            guard cross.barIndex >= 0 else { return }
            let endAnchor = ChartToolAnchor(barIndex: cross.barIndex, price: cross.price)
            let event = evaluateToolEvent(
                overlay: ChartToolOverlay(tool: selection, start: startAnchor, end: endAnchor), model: model, isCompleted: false
            )
            liveToolOverlay = wordsOfTool?(event) ?? event.overlay
            requestRedraw()
            onToolUpdate?(event)

        case .panOrClick(let startPoint, let initialRange, let stepWidth, var didPan):
            let dx = Double(point.x - startPoint.x)
            let dy = Double(point.y - startPoint.y)
            if !didPan && hypot(dx, dy) < Double(KeelMetrics.dragActivationThreshold) {
                return
            }
            didPan = true
            activeDrag = .panOrClick(startPoint: startPoint, initialRange: initialRange, stepWidth: stepWidth, didPan: true)

            guard !model.bars.isEmpty else { return }
            let deltaBars = Int((-dx / stepWidth).rounded())
            let newRange = shiftedRange(initialRange, by: deltaBars, totalBars: model.bars.count)
            if liveVisibleRange != newRange {
                liveVisibleRange = newRange
                isUserViewport = true
                requestRedraw()
                onViewportChange?(ChartViewportEvent(visibleRange: newRange))
            }
        }
    }

    func handlePrimaryUp(
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan,
        onPinBar: ((ChartPinEvent?) -> Void)?,
        onLineDragEnded: ((ChartLineDragEvent) -> Void)?,
        onLineSelected: ((String) -> Void)?,
        onLinePendingDrop: ((String) -> Void)?,
        onToolUpdate: ((ChartToolUpdateEvent?) -> Void)?,
        onEmptyStateAction: (() -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard let finishedDrag = activeDrag else { return }
        activeDrag = nil

        switch finishedDrag {
        case .button(let pressed):
            requestRedraw()
            guard button(at: point, plan: plan) == pressed else { return }
            switch pressed {
            case .emptyAction:
                onEmptyStateAction?()
            case .clearTool:
                liveToolOverlay = nil
                onToolUpdate?(nil)
            case .drop(let lineId):
                onLinePendingDrop?(lineId)
            case .label:
                break
            }

        case .line(let id, let originalPrice, _, let didMove):
            let finalPrice = activeDragPrices.removeValue(forKey: id) ?? originalPrice
            requestRedraw()
            if didMove {
                onLineDragEnded?(
                    ChartLineDragEvent(
                        lineId: id,
                        originalPrice: originalPrice,
                        price: finalPrice,
                        isCancelled: false
                    )
                )
            } else {
                onLineSelected?(id)
            }

        case .tool(_, _, _, let didMove):
            if didMove, let overlay = liveToolOverlay {
                requestRedraw()
                onToolUpdate?(evaluateToolEvent(overlay: overlay, model: model, isCompleted: true))
            } else {
                liveToolOverlay = nil
                requestRedraw()
            }

        case .panOrClick(_, _, _, let didPan):
            guard !didPan else { return }
            let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y))
            guard (cross.isInsidePlot || cross.isInsideVolume),
                  model.bars.indices.contains(cross.barIndex) else {
                return
            }
            let currentPin = livePinnedBarIndex ?? model.pinnedBar?.barIndex
            if currentPin == cross.barIndex {
                livePinnedBarIndex = nil
                requestRedraw()
                onPinBar?(nil)
            } else {
                livePinnedBarIndex = cross.barIndex
                requestRedraw()
                onPinBar?(
                    ChartPinEvent(
                        barIndex: cross.barIndex,
                        bar: model.bars[cross.barIndex],
                        price: cross.price
                    )
                )
            }
        }
    }

    // MARK: - Right-Click Context Price

    func handleRightClick(
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onRightClick: ((ChartContextPriceEvent) -> Void)?
    ) {
        guard layout.style != .lock else { return }
        if let event = makeContextPriceEvent(at: point, model: model, layout: layout) {
            onRightClick?(event)
        }
    }

    // MARK: - Scroll & Pinch Zoom / Pan

    func handleScroll(
        _ scroll: ChartScroll,
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard layout.style != .lock, !model.bars.isEmpty, layout.frame.visibleCount > 0 else { return }
        let current = liveVisibleRange ?? (layout.frame.fromIndex...layout.frame.toIndex)

        switch swipe.take(scroll, pointsPerBar: max(2.0, layout.frame.step)) {
        case .none:
            return
        case .bars(let right):
            let stepBars = -right
            let updated = shiftedRange(current, by: stepBars, totalBars: model.bars.count)
            // At most one width of the chart: whoever swipes on and on while nothing comes is not thrown far away.
            candlesOwed = stepBars < 0 && updated.lowerBound == 0 ? min(current.count, candlesOwed - stepBars - current.lowerBound) : 0
            if updated != current {
                liveVisibleRange = updated
                isUserViewport = true
                requestRedraw()
                onViewportChange?(ChartViewportEvent(visibleRange: updated))
            } else if stepBars < 0 {
                // At the oldest candle: who has more of them hears that they are wanted.
                onViewportChange?(ChartViewportEvent(visibleRange: current))
            }
        case .zoom(let deltaY):
            candlesOwed = 0
            // Positive deltaY (scroll up) zooms in; negative zooms out.
            let factor = pow(1.04, -deltaY)
            applyZoomFactor(
                factor,
                anchorPoint: point,
                currentRange: current,
                model: model,
                layout: layout,
                onViewportChange: onViewportChange,
                requestRedraw: requestRedraw
            )
        }
    }

    func handleMagnify(
        magnification: Double,
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard layout.style != .lock, !model.bars.isEmpty, layout.frame.visibleCount > 0, abs(magnification) > 1e-4 else { return }
        let current = liveVisibleRange ?? (layout.frame.fromIndex...layout.frame.toIndex)
        let factor = 1.0 / max(0.25, 1.0 + magnification)
        applyZoomFactor(
            factor,
            anchorPoint: point,
            currentRange: current,
            model: model,
            layout: layout,
            onViewportChange: onViewportChange,
            requestRedraw: requestRedraw
        )
    }

    // MARK: - Escape Stack (`KU.esc`: Active Drag -> Tool -> Pinned Bar -> Hover)

    @discardableResult
    func handleEscape(
        model: ChartCanvasModel,
        onPinBar: ((ChartPinEvent?) -> Void)?,
        onLineDragEnded: ((ChartLineDragEvent) -> Void)?,
        onToolUpdate: ((ChartToolUpdateEvent?) -> Void)?,
        onHover: ((ChartHoverEvent?) -> Void)?,
        requestRedraw: () -> Void
    ) -> Bool {
        if case .line(let id, let originalPrice, _, _) = activeDrag {
            activeDrag = nil
            activeDragPrices.removeValue(forKey: id)
            requestRedraw()
            onLineDragEnded?(
                ChartLineDragEvent(
                    lineId: id,
                    originalPrice: originalPrice,
                    price: originalPrice,
                    isCancelled: true
                )
            )
            return true
        }

        if case .tool = activeDrag {
            activeDrag = nil
            liveToolOverlay = nil
            requestRedraw()
            onToolUpdate?(nil)
            return true
        }

        if liveToolOverlay != nil || model.toolOverlay != nil || model.activeTool != nil {
            liveToolOverlay = nil
            requestRedraw()
            onToolUpdate?(nil)
            return true
        }

        if livePinnedBarIndex != nil || model.pinnedBar != nil {
            livePinnedBarIndex = nil
            requestRedraw()
            onPinBar?(nil)
            return true
        }

        if liveHoverPoint != nil {
            liveHoverPoint = nil
            requestRedraw()
            onHover?(nil)
            return true
        }

        return false
    }

    // MARK: - Private Helpers

    /// What is under the pointer; true when that is something else than before.
    func updateHotSpot(at point: CGPoint?, model: ChartCanvasModel, plan: ChartOverlayPlan) -> Bool {
        // What is being dragged stays under the pointer.
        if isDragging, point != nil { return false }
        let next: ChartHotSpot? = point.flatMap { point in
            if let button = button(at: point, plan: plan) { return button }
            if plan.toolResultCardRect?.contains(point) == true { return nil }
            return line(at: point, model: model, plan: plan).flatMap { $0.isDraggable ? .label($0.id) : nil }
        }
        guard next != hotSpot else { return false }
        hotSpot = next
        return true
    }

    private func button(at point: CGPoint, plan: ChartOverlayPlan) -> ChartHotSpot? {
        if plan.emptyStateActionRect?.contains(point) == true { return .emptyAction }
        if plan.toolClearButtonRect?.contains(point) == true { return .clearTool }
        return plan.placedTags.first { $0.dropButtonFrame?.contains(point) == true }?.lineId.map(ChartHotSpot.drop)
    }

    /// The line whose label is at `point`; the label drawn last lies on top.
    func line(
        at point: CGPoint,
        model: ChartCanvasModel,
        plan: ChartOverlayPlan
    ) -> ChartTaggedLine? {
        let linesById = Dictionary(uniqueKeysWithValues: model.lines.map { ($0.id, $0) })

        // First check explicit tag pill bounds (in reverse draw order so topmost tag wins)
        for tag in plan.placedTags.reversed() where tag.category == .plotLineTag || tag.category == .priceAxisTag {
            if tag.frame.insetBy(dx: -1, dy: 0).contains(point),
               let lineId = tag.lineId,
               let line = linesById[lineId] {
                return line
            }
        }

        return nil
    }

    private func makeContextPriceEvent(
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout
    ) -> ChartContextPriceEvent? {
        let frame = layout.frame
        let clampedY = min(max(Double(point.y), frame.plot.minY), frame.plot.maxY)
        let rawPrice = frame.price(atY: clampedY)
        guard rawPrice.isFinite else { return nil }

        let snapped = max(model.priceStep, ChartGeometry.snap(rawPrice, to: model.priceStep))
        // Five cents; under a dollar that would be a tenth of the price, so there the step of the price.
        let alertTick = model.decimals > 2 && rawPrice < 1 ? model.priceStep : max(0.05, model.priceStep)
        let alertSnapped = max(alertTick, ChartGeometry.snap(rawPrice, to: alertTick))

        let barIdx = frame.barIndex(atX: Double(point.x))
        let validBarIdx = model.bars.indices.contains(barIdx) ? barIdx : nil
        let bar = validBarIdx.map { model.bars[$0] }

        return ChartContextPriceEvent(
            barIndex: validBarIdx,
            bar: bar,
            rawPrice: rawPrice,
            snappedPrice: snapped,
            alertSnappedPrice: alertSnapped,
            locationInView: point
        )
    }

    private func evaluateToolEvent(
        overlay: ChartToolOverlay,
        model: ChartCanvasModel,
        isCompleted: Bool
    ) -> ChartToolUpdateEvent {
        switch overlay.tool {
        case .measure(let kind):
            let m = PatternDetector.measure(
                kind: kind,
                bars: model.bars,
                from: overlay.start.barIndex,
                startPrice: overlay.start.price,
                to: overlay.end.barIndex,
                endPrice: overlay.end.price,
                interval: model.interval,
                decimals: model.decimals
            )
            return ChartToolUpdateEvent(overlay: overlay, measurement: m, pattern: nil, isCompleted: isCompleted)

        case .pattern(let kind):
            let p = PatternDetector.analyze(
                kind: kind,
                bars: model.bars,
                from: overlay.start.barIndex,
                to: overlay.end.barIndex,
                startPrice: overlay.start.price,
                endPrice: overlay.end.price
            )
            return ChartToolUpdateEvent(overlay: overlay, measurement: nil, pattern: p, isCompleted: isCompleted)
        }
    }

    private func shiftedRange(_ range: ClosedRange<Int>, by delta: Int, totalBars: Int) -> ClosedRange<Int> {
        guard totalBars > 0 else { return 0...0 }
        let span = max(1, min(totalBars, range.count))
        let maxStart = max(0, totalBars - span)
        let newStart = min(max(0, range.lowerBound + delta), maxStart)
        let newEnd = min(totalBars - 1, newStart + span - 1)
        return newStart...newEnd
    }

    private func applyZoomFactor(
        _ factor: Double,
        anchorPoint: CGPoint,
        currentRange: ClosedRange<Int>,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?,
        requestRedraw: () -> Void
    ) {
        let total = model.bars.count
        guard total > 1 else { return }
        let minBars = min(total, 8)
        let currentCount = currentRange.count
        var desiredCount = Int((Double(currentCount) * factor).rounded())
        if desiredCount == currentCount {
            desiredCount = factor < 1.0 ? (currentCount - 1) : (currentCount + 1)
        }
        let clampedCount = min(max(minBars, desiredCount), total)
        guard clampedCount != currentCount else {
            if factor > 1.0 { onViewportChange?(ChartViewportEvent(visibleRange: currentRange)) }
            return
        }

        let anchorBar = layout.frame.barIndex(atX: Double(anchorPoint.x))
        let validAnchor = (anchorBar >= currentRange.lowerBound && anchorBar <= currentRange.upperBound)
            ? anchorBar
            : currentRange.upperBound
        let anchorRatio = currentCount > 1
            ? Double(validAnchor - currentRange.lowerBound) / Double(currentCount - 1)
            : 1.0

        let rawStart = Int((Double(validAnchor) - anchorRatio * Double(clampedCount - 1)).rounded())
        let maxStart = max(0, total - clampedCount)
        let start = min(max(0, rawStart), maxStart)
        let end = min(total - 1, start + clampedCount - 1)
        let updated = start...end

        if updated != currentRange {
            liveVisibleRange = updated
            isUserViewport = true
            requestRedraw()
            onViewportChange?(ChartViewportEvent(visibleRange: updated))
        }
    }
}
