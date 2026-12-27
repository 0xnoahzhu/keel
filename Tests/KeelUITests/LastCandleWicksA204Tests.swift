import AppKit
import KeelDomain
import Testing
@testable import KeelUI

/// A204: the newest candle is drawn by itself, and of its two wicks only the lower one was drawn.
@Suite("A204: both wicks of the newest candle")
@MainActor
struct LastCandleWicksA204Tests {
    @Test("Above and below the body, rising and falling, hollow and solid", arguments: [true, false], [true, false])
    func bothWicks(rises: Bool, isHollow: Bool) throws {
        let start = Date(timeIntervalSince1970: 1_796_394_600)
        let bars = (0..<12).map { index -> Bar in
            let isUp = index == 11 ? rises : !rises
            return Bar(
                timestamp: start.addingTimeInterval(Double(index) * 300), open: isUp ? 100 : 104, high: 110, low: 94, close: isUp ? 104 : 100,
                volume: 1_000, interval: .minute5
            )
        }
        var model = ChartCanvasModel(bars: bars, interval: .minute5, decimals: 2)
        model.candleFillStyle = isHollow ? .hollow : .filled
        let size = CGSize(width: 480, height: 320)
        let theme = KeelTheme.default
        let layout = ChartResolvedLayout.build(model: model, style: .full, size: size)
        let paths = layout.frame.paths
        let last = layout.frame.toIndex
        let wicks = (rises ? paths.upWicks : paths.downWicks).filter { $0.index == last }
        #expect(wicks.count == 2)

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 480, pixelsHigh: 320, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
        ))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        ChartDrawing.drawLiveLastBarLayer(in: context, model: model, layout: layout, theme: theme)
        for wick in wicks {
            let row = Int((wick.y0 + wick.y1) / 2)
            let isDrawn = (Int(wick.x) - 2...Int(wick.x) + 2).contains { (rep.colorAt(x: $0, y: row)?.alphaComponent ?? 0) > 0.4 }
            #expect(isDrawn, "Nothing stands between \(wick.y0) and \(wick.y1)")
        }
    }
}
