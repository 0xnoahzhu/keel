import AppKit

/// The crosshair of the pointer, in small views over the chart: one line each way, and the two axes with the price and the time.
/// A move of the pointer draws these and leaves the chart alone (`PLAN.md` `A43`).
@MainActor
final class ChartPointerViews {
    private let vertical = ChartPointerLine(isVertical: true)
    private let horizontal = ChartPointerLine(isVertical: false)
    private let priceAxis = ChartPointerAxis()
    /// The price of the pointer where it stands beside the last price, on the plot (`A119`).
    private let priceBeside = ChartPointerAxis()
    private let timeAxis = ChartPointerAxis()

    /// What an axis shows, so that it is only drawn when that changes.
    private struct Labels: Equatable {
        var pills: [ResolvedAxisPill]
        var ticks: [ResolvedAxisTick]
    }

    private var shownPrices: Labels?
    private var shownTimes: Labels?

    /// `drawAxis` draws the chart's ground and the ticks and pills of `plan` where the context is clipped to.
    func show(
        _ plan: ChartOverlayPlan, layout: ChartResolvedLayout, theme: KeelTheme, in canvas: NSView, isChartNew: Bool,
        showsAxes: Bool = true,
        drawAxis: @escaping (CGContext, ChartOverlayPlan) -> Void
    ) {
        guard case .full(let x, let y, let topY, let bottomY, let minX, let maxX)? = plan.crosshairGeometry?.kind else {
            hide()
            return
        }
        // The labels at the price lines and their × buttons lie over the crosshair.
        let beside = plan.priceAxisPills.map(\.rect).first { $0.midX < layout.priceAxisRect.minX }
        let covered = plan.plotLineEntries.compactMap(\.pillRect)
            + plan.plotLineEntries.compactMap(\.dropButtonRect)
            + (beside.map { [$0] } ?? [])
        vertical.show(at: x, from: topY, to: bottomY, except: covered, theme: theme, in: canvas)
        if let y {
            horizontal.show(at: y, from: minX, to: maxX, except: covered, theme: theme, in: canvas)
        } else {
            horizontal.hide()
        }

        // The large chart of the preview has no labels for the pointer.
        guard showsAxes else { return }
        let prices = Labels(pills: plan.priceAxisPills, ticks: plan.priceAxisTicks)
        if isChartNew || prices != shownPrices {
            shownPrices = prices
            let onAxis = prices.pills.filter { $0.rect != beside }
            priceAxis.show(onAxis.reduce(layout.priceAxisRect) { $0.union($1.rect) }, in: canvas) { drawAxis($0, plan) }
            if let beside {
                priceBeside.show(beside, in: canvas) { drawAxis($0, plan) }
            } else if !priceBeside.isHidden {
                priceBeside.isHidden = true
            }
        }
        let times = Labels(pills: plan.timeAxisPills, ticks: plan.timeAxisTicks)
        if isChartNew || times != shownTimes {
            shownTimes = times
            timeAxis.show(times.pills.reduce(layout.timeAxisRect) { $0.union($1.rect) }, in: canvas) { drawAxis($0, plan) }
        }
    }

    func hide() {
        vertical.hide()
        horizontal.hide()
        for axis in [priceAxis, priceBeside, timeAxis] where !axis.isHidden { axis.isHidden = true }
        (shownPrices, shownTimes) = (nil, nil)
    }
}

/// One of the two lines. Its dashes are drawn once; after that only its place changes.
@MainActor
private final class ChartPointerLine {
    private struct Look: Equatable {
        var length: CGFloat
        var color: CGColor
        var scale: CGFloat
    }

    private let isVertical: Bool
    private var parts: [ChartPointerPiece] = []
    private var look: Look?
    private var dashes: CGImage?

    init(isVertical: Bool) { self.isVertical = isVertical }

    func hide() {
        for part in parts where !part.isHidden { part.isHidden = true }
    }

    func show(at place: CGFloat, from start: CGFloat, to end: CGFloat, except covered: [CGRect], theme: KeelTheme, in canvas: NSView) {
        guard end > start else { return hide() }
        prepare(length: end - start, theme: theme, canvas: canvas)
        // A line of one point around its middle.
        let edge = ChartMath.pixelAligned(Double(place)) - 0.5
        let over = covered.map { isVertical ? ($0.minX, $0.maxX, $0.minY, $0.maxY) : ($0.minY, $0.maxY, $0.minX, $0.maxX) }
            .filter { edge + 1 > $0.0 && edge < $0.1 }.sorted { $0.2 < $1.2 }
        var free: [ClosedRange<CGFloat>] = []
        var from = start
        for item in over {
            if item.2 > from { free.append(from...min(item.2, end)) }
            from = max(from, item.3)
        }
        if from < end { free.append(from...end) }

        while parts.count < free.count { parts.append(ChartPointerPiece()) }
        for (index, part) in parts.enumerated() {
            guard free.indices.contains(index) else {
                if !part.isHidden { part.isHidden = true }
                continue
            }
            if part.superview == nil { canvas.addSubview(part) }
            let range = free[index]
            let length = range.upperBound - range.lowerBound
            let offset = (range.lowerBound - start) / (end - start)
            let share = length / (end - start)
            part.show(
                dashes,
                part: isVertical ? CGRect(x: 0, y: offset, width: 1, height: share) : CGRect(x: offset, y: 0, width: share, height: 1),
                at: isVertical
                    ? CGRect(x: edge, y: range.lowerBound, width: 1, height: length)
                    : CGRect(x: range.lowerBound, y: edge, width: length, height: 1)
            )
        }
    }

    private func prepare(length: CGFloat, theme: KeelTheme, canvas: NSView) {
        var color = theme.muted.cgColor
        canvas.effectiveAppearance.performAsCurrentDrawingAppearance { color = theme.muted.cgColor }
        let next = Look(length: length, color: color, scale: canvas.window?.backingScaleFactor ?? 2)
        guard next != look else { return }
        look = next
        let pixels = max(1, Int((length * next.scale).rounded()))
        let thick = max(1, Int(next.scale.rounded()))
        guard let space = canvas.window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB), let ctx = CGContext(
            data: nil, width: isVertical ? thick : pixels, height: isVertical ? pixels : thick, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        ) else { return }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(CGFloat(thick))
        ctx.setLineDash(phase: 0, lengths: [3 * next.scale, 3 * next.scale])
        let middle = CGFloat(thick) / 2
        // From the top on, as the chart draws it.
        ctx.move(to: isVertical ? CGPoint(x: middle, y: CGFloat(pixels)) : CGPoint(x: 0, y: middle))
        ctx.addLine(to: isVertical ? CGPoint(x: middle, y: 0) : CGPoint(x: CGFloat(pixels), y: middle))
        ctx.strokePath()
        dashes = ctx.makeImage()
    }
}

/// A view over the chart that takes no part in anything but the picture.
private class ChartPointerPiece: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Programmatic AppKit only (Rule 14)") }

    private var picture: CGImage?

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateLayer() { layer?.contents = picture }

    /// `part` is the share of the picture that is shown, measured from its top left.
    func show(_ picture: CGImage?, part: CGRect, at rect: CGRect) {
        if self.picture !== picture {
            self.picture = picture
            needsDisplay = true
        }
        if frame != rect { frame = rect }
        if let layer, layer.contentsRect != part { layer.contentsRect = part }
        if isHidden { isHidden = false }
    }
}

/// An axis with the label of the pointer: a rectangle of the chart, drawn in the chart's own coordinates.
private final class ChartPointerAxis: ChartPointerPiece {
    private var paint: ((CGContext) -> Void)?

    override var wantsUpdateLayer: Bool { false }

    func show(_ rect: CGRect, in canvas: NSView, paint: @escaping (CGContext) -> Void) {
        if superview == nil { canvas.addSubview(self) }
        self.paint = paint
        let place = rect.integral.intersection(canvas.bounds)
        if frame != place { frame = place }
        if isHidden { isHidden = false }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, let paint else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        paint(ctx)
        ctx.restoreGState()
    }
}
