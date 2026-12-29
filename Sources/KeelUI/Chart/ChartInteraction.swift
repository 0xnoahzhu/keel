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

/// Where a gesture has brought the chart. It is said once the gesture rests, and on the way when older candles are needed (`A119`).
public struct ChartViewportEvent: Sendable, Hashable {
    public let part: ChartPart
    /// The candles in view, also those that the edge of the plot cuts.
    public let visibleRange: ClosedRange<Int>
    public let isAtRest: Bool
    /// Less than a screen of older candles is left.
    public let needsOlder: Bool
    /// False when only the vertical price axis changed (`stretchPrices` / `fitPrices`), so time-range presets stay lit (`A157`).
    public let changedTime: Bool
    public var visibleCount: Int { visibleRange.count }

    public init(part: ChartPart, visibleRange: ClosedRange<Int>, isAtRest: Bool, needsOlder: Bool, changedTime: Bool = true) {
        self.part = part
        self.visibleRange = visibleRange
        self.isAtRest = isAtRest
        self.needsOlder = needsOlder
        self.changedTime = changedTime
    }
}

// MARK: - ChartInteractionController

/// Pure `@MainActor` state machine translating pointer, wheel, magnify, and keyboard inputs into typed chart events.
@MainActor
internal final class ChartInteractionController {
    private enum ActiveDrag {
        case line(id: String, originalPrice: Double, startPoint: CGPoint, didMove: Bool)
        case tool(selection: ChartToolSelection, startAnchor: ChartToolAnchor, startPoint: CGPoint, didMove: Bool)
        case panOrClick(startPoint: CGPoint, from: ChartPart, step: Double, way: PanWay?)
        /// Along an axis: that of the prices, or that of the times.
        case axis(isOfPrices: Bool, startPoint: CGPoint, from: ChartPart)
        case button(ChartHotSpot)
    }

    /// A drag that began sideways stays sideways; one that began up or down moves the prices too.
    private enum PanWay { case sideways, free }

    private(set) var activeDragPrices: [String: Double] = [:]
    private(set) var liveHoverPoint: CGPoint?
    private(set) var liveToolOverlay: ChartToolOverlay?

    func clearToolOverlay() {
        liveToolOverlay = nil
        hotSpot = nil
    }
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
    /// The part the person has moved the chart to, as long as the model does not say it itself.
    private(set) var livePart: ChartPart?

    private var activeDrag: ActiveDrag?
    var isDragging: Bool { activeDrag != nil }

    /// The part of the chart the user went to by scrolling or zooming stays while bars join it on either side.
    var keepsUserViewport = false
    /// The chart has moved, and whoever keeps its place has not heard of it yet.
    private(set) var isMoving = false
    /// Whether the active gesture altered the horizontal time axis (`left` or `count`).
    private var movedTime = false
    /// The oldest candle there was when older ones were asked for.
    private var askedAt: Date?

    private var swipe = ChartSwipe()
    /// So many candles the person swiped on past the oldest one: the chart goes there when older ones join (`A100`).
    private var candlesOwed = 0.0

    func resetViewport() {
        swipe = ChartSwipe()
        candlesOwed = 0
        livePart = nil
        isMoving = false
        movedTime = false
        askedAt = nil
    }

    // MARK: - The Part in View

    /// How many candles joined in front of those of `old`; `nil` when `new` is another chart.
    private func shift(from old: ChartCanvasModel, to new: ChartCanvasModel) -> Int? {
        guard old.interval == new.interval, let first = old.bars.first else { return nil }
        let shift: Int
        if let place = new.bars.firstIndex(where: { $0.timestamp >= first.timestamp }), new.bars[place].timestamp == first.timestamp {
            shift = place
        } else if let front = new.bars.first, let place = old.bars.firstIndex(where: { $0.timestamp == front.timestamp }) {
            // The oldest ones went.
            shift = -place
        } else {
            return nil
        }
        // The same candle, not only the same moment: another symbol has candles of the same times.
        let middle = max(old.bars.count / 2, -shift)
        guard old.bars.indices.contains(middle), new.bars.indices.contains(middle + shift) else { return nil }
        let (before, now) = (old.bars[middle], new.bars[middle + shift])
        return before.timestamp == now.timestamp && (before.open == now.open || middle == old.bars.count - 1) ? shift : nil
    }

    /// Where `part` of `old` lies in `new`; `nil` when that is another chart.
    private func moved(_ part: ChartPart, from old: ChartCanvasModel, to new: ChartCanvasModel) -> ChartPart? {
        guard let shift = shift(from: old, to: new) else { return nil }
        var part = part
        part.left += Double(shift)
        // A chart that shows the newest candle whole goes along with the next one; not under a finger that drags it.
        if part.right >= Double(old.bars.count + shift) - 1e-6, !isPanning, let last = old.bars.last {
            part.left += Double(new.bars.reversed().prefix { $0.timestamp > last.timestamp }.count)
        }
        part.left = max(0, part.left)
        return part
    }

    private var isPanning: Bool {
        if case .panOrClick = activeDrag { return true }
        return false
    }

    /// Older candles have joined where a swipe had come to the oldest one: the chart goes on by what was left of it. True when it moved.
    private func goOnWithSwipe(over joined: Int) -> Bool {
        guard candlesOwed > 0, joined > 0 else { return false }
        guard activeDrag == nil, var part = livePart, abs(part.left - Double(joined)) < 1e-6 else {
            candlesOwed = 0
            return false
        }
        let way = min(candlesOwed, Double(joined))
        candlesOwed -= way
        isMoving = true
        part.left -= way
        livePart = part
        return true
    }

    /// True when a swipe goes on over candles that joined, so that somebody has to hear of the new place.
    @discardableResult
    func syncWithModel(_ model: ChartCanvasModel, from oldModel: ChartCanvasModel? = nil) -> Bool {
        if let modelPin = model.pinnedBar {
            livePinnedBarIndex = modelPin.barIndex
        } else if oldModel?.pinnedBar != nil {
            livePinnedBarIndex = nil
        }
        // Candles that join on the left must not carry a drag along.
        let joined = oldModel.flatMap { shift(from: $0, to: model) }
        if let joined, joined != 0 {
            switch activeDrag {
            case .panOrClick(let start, var from, let step, let way):
                from.left += Double(joined)
                activeDrag = .panOrClick(startPoint: start, from: from, step: step, way: way)
            case .axis(let isOfPrices, let start, var from):
                from.left += Double(joined)
                activeDrag = .axis(isOfPrices: isOfPrices, startPoint: start, from: from)
            default: break
            }
        }
        moveToolDrag(from: oldModel, to: model)

        var goesOn = false
        // What the person does goes before what the model says, until somebody has heard of it.
        let isOwn = isMoving || keepsUserViewport || (model.part == nil && model.visibleRange == nil)
        // A swipe that waited at the oldest candle has been heard, and goes on all the same.
        let owes = candlesOwed > 0 && (joined ?? 0) > 0
        if let part = livePart ?? (owes ? oldModel?.part : nil), isOwn || owes, !model.bars.isEmpty {
            livePart = oldModel.map { moved(part, from: $0, to: model) } ?? part
            if livePart == nil {
                resetViewport()
                if isPanning { activeDrag = nil }
            } else {
                goesOn = goOnWithSwipe(over: joined ?? 0)
            }
        } else {
            livePart = nil
            isMoving = false
            if oldModel != nil, joined == nil { candlesOwed = 0 }
        }
        if model.toolOverlay != nil {
            liveToolOverlay = nil
        }
        return goesOn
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

        // 2b. A click in the 3 pt gap between a tag pill and its × button does nothing
        if plan.isInDropGap(at: point) { return }

        // 3. `⌥`-click with price (`ALERTS2.md` quick alert / option-click price handler)
        if modifiers.contains(.option) {
            if let ev = makeContextPriceEvent(at: point, model: model, layout: layout) {
                holdPointer(on: ev, at: point, layout: layout)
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
        _ = beginMoving(at: point, model: model, layout: layout)
    }

    /// Presses the plot or an axis; false where there is nothing to move.
    func beginMoving(at point: CGPoint, model: ChartCanvasModel, layout: ChartResolvedLayout) -> Bool {
        guard layout.frame.visibleCount > 0, !model.bars.isEmpty else { return false }
        if let isOfPrices = axis(at: point, layout: layout) {
            activeDrag = .axis(isOfPrices: isOfPrices, startPoint: point, from: layout.frame.part)
            return true
        }
        let cross = ChartGeometry.crosshair(in: layout.frame, px: Double(point.x), py: Double(point.y))
        guard cross.isInsidePlot || cross.isInsideVolume else { return false }
        activeDrag = .panOrClick(startPoint: point, from: layout.frame.part, step: layout.frame.step, way: nil)
        return true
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

        case .panOrClick(let startPoint, let from, let step, var way):
            let dx = Double(point.x - startPoint.x)
            let dy = Double(point.y - startPoint.y)
            if way == nil {
                guard hypot(dx, dy) >= Self.dragBegins else { return }
                way = abs(dx) >= abs(dy) ? .sideways : .free
                activeDrag = .panOrClick(startPoint: startPoint, from: from, step: step, way: way)
            }
            guard !model.bars.isEmpty, step > 0 else { return }
            var part = from
            part.left -= dx / step
            part.prices = livePart?.prices ?? layout.frame.part.prices
            if way == .free, let prices = from.prices {
                // Up and down as far as every candle in view stays whole.
                let fit = layout.frame.fittedPrices
                let perPoint = (prices.upperBound - prices.lowerBound) / max(1, usableHeight(layout.frame))
                let shift = min(max(dy * perPoint, min(0, fit.upperBound - prices.upperBound)), max(0, fit.lowerBound - prices.lowerBound))
                part.prices = (prices.lowerBound + shift)...(prices.upperBound + shift)
            }
            show(part, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)

        case .axis(let isOfPrices, let startPoint, let from):
            if isOfPrices {
                let factor = exp(Double(point.y - startPoint.y) * Self.perPointOnAnAxis)
                let prices = from.prices ?? layout.frame.fittedPrices
                stretchPrices(prices, by: factor, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
            } else {
                let limits = layout.frame.countLimits
                let count = min(max(from.count * exp(-Double(point.x - startPoint.x) * Self.perPointOnAnAxis), limits.lowerBound), limits.upperBound)
                // The newest candle stays where it is while it is in sight, else the right edge.
                let fixed = min(from.right, Double(model.bars.count))
                var part = from
                part.count = count
                part.left = fixed - (fixed - from.left) / from.count * count
                part.prices = livePart?.prices ?? layout.frame.part.prices
                show(part, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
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

        case .axis:
            return

        case .panOrClick(_, _, _, let way):
            guard way == nil else { return }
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
            holdPointer(on: event, at: point, layout: layout)
            onRightClick?(event)
        }
    }

    /// The pointer and the alert that is offered there say one price, the rounded one, until the pointer moves again.
    private func holdPointer(on event: ChartContextPriceEvent, at point: CGPoint, layout: ChartResolvedLayout) {
        let y = layout.frame.y(forPrice: event.alertSnappedPrice)
        guard liveHoverPoint != nil, Double(point.y) >= layout.frame.plot.minY, Double(point.y) <= layout.frame.plot.maxY,
              y >= layout.frame.plot.minY, y <= layout.frame.plot.maxY else { return }
        liveHoverPoint = CGPoint(x: point.x, y: ChartMath.cg(y))
    }

    // MARK: - Moving and Zooming (`PLAN.md` A119)

    /// Points that a press goes before it is a drag.
    private static let dragBegins = 5.0
    /// How much a point up or down of two fingers zooms. A browser takes a pinch to be about 0.01.
    static let perPoint = 0.0015
    /// How much a point zooms along an axis.
    static let perPointOnAnAxis = 0.006

    /// The lock screen stands still, and a small tile always shows all it has.
    private func moves(_ layout: ChartResolvedLayout) -> Bool {
        layout.style != .lock && !layout.isCompactSparkTile && layout.frame.visibleCount > 0
    }

    /// True over the axis of the prices, false over that of the times, `nil` elsewhere.
    func axis(at point: CGPoint, layout: ChartResolvedLayout) -> Bool? {
        guard layout.style != .stage, moves(layout) else { return nil }
        if layout.priceAxisRect.width > 0, layout.priceAxisRect.contains(point) { return true }
        return layout.timeAxisRect.height > 0 && layout.timeAxisRect.contains(point) ? false : nil
    }

    private func usableHeight(_ frame: ChartFrame) -> Double {
        frame.y(forPrice: frame.minPrice) - frame.y(forPrice: frame.maxPrice)
    }

    private func range(_ part: ChartPart, of count: Int) -> ClosedRange<Int> {
        let lower = min(max(0, Int(floor(part.left + 1e-6))), max(0, count - 1))
        return lower...min(max(lower, Int(ceil(part.right - 1e-6)) - 1), max(0, count - 1))
    }

    /// The part the chart stands at: that of the last gesture, whether it has been drawn yet or not.
    private func current(_ layout: ChartResolvedLayout) -> ChartPart { livePart ?? layout.frame.part }

    /// Brings the chart to `wanted`, as far as its limits let it. `wantsMore`: it would take in more candles than are loaded.
    private func show(
        _ wanted: ChartPart, wantsMore: Bool = false, changedTime: Bool = true, model: ChartCanvasModel, layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?, requestRedraw: () -> Void
    ) {
        let count = model.bars.count
        let before = current(layout)
        let part = wanted.within(layout.frame.countLimits, barCount: count)
        if part != before {
            isMoving = true
            if changedTime { movedTime = true }
            livePart = part
            requestRedraw()
        } else if changedTime && (wanted.left < 0 || wantsMore) {
            movedTime = true
        }
        // Older candles are asked for before their place comes into sight, once for each oldest one.
        guard wanted.left < part.count, let oldest = model.bars.first?.timestamp, askedAt != oldest, part != before || wanted.left < 0 || wantsMore else { return }
        askedAt = oldest
        isMoving = true
        livePart = part
        onViewportChange?(event(part, count: count, isAtRest: false, changedTime: movedTime))
    }

    private func event(_ part: ChartPart, count: Int, isAtRest: Bool, changedTime: Bool) -> ChartViewportEvent {
        ChartViewportEvent(part: part, visibleRange: range(part, of: count), isAtRest: isAtRest, needsOlder: part.left < part.count, changedTime: changedTime)
    }

    /// The gesture has come to rest: what is to be said of it, once.
    func rest(model: ChartCanvasModel) -> ChartViewportEvent? {
        let didChangeTime = movedTime
        defer {
            isMoving = false
            movedTime = false
            askedAt = nil
        }
        guard let part = livePart, isMoving, !model.bars.isEmpty else { return nil }
        return event(part, count: model.bars.count, isAtRest: true, changedTime: didChangeTime)
    }

    func handleScroll(
        _ scroll: ChartScroll,
        at point: CGPoint,
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?,
        requestRedraw: () -> Void
    ) {
        guard moves(layout), !model.bars.isEmpty else { return }
        let isOverPrices = axis(at: point, layout: layout) == true

        switch swipe.take(scroll) {
        case .none:
            return
        case .sideways(let points):
            guard !isOverPrices, layout.frame.plot.width > 0 else { return }
            var part = current(layout)
            part.left -= points / layout.frame.plot.width * part.count
            // At most one width of the chart: whoever swipes on and on while nothing comes is not thrown far away.
            candlesOwed = points > 0 && part.left < 0 ? min(part.count, candlesOwed - part.left) : 0
            show(part, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
        case .upAndDown(let points):
            candlesOwed = 0
            if isOverPrices {
                stretchPrices(
                    current(layout).prices ?? layout.frame.fittedPrices, by: exp(-points * Self.perPointOnAnAxis),
                    model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw
                )
            } else {
                zoom(by: exp(-points * Self.perPoint), at: point, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
            }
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
        guard moves(layout), !model.bars.isEmpty, magnification != 0, magnification.isFinite else { return }
        candlesOwed = 0
        zoom(
            by: 1 / max(0.25, 1 + magnification), at: point,
            model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw
        )
    }

    /// `factor` times as many candles; what is under the pointer stays there. At the limit nothing changes, the place neither.
    private func zoom(
        by factor: Double, at point: CGPoint, model: ChartCanvasModel, layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?, requestRedraw: () -> Void
    ) {
        let (plot, limits) = (layout.frame.plot, layout.frame.countLimits)
        guard plot.width > 0 else { return }
        var part = current(layout)
        let count = min(max(part.count * factor, limits.lowerBound), limits.upperBound)
        let along = min(max(0, (Double(point.x) - plot.x) / plot.width), 1)
        if count != part.count {
            part.left += along * (part.count - count)
            part.count = count
        }
        let wantsMore = factor > 1 && part.count >= Double(model.bars.count) && limits.upperBound < plot.width
        show(part, wantsMore: wantsMore, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
    }

    /// The scale `prices`, `factor` times as long about its middle, and never tighter than the fit.
    private func stretchPrices(
        _ prices: ClosedRange<Double>, by factor: Double, model: ChartCanvasModel, layout: ChartResolvedLayout,
        onViewportChange: ((ChartViewportEvent) -> Void)?, requestRedraw: () -> Void
    ) {
        let fit = layout.frame.fittedPrices
        let fitted = fit.upperBound - fit.lowerBound
        guard factor.isFinite, fitted > 0 else { return }
        // Farther than that the candles are one line.
        let length = min(max((prices.upperBound - prices.lowerBound) * factor, fitted), fitted * 50)
        let middle = (prices.lowerBound + prices.upperBound) / 2
        let lower = min(max(middle - length / 2, fit.upperBound - length), fit.lowerBound)
        var part = current(layout)
        part.prices = length <= fitted * (1 + 1e-9) ? nil : lower...max(fit.upperBound, lower + length)
        show(part, changedTime: false, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
    }

    func fitPrices(model: ChartCanvasModel, layout: ChartResolvedLayout, onViewportChange: ((ChartViewportEvent) -> Void)?, requestRedraw: () -> Void) {
        var part = current(layout)
        part.prices = nil
        show(part, changedTime: false, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
    }

    /// The width a chart begins with; the right edge stays.
    func fitWidth(to count: Double, model: ChartCanvasModel, layout: ChartResolvedLayout, onViewportChange: ((ChartViewportEvent) -> Void)?, requestRedraw: () -> Void) {
        var part = current(layout)
        let kept = min(max(count, layout.frame.countLimits.lowerBound), layout.frame.countLimits.upperBound)
        part.left = part.right - kept
        part.count = kept
        show(part, model: model, layout: layout, onViewportChange: onViewportChange, requestRedraw: requestRedraw)
    }

    /// The drag moves the chart: nothing it needs depends on what is drawn.
    var movesChart: Bool {
        switch activeDrag {
        case .panOrClick, .axis: true
        default: false
        }
    }

    /// The first click of a double click pinned a candle that nobody wanted pinned.
    func takeBackPin() { livePinnedBarIndex = nil }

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
        return plan.dropButtonLineId(at: point).map(ChartHotSpot.drop)
    }

    /// The line whose label is at `point`; the label drawn last lies on top.
    func line(
        at point: CGPoint,
        model: ChartCanvasModel,
        plan: ChartOverlayPlan
    ) -> ChartTaggedLine? {
        let linesById = Dictionary(uniqueKeysWithValues: model.lines.map { ($0.id, $0) })

        // Check explicit drawn tag pill bounds (in reverse draw order so topmost tag wins).
        for entry in plan.plotLineEntries.reversed() {
            if let pillRect = entry.pillRect, pillRect.contains(point), let line = linesById[entry.line.id] {
                return line
            }
        }
        for pill in plan.priceAxisPills.reversed() {
            if pill.rect.contains(point), let lineId = pill.lineId, let line = linesById[lineId] {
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
}
