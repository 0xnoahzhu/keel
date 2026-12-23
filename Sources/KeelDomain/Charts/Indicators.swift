import Foundation

/// Single bar evaluation of `MACD` following Futu / TongDaXin (`TDX`) conventions (`ALERT-CONDITIONS.md` §Indicators).
public struct MACDPoint: Sendable, Hashable, Codable {
    /// Fast EMA minus slow EMA (`DIF = EMA(CLOSE, fast) - EMA(CLOSE, slow)`).
    public let dif: Double
    /// Signal EMA of `DIF` (`DEA = EMA(DIF, signal)`).
    public let dea: Double
    /// Futu / TDX `MACD` histogram bar (`(DIF - DEA) * histogramScale`, where standard TDX/Futu `histogramScale == 2.0`).
    public let histogram: Double

    public init(dif: Double, dea: Double, histogram: Double) {
        self.dif = dif
        self.dea = dea
        self.histogram = histogram
    }

    /// Alias for `dif` (`MACD` line in Western terminology).
    public var macdLine: Double { dif }
    /// Alias for `dea` (`Signal` line in Western terminology).
    public var signal: Double { dea }
    /// Alias for `histogram` (`MACD` stick in TDX terminology).
    public var macd: Double { histogram }
    /// Unscaled difference `dif - dea`.
    public var rawSpread: Double { dif - dea }
}

/// Single bar evaluation of `KDJ` stochastic oscillator following Futu / TDX conventions (`K`, `D`, `J = 3K − 2D`).
public struct KDJPoint: Sendable, Hashable, Codable {
    /// Raw Stochastic Value `RSV` in `0...100` (`50` when the window high equals the window low).
    public let rsv: Double
    /// Fast stochastic `K = SMA(RSV, kSmooth, 1)` seeded from `50`.
    public let k: Double
    /// Slow stochastic `D = SMA(K, dSmooth, 1)` seeded from `50`.
    public let d: Double
    /// Divergence line `J = 3 * K - 2 * D`.
    public let j: Double

    public init(rsv: Double, k: Double, d: Double, j: Double) {
        self.rsv = rsv
        self.k = k
        self.d = d
        self.j = j
    }
}

/// Single bar evaluation of Bollinger Bands (`BOLL`).
public struct BollingerPoint: Sendable, Hashable, Codable {
    /// Middle band (`MA(CLOSE, period)`).
    public let middle: Double
    /// Upper band (`middle + width * standardDeviation`).
    public let upper: Double
    /// Lower band (`middle - width * standardDeviation`).
    public let lower: Double
    /// Standard deviation over the window.
    public let standardDeviation: Double

    public init(
        middle: Double,
        upper: Double,
        lower: Double,
        standardDeviation: Double
    ) {
        self.middle = middle
        self.upper = upper
        self.lower = lower
        self.standardDeviation = standardDeviation
    }

    /// Total band width `upper - lower`.
    public var bandwidth: Double { upper - lower }
}

/// Pure synchronous technical indicator functions with Futu / TDX formula parity (`ALERT-CONDITIONS.md` §Indicators).
public enum Indicators: Sendable {
    // MARK: - MA (Simple Moving Average)

    /// Simple moving average `MA(CLOSE, period)` over `[Bar]`, returning `nil` for the first `period - 1` bars.
    public static func ma(_ bars: [Bar], period: Int = 20) -> [Double?] {
        ma(bars.map(\.close), period: period)
    }

    /// `ma(bars, period:)[index]` alone.
    public static func ma(_ bars: [Bar], period: Int, at index: Int) -> Double? {
        guard period >= 1, bars.indices.contains(index), index >= period - 1 else { return nil }
        var sum = 0.0
        for bar in bars[(index - period + 1)...index] { sum += bar.close }
        return sum.isFinite ? sum / Double(period) : nil
    }

    /// Simple moving average `MA(X, period)` over raw values, returning `nil` for the first `period - 1` elements (or all `nil` if `period < 1`).
    public static func ma(_ values: [Double], period: Int = 20) -> [Double?] {
        let n = values.count
        guard n > 0 else { return [] }
        guard period >= 1 else { return Array(repeating: nil, count: n) }

        var output = Array<Double?>(repeating: nil, count: n)
        guard n >= period else { return output }

        var windowSum = 0.0
        var nonFiniteCount = 0
        for i in 0..<n {
            if values[i].isFinite {
                windowSum += values[i]
            } else {
                nonFiniteCount += 1
            }
            if i >= period {
                if values[i - period].isFinite {
                    windowSum -= values[i - period]
                } else {
                    nonFiniteCount -= 1
                }
            }
            if i >= period - 1 {
                guard nonFiniteCount == 0 else {
                    output[i] = nil
                    continue
                }
                // Recompute window sum periodically to eliminate floating-point drift on long series.
                if (i - (period - 1)).isMultiple(of: 256) {
                    var exact = 0.0
                    for j in (i - period + 1)...i {
                        exact += values[j]
                    }
                    windowSum = exact
                }
                output[i] = windowSum / Double(period)
            }
        }
        return output
    }

    // MARK: - EMA (Exponential Moving Average)

    /// Futu / TDX exponential moving average `EMA(CLOSE, period)` over `[Bar]`, seeded with `EMA[0] = close[0]` and `alpha = 2 / (period + 1)`.
    public static func ema(_ bars: [Bar], period: Int = 12) -> [Double] {
        ema(bars.map(\.close), period: period)
    }

    /// Futu / TDX exponential moving average `EMA(X, period)` seeded at index `0` (`Y[0] = X[0]`, `Y[i] = (2 * X[i] + (period - 1) * Y[i - 1]) / (period + 1)`).
    public static func ema(_ values: [Double], period: Int = 12) -> [Double] {
        guard !values.isEmpty else { return [] }
        let clampedPeriod = max(1, period)
        let alpha = 2.0 / Double(clampedPeriod + 1)
        let keep = 1.0 - alpha

        var output: [Double] = []
        output.reserveCapacity(values.count)

        var current = values[0].isFinite ? values[0] : 0.0
        output.append(current)

        for i in 1..<values.count {
            let x = values[i].isFinite ? values[i] : current
            current = alpha * x + keep * current
            output.append(current)
        }
        return output
    }

    // MARK: - TDX SMA(X, N, M) Smoothing Primitive

    /// TongDaXin / Futu weighted recursive smoothing `SMA(X, period, weight)`:
    /// `Y[firstValid] = X[firstValid]`, and `Y[i] = (weight * X[i] + (period - weight) * Y[i - 1]) / period`.
    public static func tdxSMA(
        _ values: [Double?],
        period: Int,
        weight: Int = 1,
        initialSeed: Double? = nil
    ) -> [Double?] {
        guard !values.isEmpty else { return [] }
        let n = max(1, period)
        let m = max(1, min(n, weight))
        let alpha = Double(m) / Double(n)
        let keep = Double(n - m) / Double(n)

        var output = Array<Double?>(repeating: nil, count: values.count)
        var running: Double? = initialSeed

        for (index, item) in values.enumerated() {
            guard let x = item, x.isFinite else {
                output[index] = nil
                continue
            }
            if let prev = running {
                let next = alpha * x + keep * prev
                running = next
                output[index] = next
            } else {
                running = x
                output[index] = x
            }
        }
        return output
    }

    // MARK: - MACD

    /// Futu / TDX `MACD` over `[Bar]` (`DIF = EMA(fast) - EMA(slow)`, `DEA = EMA(DIF, signal)`, `histogram = (DIF - DEA) * histogramScale`).
    public static func macd(
        _ bars: [Bar],
        fast: Int = 12,
        slow: Int = 26,
        signal: Int = 9,
        histogramScale: Double = 2.0
    ) -> [MACDPoint] {
        macd(
            bars.map(\.close),
            fast: fast,
            slow: slow,
            signal: signal,
            histogramScale: histogramScale
        )
    }

    /// Futu / TDX `MACD` over close values (`DIF = EMA(fast) - EMA(slow)`, `DEA = EMA(DIF, signal)`, `histogram = (DIF - DEA) * histogramScale`).
    public static func macd(
        _ values: [Double],
        fast: Int = 12,
        slow: Int = 26,
        signal: Int = 9,
        histogramScale: Double = 2.0
    ) -> [MACDPoint] {
        guard !values.isEmpty else { return [] }
        let fastEMA = ema(values, period: max(1, fast))
        let slowEMA = ema(values, period: max(1, slow))
        let difSeries = zip(fastEMA, slowEMA).map { $0 - $1 }
        let deaSeries = ema(difSeries, period: max(1, signal))
        let scale = histogramScale.isFinite ? histogramScale : 2.0

        return zip(difSeries, deaSeries).map { dif, dea in
            MACDPoint(
                dif: dif,
                dea: dea,
                histogram: (dif - dea) * scale
            )
        }
    }

    // MARK: - RSI

    /// Futu / TDX `RSI` over `[Bar]` (`LC = REF(CLOSE, 1)`, `SMA(MAX(CLOSE - LC, 0), period, 1) / SMA(ABS(CLOSE - LC), period, 1) * 100`).
    ///
    /// Index `0` is `nil` because `REF(CLOSE, 1)` is undefined on the first bar. Defaults to `period = 6` (`ALERT-CONDITIONS.md` §Indicators: `RSI 6, 6 / 12`; pass `14` for `RSI 14`).
    public static func rsi(_ bars: [Bar], period: Int = 6) -> [Double?] {
        rsi(bars.map(\.close), period: period)
    }

    /// Futu / TDX `RSI` over close values (`SMA(MAX(C - LC, 0), period, 1) / SMA(ABS(C - LC), period, 1) * 100`).
    public static func rsi(_ values: [Double], period: Int = 6) -> [Double?] {
        let count = values.count
        guard count > 0 else { return [] }
        guard period >= 1, count >= 2 else {
            return Array(repeating: nil, count: count)
        }

        var gains = Array<Double?>(repeating: nil, count: count)
        var absMoves = Array<Double?>(repeating: nil, count: count)

        for i in 1..<count {
            let prev = values[i - 1]
            let curr = values[i]
            guard prev.isFinite, curr.isFinite else { continue }
            let delta = curr - prev
            gains[i] = max(0.0, delta)
            absMoves[i] = abs(delta)
        }

        let smoothedGains = tdxSMA(gains, period: period, weight: 1)
        let smoothedAbs = tdxSMA(absMoves, period: period, weight: 1)

        var output = Array<Double?>(repeating: nil, count: count)
        for i in 1..<count {
            guard let up = smoothedGains[i], let total = smoothedAbs[i] else { continue }
            if total <= 1e-12 {
                output[i] = 50.0
            } else {
                output[i] = min(100.0, max(0.0, (up / total) * 100.0))
            }
        }
        return output
    }

    // MARK: - KDJ

    /// Futu / TDX `KDJ` (`9, 3, 3` default) over `[Bar]`:
    /// `RSV = (C - LLV(L, period)) / (HHV(H, period) - LLV(L, period)) * 100` (`50` when flat), `K` and `D` smoothed via `SMA(_, M, 1)` seeded at `50.0`, `J = 3K - 2D`.
    public static func kdj(
        _ bars: [Bar],
        period: Int = 9,
        kSmooth: Int = 3,
        dSmooth: Int = 3
    ) -> [KDJPoint] {
        guard !bars.isEmpty else { return [] }
        let n = max(1, period)
        let m1 = max(1, kSmooth)
        let m2 = max(1, dSmooth)

        var kValue = 50.0
        var dValue = 50.0
        var output: [KDJPoint] = []
        output.reserveCapacity(bars.count)

        for i in 0..<bars.count {
            let start = max(0, i - (n - 1))
            var highest = -Double.greatestFiniteMagnitude
            var lowest = Double.greatestFiniteMagnitude
            for j in start...i {
                let h = bars[j].high
                let l = bars[j].low
                if h.isFinite && h > highest { highest = h }
                if l.isFinite && l < lowest { lowest = l }
            }

            let close = bars[i].close
            let rsv: Double
            if !highest.isFinite || !lowest.isFinite || highest <= lowest || !close.isFinite {
                rsv = 50.0
            } else {
                rsv = min(100.0, max(0.0, ((close - lowest) / (highest - lowest)) * 100.0))
            }

            kValue = (Double(m1 - 1) * kValue + rsv) / Double(m1)
            dValue = (Double(m2 - 1) * dValue + kValue) / Double(m2)
            let jValue = 3.0 * kValue - 2.0 * dValue
            output.append(KDJPoint(rsv: rsv, k: kValue, d: dValue, j: jValue))
        }
        return output
    }

    // MARK: - Bollinger Bands (BOLL)

    /// Bollinger Bands (`BOLL`, default `period = 20, width = 2.0`) over `[Bar]`.
    ///
    /// Uses population standard deviation (`/ N`, matching Futu and `qa-model.js`) by default; set `useSampleStdDev = true` for TDX `STD(CLOSE, N)` (`/ (N - 1)`).
    public static func bollinger(
        _ bars: [Bar],
        period: Int = 20,
        width: Double = 2.0,
        useSampleStdDev: Bool = false
    ) -> [BollingerPoint?] {
        bollinger(
            bars.map(\.close),
            period: period,
            width: width,
            useSampleStdDev: useSampleStdDev
        )
    }

    /// Bollinger Bands (`BOLL`, default `period = 20, width = 2.0`) over close values, returning `nil` for the first `period - 1` bars.
    public static func bollinger(
        _ values: [Double],
        period: Int = 20,
        width: Double = 2.0,
        useSampleStdDev: Bool = false
    ) -> [BollingerPoint?] {
        let count = values.count
        guard count > 0 else { return [] }
        guard period >= 1, count >= period else {
            return Array(repeating: nil, count: count)
        }

        let cleanWidth = width.isFinite ? max(0.0, width) : 2.0
        let means = ma(values, period: period)
        var output = Array<BollingerPoint?>(repeating: nil, count: count)

        for i in (period - 1)..<count {
            guard let mean = means[i] else { continue }
            var sumSq = 0.0
            for j in (i - period + 1)...i {
                let v = values[j].isFinite ? values[j] : mean
                let diff = v - mean
                sumSq += diff * diff
            }
            let divisor: Double
            if useSampleStdDev && period > 1 {
                divisor = Double(period - 1)
            } else {
                divisor = Double(period)
            }
            let sd = (sumSq / divisor).squareRoot()
            output[i] = BollingerPoint(
                middle: mean,
                upper: mean + cleanWidth * sd,
                lower: mean - cleanWidth * sd,
                standardDeviation: sd
            )
        }
        return output
    }
}
