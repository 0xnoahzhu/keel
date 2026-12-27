import Foundation
import KeelDomain
import KeelStorage

// A replay is of its moment (`PLAN.md` `A110`): what is of now stands there with a word, or not at all.

extension KeelStore {
    /// Whether an order can have worked at the moment on show. One that came later did not; of the others IBKR does not say since when.
    func hadBeenPlaced(_ order: Order) -> Bool { ordersCameAt[order.id].map(isKnownYet) ?? true }

    /// In a replay of today: which orders these are. Those that worked then and have ended are not among them.
    var ordersOfNowText: String? {
        guard replayEngine.isReplaying, isPortfolioKnown, !effectiveOpenOrders.isEmpty else { return nil }
        return localizer.string("portfolio.replay.ordersOfNow")
    }

    private var pastDayExplanation: String {
        if localizer.clock.isDefault {
            return localizer.string("portfolio.past.text")
        }
        let today = EasternWallTime(date: clock.now).calendarDate
        return localizer.format("time.past.text", localizer.formattedMidnightET(on: today))
    }

    /// Why nothing happened in a symbol on the day that is replayed: IBKR keeps no orders and fills of it.
    var noActivityOfPastDay: String? {
        replayEngine.isReplaying && !isPortfolioKnown ? pastDayExplanation : nil
    }

    /// The sentence of a set of Charts that fills itself and is empty.
    func emptySetText(_ set: WatchlistSet, named name: String) -> String {
        if replayEngine.isReplaying, !isPortfolioKnown, set.id != WatchlistSet.automaticWithAlertsId {
            return pastDayExplanation
        }
        // The account is not known yet: nobody has said that it holds nothing (A117).
        if !connectionState.isConnected, !isPortfolioKnown, set.id != WatchlistSet.automaticWithAlertsId { return noConnectionText }
        return localizer.format(set.id == WatchlistSet.automaticWithAlertsId ? "charts.emptyAlertSet" : "charts.emptyAutoSet", name)
    }
}
