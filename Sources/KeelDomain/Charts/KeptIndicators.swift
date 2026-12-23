import Foundation
import Synchronization

/// The averages and indicators of a chart, worked out once for the finished candles and continued with the running one.
///
/// The numbers are those of `Indicators`, to the last digit. A new price costs one step instead of the whole row; a new candle
/// costs two. Candles that changed in between (older ones were read, a correction came) start the row anew.
public enum KeptIndicators {
    public static func ma(_ bars: [Bar], period: Int) -> [Double?] {
        rows(.ma(period), bars).map(\.first)
    }

    public static func ema(_ bars: [Bar], period: Int) -> [Double?] {
        rows(.ema(period), bars).map(\.first)
    }

    public static func rsi(_ bars: [Bar], period: Int) -> [Double?] {
        rows(.rsi(period), bars).map(\.first)
    }

    public static func macd(_ bars: [Bar], fast: Int, slow: Int, signal: Int) -> [MACDPoint] {
        rows(.macd(fast: fast, slow: slow, signal: signal), bars).map {
            let (dif, dea) = ($0.first ?? 0, $0.second ?? 0)
            return MACDPoint(dif: dif, dea: dea, histogram: (dif - dea) * 2.0)
        }
    }

    public static func kdj(_ bars: [Bar], period: Int, kSmooth: Int, dSmooth: Int) -> [KDJPoint] {
        rows(.kdj(period: period, k: kSmooth, d: dSmooth), bars).map {
            let (k, d) = ($0.second ?? 0, $0.third ?? 0)
            return KDJPoint(rsv: $0.first ?? 0, k: k, d: d, j: 3.0 * k - 2.0 * d)
        }
    }

    public static func bollinger(_ bars: [Bar], period: Int, width: Double) -> [BollingerPoint?] {
        let clean = width.isFinite ? max(0.0, width) : 2.0
        return rows(.bollinger(period), bars).map { row in
            guard let mean = row.first, let sd = row.second else { return nil }
            return BollingerPoint(middle: mean, upper: mean + clean * sd, lower: mean - clean * sd, standardDeviation: sd)
        }
    }

    // MARK: - What Is Kept

    enum Kind: Equatable, Sendable {
        case ma(Int), ema(Int), rsi(Int), bollinger(Int)
        case macd(fast: Int, slow: Int, signal: Int)
        case kdj(period: Int, k: Int, d: Int)
    }

    struct Row: Sendable, Equatable {
        var first: Double?
        var second: Double?
        var third: Double?
    }

    private struct Kept: Sendable {
        let kind: Kind
        /// Close, high and low of every candle that is worked out.
        var prices: [SIMD3<Double>]
        var rows: [Row]
        var state: State
    }

    /// Those of the last charts, newest first.
    private static let kept = Mutex<[Kept]>([])

    static func rows(_ kind: Kind, _ bars: [Bar]) -> [Row] {
        guard let last = bars.last else { return [] }
        let finished = bars.dropLast().map(prices)
        let known = kept.withLock { all in
            all.firstIndex { $0.kind == kind && begins(finished, with: $0.prices) }.map { all.remove(at: $0) }
        }
        var entry = known ?? Kept(kind: kind, prices: [], rows: [], state: State())
        entry.prices.reserveCapacity(finished.count)
        entry.rows.reserveCapacity(bars.count)
        for index in entry.prices.count..<finished.count {
            entry.prices.append(finished[index])
            entry.rows.append(entry.state.step(kind, entry.prices))
        }
        var running = entry
        kept.withLock { all in
            all.insert(entry, at: 0)
            if all.count > 48 { all.removeLast() }
        }
        running.prices.append(prices(last))
        running.rows.append(running.state.step(kind, running.prices))
        return running.rows
    }

    private static func prices(_ bar: Bar) -> SIMD3<Double> { SIMD3(bar.close, bar.high, bar.low) }

    /// A price that is no number equals nothing, so such a row is worked out anew each time.
    private static func begins(_ finished: [SIMD3<Double>], with known: [SIMD3<Double>]) -> Bool {
        !known.isEmpty && known.count <= finished.count
            && known[known.count - 1] == finished[known.count - 1] && finished.starts(with: known)
    }

    // MARK: - One Step

    struct State: Sendable {
        private var sum = 0.0
        private var missing = 0
        private var a: Double?
        private var b: Double?
        private var c: Double?

        /// The row of the last of `prices`; everything before it has been stepped through.
        mutating func step(_ kind: Kind, _ prices: [SIMD3<Double>]) -> Row {
            let i = prices.count - 1
            let close = prices[i].x
            switch kind {
            case .ma(let period):
                return Row(first: average(period, prices))
            case .bollinger(let period):
                guard let mean = average(period, prices) else { return Row() }
                var squares = 0.0
                for j in (i - period + 1)...i {
                    let off = prices[j].x - mean
                    squares += off * off
                }
                return Row(first: mean, second: (squares / Double(period)).squareRoot())
            case .ema(let period):
                return Row(first: Self.smooth(&a, close, period))
            case .macd(let fast, let slow, let signal):
                let dif = Self.smooth(&a, close, fast) - Self.smooth(&b, close, slow)
                return Row(first: dif, second: Self.smooth(&c, dif, signal))
            case .rsi(let period):
                guard period >= 1, i >= 1, close.isFinite, prices[i - 1].x.isFinite else { return Row() }
                let change = close - prices[i - 1].x
                let up = Self.weigh(&a, max(0.0, change), period)
                let all = Self.weigh(&b, abs(change), period)
                return Row(first: all <= 1e-12 ? 50.0 : min(100.0, max(0.0, (up / all) * 100.0)))
            case .kdj(let period, let kSmooth, let dSmooth):
                var highest = -Double.greatestFiniteMagnitude
                var lowest = Double.greatestFiniteMagnitude
                for j in max(0, i - (max(1, period) - 1))...i {
                    if prices[j].y.isFinite && prices[j].y > highest { highest = prices[j].y }
                    if prices[j].z.isFinite && prices[j].z < lowest { lowest = prices[j].z }
                }
                let raw = highest <= lowest || !close.isFinite
                    ? 50.0 : min(100.0, max(0.0, ((close - lowest) / (highest - lowest)) * 100.0))
                let (m1, m2) = (max(1, kSmooth), max(1, dSmooth))
                let k = (Double(m1 - 1) * (a ?? 50.0) + raw) / Double(m1)
                let d = (Double(m2 - 1) * (b ?? 50.0) + k) / Double(m2)
                (a, b) = (k, d)
                return Row(first: raw, second: k, third: d)
            }
        }

        private mutating func average(_ period: Int, _ prices: [SIMD3<Double>]) -> Double? {
            guard period >= 1 else { return nil }
            let i = prices.count - 1
            if prices[i].x.isFinite { sum += prices[i].x } else { missing += 1 }
            if i >= period {
                if prices[i - period].x.isFinite { sum -= prices[i - period].x } else { missing -= 1 }
            }
            guard i >= period - 1, missing == 0 else { return nil }
            if (i - (period - 1)).isMultiple(of: 256) {
                sum = 0.0
                for j in (i - period + 1)...i { sum += prices[j].x }
            }
            return sum / Double(period)
        }

        private static func smooth(_ kept: inout Double?, _ value: Double, _ period: Int) -> Double {
            let next: Double
            if let before = kept {
                let alpha = 2.0 / Double(max(1, period) + 1)
                next = alpha * (value.isFinite ? value : before) + (1.0 - alpha) * before
            } else {
                next = value.isFinite ? value : 0.0
            }
            kept = next
            return next
        }

        private static func weigh(_ kept: inout Double?, _ value: Double, _ period: Int) -> Double {
            let next = kept.map { 1.0 / Double(period) * value + Double(period - 1) / Double(period) * $0 } ?? value
            kept = next
            return next
        }
    }
}
