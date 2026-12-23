import Foundation
import KeelDomain

extension MarketSurface {
    /// The rows of History that somebody looks at: whether IB still knows their symbols.
    static let history = MarketSurface("portfolio.history")
}

/// What can be done with a trade of the history: in its row, in its tile and in its menu.
extension KeelStore {
    /// Asks IB about the symbols of the row under the pointer and of the selected one, and of no others. For the selected one also
    /// about the prices of its day, as its preview does.
    public func setHistoryRowsLookedAt(hovered: RecordedTrade.ID?, selected: RecordedTrade.ID?) {
        let trades = [hovered, selected].compactMap { $0.flatMap(tradeHistory.trade) }
        var needs = Set(trades.filter { $0.contract.contract != nil }.map { MarketNeed.facts($0.contract.symbol) })
        if let trade = selected.flatMap(tradeHistory.trade), let day = dayBars(of: trade) {
            needs.insert(.bars(day.key, count: day.count))
        }
        guard needs != market.needs(for: .history) else { return }
        if needs.isEmpty { market.release(.history) } else { market.setNeeds(needs, for: .history) }
    }

    /// The bars of the day of a trade that is over, once the symbol is known.
    private func dayBars(of trade: RecordedTrade) -> (key: MarketBarSeriesKey, count: Int)? {
        guard trade.contract.contract != nil, trade.tradeDate != replayEngine.liveTradeDate,
              let contract = market.knownContract(trade.contract.symbol)
        else { return nil }
        return PeekBarSeries.day(trade.tradeDate).request(for: contract, replayDate: nil)
    }

    /// Why the moment of a trade cannot be replayed: its symbol is gone, or was never one that has prices.
    public func replayRefusal(of id: RecordedTrade.ID) -> String? {
        guard let trade = tradeHistory.trade(id) else { return nil }
        let words = HistoryWords(localizer: localizer)
        if let reason = words.noReplayReason(trade) { return reason }
        let facts = market.facts(trade.contract.symbol)
        if facts.value == nil, case .unknownSymbol? = facts.error { return localizer.format("history.noSymbol", trade.contract.symbol) }
        // IB was asked and has not one bar of that day.
        let schedule = SessionSchedule.usEquities
        guard let day = dayBars(of: trade), let bars = market.bars(day.key).value,
              !bars.contains(where: { schedule.tradeDate(at: $0.timestamp) == trade.tradeDate })
        else { return nil }
        return localizer.format("history.noPrices", words.instrument(trade))
    }

    /// `Replay This Moment`: its own symbol on Trade, at its own minute.
    public func replayTrade(_ id: RecordedTrade.ID) async {
        guard let trade = tradeHistory.trade(id), replayRefusal(of: id) == nil else { return }
        await replayMoment(of: trade.contract.symbol, at: trade.time)
    }

    public func historyMenu(for id: RecordedTrade.ID) -> [ContextMenuItemSpec] {
        guard let trade = tradeHistory.trade(id) else { return [] }
        let refusal = replayRefusal(of: id), symbol = trade.contract.symbol
        func item(_ action: String, _ title: String, unless reason: String? = nil) -> ContextMenuItemSpec {
            ContextMenuItemSpec(id: "\(action)-history", title: title, isEnabled: reason == nil, disabledReason: reason)
        }
        return [
            item("ql", localizer.string("portfolio.menu.quickLook")),
            ContextMenuItemSpec(id: "sep-1", title: "-"),
            item("replay", localizer.string("portfolio.action.replayThisMoment"), unless: refusal),
            item("chart", localizer.string("portfolio.action.showOnChart"), unless: refusal),
            ContextMenuItemSpec(id: "sep-2", title: "-"),
            tradeHistory.query.uppercased() == symbol
                ? item("all", localizer.string("history.showAll"))
                : item("only", localizer.format("history.showOnly", symbol))
        ]
    }
}
