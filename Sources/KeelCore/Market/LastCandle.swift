import Foundation
import KeelDomain

/// How the last candle of a chart stands to the price of now (`A91`): a price is drawn only into the candle whose time holds it.
struct LastCandle: Sendable, Hashable {
    /// The last trade lies in the time of the last candle.
    var holdsPrice: Bool
    /// There is a trade after the last candle that no candle shows: the newest ones are missing.
    var isBehind: Bool
    /// The last candle is of an earlier trade date than the one that is open now.
    var isOfEarlierDay: Bool

    /// A new candle takes a moment to come, a few seconds after its first trade.
    static let grace: TimeInterval = 90

    /// - Parameters:
    ///   - trade: when the price was paid. While that is not known, the price counts as one of now for the candle that holds now,
    ///     and nothing is said to be missing: a quiet stock looks the same.
    ///   - extendedHours: whether the candles cover more than the regular session; those of a day and longer never do.
    init(last: Bar, interval: BarInterval, extendedHours: Bool, trade: Date?, now: Date, schedule: SessionSchedule, bars: [Bar] = []) {
        func isCovered(_ moment: Date) -> Bool {
            switch schedule.session(at: moment) {
            case .regular: true
            case .overnight, .pre, .after: extendedHours && interval.isIntraday
            // IB's candles of all exchanges leave out the Early session and the weekend; those that have them follow by themselves.
            default: false
            }
        }
        let isTimeKnown = trade != nil
        let trade = min(trade ?? now, now)
        let isIntraday = interval.isIntraday
        let tradeDay = BarStatistics.barTradeDate(of: last, schedule: schedule)
        isOfEarlierDay = isIntraday && isCovered(now) && tradeDay < schedule.tradeDate(at: now)
        let series = (bars.last?.timestamp == last.timestamp) ? bars : [last]

        switch SeriesStore.candle(
            of: trade, after: last, interval: interval, extendedHours: extendedHours, schedule: schedule, bars: series
        ) {
        case .last:
            let covers = isCovered(trade) || (isIntraday && extendedHours && schedule.session(at: trade) != .closed)
            holdsPrice = covers
            isBehind = false
        case .former:
            holdsPrice = false
            isBehind = false
        case .next(let start):
            holdsPrice = false
            guard isTimeKnown, isCovered(trade) else {
                isBehind = false
                return
            }
            let isNewDay = !isIntraday || tradeDay < schedule.tradeDate(at: trade)
            let end = isIntraday
                ? ChartGeometry.candleEnd(of: series, at: series.count - 1, interval: interval, extendedHours: extendedHours, schedule: schedule)
                : last.timestamp.addingTimeInterval(Double(interval.durationSeconds ?? 0))
            isBehind = isNewDay
                ? now.timeIntervalSince(start) >= (isIntraday ? 0 : Self.grace)
                : trade.timeIntervalSince(end) >= Self.grace
        }
    }
}

extension KeelStore {
    /// `bars` with the price of now in the last candle, where it belongs there, and how that candle stands to it.
    public func followingPrice(
        _ bars: [Bar], quote: Quote?, interval: BarInterval, extendedHours: Bool, of contract: Contract
    ) -> (bars: [Bar], isBehind: Bool, isLatest: Bool) {
        guard let last = bars.last, let price = quote?.last, price.isFinite else { return (bars, false, true) }
        let state = LastCandle(
            last: last, interval: interval, extendedHours: extendedHours, trade: quote?.lastTradeTimestamp, now: clock.now,
            schedule: chartSchedule(for: contract), bars: bars
        )
        var bars = bars
        if state.holdsPrice, abs(last.close - price) > 1e-9 { bars[bars.count - 1] = last.following(price) }
        return (bars, state.isBehind, !state.isBehind && !state.isOfEarlierDay)
    }

    /// Why the candles end in the past (`silentHistoryNote`), for the order window.
    public func historyEndNote(lastBar: Bar?, of underlying: Contract) -> String? {
        silentHistoryNote(lastBar: lastBar, of: orderChartSeries(of: underlying).key)
    }

    /// The decimals of the prices in every chart of `symbol`.
    public func chartDecimals(forSymbol symbol: String) -> Int { chartPriceDecimals(forSymbol: symbol) }
}
