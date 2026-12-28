import Foundation

/// Bars of a length that IB is not asked for, put together from a smaller size (`BarInterval.composition`).
public enum BarFolding {
    /// `parts`, oldest first, as bars of `interval`. A bar begins where the clock or the calendar says, and never spans two sessions.
    /// The candles of an hour and longer count from the beginning of their session (`SessionCandles`): `parts` may be of any smaller size then.
    public static func fold(_ parts: [Bar], into interval: BarInterval, schedule: SessionSchedule = .usEquities) -> [Bar] {
        guard interval.composition != nil else { return parts }
        if let candles = SessionCandles(interval, schedule: schedule) { return hours(parts, interval: interval, candles: candles) }
        var folded: [Bar] = []
        var group: [Bar] = []
        var current: Key?
        for bar in parts {
            let key = Key(bar: bar, interval: interval)
            if key != current, !group.isEmpty {
                folded.append(merged(group, interval: interval))
                group.removeAll(keepingCapacity: true)
            }
            current = key
            group.append(bar)
        }
        if !group.isEmpty { folded.append(merged(group, interval: interval)) }
        return folded
    }

    /// A half hour without a trade is missing in its candle, and nothing is put in its place.
    private static func hours(_ parts: [Bar], interval: BarInterval, candles: SessionCandles) -> [Bar] {
        var candles = candles
        var folded: [Bar] = []
        var slot: SessionCandles.Slot?
        var first = 0
        func close(at end: Int) {
            guard first < end else { return }
            folded.append(hour(parts[first..<end], start: slot?.start ?? parts[first].timestamp, interval: interval))
            first = end
        }
        for index in parts.indices {
            let moment = parts[index].timestamp
            if let slot, slot.contains(moment) { continue }
            close(at: index)
            slot = candles.slot(at: moment)
        }
        close(at: parts.count)
        return folded
    }

    private static func hour(_ parts: ArraySlice<Bar>, start: Date, interval: BarInterval) -> Bar {
        let first = parts[parts.startIndex]
        var high = first.high, low = first.low, volume = 0, turnover: Double? = 0, trades: Int? = 0
        for bar in parts {
            high = max(high, bar.high)
            low = min(low, bar.low)
            volume += bar.volume
            if let sum = trades { trades = bar.tradeCount.map { sum + $0 } }
            if bar.volume > 0, let sum = turnover { turnover = bar.vwap.map { sum + $0 * Double(bar.volume) } }
        }
        return Bar(
            timestamp: start, open: first.open, high: high, low: low, close: parts[parts.endIndex - 1].close, volume: volume,
            vwap: volume > 0 ? turnover.map { $0 / Double(volume) } : nil, tradeCount: trades, interval: interval,
            session: first.session, tradeDayOffset: first.tradeDayOffset
        )
    }

    private struct Key: Equatable {
        let period: Int
        let session: String?

        init(bar: Bar, interval: BarInterval) {
            let wall = EasternWallTime(date: bar.timestamp)
            if let seconds = interval.durationSeconds {
                period = wall.linearSecond / seconds
                session = bar.session
            } else {
                let month = wall.calendarDate.year * 12 + wall.calendarDate.month - 1
                period = month / (interval.composition?.count ?? 1)
                session = nil
            }
        }
    }

    private static func merged(_ group: [Bar], interval: BarInterval) -> Bar {
        let first = group[0]
        let trades = group.compactMap(\.tradeCount)
        return Bar(
            timestamp: first.timestamp,
            open: first.open,
            high: group.map(\.high).max() ?? first.high,
            low: group.map(\.low).min() ?? first.low,
            close: group[group.count - 1].close,
            volume: group.reduce(0) { $0 + $1.volume },
            tradeCount: trades.count == group.count ? trades.reduce(0, +) : nil,
            interval: interval,
            session: first.session,
            tradeDayOffset: first.tradeDayOffset
        )
    }
}

extension BrokerError {
    /// What IB answers to a bar size it does not have.
    public static func noBars(of interval: BarInterval) -> BrokerError {
        .gatewayError(code: 321, message: "Invalid bar size: \(interval.rawValue)")
    }
}
