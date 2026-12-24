import AppKit
import KeelDomain
import Testing
@testable import KeelUI

/// `PLAN.md` A102, points 2, 3 and 12: what stands on the chart does not lie on something else, and the averages begin where they should.
@Suite("A102: the words and the lines of the chart")
@MainActor
struct ChartWordsTests {
    private static let day = TradeDate(year: 2026, month: 12, day: 22)

    @Test("REH-T4: a tag that had to move aside has a line to its price, one beside its line has none")
    func leader() throws {
        let pill = CGRect(x: 4, y: 100, width: 90, height: 18)
        #expect(ChartOverlays.leader(of: pill, to: 109, isAtLeft: true) == nil)
        let left = try #require(ChartOverlays.leader(of: pill, to: 140, isAtLeft: true))
        #expect(left.from.x > pill.maxX && left.to.x > left.from.x && left.to.y == 140)
        let right = try #require(ChartOverlays.leader(of: pill, to: 60, isAtLeft: false))
        #expect(right.from.x < pill.minX && right.to.x < right.from.x && right.to.y == 60)
    }

    private static func bars(_ count: Int, step: Double, from start: Date = day.easternDate(hour: 10, minute: 0)) -> [Bar] {
        (0..<count).map { n in
            let close = 180 + Double(n % 7) + Double(n) * 0.05
            return Bar(timestamp: start.addingTimeInterval(Double(n) * step), open: close - 0.2, high: close + 0.5, low: close - 0.5, close: close, volume: 100)
        }
    }

    private static func canvas(_ model: ChartCanvasModel, width: Double = 700) -> ChartCanvasView {
        let view = ChartCanvasView(model: model, style: .full, theme: .default)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 340)
        view.layoutSubtreeIfNeeded()
        return view
    }

    @Test("REH-T3: an average is reckoned over the candles before the shown ones too, and is there from the first one on")
    func averages() throws {
        let all = Self.bars(90, step: 300)
        var model = ChartCanvasModel(bars: Array(all.suffix(40)), averages: [.ma(20), .ma(50)])
        let size = CGSize(width: 700, height: 340)
        let short = ChartResolvedLayout.build(model: model, style: .full, size: size)
        #expect(short.averages[0].values[18] == nil && short.averages[1].values.allSatisfy { $0 == nil })
        model.barsBefore = Array(all.prefix(50))
        let whole = ChartResolvedLayout.build(model: model, style: .full, size: size)
        for (curve, period) in zip(whole.averages, [20, 50]) {
            #expect(curve.values.count == 40)
            for index in [0, 17, 39] {
                let window = all[(50 + index - period + 1)...(50 + index)]
                #expect(abs(try #require(curve.values[index]) - window.map(\.close).reduce(0, +) / Double(period)) < 1e-6, "MA \(period) at \(index)")
            }
        }
    }

    @Test("REH-T4: the tags of a daily chart leave its newest candles free, those of a chart of minutes stand at the right", arguments: [BarInterval.day1, .minute5])
    func placeOfTags(interval: BarInterval) {
        let line = ChartTaggedLine(id: "avg", price: 183, label: "Avg 183.00 \u{00B7} 600", tone: .averageCost)
        let view = Self.canvas(ChartCanvasModel(bars: Self.bars(60, step: interval == .day1 ? 86_400 : 300), interval: interval, lines: [line]))
        let tags = view.placedTags.filter { $0.category == .plotLineTag }
        #expect(!tags.isEmpty)
        for tag in tags { #expect(interval == .day1 ? tag.frame.minX < 20 : tag.frame.maxX > 500, "\(tag.frame)") }
    }

    @Test("REH-T17: the words of the volume by price, the days, the hours, the extremes and the tags do not lie on each other", arguments: [420.0, 560, 700, 1100])
    func wordsApart(width: Double) throws {
        var model = ChartCanvasModel(
            bars: Self.bars(200, step: 900, from: Self.day.addingCalendarDays(-1).easternDate(hour: 4, minute: 0)), interval: .minute15,
            sessionLabels: [.preMarket: "Pre-market", .afterHours: "After-hours", .overnight: "Overnight", .regular: "Regular"],
            volumeProfile: ChartVolumeProfileSpec(
                bins: (0..<12).map { VolumeProfileBin(price: 180 + Double($0), size: 100 + Double($0)) }, caption: "Volume profile: last 5 days (IB)"
            ),
            // Far above: its tag wants the upper right corner.
            lines: [ChartTaggedLine(id: "alert", price: 260, label: "Alert 260.00", tone: .alert)]
        )
        model.showsSessionBands = true
        let layout = ChartResolvedLayout.build(model: model, style: .full, size: CGSize(width: width, height: 340))
        let caption = try #require(ChartOverlays.profileWord(model: model, layout: layout))
        let words = [caption] + ChartOverlays.dayWords(model: model, layout: layout) + ChartOverlays.hourWords(model: model, layout: layout).map(\.word)
        #expect(words.count > 2)
        for (index, word) in words.enumerated() {
            for other in words.dropFirst(index + 1) { #expect(!word.rect.intersects(other.rect), "\(word.text) over \(other.text) at \(width)") }
        }
        for tag in Self.canvas(model, width: width).placedTags where [.plotLineTag, .extremeCallout].contains(tag.category) {
            #expect(!tag.frame.intersects(caption.rect), "\(tag.text) over the caption at \(width)")
        }
    }

    @Test("A116-10: on a one-hour chart the price of the highest and of the lowest candle, and the line to it, never lie over a date", arguments: [ChartStyle.full, .tile, .order], [CGFloat(0), 3])
    func extremesBesideDates(style: ChartStyle, textStep: CGFloat) {
        /// The room that the letters take: larger ones are higher than their place.
        func letters(_ place: CGRect, _ text: String, _ weight: NSFont.Weight) -> CGRect {
            let height = KeelTypography.measureSingleLine(text, font: KeelTypography.systemFont(ofSize: 11, weight: weight)).height
            return height > place.height ? place.insetBy(dx: 0, dy: (place.height - height) / 2) : place
        }
        func crosses(_ callout: ResolvedExtremeCallout, _ place: CGRect) -> Bool {
            // Without a line the price stands beside its candle.
            callout.leaderEndX != callout.anchorX && (0...22).contains { step in
                let part = CGFloat(step) / 22
                return place.contains(CGPoint(
                    x: callout.anchorX + (callout.leaderEndX - callout.anchorX) * part, y: callout.anchorY + (callout.leaderEndY - callout.anchorY) * part
                ))
            }
        }
        KeelTypography.$textSizeScope.withValue(KeelTextSizeScope(step: textStep)) {
            var seen = 0
            for (count, width) in [(30, 360.0), (80, 520), (80, 1_000), (200, 1_000)] {
                for peak in stride(from: 0, to: count, by: 1) {
                    var bars = Self.bars(count, step: 3_600, from: Self.day.addingCalendarDays(-9).easternDate(hour: 4, minute: 0))
                    let old = bars[peak]
                    bars[peak] = Bar(timestamp: old.timestamp, open: old.open, high: 200, low: old.low, close: old.close, volume: 100)
                    let model = ChartCanvasModel(bars: bars, interval: .hour1)
                    let layout = ChartResolvedLayout.build(model: model, style: style, size: CGSize(width: width, height: 340))
                    let words = ChartOverlays.dayWords(model: model, layout: layout)
                    let plan = ChartOverlays.plan(model: model, layout: layout)
                    for callout in plan.extremeCallouts where !callout.text.isEmpty {
                        seen += 1
                        for word in words {
                            let date = letters(word.rect, word.text, .semibold)
                            #expect(!letters(callout.textRect, callout.text, .regular).intersects(date), "\(callout.text) over \(word.text), peak \(peak), width \(width)")
                            #expect(!crosses(callout, date), "the line of \(callout.text) through \(word.text), peak \(peak), width \(width)")
                        }
                    }
                }
            }
            #expect(seen > 300, "\(seen)")
        }
    }

    @Test("REH-C23: VoiceOver hears why a chart is empty, and of a full one only its name")
    func emptyChart() {
        var model = ChartCanvasModel(emptyState: ChartEmptyStateSpec(message: "Waiting for IB history\u{2026}"), accessibilitySummary: "INTC 5m")
        #expect(Self.canvas(model).accessibilityLabel() == "INTC 5m, Waiting for IB history\u{2026}")
        model.bars = Self.bars(20, step: 300)
        #expect(Self.canvas(model).accessibilityLabel() == "INTC 5m")
    }
}
