import Foundation
import KeelDomain

extension MarketSurface {
    /// The rows of History that somebody looks at: whether IB still knows their symbols.
    static let history = MarketSurface("history")
}

/// What can be done with a trade of the history: in its row and in its menu.
extension KeelStore {
    /// A trade of the page: one of a statement, or a fill of today.
    func historyTrade(_ selection: WorkspaceSelection) -> RecordedTrade? {
        let schedule = marketSchedule.hasEarlySession ? marketSchedule : .usEquities
        return switch selection {
        case .trade(let id): tradeHistory.trade(id)
        case .fill(let id): historyFills.first { $0.id == id }.map { RecordedTrade(fill: $0, schedule: schedule) }
        default: nil
        }
    }

    /// Asks IB about the symbols of the rows under the pointer and of the selected ones, and of no others. For the selected trade also
    /// about the prices of its day, as its preview does.
    public func setHistoryRowsLookedAt(hovered: WorkspaceSelection?, selected: WorkspaceSelection?, stocks: [String] = []) {
        let trades = [hovered, selected].compactMap { $0.flatMap(historyTrade) }
        var needs = Set(trades.filter { $0.contract.contract != nil }.map { MarketNeed.facts($0.contract.symbol) })
        for stock in stocks where RecordedContract(symbol: stock).contract != nil { needs.insert(.facts(stock)) }
        if let trade = selected.flatMap(historyTrade), let day = dayBars(of: trade) {
            needs.insert(.bars(day.key, count: day.count))
        }
        guard needs != market.needs(for: .history) else { return }
        if needs.isEmpty { market.release(.history) } else { market.setNeeds(needs, for: .history) }
    }

    /// Why a stock cannot be opened on Trade: IBKR does not know it any more. `nil` also as long as nobody has asked.
    public func refusal(ofStock symbol: String) -> String? {
        guard RecordedContract(symbol: symbol).contract != nil else { return localizer.format("history.noSymbol", symbol) }
        let facts = market.facts(symbol)
        guard facts.value == nil, case .unknownSymbol? = facts.error else { return nil }
        return localizer.format("history.noSymbol", symbol)
    }

    /// The bars of the day of a trade that is over, once the symbol is known.
    private func dayBars(of trade: RecordedTrade) -> (key: MarketBarSeriesKey, count: Int)? {
        guard trade.contract.contract != nil, trade.tradeDate != replayEngine.liveTradeDate,
              let contract = market.knownContract(trade.contract.symbol)
        else { return nil }
        return PeekBarSeries.day(trade.tradeDate).request(for: contract, replayDate: nil)
    }

    /// Why the moment of a trade cannot be replayed: its symbol is gone, or was never one that has prices.
    public func replayRefusal(of selection: WorkspaceSelection) -> String? {
        guard let trade = historyTrade(selection) else { return nil }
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
    public func replayTrade(_ selection: WorkspaceSelection) async {
        guard let trade = historyTrade(selection), replayRefusal(of: selection) == nil else { return }
        await replayMoment(of: trade.contract.symbol, at: trade.time)
    }

    /// The stock that a trade of the page counts for.
    public func historyStock(of selection: WorkspaceSelection) -> String? {
        let model = tradeHistory.viewModel(localizer: localizer)
        return model.row(of: selection).map { model.row($0).stock }
    }

    public func historyMenu(for selection: WorkspaceSelection) -> [ContextMenuItemSpec] {
        guard let trade = historyTrade(selection) else { return [] }
        let refusal = replayRefusal(of: selection), symbol = trade.contract.symbol
        func item(_ action: String, _ title: String, unless reason: String? = nil) -> ContextMenuItemSpec {
            ContextMenuItemSpec(id: "\(action)-history", title: title, isEnabled: reason == nil, disabledReason: reason)
        }
        return [
            item("ql", localizer.string("portfolio.menu.quickLook")),
            ContextMenuItemSpec(id: "sep-1", title: "-"),
            item("replay", localizer.string("portfolio.action.replayThisMoment"), unless: refusal),
            item("chart", localizer.string("portfolio.action.showOnChart"), unless: self.refusal(ofStock: historyStock(of: selection) ?? symbol)),
            ContextMenuItemSpec(id: "sep-2", title: "-"),
            tradeHistory.page.stock != nil
                ? item("all", localizer.string("history.showAll"))
                : item("only", localizer.format("history.showOnly", historyStock(of: selection) ?? symbol))
        ]
    }
}
