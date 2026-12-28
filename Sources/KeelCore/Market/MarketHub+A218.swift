import Foundation
import KeelDomain

// IBKR counts another session of the login and gives this one no history for as long (`PLAN.md` `A218`).

/// The charts that got nothing for that reason. One of them asks for all, after pauses that grow.
struct TakenHistory {
    /// Newest last.
    var waiting: [(key: MarketBarSeriesKey, count: Int)] = []
    /// How often it was asked again since the first refusal. As long as one chart gets nothing, the pauses go on growing.
    var trials = 0
    /// When all of them were asked for the last time, because one had an answer.
    var askedAllAt: Date?
    /// Older candles were refused: the next scroll does not ask before this moment.
    var noOlderBefore: Date?
    var timer: Task<Void, Never>?
}

extension MarketHub {
    /// `162 … Trading TWS session is connected from a different IP address`, or `10197` of a question for candles.
    nonisolated static func isTakenElsewhere(_ error: BrokerError) -> Bool {
        guard case .gatewayError(let code, let message) = error else { return false }
        return code == 10_197 || (code == 162 && ["different IP address", "competing"].contains { message.localizedCaseInsensitiveContains($0) })
    }

    /// Whether this series waits until IBKR gives the login its history again.
    func isTakenElsewhere(_ key: MarketBarSeriesKey) -> Bool {
        connectionState.isConnected && takenHistory.waiting.contains { $0.key == key }
    }

    /// Whether some chart waits for that reason: no other one gets its candles meanwhile.
    var isHistoryTaken: Bool { connectionState.isConnected && !takenHistory.waiting.isEmpty }

    /// The candles that are there stay, with a word about their end; without any the chart says why it is empty.
    func barsWereTaken(_ error: BrokerError, key: MarketBarSeriesKey, count: Int) {
        if seriesStore.reading(for: key).isReady || !seriesStore.keptBars(for: key).isEmpty {
            seriesStore.storeSilence(error, for: key)
        } else {
            seriesStore.storeFailure(error, for: key, preserveExistingReadyOnDisconnect: false)
        }
        // One that is asked again keeps its place: the next time it is another one's turn.
        if let place = takenHistory.waiting.firstIndex(where: { $0.key == key }) {
            takenHistory.waiting[place].count = count
        } else {
            takenHistory.waiting.append((key, count))
        }
        log.write(.data, "history-elsewhere", LogFields(contract: key.contract).with([
            "interval": key.interval, "trials": takenHistory.trials, "waiting": takenHistory.waiting.count, "error": LogFields(error: error)
        ]))
        if takenHistory.timer == nil { waitForTakenHistory() }
    }

    func olderBarsWereTaken() {
        takenHistory.noOlderBefore = clock.now.addingTimeInterval(HistorySilence.pause(afterTrials: 0))
    }

    /// The prices came back first: the candles are tried at once.
    func pricesAreNoLongerTaken() {
        takenHistory.trials = 0
        takenHistory.noOlderBefore = nil
        if !takenHistory.waiting.isEmpty {
            takenHistory.timer?.cancel()
            waitForTakenHistory(isAtOnce: true)
        }
        askHistoryQuestionsAgain()
    }

    /// IBKR has answered a question for candles: the others are asked for too. One that is refused all the same does not ask again with every
    /// answer that somebody else gets.
    func takenHistoryAnswered(asked: MarketBarSeriesKey) {
        guard !takenHistory.waiting.isEmpty else {
            takenHistory.noOlderBefore = nil
            return
        }
        takenHistory.waiting.removeAll { $0.key == asked }
        guard !takenHistory.waiting.isEmpty else {
            forgetTakenHistory()
            askHistoryQuestionsAgain()
            onHistoryBack?()
            return
        }
        let now = clock.now
        if let last = takenHistory.askedAllAt, now.timeIntervalSince(last) < HistorySilence.pause(afterTrials: takenHistory.trials) { return }
        takenHistory.askedAllAt = now
        // They stay in the list until they have their candles, so none of them loses its word meanwhile.
        for one in takenHistory.waiting where isBarSeriesNeededNow(one.key) && !isFetchingBars(one.key) { fetchAgain(one.key, count: one.count) }
        askHistoryQuestionsAgain()
        onHistoryBack?()
    }

    /// Without a connection nobody asks, and with a new one everything is asked for anew.
    func forgetTakenHistory() {
        takenHistory.timer?.cancel()
        takenHistory = TakenHistory()
    }

    private func waitForTakenHistory(isAtOnce: Bool = false) {
        takenHistory.timer = Task { @MainActor [weak self, clock] in
            var isAtOnce = isAtOnce
            while !Task.isCancelled, let trials = self?.takenHistory.trials {
                if !isAtOnce { guard (try? await clock.sleep(seconds: HistorySilence.pause(afterTrials: trials))) != nil else { return } }
                isAtOnce = false
                guard !Task.isCancelled, let trial = self?.tryTakenHistory() else { return }
                await trial.value
            }
        }
    }

    /// The chart that was opened last asks for all; the next time it is another one's turn.
    private func tryTakenHistory() -> Task<Void, Never>? {
        guard isStarted, connectionState.isConnected else { return nil }
        // A chart that nobody looks at is asked for by whoever opens it again.
        for one in takenHistory.waiting where !isBarSeriesNeededNow(one.key) { barLeasesByKey[one.key]?.isLiveSubscribed = false }
        takenHistory.waiting.removeAll { !isBarSeriesNeededNow($0.key) }
        guard let next = takenHistory.waiting.popLast() else {
            takenHistory = TakenHistory()
            return nil
        }
        takenHistory.waiting.insert(next, at: 0)
        takenHistory.trials += 1
        log.write(.data, "history-elsewhere-trial", ["trial": takenHistory.trials, "waiting": takenHistory.waiting.count, "contract": next.key.contract.id])
        if !isFetchingBars(next.key) { fetchAgain(next.key, count: next.count) }
        return activeTaskByGenerationKey[Self.barsGenKey(for: next.key)]?.task ?? Task {}
    }
}
