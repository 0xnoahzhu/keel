import AppKit
import KeelDomain
import Testing
@testable import KeelUI

/// `PLAN.md` A91, points 2 and 4: the highest and the lowest price keep their marks, and small prices their decimals.
@Suite("A91: the marks of a chart")
@MainActor
struct ChartExtremesTests {
    private func canvas(
        highAt: Int, lowAt: Int, lines: [ChartTaggedLine] = [], decimals: Int = 2, base: Double = 180, size: CGSize = CGSize(width: 420, height: 260)
    ) -> ChartCanvasView {
        let start = Date(timeIntervalSince1970: 1_796_394_600)
        let unit = base / 180
        let bars = (0..<40).map { n in
            Bar(
                timestamp: start.addingTimeInterval(Double(n) * 300), open: base, high: base + (n == highAt ? 2.88 : 0.5) * unit,
                low: base - (n == lowAt ? 3.69 : 0.5) * unit, close: base + 0.2 * unit, volume: 100, session: "regular"
            )
        }
        let view = ChartCanvasView(
            model: ChartCanvasModel(bars: bars, decimals: decimals, priceStep: decimals > 2 ? 0.0001 : 0.01, lines: lines), style: .tile, theme: .default
        )
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func line(_ price: Double, _ id: String) -> ChartTaggedLine {
        ChartTaggedLine(id: id, price: price, label: "Alert \(price)", tone: .alert)
    }

    @Test("An alert pinned above the chart, or an order below it, does not take the mark of the highest or the lowest away", arguments: Array(0..<40))
    func bothMarks(candle: Int) throws {
        let view = canvas(highAt: candle, lowAt: 39 - candle, lines: [line(190, "above"), line(195, "farther"), line(170, "below")])
        let tags = view.placedTags
        let marks = tags.filter { $0.category == .extremeCallout }
        #expect(Set(marks.map(\.text)) == ["182.88", "176.31"], "at candle \(candle)")
        for mark in marks {
            for other in tags where other.id != mark.id { #expect(!mark.frame.intersects(other.frame), "\(mark.text) over \(other.text)") }
        }
    }

    @Test("The alert made in the chart has the step of the price for a share under a dollar")
    func stepOfAnAlert() throws {
        var price: Double?
        let small = canvas(highAt: 5, lowAt: 30, decimals: 4, base: 0.4567)
        small.onRightClick = { price = $0.alertSnappedPrice }
        small.simulateRightClick(at: CGPoint(x: 100, y: 90))
        let made = try #require(price)
        #expect(made > 0.4 && made < 0.5 && abs(made - 0.45) > 1e-6)
        #expect(small.placedTags.contains { $0.category == .extremeCallout && $0.text.count == 6 }, "0.4640 and not 0.46")
    }
}
