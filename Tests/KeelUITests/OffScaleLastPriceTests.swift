import AppKit
import KeelDomain
import Testing
@testable import KeelUI

/// `A128` (`PRF-candles-4`): a last price outside the visible Y scale keeps its tag at the upper or lower edge with an arrow.
@Suite("A128: off-scale last price tag")
@MainActor
struct OffScaleLastPriceTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 22)

    private static func bars(_ count: Int = 60, base: Double = 180.0) -> [Bar] {
        let start = day.easternDate(hour: 9, minute: 30)
        return (0..<count).map { index in
            let close = base + Double(index % 5) * 0.5
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 300),
                open: close - 0.3,
                high: close + 0.6,
                low: close - 0.6,
                close: close,
                volume: 1_000,
                interval: .minute5
            )
        }
    }

    /// Forty candles around the first price and forty around the second: paged back, the last price lies above what is shown.
    private static func jumping(from: Double, to: Double) -> [Bar] {
        let start = day.easternDate(hour: 12, minute: 50)
        return bars(40, base: from) + (0..<40).map { index in
            let close = to + Double(index % 4) * 0.25
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 300),
                open: close - 0.2, high: close + 0.4, low: close - 0.4, close: close, volume: 1_000, interval: .minute5
            )
        }
    }

    private static func makeCanvas(
        bars: [Bar],
        lastPrice: Double,
        style: ChartStyle = .full,
        size: CGSize = CGSize(width: 720, height: 340),
        countdown: String? = "02:15",
        part: ChartPart? = nil
    ) -> ChartCanvasView {
        var model = ChartCanvasModel(
            bars: bars,
            interval: .minute5,
            lastPrice: lastPrice,
            countdownText: countdown
        )
        model.part = part
        let view = ChartCanvasView(frame: CGRect(origin: .zero, size: size), model: model, style: style, theme: .default)
        view.layoutSubtreeIfNeeded()
        return view
    }

    @Test("PRF-candles-4: last price above the visible candles shows an upward-arrow tag at the top edge and no horizontal line", arguments: [ChartStyle.full, .tile, .order])
    func lastPriceAboveScale(style: ChartStyle) throws {
        let canvas = Self.makeCanvas(bars: Self.bars(60, base: 180), lastPrice: 192.50, style: style)
        let plan = canvas.currentOverlayPlan
        let plotTop = CGFloat(canvas.currentLayout.frame.plot.minY)

        #expect(plan.lastPriceLineY == nil, "Off-scale last price must not draw a horizontal line at the wrong level")
        let tagRect = try #require(plan.lastPriceTagRect, "Expected off-scale last price tag in \(style)")
        let pill = try #require(plan.priceAxisPills.first { $0.id == "axis-last-price" })
        #expect(pill.primaryText == "\u{2191} 192.50", "Expected upward arrow prefix, got \(pill.primaryText)")
        #expect(tagRect.minY <= plotTop + 2.0, "Expected tag at top edge \(plotTop), got \(tagRect.minY)")
        let textWidth = KeelTypography.measureSingleLine(pill.primaryText, font: KeelTypography.systemFont(ofSize: 11)).width
        #expect(pill.rect.width >= textWidth + 6.0, "Tag width \(pill.rect.width) too narrow for '\(pill.primaryText)' (\(textWidth))")
    }

    @Test("PRF-candles-4: last price below the visible candles shows a downward-arrow tag at the bottom edge and no horizontal line", arguments: [ChartStyle.full, .tile, .order])
    func lastPriceBelowScale(style: ChartStyle) throws {
        let canvas = Self.makeCanvas(bars: Self.bars(60, base: 180), lastPrice: 170.25, style: style)
        let plan = canvas.currentOverlayPlan
        let plotBottom = CGFloat(canvas.currentLayout.frame.plot.maxY)

        #expect(plan.lastPriceLineY == nil, "Off-scale last price must not draw a horizontal line at the wrong level")
        let tagRect = try #require(plan.lastPriceTagRect, "Expected off-scale last price tag in \(style)")
        let pill = try #require(plan.priceAxisPills.first { $0.id == "axis-last-price" })
        #expect(pill.primaryText == "\u{2193} 170.25", "Expected downward arrow prefix, got \(pill.primaryText)")
        #expect(tagRect.maxY >= plotBottom - 2.0, "Expected tag at bottom edge \(plotBottom), got \(tagRect.maxY)")
        let textWidth = KeelTypography.measureSingleLine(pill.primaryText, font: KeelTypography.systemFont(ofSize: 11)).width
        #expect(pill.rect.width >= textWidth + 6.0, "Tag width \(pill.rect.width) too narrow for '\(pill.primaryText)' (\(textWidth))")
    }

    @Test("PRF-candles-4: swiping back on a 5m chart keeps the off-scale last price tag visible without overlapping Y ticks")
    func swipedBackKeepsOffScaleTag() throws {
        let canvas = Self.makeCanvas(bars: Self.jumping(from: 180, to: 195), lastPrice: 195.50, part: ChartPart(left: 0, count: 30))
        let plan = canvas.currentOverlayPlan
        let tagRect = try #require(plan.lastPriceTagRect)
        let pill = try #require(plan.priceAxisPills.first { $0.id == "axis-last-price" })
        #expect(pill.primaryText == "\u{2191} 195.50")
        for tick in plan.priceAxisTicks {
            #expect(!tick.rect.intersects(tagRect), "Y tick \(tick.text) overlaps off-scale last price tag")
        }
        // Renders cleanly in light and dark without NaN.
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let png = try OffscreenRenderer.renderPNGData(view: canvas, size: canvas.bounds.size, appearance: appearance)
            #expect(png.count > 500)
        }
    }

    @Test("A price of four digits keeps its arrow inside its tag, and the axis is no wider than with the price in sight", arguments: [ChartStyle.full, .tile, .order])
    func fourDigitsWithArrow(style: ChartStyle) throws {
        let bars = Self.jumping(from: 1_180, to: 1_240)
        let pagedBack = Self.makeCanvas(bars: bars, lastPrice: 1_240.50, style: style, part: ChartPart(left: 0, count: 30))
        let whole = Self.makeCanvas(bars: bars, lastPrice: 1_240.50, style: style)
        let pill = try #require(pagedBack.currentOverlayPlan.priceAxisPills.first { $0.id == "axis-last-price" })
        #expect(pill.primaryText == "\u{2191} 1,240.50")
        let textWidth = KeelTypography.measureSingleLine(pill.primaryText, font: KeelTypography.systemFont(ofSize: 11)).width
        #expect(pill.rect.width >= textWidth + 6, "\(pill.rect.width) for \(textWidth)")
        #expect(pagedBack.currentLayout.priceAxisRect.width == whole.currentLayout.priceAxisRect.width)
    }

    @Test("A128 (9:05 PM): paged back, the lowest price label keeps clear of average and order tags at the left edge across all places", arguments: [CGFloat(0), 3])
    func pagedBackLowestLabelClearsLeftEdgeTags(textStep: CGFloat) throws {
        KeelTypography.$textSizeScope.withValue(KeelTextSizeScope(step: textStep)) {
            let start = Self.day.easternDate(hour: 9, minute: 30)
            let stackedLines = [
                ChartTaggedLine(id: "avg", price: 170.0, label: "Avg 170.00 \u{00B7} 300", tone: .averageCost),
                ChartTaggedLine(id: "buy", price: 171.0, label: "Buy 100 LMT 171.00", tone: .buyOrder),
                ChartTaggedLine(id: "sell", price: 172.0, label: "Sell 100 STP 172.00", tone: .sellOrder),
                ChartTaggedLine(id: "alert", price: 173.0, label: "Alert 173.00", tone: .alert)
            ]
            var movedAboveTag = false
            // Sweep every visible candle index in a 40-bar paged-back window (total 120 bars, viewing 20..<60).
            for lowOffset in 0..<40 {
                let lowIdx = 20 + lowOffset
                let bars = (0..<120).map { index in
                    let base = 180.0 + Double(index % 4) * 0.4
                    let low = index == lowIdx ? 176.25 : base - 0.5
                    return Bar(
                        timestamp: start.addingTimeInterval(Double(index) * 300),
                        open: base, high: base + 0.6, low: low, close: base + 0.1, volume: 1_000, interval: .minute5
                    )
                }
                for lines in [[stackedLines[0]], Array(stackedLines.prefix(2)), stackedLines] {
                    var model = ChartCanvasModel(
                        bars: bars,
                        interval: .minute5,
                        lastPrice: 181.20,
                        lines: lines
                    )
                    model.part = ChartPart(left: 20.0, count: 40.0)
                    let canvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 520, height: 340), model: model, style: .full, theme: .default)
                    canvas.layoutSubtreeIfNeeded()
                    let plan = canvas.currentOverlayPlan
                    let plotTags = plan.placedTags.filter { $0.category == .plotLineTag }
                    #expect(plotTags.count == lines.count)
                    // Confirm tags are indeed at the left edge because the chart is paged back.
                    #expect(plotTags.allSatisfy { $0.frame.minX < 20.0 })

                    guard let lowCallout = plan.extremeCallouts.first(where: { $0.id == "extreme-low" }) else {
                        Issue.record("Missing extreme-low at lowOffset \(lowOffset) with \(lines.count) lines")
                        continue
                    }
                    #expect(lowCallout.text == "176.25", "Lowest price label vanished at candle \(lowOffset) with \(lines.count) left tags")
                    for tag in plotTags {
                        // Include the 1 pt outer ring drawn around each tag.
                        #expect(!lowCallout.textRect.intersects(tag.frame.insetBy(dx: -1, dy: -1)),
                                "extreme-low \(lowCallout.textRect) overlaps left tag '\(tag.text)' \(tag.frame) at candle \(lowOffset)")
                    }
                    let topTagMinY = plotTags.map(\.frame.minY).min() ?? 0
                    if lowCallout.textRect.maxY <= topTagMinY {
                        movedAboveTag = true
                    }
                }
            }
            // A moving average on the right side must not push extreme-low onto a left-edge tag on the other side.
            let maBars = (0..<120).map { index in
                let base = 180.0 + Double(index % 4) * 0.4
                let low = index == 32 ? 176.25 : base - 0.5
                return Bar(
                    timestamp: start.addingTimeInterval(Double(index) * 300),
                    open: base, high: base + 0.6, low: low, close: base + 0.1, volume: 1_000, interval: .minute5
                )
            }
            let rightMA = (0..<120).map { $0 > 32 ? 176.10 : nil as Double? }
            var maModel = ChartCanvasModel(
                bars: maBars,
                interval: .minute5,
                lastPrice: 181.20,
                averages: [.custom(id: "ma", values: rightMA)],
                lines: [stackedLines[0], stackedLines[1]]
            )
            maModel.part = ChartPart(left: 20.0, count: 40.0)
            let maCanvas = ChartCanvasView(frame: CGRect(x: 0, y: 0, width: 520, height: 340), model: maModel, style: .full, theme: .default)
            maCanvas.layoutSubtreeIfNeeded()
            if let callout = maCanvas.currentOverlayPlan.extremeCallouts.first(where: { $0.id == "extreme-low" }) {
                #expect(callout.text == "176.25")
                for tag in maCanvas.currentOverlayPlan.placedTags where tag.category == .plotLineTag {
                    #expect(!callout.textRect.intersects(tag.frame.insetBy(dx: -1, dy: -1)))
                }
            } else {
                Issue.record("Missing extreme-low with left tags and right MA")
            }
            #expect(movedAboveTag, "Expected lowest label to climb above stacked left-edge tags at least once")
        }
    }
}
