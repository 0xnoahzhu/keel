import Foundation

/// Bars of a length that IB does not have, put together from the next smaller size that it has (`BarInterval.composition`).
public enum BarFolding {
    /// `parts`, oldest first, as bars of `interval`. A bar begins where the clock or the calendar says, and never spans two sessions.
    public static func fold(_ parts: [Bar], into interval: BarInterval) -> [Bar] {
        guard interval.composition != nil else { return parts }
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
