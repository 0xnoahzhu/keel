import Foundation
import KeelDomain

/// The candles of the lock screen put together from those that other pages have in memory (`A99`): during an outage nobody can ask for its
/// own, and the ones of the same morning lie there.
enum LockCandles {
    private static let seconds: TimeInterval = 900

    /// Bars of a quarter of an hour out of shorter ones, oldest first. One that has only its end stays out, unless there is no other.
    static func folded(_ parts: [Bar]) -> [Bar] {
        var folded: [Bar] = []
        for bar in parts {
            let start = Date(timeIntervalSince1970: (bar.timestamp.timeIntervalSince1970 / seconds).rounded(.down) * seconds)
            guard let running = folded.last, running.timestamp == start else {
                folded.append(Bar(
                    timestamp: start, open: bar.open, high: bar.high, low: bar.low, close: bar.close, volume: bar.volume,
                    interval: .minute15, session: bar.session, tradeDayOffset: bar.tradeDayOffset
                ))
                continue
            }
            folded[folded.count - 1] = Bar(
                timestamp: start, open: running.open, high: max(running.high, bar.high), low: min(running.low, bar.low), close: bar.close,
                volume: running.volume + bar.volume, interval: .minute15, session: running.session, tradeDayOffset: running.tradeDayOffset
            )
        }
        if folded.count > 1, let first = parts.first, first.timestamp != folded[0].timestamp { folded.removeFirst() }
        return folded
    }

    /// `known`, and what `others` have after its end.
    static func joined(_ known: [Bar], _ others: [Bar]) -> [Bar] {
        guard let end = known.last?.timestamp else { return others }
        return known + others.filter { $0.timestamp > end }
    }

    /// The candles of `contract` that the hub has for other pages, in the longest of the short lengths that reaches farthest to now.
    @MainActor
    static func ofOtherPages(_ contract: Contract, in market: MarketHub) -> [Bar] {
        var best: [Bar] = []
        for interval in [BarInterval.minute5, .minute1] {
            for (isExtended, isLive) in [(true, true), (true, false), (false, true), (false, false)] {
                let key = MarketBarSeriesKey(contract: contract, interval: interval, extendedHours: isExtended, isLive: isLive)
                let bars = folded(market.bars(key).value ?? market.keptBars(key))
                guard let end = bars.last?.timestamp else { continue }
                let (isNewer, isSame) = (end > best.last?.timestamp ?? .distantPast, end == best.last?.timestamp)
                if isNewer || isSame && bars.count > best.count { best = bars }
            }
        }
        return best
    }

    /// `bars` with what the 5 minute candles of `contract` know about the last two hours: Trade shows those, and the candle of a quarter
    /// of an hour that ran through an outage may lack what they were given afterwards (A118). A quarter whose begin they lack stays.
    @MainActor
    static func besideTrade(_ bars: [Bar], of contract: Contract, extendedHours: Bool, in market: MarketHub) -> [Bar] {
        guard let from = bars.suffix(8).first?.timestamp else { return bars }
        var result = bars
        for isLive in [true, false] {
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: extendedHours, isLive: isLive)
            let parts = (market.bars(key).value ?? market.keptBars(key)).suffix(40).filter { $0.timestamp >= from }
            let quarters = Dictionary(folded(parts).map { ($0.timestamp, $0) }, uniquingKeysWith: { one, _ in one })
            let begins = Set(parts.map(\.timestamp))
            for place in result.indices.suffix(8) {
                let bar = result[place]
                guard begins.contains(bar.timestamp), let other = quarters[bar.timestamp] else { continue }
                result[place] = Bar(
                    timestamp: bar.timestamp, open: other.open, high: max(bar.high, other.high), low: min(bar.low, other.low),
                    close: bar.close, volume: max(bar.volume, other.volume), interval: bar.interval, session: bar.session,
                    tradeDayOffset: bar.tradeDayOffset
                )
            }
        }
        return result
    }
}
