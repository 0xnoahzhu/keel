import Foundation
import KeelDomain

/// What a tile of the gallery draws: the candles of one trade date, never those of an earlier one as if they were of today (`A102`).
struct GalleryDay {
    let bars: [Bar]
    /// The close before the first of them.
    let closeBefore: Double?
    /// What stands in place of the line.
    let message: String?

    init(bars: [Bar], closeBefore: Double?, message: String?) {
        (self.bars, self.closeBefore, self.message) = (bars, closeBefore, message)
    }

    /// - Parameter lacksEnd: the candles end before the newest there can be; `message` says why.
    init(of all: [Bar], closeBefore: Double?, lacksEnd: Bool, today: TradeDate, message: String?, schedule: SessionSchedule) {
        guard let last = all.last else {
            self.init(bars: [], closeBefore: closeBefore, message: message)
            return
        }
        let day = schedule.tradeDate(at: last.timestamp)
        if lacksEnd, day < today {
            self.init(bars: [], closeBefore: last.close, message: message)
            return
        }
        let first = all.firstIndex { schedule.tradeDate(at: $0.timestamp) == day } ?? all.startIndex
        self.init(bars: Array(all[first...]), closeBefore: first > 0 ? all[first - 1].close : closeBefore, message: nil)
    }

    /// The colour of the line while no quote says how the day goes: its last candle against the close before.
    func tone(previousClose: Double?, symbol: String) -> SemanticValueTone {
        guard let last = bars.last?.close, let before = previousClose ?? closeBefore else { return .neutral }
        return .forChange(last - before, ofSymbol: symbol)
    }
}
