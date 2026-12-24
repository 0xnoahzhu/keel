import Foundation

/// A bar series prepared for many questions about its price at one moment or another (`BarStatistics.price(at:in:)`, by binary search).
///
/// The account curve of a replayed day asks for every holding at some seventy moments.
public struct BarPriceIndex: Sendable, Hashable {
    private let starts: [Date]
    private let ends: [Date]
    private let opens: [Double]
    private let closes: [Double]

    /// - Parameter contract: the contract of a series of Regular hours only. Its last bar ends with the session: the
    ///   hour that begins at 3:30 PM is over at 4:00 PM, and its close is the close of the day.
    public init(bars: [Bar], schedule: SessionSchedule = .usEquities, regularHoursOf contract: Contract? = nil) {
        let ordered = BarStatistics.chronologicalFiniteBars(bars)
        starts = ordered.map { BarStatistics.startTime(of: $0, schedule: schedule) }
        var sessionEnds: [TradeDate: Date?] = [:]
        ends = ordered.enumerated().map { index, bar in
            let end = BarStatistics.endTime(of: bar, next: index + 1 < ordered.count ? ordered[index + 1] : nil, schedule: schedule)
            guard let contract, bar.interval.isIntraday else { return end }
            let date = TradeDate(easternCalendarDateOf: bar.timestamp)
            let sessionEnd = sessionEnds[date] ?? schedule.regularCloseMinute(of: contract, on: date).map { date.easternDate(minuteOfDay: $0) }
            sessionEnds[date] = .some(sessionEnd)
            guard let sessionEnd, bar.timestamp < sessionEnd else { return end }
            return min(end, sessionEnd)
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
        if BarStatistics.isOver(ends[index], at: moment) {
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
        while index >= 0, !BarStatistics.isOver(ends[index], at: moment) { index -= 1 }
        return index >= 0 ? BarStatistics.roundHalfUp(closes[index], decimals: decimals) : nil
    }

    /// The close of the bar that ends exactly at `moment`: in a series of closes, the close of that day.
    public func close(endingAt moment: Date, decimals: Int = 4) -> Double? {
        guard var index = lastIndex(startingAtOrBefore: moment) else { return nil }
        while index >= 0, !BarStatistics.isOver(ends[index], at: moment) { index -= 1 }
        return index >= 0 && ends[index] == moment ? BarStatistics.roundHalfUp(closes[index], decimals: decimals) : nil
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
