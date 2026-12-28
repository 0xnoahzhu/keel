import Foundation
import KeelDomain

/// Whether a chart has a price of now, and which one: the one rule for every chart (`A211`). The close of the last candle is none by
/// itself: on a Saturday, or after the line of the candles has ended, it is the price of another time.
public enum PriceOfNow: Sendable, Hashable {
    /// The last price of the quote, live or with the mark of an old one.
    case quoted(Double)
    /// No quote names a price, and the candles run: the close of the newest one.
    case running(Double)
    /// The quote is on its way, or the chart is one of a replay: it stays as it is.
    case awaited
    case missing

    public var value: Double? {
        switch self {
        case .quoted(let price), .running(let price): price
        case .awaited, .missing: nil
        }
    }

    public var isMissing: Bool { self == .missing }
}

extension MarketHub {
    /// So long a chart that has just been opened waits for the first price before it says that there is none.
    static let firstPriceWait: TimeInterval = 10
    /// A delayed value comes about fifteen minutes late.
    private static let lateCandleWait: TimeInterval = 20 * 60

    // MARK: - Candles That Run

    /// The close of the newest candle that is kept up to date: of the candles the chart shows, else of any others of the contract.
    func runningPrice(of contract: Contract, shown: MarketBarSeriesKey?) -> Double? {
        guard isStarted, connectionState.isConnected else { return nil }
        if let shown, let close = runningClose(of: shown) { return close }
        return barLeasesByKey.values
            .filter { $0.key.contract.id == contract.id }
            .compactMap { lease in runningClose(of: lease.key).map { ($0, seriesStore.cameAt(for: lease.key) ?? .distantPast) } }
            .max { $0.1 < $1.1 }?.0
    }

    /// What Keel knows of the subscription decides: the series is asked with updates, its question has reached IBKR, and the history
    /// answers. The hours only say whether its newest candle can still move.
    private func runningClose(of key: MarketBarSeriesKey) -> Double? {
        guard key.isLive, key.tradeDate == nil, barLeasesByKey[key]?.isLiveSubscribed == true, liveBarLines[key]?.isAsked == true,
              let last = seriesStore.reading(for: key).value?.last, last.close.isFinite, last.close > 0,
              moves(last, of: key) else { return nil }
        if let silence = historySilence, isHistorySilent, (seriesStore.cameAt(for: key) ?? .distantPast) <= silence.since { return nil }
        return last.close
    }

    private func moves(_ last: Bar, of key: MarketBarSeriesKey) -> Bool {
        let schedule = schedule(for: key.contract)
        let now = clock.now
        // The first candle of a day or of a week takes a moment to come.
        let grace = hasLateCandles(key.contract) ? Self.lateCandleWait : LastCandle.grace
        return [now, now.addingTimeInterval(-grace)].contains { moment in
            let session = schedule.session(at: moment)
            // Outside its session an index is not calculated: its last value is the one of now as long as the line stands.
            if key.contract.kind == .index, session != .regular { return true }
            guard key.interval.isIntraday else {
                if case .last = SeriesStore.candle(of: moment, after: last, interval: key.interval, schedule: schedule) { return true }
                return false
            }
            guard session == .regular || (key.extendedHours && session != .closed) else { return false }
            return BarStatistics.barTradeDate(of: last, schedule: schedule) == schedule.tradeDate(at: moment)
        }
    }

    // MARK: - The First Price

    /// A quote is needed that nobody read before: its first price is on its way.
    func noteFirstPricesWanted(_ needs: Set<MarketNeed>) {
        for need in needs {
            guard let id = need.quoted?.contract.id, firstPricesWantedAt[id] == nil || quoteSlotsByContractId[id] == nil else { continue }
            firstPricesWantedAt[id] = clock.now
        }
    }

    /// Whether the first price of a quote can still come. A line that has named one before and names none now has said so.
    func awaitsFirstPrice(of contract: Contract, shown: MarketBarSeriesKey?, shownSince: Date?) -> Bool {
        if wasConnected, !connectionState.isConnected { return false }
        // Candles of before stand there, and the question that makes them run is on its way.
        if let shown, shown.isLive, shown.tradeDate == nil, !isHistorySilent, isFetchingBars(shown), seriesStore.answeredAt(for: shown) == nil { return true }
        guard quoteRefusal(contractId: contract.id) == nil, !isWithoutLine(.quote, contract.id) else { return false }
        guard let since = firstPricesWantedAt[contract.id] ?? shownSince else { return true }
        return clock.now < since.addingTimeInterval(Self.firstPriceWait)
    }

    /// Called every few seconds: a wait that has just ended without a price has to be drawn, and nothing else may change by then.
    func firstPriceWaitsEnded() -> Bool {
        let now = clock.now
        let ended = firstPricesWantedAt.filter { $0.value > .distantPast && now >= $0.value.addingTimeInterval(Self.firstPriceWait) }
        for id in ended.keys { firstPricesWantedAt[id] = .distantPast }
        return ended.contains { quote(contractId: $0.key).value?.usableLast == nil }
    }
}

extension KeelStore {
    /// The price of now of `contract` for a chart with the candles of `key`.
    /// - Parameter shownSince: since when the chart is there, where it does not ask for the quote itself.
    public func priceOfNow(of contract: Contract?, quote: Quote?, key: MarketBarSeriesKey? = nil, shownSince: Date? = nil) -> PriceOfNow {
        if let last = quote?.usableLast { return .quoted(last) }
        guard !replayEngine.isReplaying, let contract else { return .awaited }
        if let running = market.runningPrice(of: contract, shown: key) { return .running(running) }
        return market.awaitsFirstPrice(of: contract, shown: key, shownSince: shownSince) ? .awaited : .missing
    }

    /// The same for the chart in the preview of an alert.
    public func priceOfNow(of contract: Contract, quote: Quote?, intervalOfAlertPreview intervalId: String?) -> PriceOfNow {
        priceOfNow(of: contract, quote: quote, key: alertPreviewChartSeries(of: contract, intervalId: intervalId).key)
    }

    /// Where the prices of `contract` stand while no quote says it: the steps, the places after the point and the near lines of a chart
    /// stay the same when its quote goes. It is never shown as a price.
    func priceLevelWithoutQuote(of contract: Contract?) -> Double? {
        guard !replayEngine.isReplaying, let contract else { return nil }
        return market.seriesStore.newestClose(ofContract: contract.id)
    }

    /// `As of …` for a price that bears the mark of an old one, when it is known when it was paid; `nil` for every other price.
    public func asOfOldPrice(_ quote: Quote?) -> String? {
        guard !replayEngine.isReplaying, let quote, quote.usableLast != nil,
              quote.standstill != nil || quote.feedKind.isFrozen || !connectionState.isConnected,
              let moment = quote.lastTradeTimestamp ?? quote.standstill?.since else { return nil }
        return localizer.format("phrase.asOf", localizer.standingTime(moment, now: clock.now))
    }
}
