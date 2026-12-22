import Foundation

/// A bar series prepared for many questions about its price at one moment or another (`BarStatistics.price(at:in:)`, by binary search).
///
/// The account curve of a replayed day asks for every holding at some seventy moments.
public struct BarPriceIndex: Sendable, Hashable {
    private let starts: [Date]
    private let ends: [Date]
    private let opens: [Double]
    private let closes: [Double]

    public init(bars: [Bar], schedule: SessionSchedule = .usEquities) {
        let ordered = BarStatistics.chronologicalFiniteBars(bars)
        starts = ordered.map { BarStatistics.startTime(of: $0, schedule: schedule) }
        ends = ordered.enumerated().map { index, bar in
            BarStatistics.endTime(of: bar, next: index + 1 < ordered.count ? ordered[index + 1] : nil, schedule: schedule)
        }
        opens = ordered.map(\.open)
        closes = ordered.map(\.close)
    }

    public var isEmpty: Bool { starts.isEmpty }
    public var firstStart: Date? { starts.first }
    public var lastEnd: Date? { ends.last }

    /// The last price known at `moment`; `nil` before the first bar. A bar still running at `moment` answers with its open only.
    public func price(at moment: Date, decimals: Int = 4) -> Double? {
        guard let index = lastIndex(startingAtOrBefore: moment) else { return nil }
        let price: Double
        if ends[index] <= moment {
            price = closes[index]
        } else if starts[index] == moment, index > 0, ends[index - 1] == moment {
            price = closes[index - 1]
        } else {
            price = opens[index]
        }
        return BarStatistics.roundHalfUp(price, decimals: decimals)
    }

    /// The close of the last bar that was over at `moment`.
    public func lastClose(endedBy moment: Date, decimals: Int = 4) -> Double? {
        guard var index = lastIndex(startingAtOrBefore: moment) else { return nil }
        while index >= 0, ends[index] > moment { index -= 1 }
        return index >= 0 ? BarStatistics.roundHalfUp(closes[index], decimals: decimals) : nil
    }

    private func lastIndex(startingAtOrBefore moment: Date) -> Int? {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= moment {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low > 0 ? low - 1 : nil
    }
}
