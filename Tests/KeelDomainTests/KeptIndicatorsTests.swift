import Foundation
import Testing
@testable import KeelDomain

@Suite("Averages are continued, not worked out anew")
struct KeptIndicatorsTests {
    private func bars(_ count: Int, seed: Double) -> [Bar] {
        var price = seed
        return (0..<count).map { i in
            let open = price
            let phase = Double(i)
            price += sin(phase * 0.7 + seed) * 1.3
            price += cos(phase * 0.13)
            let high: Double = max(open, price) + 0.4
            let low: Double = min(open, price) - 0.3
            let time = Date(timeIntervalSince1970: 1_790_000_000 + phase * 300)
            return Bar(timestamp: time, open: open, high: high, low: low, close: price, volume: 100 + i, interval: .minute5)
        }
    }

    private func same(_ a: [Bar], _ note: Comment) {
        #expect(KeptIndicators.ma(a, period: 20) == Indicators.ma(a, period: 20), note)
        #expect(KeptIndicators.ma(a, period: 5) == Indicators.ma(a, period: 5), note)
        #expect(KeptIndicators.ema(a, period: 12) == Indicators.ema(a, period: 12).map(Optional.some), note)
        #expect(KeptIndicators.rsi(a, period: 6) == Indicators.rsi(a, period: 6), note)
        #expect(KeptIndicators.macd(a, fast: 12, slow: 26, signal: 9) == Indicators.macd(a), note)
        #expect(KeptIndicators.kdj(a, period: 9, kSmooth: 3, dSmooth: 3) == Indicators.kdj(a), note)
        #expect(KeptIndicators.bollinger(a, period: 20, width: 2) == Indicators.bollinger(a), note)
    }

    @Test("Every number is the one of the whole calculation, with a running, a new, an older and a corrected candle")
    func sameNumbers() {
        var all = bars(700, seed: 180)
        same(Array(all.prefix(1)), "one candle")
        same(Array(all.prefix(12)), "fewer candles than the average needs")
        same(Array(all.prefix(600)), "the first time")
        for change in [0.5, -2.0, 3.25] {
            let last = all[599]
            all[599] = Bar(
                timestamp: last.timestamp, open: last.open,
                high: last.high + 4, low: last.low - 4, close: last.close + change, volume: last.volume + 10, interval: last.interval
            )
            same(Array(all.prefix(600)), "a price moves the running candle")
        }
        same(Array(all.prefix(601)), "a new candle")
        same(Array(all.prefix(640)), "forty new candles")
        same(Array(all.suffix(500)), "other candles")
        same(Array(all.prefix(300)), "fewer candles")
        let old = all[100]
        all[100] = Bar(
            timestamp: old.timestamp, open: old.open,
            high: old.high, low: old.low, close: old.close + 0.01, volume: old.volume, interval: old.interval
        )
        same(all, "a correction far back")
        #expect(KeptIndicators.ma([], period: 20).isEmpty)
        #expect(KeptIndicators.ma(all, period: 0) == Indicators.ma(all, period: 0))
    }

    @Test("A frame without path texts is the same frame, and prices do not change its time axis")
    func framesWithoutPaths() {
        let all = bars(400, seed: 90)
        // Wide enough for candles with a body: narrower ones are lines (A119).
        let box = ChartBox(x: 0, y: 0, width: 2_000, height: 420)
        var options = ChartFrameOptions(interval: .minute5)
        let whole = ChartGeometry.frame(bars: all, box: box, options: options)
        options.writesPaths = false
        let plain = ChartGeometry.frame(bars: all, box: box, options: options)
        #expect(!whole.paths.upBody.isEmpty && plain.paths.upBody.isEmpty && plain.paths.line.isEmpty)
        #expect(plain.paths.upBodies == whole.paths.upBodies && plain.paths.downWicks == whole.paths.downWicks)
        #expect(plain.xTicks == whole.xTicks && plain.yTicks == whole.yTicks)
        #expect(!plain.xTicks.isEmpty)

        var moved = all
        let last = all[399]
        moved[399] = Bar(
            timestamp: last.timestamp, open: last.open,
            high: last.high + 50, low: last.low, close: last.close + 50, volume: last.volume, interval: last.interval
        )
        let after = ChartGeometry.frame(bars: moved, box: box, options: options)
        #expect(after.xTicks == whole.xTicks && after.yTicks != whole.yTicks)

        options.fromIndex = 200
        let zoomed = ChartGeometry.frame(bars: all, box: box, options: options)
        #expect(zoomed.xTicks != whole.xTicks && zoomed.xTicks.allSatisfy { $0.barIndex >= 200 })
    }
}
