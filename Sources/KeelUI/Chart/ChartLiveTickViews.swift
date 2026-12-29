import AppKit
import CoreGraphics
import KeelDomain

/// Small views over `ChartCanvasView` that carry only what moves on a live quote tick: the dotted last-price hairline,
/// the forming last candle column (plus any plot lines/tags intersecting that narrow strip), and the price axis ticks/pills.
///
/// Leaving the full-size `ChartCanvasView` untouched on `.incrementalTick` prevents Core Animation from reallocating or
/// multi-buffering a full-window backing store (20–30 MB at 2×) ten times a second (`A138`).
@MainActor
final class ChartLiveTickViews {
    private let stripHostView = ChartLiveStripHostView()
    private let lastPriceLineView = ChartLiveStripView(isOpaqueView: false)
    private let lastBarView = ChartLiveStripView(isOpaqueView: true)
    private let priceAxisView = ChartLiveStripView(isOpaqueView: false)

    private(set) var isActive = false

    private struct LineLook: Equatable {
        let frame: CGRect
        let plotMinX: CGFloat
        let plotMaxX: CGFloat
        let py: CGFloat
        let freeRects: [CGRect]
        let hitRects: [CGRect]
        let intersectingTags: [ResolvedPlotLineOverlay]
        let hotSpot: ChartHotSpot?
        let pressed: ChartHotSpot?
        let theme: KeelTheme
    }

    private struct LastBarLook: Equatable {
        let frame: CGRect
        let toIndex: Int
        let lastBar: Bar?
        let prevBar: Bar?
        let lastAverageValues: [Double?]
        let lastPriceLineY: CGFloat?
        let intersectingTags: [ResolvedPlotLineOverlay]
        let hotSpot: ChartHotSpot?
        let pressed: ChartHotSpot?
        let theme: KeelTheme
    }

    private struct AxisLook: Equatable {
        let frame: CGRect
        let ticks: [ResolvedAxisTick]
        let pills: [ResolvedAxisPill]
        let theme: KeelTheme
    }

    private var lastLineLook: LineLook?
    private var lastBarLook: LastBarLook?
    private var lastAxisLook: AxisLook?
    private var lastBarFrame: CGRect = .zero

    /// Whether `ChartCanvasView` separates live-tick pieces into small subviews for `(model, layout)`.
    static func supports(
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        isMoving: Bool
    ) -> Bool {
        guard layout.style == .full || layout.style == .tile || layout.style == .order,
              !layout.isCompactSparkTile,
              !isMoving,
              !model.bars.isEmpty,
              model.seriesMode != .custom,
              layout.frame.visibleCount > 0 else {
            return false
        }
        return true
    }

    /// Computes the narrow column frame covering the forming last candle (`prevIdx...toIndex`), its volume bar, and its last indicator/sub-pane segment.
    static func lastBarColumnRect(in layout: ChartResolvedLayout, bounds: CGRect) -> CGRect {
        let frame = layout.frame
        let toIdx = frame.toIndex
        let prevIdx = max(frame.fromIndex, toIdx - 1)
        let colMinX = max(
            CGFloat(frame.plot.minX),
            min(
                ChartMath.cg(frame.x(forBarAt: prevIdx)) - max(2.0, ChartMath.cg(frame.barWidth) * 0.5 + 2.0),
                ChartMath.cg(frame.x(forBarAt: toIdx)) - 2.0
            )
        )
        let colMaxX = min(
            CGFloat(frame.plot.maxX),
            ChartMath.cg(frame.x(forBarAt: toIdx)) + max(ChartMath.cg(frame.step), ChartMath.cg(frame.barWidth)) + 3.0
        )
        let colMaxY: CGFloat
        if let sub = layout.subPane {
            colMaxY = sub.plotRect.maxY
        } else if let vol = frame.volumeBox {
            colMaxY = ChartMath.cg(vol.maxY)
        } else {
            colMaxY = ChartMath.cg(frame.plot.maxY)
        }
        return CGRect(
            x: floor(colMinX),
            y: floor(ChartMath.cg(frame.plot.minY)),
            width: ceil(max(4.0, colMaxX - floor(colMinX))),
            height: ceil(max(4.0, colMaxY - floor(ChartMath.cg(frame.plot.minY))))
        ).intersection(bounds)
    }

    @discardableResult
    func hide() -> Bool {
        let wasActive = isActive
        isActive = false
        if !stripHostView.isHidden { stripHostView.isHidden = true }
        for view in [lastPriceLineView, lastBarView, priceAxisView] where !view.isHidden {
            view.isHidden = true
        }
        lastLineLook = nil
        lastBarLook = nil
        lastAxisLook = nil
        lastBarFrame = .zero
        return wasActive
    }

    /// Synchronizes the three live-tick strip subviews so every pixel in `canvas` has a single painter matching single-pass Z-order (`A138`).
    /// Returns `true` when `isActive` transitioned from `false` to `true` (requiring the base canvas to redraw with `barRect` clipped out).
    @discardableResult
    func sync(
        model: ChartCanvasModel,
        layout: ChartResolvedLayout,
        plan: ChartOverlayPlan,
        theme: KeelTheme,
        hotSpot: ChartHotSpot?,
        pressed: ChartHotSpot?,
        in canvas: NSView,
        forceAll: Bool,
        drawStaticHistory: @escaping (CGContext) -> Void
    ) -> Bool {
        let wasActive = isActive
        isActive = true
        mountIfNeeded(in: canvas)
        let force = forceAll || !wasActive

        let barRect = Self.lastBarColumnRect(in: layout, bounds: canvas.bounds)

        // 1. Dotted last-price horizontal hairline across plot (`~plotW × 3 pt`), clipped around `barRect` and above-line overlays
        let plotRect = ChartMath.safeRect(
            x: layout.frame.plot.x,
            y: layout.frame.plot.y,
            width: layout.frame.plot.width,
            height: layout.frame.plot.height
        )
        if let ly = plan.lastPriceLineY, plotRect.width > 0 {
            let py = ChartMath.pixelAligned(Double(ly))
            let lineFrame = CGRect(x: floor(plotRect.minX), y: floor(py - 1.5), width: ceil(plotRect.width), height: 3.0)
                .intersection(canvas.bounds)
            let barSpan: (minX: CGFloat, maxX: CGFloat)? = barRect.intersects(lineFrame)
                ? (minX: max(lineFrame.minX, barRect.minX), maxX: min(lineFrame.maxX, barRect.maxX))
                : nil

            // Collect above-line overlays that intersect `lineFrame`. For those rare tiny spans (outside `barRect`),
            // `lastPriceLineView` blits opaque static history + `drawPlotOverlaysOverLastBar` so anti-aliased rounded pill
            // corners, rings, shadows, callouts, and crosshairs composite in exact single-pass Z-order (`A138`).
            var overlaySpans: [(minX: CGFloat, maxX: CGFloat)] = []
            func addOverlayRect(_ rect: CGRect) {
                guard rect.intersects(lineFrame) else { return }
                let lo = max(lineFrame.minX, floor(rect.minX))
                let hi = min(lineFrame.maxX, ceil(rect.maxX))
                guard hi > lo else { return }
                if let bar = barSpan {
                    if hi <= bar.minX || lo >= bar.maxX {
                        overlaySpans.append((lo, hi))
                    } else {
                        if lo < bar.minX { overlaySpans.append((lo, bar.minX)) }
                        if hi > bar.maxX { overlaySpans.append((bar.maxX, hi)) }
                    }
                } else {
                    overlaySpans.append((lo, hi))
                }
            }
            for entry in plan.plotLineEntries {
                if let pill = entry.pillRect {
                    let pad: CGFloat = (entry.line.tone == .draftPegged || entry.line.isSelected) ? 4.0 : 2.0
                    addOverlayRect(pill.insetBy(dx: -pad, dy: -pad))
                }
                if let drop = entry.dropButtonRect {
                    addOverlayRect(drop.insetBy(dx: -1.0, dy: -1.0))
                }
            }
            for tag in plan.placedTags where tag.id.hasPrefix("leader-") {
                addOverlayRect(tag.frame.insetBy(dx: -1.0, dy: -1.0))
            }
            for callout in plan.extremeCallouts {
                addOverlayRect(callout.drawnRect.insetBy(dx: -1.0, dy: -1.0))
            }
            for header in plan.sessionHeaders {
                addOverlayRect(header.rect.insetBy(dx: -1.0, dy: -1.0))
            }
            if let badge = plan.pinnedColumn?.badgeRect {
                addOverlayRect(badge.insetBy(dx: -1.0, dy: -1.0))
            }
            if let card = plan.toolResultCardRect {
                addOverlayRect(card.insetBy(dx: -1.0, dy: -1.0))
            }
            if let note = ChartOverlays.cornerNoteRect(model: model, layout: layout) {
                addOverlayRect(note.insetBy(dx: -1.0, dy: -1.0))
            }
            if let cross = plan.crosshairGeometry {
                switch cross.kind {
                case .full(let x, let y, let topY, let bottomY, let minX, let maxX):
                    addOverlayRect(CGRect(x: x - 2.0, y: topY, width: 4.0, height: max(0, bottomY - topY)))
                    if let y, abs(y - py) <= 2.5 {
                        addOverlayRect(CGRect(x: minX, y: y - 1.5, width: max(0, maxX - minX), height: 3.0))
                    }
                case .linked(let x, let topY, let bottomY), .lockNow(let x, let topY, let bottomY):
                    addOverlayRect(CGRect(x: x - 2.0, y: topY, width: 4.0, height: max(0, bottomY - topY)))
                }
            }

            // Merge overlapping overlay X-spans into disjoint integer-aligned `hitRects`.
            let sortedHits = overlaySpans.sorted { $0.minX < $1.minX }
            var mergedHits: [(minX: CGFloat, maxX: CGFloat)] = []
            for span in sortedHits {
                if let last = mergedHits.last, span.minX <= last.maxX {
                    mergedHits[mergedHits.count - 1].maxX = max(last.maxX, span.maxX)
                } else {
                    mergedHits.append(span)
                }
            }
            let hitRects = mergedHits.map {
                CGRect(x: $0.minX, y: lineFrame.minY, width: $0.maxX - $0.minX, height: lineFrame.height)
            }

            // Subtract `barSpan` and `mergedHits` from `lineFrame` to obtain disjoint `freeRects`.
            var allBlocked = mergedHits
            if let barSpan, barSpan.maxX > barSpan.minX {
                allBlocked.append(barSpan)
                allBlocked.sort { $0.minX < $1.minX }
            }
            var mergedBlocked: [(minX: CGFloat, maxX: CGFloat)] = []
            for span in allBlocked {
                if let last = mergedBlocked.last, span.minX <= last.maxX {
                    mergedBlocked[mergedBlocked.count - 1].maxX = max(last.maxX, span.maxX)
                } else {
                    mergedBlocked.append(span)
                }
            }
            var freeRects: [CGRect] = []
            var cursor = lineFrame.minX
            for hole in mergedBlocked {
                if hole.minX > cursor {
                    freeRects.append(CGRect(x: cursor, y: lineFrame.minY, width: hole.minX - cursor, height: lineFrame.height))
                }
                cursor = max(cursor, hole.maxX)
            }
            if cursor < lineFrame.maxX {
                freeRects.append(CGRect(x: cursor, y: lineFrame.minY, width: lineFrame.maxX - cursor, height: lineFrame.height))
            }

            let lineTags = plan.plotLineEntries.filter { entry in
                if let pill = entry.pillRect {
                    let pad: CGFloat = (entry.line.tone == .draftPegged || entry.line.isSelected) ? 4.0 : 2.0
                    if pill.insetBy(dx: -pad, dy: -pad).intersects(lineFrame) { return true }
                }
                if let drop = entry.dropButtonRect, drop.insetBy(dx: -1.0, dy: -1.0).intersects(lineFrame) { return true }
                return false
            }
            let nextLineLook = LineLook(
                frame: lineFrame,
                plotMinX: plotRect.minX,
                plotMaxX: plotRect.maxX,
                py: py,
                freeRects: freeRects,
                hitRects: hitRects,
                intersectingTags: lineTags,
                hotSpot: hitRects.isEmpty ? nil : hotSpot,
                pressed: hitRects.isEmpty ? nil : pressed,
                theme: theme
            )
            if lineFrame.width > 0 && lineFrame.height > 0 && (!freeRects.isEmpty || !hitRects.isEmpty) {
                if lastPriceLineView.isHidden { lastPriceLineView.isHidden = false }
                if lastPriceLineView.frame != lineFrame { lastPriceLineView.frame = lineFrame }
                lastPriceLineView.onDraw = { ctx, _ in
                    if !freeRects.isEmpty {
                        ctx.saveGState()
                        ctx.translateBy(x: -lineFrame.minX, y: -lineFrame.minY)
                        ctx.clip(to: freeRects)
                        ctx.setStrokeColor(theme.muted.cgColor)
                        ctx.setLineWidth(1.0)
                        ctx.setLineDash(phase: 0, lengths: [1, 3])
                        ctx.move(to: CGPoint(x: plotRect.minX, y: py))
                        ctx.addLine(to: CGPoint(x: plotRect.maxX, y: py))
                        ctx.strokePath()
                        ctx.restoreGState()
                    }
                    if !hitRects.isEmpty {
                        ctx.saveGState()
                        ctx.translateBy(x: -lineFrame.minX, y: -lineFrame.minY)
                        ctx.clip(to: hitRects)
                        drawStaticHistory(ctx)
                        ChartOverlays.drawPlotOverlaysOverLastBar(
                            in: ctx,
                            model: model,
                            layout: layout,
                            plan: plan,
                            theme: theme,
                            hotSpot: hotSpot,
                            pressed: pressed
                        )
                        ctx.restoreGState()
                    }
                }
                if force || nextLineLook != lastLineLook {
                    lastLineLook = nextLineLook
                    lastPriceLineView.needsDisplay = true
                }
            } else if !lastPriceLineView.isHidden {
                lastPriceLineView.isHidden = true
                lastLineLook = nil
            }
        } else {
            if !lastPriceLineView.isHidden { lastPriceLineView.isHidden = true }
            lastLineLook = nil
        }

        // 2. Narrow opaque forming last-bar column (`~20 × plotH pt`) painting static history + live bar + plot overlays ONCE
        if barRect.width > 0 && barRect.height > 0 {
            if lastBarView.isHidden { lastBarView.isHidden = false }
            if lastBarView.frame != barRect { lastBarView.frame = barRect }
            lastBarFrame = barRect
            let toIdx = layout.frame.toIndex
            let prevIdx = max(layout.frame.fromIndex, toIdx - 1)
            let barTags = plan.plotLineEntries.filter { entry in
                if let pill = entry.pillRect {
                    let pad: CGFloat = (entry.line.tone == .draftPegged || entry.line.isSelected) ? 4.0 : 2.0
                    if pill.insetBy(dx: -pad, dy: -pad).intersects(barRect) { return true }
                }
                if let drop = entry.dropButtonRect, drop.insetBy(dx: -1.0, dy: -1.0).intersects(barRect) { return true }
                return false
            }
            let nextBarLook = LastBarLook(
                frame: barRect,
                toIndex: toIdx,
                lastBar: toIdx < model.bars.count ? model.bars[toIdx] : nil,
                prevBar: prevIdx < model.bars.count ? model.bars[prevIdx] : nil,
                lastAverageValues: layout.averages.map { $0.values.indices.contains(toIdx) ? $0.values[toIdx] : nil },
                lastPriceLineY: plan.lastPriceLineY,
                intersectingTags: barTags,
                hotSpot: hotSpot,
                pressed: pressed,
                theme: theme
            )
            lastBarView.onDraw = { ctx, dirty in
                ctx.saveGState()
                ctx.translateBy(x: -barRect.minX, y: -barRect.minY)
                let canvasDirty = dirty.offsetBy(dx: barRect.minX, dy: barRect.minY)
                ctx.clip(to: canvasDirty)
                drawStaticHistory(ctx)
                ChartDrawing.drawLiveLastBarLayer(in: ctx, model: model, layout: layout, theme: theme)
                ChartOverlays.drawPlotOverlaysOverLastBar(
                    in: ctx,
                    model: model,
                    layout: layout,
                    plan: plan,
                    theme: theme,
                    hotSpot: hotSpot,
                    pressed: pressed
                )
                ctx.restoreGState()
            }
            if force || nextBarLook != lastBarLook {
                lastBarLook = nextBarLook
                lastBarView.needsDisplay = true
            }
        } else if !lastBarView.isHidden {
            lastBarView.isHidden = true
            lastBarLook = nil
            lastBarFrame = .zero
        }

        // 3. Price axis ticks & pills (including live last-price pill + countdown) (`~axisW × plotH pt`)
        let axisFrame = plan.priceAxisPills
            .reduce(layout.priceAxisRect) { $0.union($1.rect) }
            .integral
            .intersection(canvas.bounds)
        if axisFrame.width > 0 && axisFrame.height > 0 {
            if priceAxisView.isHidden { priceAxisView.isHidden = false }
            if priceAxisView.frame != axisFrame { priceAxisView.frame = axisFrame }
            let nextAxisLook = AxisLook(
                frame: axisFrame,
                ticks: plan.priceAxisTicks,
                pills: plan.priceAxisPills,
                theme: theme
            )
            priceAxisView.onDraw = { ctx, dirty in
                ctx.saveGState()
                ctx.translateBy(x: -axisFrame.minX, y: -axisFrame.minY)
                ctx.clip(to: dirty.offsetBy(dx: axisFrame.minX, dy: axisFrame.minY))
                ChartOverlays.drawPriceAxis(in: ctx, plan: plan, theme: theme)
                ctx.restoreGState()
            }
            if force || nextAxisLook != lastAxisLook {
                lastAxisLook = nextAxisLook
                priceAxisView.needsDisplay = true
            }
        } else if !priceAxisView.isHidden {
            priceAxisView.isHidden = true
            lastAxisLook = nil
        }

        return !wasActive
    }

    private func mountIfNeeded(in canvas: NSView) {
        // Mount inside a zero-backing-store container so moving `lastPriceLineView.frame` vertically on ticks
        // never triggers AppKit's `superview.setNeedsDisplay(oldFrame)` on `ChartCanvasView` (`A138`).
        if stripHostView.superview !== canvas {
            stripHostView.frame = canvas.bounds
            canvas.addSubview(stripHostView, positioned: .below, relativeTo: canvas.subviews.first)
        } else if stripHostView.frame != canvas.bounds {
            stripHostView.frame = canvas.bounds
        }
        if stripHostView.isHidden { stripHostView.isHidden = false }
        if lastPriceLineView.superview !== stripHostView {
            stripHostView.addSubview(lastPriceLineView)
        }
        if lastBarView.superview !== stripHostView {
            stripHostView.addSubview(lastBarView, positioned: .above, relativeTo: lastPriceLineView)
        }
        if priceAxisView.superview !== stripHostView {
            stripHostView.addSubview(priceAxisView, positioned: .above, relativeTo: lastBarView)
        }
    }
}

/// Zero-backing-store layer container isolating strip frame moves from `ChartCanvasView.needsDisplay` (`A138`).
@MainActor
private final class ChartLiveStripHostView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only (Rule 14)")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }
}

/// Flipped strip view drawing a narrow live-tick region without intercepting events or accessibility.
@MainActor
private final class ChartLiveStripView: NSView {
    private let isOpaqueView: Bool
    var onDraw: ((CGContext, CGRect) -> Void)?

    init(isOpaqueView: Bool) {
        self.isOpaqueView = isOpaqueView
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only (Rule 14)")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { isOpaqueView }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        onDraw?(ctx, dirtyRect)
    }
}
