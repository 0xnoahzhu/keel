import Foundation
import KeelDomain

/// The weekend of the simulated market. Nobody traded at weekends before its today, so that none of its past candles changes; from the
/// evening of its today (Friday, December 4 2026) on a few do, at prices far apart.
internal enum SimulatedWeekend {
    /// Since when this market has weekends. Before that the Early session of a Sunday began at 6:00 PM.
    static let trading = WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080)

    /// The one stock of this market that is not traded around the clock.
    static let regularStocks: Set<String> = ["PLD"]

    /// The one stock whose hours say that it is traded around the clock while a preview is refused all the same (10378).
    static let refusedStocks: Set<String> = ["BRK B"]

    /// Only every eighth tick is a trade.
    private static let ticksPerTrade = 8

    static func isTrade(_ tick: Int) -> Bool { tick % ticksPerTrade == 0 }

    static func lastTrade(upTo tick: Int) -> Int { max(0, tick - tick % ticksPerTrade) }

    /// How far bid and ask lie from the last price: 0.15 %, three steps at least.
    static func halfSpread(at price: Double, step: Double) -> Double {
        max(3 * step, (price * 0.0015 / step).rounded() * step)
    }

    /// The quote of a stock or an ETF: the last trade, and a wide market around it with little on both sides.
    static func quote(of contract: Contract, tick: Int, price: Double?) -> Quote? {
        guard let base = BarGenerator.quote(symbol: contract.symbol, tick: lastTrade(upTo: tick)), let last = price ?? base.last else { return nil }
        let half = halfSpread(at: last, step: contract.minTick > 0 ? contract.minTick : 0.01)
        return Quote(
            symbol: base.symbol, last: last, lastSize: 100, bid: max(0.01, KDMath.r2(last - half)), ask: KDMath.r2(last + half),
            bidSize: 100, askSize: 100, open: base.open, high: base.high.map { max($0, last) } ?? last,
            low: base.low.map { min($0, last) } ?? last, previousClose: base.previousClose, regularClose: base.regularClose, markPrice: last,
            vwap: base.vwap, volume: base.volume, averageVolume: base.averageVolume, week52High: base.week52High, week52Low: base.week52Low,
            historicalVolatility: base.historicalVolatility, optionImpliedVolatility: base.optionImpliedVolatility,
            shortableShares: base.shortableShares, shortableLevel: base.shortableLevel, borrowFeeRate: base.borrowFeeRate,
            indicativeNAV: base.indicativeNAV, isHalted: base.isHalted, tickDirection: isTrade(tick) ? base.tickDirection : 0,
            feedKind: base.feedKind, lastTradeTimestamp: base.lastTradeTimestamp
        )
    }

    /// A book as thin and as wide as the quote.
    static func book(_ book: OrderBookSnapshot, around quote: Quote) -> OrderBookSnapshot {
        func rows(_ levels: [DepthLevel], from top: Double?, _ sign: Double) -> [DepthLevel] {
            guard let top else { return [] }
            let step = max(0.01, KDMath.r2(abs((quote.ask ?? top) - (quote.bid ?? top)) / 4))
            return levels.prefix(3).enumerated().map { index, level in
                DepthLevel(price: KDMath.r2(top + sign * step * Double(index)), size: 100 * (index + 1), marketMaker: level.marketMaker)
            }.filter { $0.price > 0 }
        }
        return OrderBookSnapshot(
            symbol: book.symbol, bids: rows(book.bids, from: quote.bid, -1), asks: rows(book.asks, from: quote.ask, 1),
            isFullDepthSubscribed: book.isFullDepthSubscribed, note: book.note
        )
    }
}

internal extension BarGenerator {
    /// The Friday on whose evening the weekend of a Monday's trade date began.
    static func weekendStartDay(beforeTradeDay T: Int) -> Int? {
        let friday = T - 3
        guard friday >= canonicalNowDayOffset, weekdayIndex(dayOffset: T) == 1, isTradingDay(dayOffset: T) else { return nil }
        return friday
    }

    /// The session of one instrument: a stock that is not traded around the clock has neither the Early hour nor the weekend.
    static func session(of contract: Contract, dayOffset: Int, minuteET: Int) -> SessionKind {
        let session = session(dayOffset: dayOffset, minuteET: minuteET)
        guard session == .early || session == .weekend, SimulatedWeekend.regularStocks.contains(contract.symbol) else { return session }
        return .closed
    }
}
