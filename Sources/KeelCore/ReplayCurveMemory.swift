import Foundation
import KeelDomain

/// The curve of a day's P&L, with what is settled of it. Each point is the whole account made again, and while a day runs only the end of
/// the curve moves: a point stays while no candle that began by its moment came or changed.
struct ReplayCurveMemory {
    /// The minute candles of a contract, as far as they tell what became of them.
    private struct Candles {
        let first: Date
        let count: Int
        let last: Bar

        init?(_ bars: [Bar]?) {
            guard let bars, let first = bars.first, let last = bars.last else { return nil }
            (self.first, count, self.last) = (first.timestamp, bars.count, last)
        }

        /// Whether no candle came. What the running one costs meanwhile waits for the next: the curve is not made at every quote.
        func isAsLong(as other: Candles) -> Bool {
            first == other.first && count == other.count && last.timestamp == other.last.timestamp
        }

        /// Where `bars` stop being the candles that are known; `nil` when they are not these and later ones behind them.
        func end(in bars: [Bar]) -> Date? {
            guard bars.count >= count, bars.first?.timestamp == first, bars[count - 1].timestamp == last.timestamp else { return nil }
            if bars[count - 1] != last { return last.timestamp }
            return bars.count > count ? bars[count].timestamp : .distantFuture
        }
    }

    private var base = 0
    private var candles: [String: Candles?] = [:]
    private var values: [Int: Double?] = [:]

    /// - Parameters:
    ///   - base: everything but the minute candles that the curve depends on.
    ///   - bars: the minute candles of each contract, by its name; `nil` while there are none.
    mutating func curve(
        base: Int, bars: [String: [Bar]?], minutes: [Int], instant: (Int) -> Date, point: (Date) -> Double?
    ) -> [Double?] {
        let now = bars.mapValues(Candles.init)
        // Points before this moment stay as they are.
        var settledUntil = Date.distantPast
        if base == self.base, Set(now.keys) == Set(candles.keys) {
            let isAsLong = now.allSatisfy { name, new in
                guard let new, let known = candles[name] ?? nil else { return new == nil && (candles[name] ?? nil) == nil }
                return new.isAsLong(as: known)
            }
            if isAsLong, minutes.allSatisfy({ values[$0] != nil }) { return minutes.map { values[$0] ?? nil } }
            settledUntil = bars.map { name, bars in
                // A contract that had no candle yet can get its whole day at once.
                guard let known = candles[name] ?? nil else { return (bars ?? []).isEmpty ? .distantFuture : .distantPast }
                return bars.flatMap(known.end) ?? .distantPast
            }.min() ?? .distantFuture
        }
        var made: [Int: Double?] = [:]
        for minute in minutes {
            let moment = instant(minute)
            if moment < settledUntil, let known = values[minute] { made[minute] = known } else { made[minute] = .some(point(moment)) }
        }
        self.base = base
        candles = now
        values = made
        return minutes.map { made[$0] ?? nil }
    }
}
