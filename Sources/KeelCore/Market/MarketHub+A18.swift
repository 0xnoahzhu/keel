import Foundation
import KeelDomain

/// What the store, the lists, the strip and the Portfolio page ask of the hub beyond `T27` (`PLAN.md` `A18`).

extension MarketQuoteRole {
    /// The same role in the words of `KeelBroker`.
    internal var readerRole: QuoteReaderRole {
        switch self {
        case .foreground: return .foreground
        case .alert: return .alert
        case .order: return .order
        }
    }
}

extension MarketNeed {
    /// Five-minute bars of one regular day: what a small chart is drawn from.
    public static let smallChartBarCount = 78
    /// One-minute bars of a whole trade date, night included.
    public static let replayDayBarCount = 1_440
    /// Daily bars that reach back over the days a replay can choose, and far enough for a beta.
    public static let dailyHistoryBarCount = 300

    /// Today's five-minute bars, of regular hours or of the whole trade date. The last one follows the quote.
    public static func smallChart(_ contract: Contract, extendedHours: Bool = false) -> MarketNeed {
        .bars(contract, interval: .minute5, extendedHours: extendedHours, count: extendedHours ? PeekBarSeries.dayCount : smallChartBarCount)
    }

    /// The one-minute bars of a past trade date.
    public static func replayDay(_ contract: Contract, tradeDate: TradeDate) -> MarketNeed {
        .bars(contract, interval: .minute1, extendedHours: true, tradeDate: tradeDate, count: replayDayBarCount)
    }

    public static func dailyHistory(_ contract: Contract) -> MarketNeed {
        .bars(contract, interval: .day1, count: dailyHistoryBarCount)
    }
}

extension MarketHub {
    /// Points of a small chart: `count` prices of today's regular hours or, with `extendedHours`, of the whole trade date; or of
    /// `tradeDate` up to `moment`. Empty until the bars are there.
    public func smallChartPoints(
        for contract: Contract,
        count: Int,
        extendedHours: Bool = false,
        tradeDate: TradeDate? = nil,
        upTo moment: Date? = nil
    ) -> [Double] {
        if let tradeDate {
            let key = MarketBarSeriesKey(contract: contract, interval: .minute1, extendedHours: true, tradeDate: tradeDate)
            return BarStatistics.sparkline(
                bars: bars(key).value ?? [], count: count, tradeDate: tradeDate, upTo: moment, regularHoursOnly: !extendedHours
            )
        }
        let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: extendedHours)
        return BarStatistics.sparkline(
            bars: bars(key).value ?? seriesStore.answerOfTheOther(key) ?? [], count: count, quote: quote(contract).value, regularHoursOnly: !extendedHours
        )
    }

    /// The close of the last trading day before `tradeDate`, out of the daily bars.
    public func close(of contract: Contract, before tradeDate: TradeDate) -> Double? {
        let key = MarketBarSeriesKey(contract: contract, interval: .day1)
        return Self.dailyBar(in: bars(key).value ?? [], before: tradeDate)?.close
    }

    private nonisolated static func dailyBar(in dailyBars: [Bar], before tradeDate: TradeDate) -> Bar? {
        dailyBars.last { TradeDate(easternCalendarDateOf: $0.timestamp) < tradeDate }
    }

    /// The quote as it was at `moment`, out of the one-minute bars of that trade date and the daily bars before it.
    /// `nil` until both are there. Bid and ask of the past are not known and stay empty.
    public func pastQuote(for contract: Contract, at moment: Date) -> Quote? {
        guard contract.kind != .option else { return nil }
        let tradeDate = SessionSchedule.usEquities.tradeDate(at: moment)
        let key = MarketBarSeriesKey(contract: contract, interval: .minute1, extendedHours: true, tradeDate: tradeDate)
        guard let day = bars(key).value,
              let daily = bars(MarketBarSeriesKey(contract: contract, interval: .day1)).value else { return nil }
        return Self.pastQuote(symbol: contract.symbol, at: moment, minuteBars: day, dailyBars: daily)
    }

    /// The same out of bars at hand: the lists and the preview panel read a past price by one rule.
    internal nonisolated static func pastQuote(symbol: String, at moment: Date, minuteBars day: [Bar], dailyBars: [Bar]) -> Quote? {
        let schedule = SessionSchedule.usEquities
        let tradeDate = schedule.tradeDate(at: moment)
        guard let before = dailyBar(in: dailyBars, before: tradeDate) else { return nil }
        let ofDay = day.filter { schedule.tradeDate(at: $0.timestamp) == tradeDate }
        guard let last = BarStatistics.price(at: moment, in: ofDay) else {
            // Nothing had traded yet that day (an index before the open): the last close stands, with the change it closed with.
            let earlier = dailyBar(in: dailyBars, before: TradeDate(easternCalendarDateOf: before.timestamp))?.close
            return Quote(symbol: symbol, last: before.close, previousClose: earlier, lastTradeTimestamp: moment)
        }
        let stats = BarStatistics.dayStats(bars: ofDay, tradeDate: tradeDate, upTo: moment, previousClose: before.close)
        return Quote(
            symbol: symbol,
            last: last,
            open: stats?.open,
            high: stats?.high,
            low: stats?.low,
            previousClose: before.close,
            vwap: stats?.vwap,
            volume: stats?.volume,
            lastTradeTimestamp: moment
        )
    }

    /// How strongly a symbol moves with the market: IB's own figure where there is one, else out of the daily bars of both.
    public func beta(of contract: Contract, against benchmark: Contract?) -> Double? {
        if let given = facts(contract).value?.beta { return given }
        guard let benchmark else { return nil }
        if benchmark.id == contract.id { return 1 }
        func daily(_ of: Contract) -> [Bar]? { bars(MarketBarSeriesKey(contract: of, interval: .day1)).value }
        guard let own = daily(contract), let market = daily(benchmark) else { return nil }
        let read = [own, market].map { KeptBeta.Series(count: $0.count, last: $0.last?.timestamp) }
        if let kept = keptBetas[contract.id], kept.benchmark == benchmark.id, kept.read == read,
           (0..<60).contains(clock.now.timeIntervalSince(kept.at)) { return kept.value }
        let value = PortfolioCalculator.beta(assetBars: own, benchmarkBars: market)
        keptBetas[contract.id] = KeptBeta(benchmark: benchmark.id, read: read, at: clock.now, value: value)
        return value
    }

    /// A beta out of daily candles. The price of the day hardly moves it: it is worked out once a minute, not at every price.
    internal struct KeptBeta {
        struct Series: Equatable {
            let count: Int
            let last: Date?
        }

        let benchmark: String
        /// The daily candles it came out of, those of the contract first.
        let read: [Series]
        let at: Date
        let value: Double?
    }

    /// Whether any surface keeps the quote of `contract` coming.
    internal func isQuoteNeeded(_ contract: Contract) -> Bool {
        activeSurfaces.contains { surface in
            let needs = needs(for: surface)
            return needs.contains(.quote(contract)) || needs.contains(.alertQuote(contract))
        }
    }

    /// Returns when the quotes of `contract` have been asked for, so that the first one can be read after the events.
    internal func quotesAsked(for contract: Contract) async {
        await lineOperation(.quote, of: contract.id)?.value
    }

    /// Returns when the broker has answered every call for a line that is on its way.
    internal func linesAnswered() async {
        while let call = anyLineOperation { await call.value }
    }
}
