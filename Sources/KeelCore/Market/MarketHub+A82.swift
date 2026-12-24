import Foundation
import KeelDomain

// What is looked at comes first, and a question that was paid for is used (`PLAN.md` `A82`).

extension MarketSurface {
    /// How near this surface is to the person. A page takes its needs back when it is left, so what asks is in sight unless it is
    /// named here.
    var rank: BrokerAttention.Rank {
        switch self {
        case .tradeChart, .tradeQuoteHeader, .tradeBook, .replay, .peek, .orderWindow, .alertWindow, .chartsGrid, .activeSymbol, .question, .lockScreen, .optionChain, .strategyBuilder: .inFront
        case .alerts, .past, .replayBar, .notifications, .sidebarList, .chartsSet: .outOfSight
        default: rawValue.hasPrefix("charts.window.") || rawValue.hasPrefix("charts.popout.") ? .inFront : .inSight
        }
    }
}

extension MarketHub {
    /// The rank of the nearest surface that wants the series.
    func rankOfBars(_ key: MarketBarSeriesKey) -> BrokerAttention.Rank {
        needsBySurface.compactMap { surface, needs in
            needs.contains { if case .bars(let wanted, _) = $0 { wanted == key } else { false } } ? surface.rank : nil
        }.min() ?? .outOfSight
    }

    /// The needs have changed: questions that still wait for their turn move forward or back.
    func rankBarQuestions() {
        for (key, attention) in barAttention {
            if isFetchingBars(key) { attention.rank = rankOfBars(key) } else { barAttention[key] = nil }
        }
    }

    /// Nobody wants a series any more. A question that has left is let come, because its finished candles are kept; every other is taken back.
    func leaveBarQuestion(_ key: MarketBarSeriesKey) {
        let genKey = Self.barsGenKey(for: key)
        let attention = barAttention.removeValue(forKey: key)
        guard attention?.hasLeft == true, KeptCandles.keeps(key.interval), let task = abandonGenerationTask(for: genKey) else {
            cancelGenerationTask(for: genKey)
            return
        }
        abandonedBars[key] = task
        track { [weak self] in
            await task.value
            if self?.abandonedBars[key] == task { self?.abandonedBars[key] = nil }
        }
    }

    /// As many candles as are wanted by now: somebody may have joined the question while it was on its way.
    func wantedNow(_ wanted: Int, _ key: MarketBarSeriesKey) -> Int { max(wanted, barLeasesByKey[key]?.requestedCount ?? 0) }

    /// The answer has come; somebody who joined the question may want more than it holds.
    func askForMoreBars(_ key: MarketBarSeriesKey, than count: Int) {
        guard let lease = barLeasesByKey[key], lease.graceTask == nil, lease.requestedCount > count,
              seriesStore.cachedBarCount(for: key) < lease.requestedCount, !seriesStore.hasReachedEarliestHistory(for: key),
              !isFetchingBars(key) else { return }
        if growsBack(key) { return growBack(key, to: lease.requestedCount) }
        if lease.isLiveSubscribed { stopLiveBars(key) }
        fetchBarSeries(key: key, count: lease.requestedCount)
    }
}
