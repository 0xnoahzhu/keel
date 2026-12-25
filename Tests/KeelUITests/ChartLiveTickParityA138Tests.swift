import AppKit
import CoreGraphics
import Foundation
import KeelDomain
import Testing
@testable import KeelUI

/// Point 7 & Point 15 pixel-parity test: compares `ChartCanvasView` rendered with live-tick strips
/// against the single-pass full chart render across Dark/Light, 1x/2x, right edge & middle,
/// after 20 live ticks, and after drag, scroll wheel, and zoom come to rest.
@Suite("A138 — Chart Live-Tick Strip Pixel Parity & Gesture Teardown")
@MainActor
struct ChartLiveTickParityA138Tests {
    private static func makeSampleBars(count: Int = 90) -> [Bar] {
        let start = Date(timeIntervalSince1970: 1_764_858_600) // Fri Dec 4 2026 09:30 ET
        var bars: [Bar] = []
        bars.reserveCapacity(count)
        var px = 180.0
        for i in 0..<count {
            let delta = sin(Double(i) * 0.25) * 0.9 + (i.isMultiple(of: 3) ? 0.35 : -0.22)
            let open = px
            let close = px + delta
            let high = max(open, close) + 0.55
            let low = min(open, close) - 0.45
            bars.append(Bar(
                timestamp: start.addingTimeInterval(Double(i) * 300),
                open: open,
                high: high,
                low: low,
                close: close,
                volume: i == 0 ? 150_000 : (40_000 + ((i * 7_919) % 35_000)),
                interval: .minute5
            ))
            px = close
        }
        return bars
    }

    private static func makeRichModel(bars: [Bar], gapRight: Double, hoveredIdx: Int, pinnedIdx: Int) -> ChartCanvasModel {
        let last = bars.last!.close
        let lines: [ChartTaggedLine] = [
            ChartTaggedLine(id: "pos", price: last - 1.2, label: "Avg 182.00 · 600", tone: .averageCost, tagPlacement: .plotTrailing),
            ChartTaggedLine(id: "ord", price: last - 0.3, label: "Sell stop \(KeelFormat.price(last - 0.3)) × 600", tone: .sellOrder, tagPlacement: .plotTrailing, isDraggable: true),
            ChartTaggedLine(id: "alt", price: last + 0.8, label: "Alert \(KeelFormat.price(last + 0.8))", tone: .alert, tagPlacement: .plotTrailing, isDraggable: true, showsBellIcon: true)
        ]
        var model = ChartCanvasModel(
            bars: bars,
            interval: .minute5,
            decimals: 2,
            previousClose: bars.first!.open,
            lastPrice: last,
            lastPriceIsUp: true,
            countdownText: "2:45",
            isFrozen: false,
            averages: [.ma(10), .ma(20)],
            showsVolume: true,
            lines: lines,
            pinnedBar: ChartPinnedBar(barIndex: pinnedIdx, volumeBadgeText: "Vol 52K"),
            crosshair: .barAndPrice(barIndex: hoveredIdx, price: bars[hoveredIdx].close),
            gapRightBars: gapRight
        )
        model.today = EasternWallTime(date: bars.last!.timestamp).calendarDate
        return model
    }

    private static func makeBitmapRep(size: CGSize, scale: CGFloat) -> NSBitmapImageRep {
        let pw = Int(round(size.width * scale))
        let ph = Int(round(size.height * scale))
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pw,
            pixelsHigh: ph,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 32
        )!
        let srgbRep = rep.retagging(with: .sRGB) ?? rep
        srgbRep.size = size
        return srgbRep
    }

    private static func renderSinglePass(
        model: ChartCanvasModel,
        style: ChartStyle = .full,
        theme: KeelTheme,
        size: CGSize,
        scale: CGFloat,
        appearance: NSAppearance
    ) -> NSBitmapImageRep {
        let rep = makeBitmapRep(size: size, scale: scale)
        let layout = ChartResolvedLayout.build(model: model, style: style, size: size)
        let plan = ChartOverlays.plan(model: model, layout: layout, activeDragPriceByLineId: [:], hoverCrosshairOverride: nil, hotSpot: nil)
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            ChartDrawing.drawStaticHistoricalLayer(in: cg, model: model, layout: layout, theme: theme)
            ChartDrawing.drawLiveLastBarLayer(in: cg, model: model, layout: layout, theme: theme)
            ChartOverlays.draw(in: cg, model: model, layout: layout, plan: plan, theme: theme, hotSpot: nil, pressed: nil, skipLiveTickOverlays: false)
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    private static func renderCompositeWithStrips(
        canvas: ChartCanvasView,
        scale: CGFloat,
        appearance: NSAppearance
    ) -> NSBitmapImageRep {
        let size = canvas.bounds.size
        let rep = makeBitmapRep(size: size, scale: scale)
        canvas.backingScaleOverrideForTests = scale
        canvas.appearance = appearance
        canvas.layoutSubtreeIfNeeded()
        canvas.viewWillDraw()
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!
        appearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            canvas.draw(canvas.bounds)
            @MainActor func drawTree(_ view: NSView) {
                for sub in view.subviews where !sub.isHidden && sub.frame.width > 0 && sub.frame.height > 0 {
                    cg.saveGState()
                    cg.translateBy(x: sub.frame.minX, y: sub.frame.minY)
                    cg.clip(to: CGRect(origin: .zero, size: sub.frame.size))
                    if !sub.wantsUpdateLayer {
                        sub.draw(sub.bounds)
                    }
                    drawTree(sub)
                    cg.restoreGState()
                }
            }
            drawTree(canvas)
            NSGraphicsContext.restoreGraphicsState()
        }
        return rep
    }

    private static func maxChannelDiff(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> (maxDiff: Int, diffPixels: Int, firstSpot: String) {
        let w = min(a.pixelsWide, b.pixelsWide)
        let h = min(a.pixelsHigh, b.pixelsHigh)
        guard let da = a.bitmapData, let db = b.bitmapData else { return (255, w * h, "nil") }
        let bprA = a.bytesPerRow
        let bprB = b.bytesPerRow
        var maxD = 0
        var count = 0
        var first = ""
        for y in 0..<h {
            let rowA = da.advanced(by: y * bprA)
            let rowB = db.advanced(by: y * bprB)
            for x in 0..<w {
                let off = x * 4
                let dr = abs(Int(rowA[off]) - Int(rowB[off]))
                let dg = abs(Int(rowA[off + 1]) - Int(rowB[off + 1]))
                let dbv = abs(Int(rowA[off + 2]) - Int(rowB[off + 2]))
                let d = max(dr, max(dg, dbv))
                if d > maxD { maxD = d }
                if d > 2 {
                    count += 1
                    if first.isEmpty {
                        first = "(\(x),\(y)) A=(\(rowA[off]),\(rowA[off + 1]),\(rowA[off + 2])) B=(\(rowB[off]),\(rowB[off + 1]),\(rowB[off + 2]))"
                    }
                }
            }
        }
        return (maxD, count, first)
    }

    @Test("Point 7: strips match single-pass within <= 2/255 across dark/light, 1x/2x, right edge & middle, and after 20 ticks")
    func stripsMatchSinglePassPixelParity() {
        let size = CGSize(width: 720, height: 340)
        let baseBars = Self.makeSampleBars(count: 85)

        for isDark in [true, false] {
            let theme = KeelTheme.default
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
            for scale in [CGFloat(1.0), CGFloat(2.0)] {
                for (placeLabel, gapRight) in [("rightEdge", 2.0), ("middle", 40.0)] {
                    var bars = baseBars
                    let model = Self.makeRichModel(bars: bars, gapRight: gapRight, hoveredIdx: bars.count - 1, pinnedIdx: bars.count - 5)
                    let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: .full, theme: theme)
                    canvas.appearance = appearance
                    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
                    window.colorSpace = .sRGB
                    window.appearance = appearance
                    window.contentView?.addSubview(canvas)

                    let composite0 = Self.renderCompositeWithStrips(canvas: canvas, scale: scale, appearance: appearance)
                    let single0 = Self.renderSinglePass(model: canvas.currentLayout.frame.visibleCount > 0 ? canvas.model : model, theme: theme, size: size, scale: scale, appearance: appearance)
                    let diff0 = Self.maxChannelDiff(composite0, single0)
                    #expect(diff0.maxDiff <= 2, "Initial parity failed (\(isDark ? "dark" : "light") \(Int(scale))x \(placeLabel)): maxDiff=\(diff0.maxDiff) pixels=\(diff0.diffPixels) first=\(diff0.firstSpot)")

                    // Now drive 20 live ticks on the forming candle (canvas itself must stay clean!).
                    window.contentView?.displayIfNeeded()
                    canvas.needsDisplay = false
                    for tick in 1...20 {
                        var last = bars[bars.count - 1]
                        let nextClose = last.open + sin(Double(tick) * 0.4) * 0.4
                        last = Bar(
                            timestamp: last.timestamp,
                            open: last.open, high: max(last.high, nextClose), low: min(last.low, nextClose),
                            close: nextClose, volume: last.volume + 500,
                            interval: last.interval
                        )
                        bars[bars.count - 1] = last
                        var updated = canvas.model
                        updated.bars = bars
                        updated.lastPrice = nextClose
                        updated.countdownText = String(format: "2:%02d", 45 - tick)
                        canvas.model = updated
                    }
                    #expect(!canvas.needsDisplay, "Full ChartCanvasView must stay clean across 20 live ticks (mode=\(canvas.lastUpdateMode))")

                    let composite20 = Self.renderCompositeWithStrips(canvas: canvas, scale: scale, appearance: appearance)
                    let single20 = Self.renderSinglePass(model: canvas.model, theme: theme, size: size, scale: scale, appearance: appearance)
                    let diff20 = Self.maxChannelDiff(composite20, single20)
                    #expect(diff20.maxDiff <= 2, "Post-20-ticks parity failed (\(isDark ? "dark" : "light") \(Int(scale))x \(placeLabel)): maxDiff=\(diff20.maxDiff) pixels=\(diff20.diffPixels) first=\(diff20.firstSpot)")
                }
            }
        }
    }

    @Test("Point 15: after drag, scroll wheel, and zoom come to rest, strips return and canvas redraws cleanly without double paint")
    func stripsMatchSinglePassAfterGesturesRest() {
        let size = CGSize(width: 720, height: 340)
        let bars = Self.makeSampleBars(count: 100)
        let appearance = NSAppearance(named: .darkAqua)!
        let theme = KeelTheme.default

        for gesture in ["drag", "scroll", "zoom"] {
            let model = Self.makeRichModel(bars: bars, gapRight: 4.0, hoveredIdx: bars.count - 1, pinnedIdx: bars.count - 6)
            let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: .full, theme: theme)
            canvas.appearance = appearance
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.colorSpace = .sRGB
            window.appearance = appearance
            window.contentView?.addSubview(canvas)

            // Initial draw with strips active.
            _ = Self.renderCompositeWithStrips(canvas: canvas, scale: 2.0, appearance: appearance)

            // Perform gesture, render one moving frame (strips hidden), then settle to rest.
            switch gesture {
            case "drag":
                canvas.simulateDrag(from: CGPoint(x: 360, y: 170), to: CGPoint(x: 420, y: 170), steps: 3, releaseOnEnd: false)
                _ = Self.renderCompositeWithStrips(canvas: canvas, scale: 2.0, appearance: appearance)
                canvas.simulateDrag(from: CGPoint(x: 420, y: 170), to: CGPoint(x: 430, y: 170), steps: 1, releaseOnEnd: true)
            case "scroll":
                canvas.simulateScroll(deltaX: 24, deltaY: 0, at: CGPoint(x: 360, y: 170))
            default:
                canvas.simulateMagnify(0.25, at: CGPoint(x: 360, y: 170))
            }
            canvas.settleViewport()

            // Verify the settled view matches single-pass with the effective viewport part.
            var effectiveModel = canvas.model
            effectiveModel.part = canvas.shownPart
            let composite = Self.renderCompositeWithStrips(canvas: canvas, scale: 2.0, appearance: appearance)
            let single = Self.renderSinglePass(model: effectiveModel, theme: theme, size: size, scale: 2.0, appearance: appearance)
            let diff = Self.maxChannelDiff(composite, single)
            #expect(diff.maxDiff <= 2, "Post-\(gesture) parity failed: maxDiff=\(diff.maxDiff) pixels=\(diff.diffPixels) first=\(diff.firstSpot)")
        }
    }

    @Test("Round 3 Point 3: .order chart style uses live-tick strips with customValues averages, <= 2/255 parity, and zero full canvas redraws")
    func orderStyleStripsMatchSinglePassAndKeepCanvasClean() {
        let size = CGSize(width: 424, height: 240)
        let baseBars = Self.makeSampleBars(count: 60)

        func simpleMA(_ bars: [Bar], period: Int) -> [Double?] {
            var out: [Double?] = []
            var sum = 0.0
            for i in bars.indices {
                sum += bars[i].close
                if i >= period { sum -= bars[i - period].close }
                out.append(i + 1 >= period ? sum / Double(period) : nil)
            }
            return out
        }

        for isDark in [true, false] {
            let theme = KeelTheme.default
            let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!
            var bars = baseBars
            var model = Self.makeRichModel(bars: bars, gapRight: 2.0, hoveredIdx: bars.count - 1, pinnedIdx: bars.count - 5)
            model.crosshair = nil
            model.pinnedBar = nil
            model.cornerNote = "Order window note"
            model.averages = [20, 50].map { ChartAverageSpec(id: "ma-\($0)", period: $0, customValues: simpleMA(bars, period: $0)) }
            let canvas = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: .order, theme: theme)
            canvas.appearance = appearance
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.colorSpace = .sRGB
            window.appearance = appearance
            window.contentView?.addSubview(canvas)

            let composite0 = Self.renderCompositeWithStrips(canvas: canvas, scale: 2.0, appearance: appearance)
            #expect(canvas.subviews.contains { !$0.isHidden }, "Order ChartCanvasView should mount active live-tick strips")
            let single0 = Self.renderSinglePass(model: canvas.model, style: .order, theme: theme, size: size, scale: 2.0, appearance: appearance)
            let diff0 = Self.maxChannelDiff(composite0, single0)
            #expect(diff0.maxDiff <= 2, "Order initial parity failed (\(isDark ? "dark" : "light")): maxDiff=\(diff0.maxDiff) first=\(diff0.firstSpot)")

            window.contentView?.displayIfNeeded()
            canvas.needsDisplay = false
            for tick in 1...10 {
                var last = bars[bars.count - 1]
                let nextClose = last.open + sin(Double(tick) * 0.5) * 0.35
                last = Bar(
                    timestamp: last.timestamp,
                    open: last.open, high: max(last.high, nextClose), low: min(last.low, nextClose),
                    close: nextClose, volume: last.volume + 300,
                    interval: last.interval
                )
                bars[bars.count - 1] = last
                var updated = canvas.model
                updated.bars = bars
                updated.averages = [20, 50].map { ChartAverageSpec(id: "ma-\($0)", period: $0, customValues: simpleMA(bars, period: $0)) }
                updated.lastPrice = nextClose
                canvas.model = updated
            }
            #expect(!canvas.needsDisplay, "Order ChartCanvasView must stay clean across 10 live ticks with customValues (mode=\(canvas.lastUpdateMode))")

            let composite10 = Self.renderCompositeWithStrips(canvas: canvas, scale: 2.0, appearance: appearance)
            let single10 = Self.renderSinglePass(model: canvas.model, style: .order, theme: theme, size: size, scale: 2.0, appearance: appearance)
            let diff10 = Self.maxChannelDiff(composite10, single10)
            #expect(diff10.maxDiff <= 2, "Order post-10-ticks parity failed (\(isDark ? "dark" : "light")): maxDiff=\(diff10.maxDiff) first=\(diff10.firstSpot)")
        }
    }
}
