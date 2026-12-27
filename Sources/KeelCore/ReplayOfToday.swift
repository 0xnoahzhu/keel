import Foundation
import KeelDomain

extension KeelStore {
    /// What stands over the book while a replay runs: the book is never of the replayed moment (`PLAN.md` `A102`, point 12).
    public var replayedBookNote: String {
        guard replayEngine.moment.tradeDate == replayEngine.liveTradeDate else { return localizer.string("detail.bookNotRecordedReplay") }
        return localizer.format("detail.bookOfNow", localizer.formattedTime(of: clock.now, relativeTo: replayEngine.liveTradeDate))
    }

    /// The same over Time & Sales, which has trades and no book (A122).
    public var replayedTapeNote: String {
        localizer.string(replayEngine.moment.tradeDate == replayEngine.liveTradeDate ? "detail.tapeOfNow" : "detail.tapeNotRecordedReplay")
    }
}

extension WorkspaceDayNames {
    /// `"Fri, Dec 11"`, and with its year when that is another one: `"Wed, Mar 10, 2027"`.
    func upcomingDay(_ day: TradeDate, today: TradeDate) -> String {
        CandleDateWords.text(for: day, interval: .day1, yearOfNow: today.year, localeIdentifier: language.localeIdentifier) ?? weekdayAndDate(day)
    }
}
