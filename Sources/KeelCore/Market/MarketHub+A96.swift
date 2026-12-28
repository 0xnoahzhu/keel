import Foundation
import KeelDomain

// What failed for the moment is asked again, and what grows old while somebody looks at it is renewed (`PLAN.md` `A96`).

/// The questions of the pages that got no answer for the moment, and those whose answer grows old. By their key.
struct QuestionsAgain {
    struct Waiting {
        /// How often in a row it failed.
        var trials: Int
        /// The history of IBKR answers it: volume by price, volatility, past days. The others go to its lists of contracts and news.
        let isHistory: Bool
        var timer: Task<Void, Never>?
    }

    var waiting: [String: Waiting] = [:]
    /// Those that are asked in this moment although their lease stands.
    var due: Set<String> = []
    /// Volume by price in sight, each with the watch that renews it.
    var renewals: [String: Task<Void, Never>] = [:]
    /// What was last heard of each farm.
    var farms: [String: BrokerFarmConnectivity] = [:]

    /// Growing pauses: 15 seconds, one minute, then every five.
    static func pause(afterTrials trials: Int) -> TimeInterval { trials <= 1 ? 15 : trials == 2 ? 60 : 300 }

    /// So old may volume by price be while somebody looks at it. IB's answer ends in the moment of the question.
    static let volumeByPriceSeconds: TimeInterval = 900

    static func isHistory(_ genKey: String) -> Bool { ["vap|", "vol|", "sched|", "news|"].contains { genKey.hasPrefix($0) } }
}

extension MarketHub {
    // MARK: - What failed for the moment

    /// Whether an error says that there is no answer now, and not that there is none.
    static func isForNow(_ error: BrokerError) -> Bool {
        if isSilence(error) { return true }
        guard case .gatewayError(let code, let message) = error else { return false }
        // IBKR's pace: too many messages, or too much history.
        return code == 100 || ([162, 420].contains(code) && message.localizedCaseInsensitiveContains("pacing violation"))
    }

    /// Whether the question is asked although its lease stands.
    func isAskedAgain(_ genKey: String) -> Bool { questions.due.contains(genKey) }

    /// Whether it has failed and its pause is not over yet.
    func waitsToAskAgain(_ genKey: String) -> Bool { questions.waiting[genKey] != nil && !isAskedAgain(genKey) }

    /// The answer is there.
    func questionCame(_ genKey: String) {
        questions.waiting.removeValue(forKey: genKey)?.timer?.cancel()
        if genKey.hasPrefix("vap|") { watchVolumeByPrice(genKey) }
    }

    /// It did not come. A refusal for good is not asked again before somebody opens the page anew.
    func questionFailed(_ genKey: String, _ error: any Error) {
        let trials = (questions.waiting.removeValue(forKey: genKey).map { waiting in
            waiting.timer?.cancel()
            return waiting.trials
        } ?? 0) + 1
        guard connectionState.isConnected, Self.isRefusedForNow(Self.asBrokerError(error)) else { return }
        let pause = QuestionsAgain.pause(afterTrials: trials)
        log.write(.data, "asked-again-later", ["question": genKey, "trials": trials, "pause": pause])
        let clock = self.clock
        let timer = Task { @MainActor [weak self] in
            guard (try? await clock.sleep(seconds: pause)) != nil, !Task.isCancelled else { return }
            self?.askAgain([genKey])
        }
        questions.waiting[genKey] = QuestionsAgain.Waiting(trials: trials, isHistory: QuestionsAgain.isHistory(genKey), timer: timer)
    }

    /// Asks for what is still needed; what nobody needs any more is forgotten.
    private func askAgain(_ keys: some Sequence<String>) {
        guard isStarted, connectionState.isConnected else { return }
        let due = keys.filter { !isAsking($0) }
        guard !due.isEmpty else { return }
        for key in due { questions.waiting[key]?.timer?.cancel() }
        questions.due = Set(due)
        reconcileQuestions()
        questions.due = []
        for key in due where !isAsking(key) { questions.waiting[key] = nil }
    }

    /// The history of IBKR answers again.
    func askHistoryQuestionsAgain() { askAgain(questions.waiting.filter(\.value.isHistory).keys.sorted()) }

    /// The Gateway names the state of its farms with every change of the connection: only one that has come back counts.
    func questionFarmsChanged(_ farms: [BrokerDataFarmStatus]) {
        var back: [BrokerDataFarmStatus] = []
        for farm in farms {
            let before = questions.farms.updateValue(farm.connectivity, forKey: farm.name)
            if let before, before != .connected, farm.connectivity == .connected { back.append(farm) }
        }
        guard !back.isEmpty else { return }
        if back.contains(where: { $0.name.lowercased().hasSuffix("hmds") }) { askHistoryQuestionsAgain() }
        if back.contains(where: { !$0.name.lowercased().hasSuffix("hmds") }) {
            askAgain(questions.waiting.filter { !$0.value.isHistory }.keys.sorted())
        }
    }

    /// The connection is lost, or the hub stops: after it everything is asked for anew.
    func forgetQuestions() {
        for waiting in questions.waiting.values { waiting.timer?.cancel() }
        for renewal in questions.renewals.values { renewal.cancel() }
        questions.waiting = [:]
        questions.renewals = [:]
        symbolDirectory.forgetRefusals()
    }

    // MARK: - Volume by price

    /// Looks once a minute whether the answer has grown old: after a quarter of an hour, or with a new trade date.
    private func watchVolumeByPrice(_ genKey: String) {
        questions.renewals[genKey]?.cancel()
        let clock = self.clock
        let answeredAt = clock.now
        questions.renewals[genKey] = Task { @MainActor [weak self] in
            while (try? await clock.sleep(seconds: 60)) != nil {
                guard !Task.isCancelled, let self else { return }
                guard isVolumeByPriceLeased(genKey) else {
                    questions.renewals[genKey] = nil
                    return
                }
                let calendar = SessionSchedule.usEquities
                let isOld = clock.now.timeIntervalSince(answeredAt) >= QuestionsAgain.volumeByPriceSeconds
                    || calendar.tradeDate(at: clock.now) != calendar.tradeDate(at: answeredAt)
                // The answer starts a watch of its own; a question that fails for the moment is asked again by itself.
                if isOld, isVolumeByPriceInSight(genKey), questions.waiting[genKey] == nil { askAgain([genKey]) }
            }
        }
    }

    private func isVolumeByPriceInSight(_ genKey: String) -> Bool {
        needsBySurface.contains { surface, needs in
            isScanInSight(surface) && needs.contains {
                if case .volumeByPrice(let contract, let regular) = $0 { Self.volumeByPriceGenKey(contract.id, regular) == genKey } else { false }
            }
        }
    }

    static func volumeByPriceGenKey(_ contractId: String, _ regularHoursOnly: Bool) -> String { "vap|\(contractId)|\(regularHoursOnly)" }

    // MARK: - Volatility

    /// Why there is no history of volatility, while the figure of the moment may stand there.
    public func volatilityRefusal(_ contract: Contract, kind: MarketVolatilityKind) -> BrokerError? {
        volatilityRefusals["vol|\(contract.id)|\(kind.rawValue)"]
    }

    // MARK: - Running candles

    /// A question for a running series gave the broker a reader and failed afterwards: the reader is taken back.
    func takeBackReader(of line: LiveBarLine, _ key: MarketBarSeriesKey) async {
        guard line.isAsked else { return }
        line.isAsked = false
        await broker.stopLiveBars(contract: key.contract, interval: key.interval, extendedHours: key.extendedHours)
    }

    /// Whether the error is the history's own answer, only not the one that was hoped for.
    static func isAnswerOfHistory(_ error: BrokerError) -> Bool {
        guard case .gatewayError(let code, _) = error, code != 0, !isForNow(error) else { return false }
        return true
    }
}
