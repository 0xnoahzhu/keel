import Foundation
import KeelDomain

// The candles in sight always go on (`PLAN.md` `A110`): after an outage, after a refusal for the moment, and when the history of IBKR
// comes back after having been away.

extension MarketHub {
    // MARK: - Candles That Come Late

    /// IBKR gives this contract's candles without the newest minutes (`2188`): a chart of them says Delayed, as one of a delayed quote does.
    public func hasLateCandles(_ contract: Contract?) -> Bool { contract.map { lateCandles[$0.id] != nil } ?? false }

    func noteLateCandles(of contract: Contract, _ areLate: Bool) { lateCandles[contract.id] = areLate ? contract.symbol : nil }

    // MARK: - The History That Stays Away

    /// IBKR says that the farm of its history is not there, and nothing has answered since then: nothing but the trial is asked.
    var isHistoryFarmAway: Bool { connectionState.isConnected && historyFarm == .broken && historySilence != nil }

    /// Since when the history of IBKR does not answer; `nil` while it does, and while there is no connection at all.
    public var historySilentSince: Date? {
        guard connectionState.isConnected, isHistorySilent else { return nil }
        return historySilence?.since
    }

    /// For every question to the history that is not one for candles: their own trials begin when it is back.
    func historyMustBeThere() throws {
        if isHistoryFarmAway { throw Self.silence }
    }

    /// A question to the history without an answer: whoever reads the reason hears of the history, and not of IB Gateway.
    static func ofHistory(_ error: any Error) -> any Error {
        if let error = error as? BrokerError, isSilence(error) { silence } else { error }
    }

    /// The connection is back, and what IBKR said of its farms meanwhile came with it. Whether the history is away.
    func takesHistoryFarmOfNow() -> Bool {
        guard case .connected(_, _, _, _, let farms) = connectionState else { return false }
        historyFarm = farms.historyFarm?.connectivity
        guard historyFarm == .broken else { return false }
        reportedHistoryFarm = farms.historyFarm
        beginSilenceOfFarm(farms.historyFarm?.name)
        return true
    }

    func beginSilenceOfFarm(_ name: String?) {
        guard historySilence == nil else { return }
        historySilence = HistorySilence(since: clock.now)
        log.write(.data, "history-silent", ["farm": name, "why": "the farm is broken"])
        startTrials()
        notifyChanged()
    }

    /// The farm is there again. A question that left while it was away may never be answered: it is put again as well.
    func asksWhatTheFarmOwes(_ waiting: [(key: MarketBarSeriesKey, count: Int)]) {
        let counts = Dictionary(waiting.map { ($0.key, $0.count) }) { $1 }
        for (key, lease) in barLeasesByKey where lease.leftAt == nil && isBarSeriesNeededNow(key) {
            guard counts[key] != nil || isAsking(Self.barsGenKey(for: key)) else { continue }
            fetchAgain(key, count: max(counts[key] ?? 0, lease.requestedCount))
        }
    }

    // MARK: - After an Outage

    /// The outage has ended every running series. What was asked for while nothing could answer left a mark as if it ran: whoever is in
    /// sight, comes into sight later or waits for calm would trust it, and its candles would stand still for good.
    func forgetSeriesThatDoNotRun() {
        for (key, lease) in barLeasesByKey {
            // One that was asked for in the moment before this news runs already, or is on its way.
            guard !runsSinceTheOutage(key) else { continue }
            barLeasesByKey[key]?.isLiveSubscribed = false
            // What was left during the outage is asked for by whoever opens it again.
            if lease.leftAt != nil {
                lease.graceTask?.cancel()
                barLeasesByKey[key] = nil
            }
        }
        seriesStore.forgetMissingConnection()
    }

    /// The error says that the connection is gone, in whatever words.
    static func saysNoConnection(_ error: BrokerError) -> Bool {
        if case .gatewayError(let code, _) = error { return [502, 504, 1_100, 1_300, 2_110].contains(code) }
        return error == .notConnected
    }

    // MARK: - Running Through a List

    /// Whether the tab under the chart asks about this contract: it can be told of a new symbol before the chart is.
    func isInDetails(_ contractId: String) -> Bool {
        needs(for: .tradeDetail).contains { need in
            switch need {
            case .volatility(let contract, _, _): contract.id == contractId
            case .headlines(let symbol?, _): symbolDirectory.knownContract(forSymbol: symbol)?.id == contractId
            default: false
            }
        }
    }

    // MARK: - Until When There Are Candles

    /// When the last candle of a series came: its own, or that of the same candles with, or without, the live end.
    func candlesCameAt(_ key: MarketBarSeriesKey) -> Date? {
        let twin = MarketBarSeriesKey(
            contract: key.contract, interval: key.interval, extendedHours: key.extendedHours, isLive: !key.isLive, tradeDate: key.tradeDate
        )
        return [key, twin].compactMap(seriesStore.cameAt).max()
    }

    // MARK: - Refused for the Moment

    /// IBKR has refused a series for now only: too much asked at a time, or another session has the data.
    static func isRefusedForNow(_ error: BrokerError) -> Bool {
        guard case .gatewayError(let code, let message) = error else { return false }
        return isForNow(error) || code == 10_197 || (code == 162 && message.localizedCaseInsensitiveContains("different IP address"))
    }

    /// Asks for it again after growing pauses, as long as somebody looks at it.
    func asksAgainLater(_ key: MarketBarSeriesKey, count: Int) {
        let trials = (refusedBars[key] ?? 0) + 1
        refusedBars[key] = trials
        let pause = QuestionsAgain.pause(afterTrials: trials)
        log.write(.data, "asked-again-later", ["question": Self.barsGenKey(for: key), "trials": trials, "pause": pause])
        Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(seconds: pause)) != nil, let self, self.isStarted, self.refusedBars[key] == trials else { return }
            let runs = self.seriesStore.reading(for: key).isReady && (!key.isLive || self.liveBarLines[key]?.isAsked == true)
            guard self.connectionState.isConnected, self.isBarSeriesNeededNow(key), !self.isFetchingBars(key), !runs else {
                self.refusedBars[key] = nil
                return
            }
            self.fetchAgain(key, count: count)
        }
    }
}
