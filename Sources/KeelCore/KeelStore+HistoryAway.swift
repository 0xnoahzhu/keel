import Foundation
import KeelDomain

// What every chart, tile, list and window says while candles do not come (`PLAN.md` `A110`): it is IBKR's history, and since when.

extension KeelStore {
    /// That IBKR's history does not answer, and since when; `nil` while it does.
    var historyAwayNote: String? { market.historySilentSince.map { localizer.historyAway(since: $0, now: clock.now) } }

    /// The scans come from the same servers of IBKR as the history.
    var scansAwayNote: String? {
        market.historySilentSince.map { localizer.format("watchlist.scansAway", localizer.moment($0, now: clock.now)) }
    }

    /// IBKR sends no single trade either while its history is away, and no error (seen on 2026-12-24).
    var tapeAwayNote: String? {
        market.historySilentSince.map { localizer.format("detail.tapeHistoryAway", localizer.moment($0, now: clock.now)) }
    }

    /// Why a chart without a single candle has none yet: no connection, the history is away, or they are on their way.
    public var waitingForCandlesText: String {
        guard connectionState.isConnected else { return noConnectionText }
        return historyAwayNote ?? (market.isHistoryTaken ? localizer.string("market.elsewhere") : phraseBook.waitingHistory)
    }

    /// Why the candles end in the past: the rest is on its way, there is no connection, or the history of IBKR has not answered.
    func silentHistoryNote(lastBar: Bar?, of key: MarketBarSeriesKey?) -> String? {
        guard let lastBar else { return nil }
        if let key, market.isTakenElsewhere(key) { return localizer.string("market.elsewhere") }
        let end = endOfCandles(lastBar, of: key)
        if let since = market.historySilentSince {
            return localizer.format("chart.note.historySilentSince", localizer.moment(since, now: clock.now), end)
        }
        // Without a silence the question waits for its turn or for its answer (`A82`).
        guard connectionState.isConnected else { return localizer.format("chart.note.endsWithoutConnection", noConnectionText, end) }
        return localizer.format("chart.note.historyWaiting", end)
    }

    /// The same for a tile of Charts, whose text has one narrow line.
    func shortHistoryNote(_ series: ChartSeries) -> String? {
        if !connectionState.isConnected {
            switch series.status {
            case .waiting, .refused(MarketHub.silence), .refused(.notConnected):
                return noConnectionText
            case .ready where series.lacksEnd:
                guard let last = series.bars.last else { return nil }
                return localizer.format("chart.tile.until", endOfCandles(last, of: series.key))
            default: return nil
            }
        }
        // That it is IBKR's history comes first, also under candles that stand still.
        let away = market.historySilentSince.map { localizer.format("chart.tile.historyAway", localizer.moment($0, now: clock.now)) }
        switch series.status {
        case .ready:
            guard series.lacksEnd, let last = series.bars.last else { return nil }
            if let key = series.key, market.isTakenElsewhere(key) { return localizer.string("chart.tile.elsewhere") }
            return away ?? localizer.format("chart.tile.until", endOfCandles(last, of: series.key))
        case .waiting where series.keelWaits == nil, .refused(MarketHub.silence):
            return away
        default: return nil
        }
    }
}

extension Localizer {
    func historyAway(since: Date, now: Date) -> String { format("market.historySilentSince", moment(since, now: now)) }

    /// A moment of today by its time, one of another day with the day before it.
    func moment(_ date: Date, now: Date) -> String {
        let localThen = clock.wallTime(of: date)
        let localNow = clock.wallTime(of: now)
        let text = formattedTimeWithZone(of: date)
        guard localThen.date != localNow.date else { return text }
        return "\(WorkspaceDayNames(language: language).weekdayAndDate(localThen.date)), \(text)"
    }
}
