import Foundation

/// The part of a chart that is in view, counted in candles and fractions of a candle (`PLAN.md` A119). Candle 0 begins at 0 and the
/// newest one ends at the number of candles; what lies behind it is empty room.
public struct ChartPart: Sendable, Hashable, Codable {
    /// Where the left edge of the plot stands.
    public var left: Double
    /// So many candles are as wide as the plot.
    public var count: Double
    /// The prices from the lower to the upper end of the scale, when a person has set them; `nil` fits them to the candles in view.
    public var prices: ClosedRange<Double>?

    public init(left: Double, count: Double, prices: ClosedRange<Double>? = nil) {
        self.left = left
        self.count = count
        self.prices = prices
    }

    /// Where the right edge of the plot stands.
    public var right: Double { left + count }
}

extension ChartPart {
    /// Fewer candles than this are not shown, unless there are no more.
    public static let fewestCandles = 5.0
    /// No candle is narrower than this many points.
    public static let narrowestCandle = 1.0

    /// The one rule for how few and how many candles a plot takes: whoever draws and whoever moves the chart asks here.
    public static func countLimits(barCount: Int, plotWidth: Double, gapRight: Double, narrowest: Double = narrowestCandle) -> ClosedRange<Double> {
        let all = Double(max(1, barCount)) + max(0, gapRight)
        let fitting = narrowest > 0 ? max(1, plotWidth / narrowest) : all
        let most = max(1, min(all, fitting))
        return min(fewestCandles, most)...most
    }

    /// The same part within the limits: nothing before the oldest candle, and one candle left at the left edge behind the newest.
    public func within(_ limits: ClosedRange<Double>, barCount: Int) -> ChartPart {
        let kept = min(max(count.isFinite ? count : limits.upperBound, limits.lowerBound), limits.upperBound)
        return ChartPart(left: min(max(0, left.isFinite ? left : 0), Double(max(0, barCount - 1))), count: kept, prices: prices)
    }
}
