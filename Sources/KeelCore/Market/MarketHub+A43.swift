import Foundation
import KeelDomain
import KeelStorage

// Finished candles are kept, and the broker is asked for the rest (`PLAN.md` `A43`).

/// The history of IBKR is silent: which series wait, and when one of them tries again.
struct HistorySilence {
    /// Since when nothing answers (`A110`).
    var since: Date
    var trials = 0
    /// Newest last.
    var waiting: [(key: MarketBarSeriesKey, count: Int)] = []
    var timer: Task<Void, Never>?

    /// Growing distances. One series asks for all of them, so ten minutes take a handful of the sixty questions.
    static func pause(afterTrials trials: Int) -> TimeInterval { min(300, 15 * pow(2, Double(min(trials, 8)))) }
}

struct AnsweredBars {
    var bars: [Bar]
    var answeredAt: Date
    /// Older ones are wanted too, and are asked for afterwards (`A100`).
    var lacksOlder = false
}

extension MarketHub {
    /// The finished candles of a series while its answer is on its way, or does not come. The newest are missing.
    public func keptBars(_ key: MarketBarSeriesKey) -> [Bar] {
        seriesStore.barsBeforeTheAnswer(for: key)
    }

    /// Whether the history of IBKR does not answer at the moment.
    public var isHistorySilent: Bool { historySilence?.waiting.isEmpty == false || isHistoryFarmAway }

    /// Its question is repeated by itself.
    func waitsForHistory(_ key: MarketBarSeriesKey) -> Bool { historySilence?.waiting.contains { $0.key == key } == true }

    // MARK: - Asking

    /// The kept trade dates. Those that an older Keel kept without the sessions of their day are named again and written back, once (`A101`).
    private func keptDays(of series: CandleSeriesID, endingWith day: TradeDate?, count: Int, schedule: SessionSchedule) async -> [CandleDay] {
        guard let candles else { return [] }
        let days = (await log.attempt("read kept candles") { try await candles.days(series, endingWith: day, count: count) }) ?? []
        let named = KeptCandles.namedAgain(days, interval: series.interval, schedule: schedule)
        guard !named.isEmpty else { return days }
        log.write(.data, "candles-named-again", ["contract": series.contractId, "interval": series.interval, "days": named.count])
        await log.attempt("name kept candles again") { try await candles.keep(named, of: series) }
        let byDay = Dictionary(uniqueKeysWithValues: named.map { ($0.tradeDate, $0) })
        return days.map { byDay[$0.tradeDate] ?? $0 }
    }

    /// The bars of `key`: those that are kept, joined with the answer for the missing end. `nil` when nobody waits any more.
    func askForBars(
        _ key: MarketBarSeriesKey, count: Int, isTrial: Bool, line: LiveBarLine, isCurrent: @MainActor () -> Bool
    ) async throws -> AnsweredBars? {
        // Somebody may have asked for more in the same moment.
        let count = max(count, barLeasesByKey[key]?.requestedCount ?? 0)
        line.count = count
        if let shared = await barsOfRunningSeries(key, count: count) { return shared }
        guard isCurrent() else { return nil }
        var isRunning = false
        switch try await askForGap(key, count: count, isTrial: isTrial, line: line, isCurrent: isCurrent) {
        case .joined(let whole): return whole
        case .notWanted: return nil
        case .doesNotFit: isRunning = key.isLive
        case .notAsked: break
        }
        guard let candles, KeptCandles.keeps(key.interval) else {
            if historySilence != nil, !isTrial { throw Self.silence }
            let answer = try await ask(
                key, on: line, key.tradeDate.map { .tradeDay($0, count: count) } ?? .latest(count: count), keepsUpToDate: !isRunning
            )
            return AnsweredBars(bars: answer.bars, answeredAt: clock.now)
        }

        let series = CandleSeriesID(contract: key.contract, interval: key.interval, extendedHours: key.extendedHours)
        let wanted = max(count, key.tradeDate == nil ? seriesStore.cachedBarCount(for: key) : 0)
        let schedule = schedule(for: key.contract)
        let kept = await keptDays(of: series, endingWith: key.tradeDate, count: wanted, schedule: schedule)
        guard isCurrent() else { return nil }
        let keptBars = KeptCandles.bars(of: kept, now: clock.now, schedule: schedule)

        if let day = key.tradeDate {
            let needsMultiDayIntraday = key.interval.isIntraday && count > candlesPerDay(key)
            // A finished day does not change, and of less than a day the broker gives this day only.
            if keptBars.count >= count || (key.interval.isIntraday && !needsMultiDayIntraday && !keptBars.isEmpty) {
                return AnsweredBars(bars: Array(keptBars.suffix(count)), answeredAt: clock.now)
            }
            if seriesStore.storeKept(keptBars, for: key) { notifyChanged() }
            if historySilence != nil, !isTrial { throw Self.silence }
            let query: BarQuery = needsMultiDayIntraday
                ? BarQuery(tradeDate: day, maxCount: count, durationTradingDays: daysHolding(count, of: key, schedule: schedule))
                : .tradeDay(day, count: count)
            let answer = try await ask(key, on: line, query)
            let now = clock.now
            keep(answer, answeredAt: now, startsWhole: answer.bars.count < count, of: series, schedule: schedule)
            return AnsweredBars(bars: Array(KeptCandles.joined(keptBars, answer.bars).suffix(count)), answeredAt: now)
        }

        if seriesStore.storeKept(keptBars, for: key) { notifyChanged() }
        if historySilence != nil, !isTrial { throw Self.silence }

        let days = daysHolding(wanted, of: key, schedule: schedule)
        if let newest = kept.last?.tradeDate {
            let reach = KeptCandles.reach(since: newest, interval: key.interval, now: clock.now, schedule: schedule)
            let isIntraday = key.interval.isIntraday
            let isLongEnough = isIntraday
                ? keptBars.count >= wanted || kept.count + reach >= days
                : keptBars.count + reach - KeptCandles.overlap > wanted
            if isLongEnough, isIntraday ? reach < days : reach < wanted {
                let answer = try await ask(
                    key, on: line, isIntraday ? BarQuery(durationTradingDays: reach) : .latest(count: reach), keepsUpToDate: !isRunning
                )
                isRunning = true
                // Whoever is gone keeps the answer all the same: it has cost a question.
                let now = clock.now
                switch KeptCandles.compare(kept, with: answer.bars) {
                case .fits(let corrected):
                    await replace(corrected, of: series, with: answer, answeredAt: now, kept: kept, schedule: schedule)
                    guard isCurrent() else { return nil }
                    return AnsweredBars(bars: Array(KeptCandles.joined(keptBars, answer.bars).suffix(wantedNow(wanted, key))), answeredAt: now)
                case .split:
                    await forgetEverything(of: key)
                case .doesNotFit:
                    keptDoNotFit(series, days: kept.count)
                    await log.attempt("forget candles") { try await candles.forget(kept.map(\.tradeDate), of: series) }
                }
                guard isCurrent() else { return nil }
            }
        }

        // The whole of it. A series that runs since the first question is not opened a second time.
        let answer = try await ask(
            key, on: line, key.interval.isIntraday ? BarQuery(durationTradingDays: days) : .latest(count: wanted), keepsUpToDate: !isRunning
        )
        let now = clock.now
        if !kept.isEmpty, !isRunning {
            switch KeptCandles.compare(kept, with: answer.bars) {
            case .fits(let corrected): await replace(corrected, of: series, with: answer, answeredAt: now, kept: kept, schedule: schedule)
            case .split: await forgetEverything(of: key)
            case .doesNotFit:
                keptDoNotFit(series, days: kept.count)
                await log.attempt("forget candles") { try await candles.forget(kept.map(\.tradeDate), of: series) }
            }
        }
        keep(answer, answeredAt: now, startsWhole: false, of: series, schedule: schedule)
        guard isCurrent() else { return nil }
        return AnsweredBars(bars: Array(answer.bars.suffix(wantedNow(wanted, key))), answeredAt: now)
    }

    /// The same bars for a surface that does not need them live: a running series has them, or gets them in a moment.
    private func barsOfRunningSeries(_ key: MarketBarSeriesKey, count: Int) async -> AnsweredBars? {
        guard !key.isLive else { return nil }
        let schedule = schedule(for: key.contract)
        // Of the days, only the one that runs is in a running series.
        if let day = key.tradeDate, day != schedule.tradeDate(at: clock.now) { return nil }
        let running = MarketBarSeriesKey(contract: key.contract, interval: key.interval, extendedHours: key.extendedHours, isLive: true)
        guard let lease = barLeasesByKey[running], lease.isLiveSubscribed else { return nil }
        await activeTaskByGenerationKey[Self.barsGenKey(for: running)]?.task.value
        // The answer often reaches farther back than it was asked to (`REH-R8`).
        guard let bars = seriesStore.reading(for: running).value, let answeredAt = seriesStore.answeredAt(for: running) else { return nil }
        guard let day = key.tradeDate else {
            // It may hold fewer than are wanted: they are taken all the same, and only the older ones are asked for.
            let isEnough = holdsBars(running, count)
            guard isEnough || !bars.isEmpty else { return nil }
            return AnsweredBars(bars: bars, answeredAt: answeredAt, lacksOlder: !isEnough)
        }
        // Whole from its first minute: the candle before it belongs to another day.
        guard let first = bars.first, BarStatistics.barTradeDate(of: first, schedule: schedule) < day else { return nil }
        return AnsweredBars(bars: bars.filter { BarStatistics.barTradeDate(of: $0, schedule: schedule) == day }, answeredAt: clock.now)
    }

    func ask(
        _ key: MarketBarSeriesKey, on line: LiveBarLine, _ query: BarQuery, keepsUpToDate: Bool = true
    ) async throws -> BarAnswer {
        let pause = line.pause
        line.pause = 0
        try await waits(pause, BrokerAsker.attention)
        if key.isLive, keepsUpToDate { line.isAsked = true }
        let answer: BarAnswer
        do {
            answer = try await broker.barAnswer(
                contract: key.contract, interval: key.interval, query: query, extendedHours: key.extendedHours,
                keepUpToDate: key.isLive && keepsUpToDate
            )
        } catch {
            // Whoever gets no answer has no reader at the broker: there is nothing to end (`A96`).
            if key.isLive, keepsUpToDate { line.isAsked = false }
            throw error
        }
        if historySilence != nil { historyCameBack(asked: key) }
        noteLateCandles(of: key.contract, answer.isDelayed)
        return answer
    }

    /// The candles of the last `days` trade dates for a reader that holds the series itself: the kept ones and the missing end (`G07`).
    func bars(ofDays days: Int, _ key: MarketBarSeriesKey) async throws -> [Bar]? {
        let isIntraday = key.interval.isIntraday
        // One day more: a Monday begins on Sunday, two hours early, and after a short day as many candles reach farther back.
        let count = isIntraday ? (days + 1) * candlesPerDay(key) : days
        // The reader ends the running series itself, so nobody has to remember here that it was asked for.
        let line = LiveBarLine()
        let answer: AnsweredBars?
        do { answer = try await askForBars(key, count: count, isTrial: false, line: line, isCurrent: { true }) } catch {
            await takeBackReader(of: line, key)
            throw error
        }
        guard let bars = answer?.bars else { return nil }
        guard isIntraday else { return bars }
        let schedule = schedule(for: key.contract)
        let dates = bars.map { schedule.tradeDate(at: $0.timestamp) }
        guard let first = Set(dates).sorted().suffix(days).first else { return bars }
        return Array(bars[(dates.firstIndex(of: first) ?? 0)...])
    }

    /// Trade dates that surely hold `count` candles: one more, because the running one has only begun, and another, because the first
    /// one of an answer may not be whole and is not kept.
    private func daysHolding(_ count: Int, of key: MarketBarSeriesKey, schedule: SessionSchedule) -> Int {
        (max(1, count) + candlesPerDay(key) - 1) / candlesPerDay(key) + 2
    }

    private func candlesPerDay(_ key: MarketBarSeriesKey) -> Int {
        let hasNight = key.extendedHours && (key.contract.kind == .stock || key.contract.kind == .etf)
        return max(1, (hasNight ? 82_800 : 23_400) / max(60, key.interval.durationSeconds ?? 82_800))
    }

    // MARK: - Keeping

    private func keep(_ answer: BarAnswer, answeredAt: Date, startsWhole: Bool, of series: CandleSeriesID, schedule: SessionSchedule) {
        guard let candles, !answer.misses else { return }
        let days = KeptCandles.finishedDays(
            of: answer.bars, answeredAt: answeredAt, startsWhole: startsWhole, interval: series.interval, schedule: schedule
        )
        guard !days.isEmpty else { return }
        track { [log] in await log.attempt("keep candles") { try await candles.keep(days, of: series) } }
    }

    /// Keeps what the answer has, and forgets a corrected trade date that it has only a part of.
    private func replace(
        _ corrected: [TradeDate], of series: CandleSeriesID, with answer: BarAnswer, answeredAt: Date, kept: [CandleDay],
        schedule: SessionSchedule
    ) async {
        if !corrected.isEmpty {
            log.write(.data, "candles-corrected", [
                "contract": series.contractId, "interval": series.interval, "tradeDates": corrected
            ])
        }
        guard let first = answer.bars.first else { return }
        let day = BarStatistics.barTradeDate(of: first, schedule: schedule)
        let startsWhole = kept.first { $0.tradeDate == day }?.bars.first.map { first.timestamp <= $0.timestamp } ?? false
        if series.interval.isIntraday, corrected.contains(day), !startsWhole || answer.misses {
            await log.attempt("forget candles") { try await candles?.forget([day], of: series) }
        }
        keep(answer, answeredAt: answeredAt, startsWhole: startsWhole, of: series, schedule: schedule)
    }

    private func keptDoNotFit(_ series: CandleSeriesID, days: Int) {
        log.write(.data, "candles-thrown-away", [
            "contract": series.contractId, "interval": series.interval, "days": days, "why": "they do not fit the answer"
        ])
    }

    /// The shares of a contract were split: what is known of its earlier prices is wrong in every series.
    private func forgetEverything(of key: MarketBarSeriesKey) async {
        log.write(.data, "candles-thrown-away", LogFields(contract: key.contract).with(["interval": key.interval, "why": "split"]))
        await log.attempt("forget the candles of a contract") { try await candles?.forgetEverything(ofContract: key.contract.id) }
        for other in seriesStore.forgetBars(ofContract: key.contract.id, except: key) {
            guard let lease = barLeasesByKey[other] else { continue }
            if lease.isLiveSubscribed { stopLiveBars(other) }
            fetchBarSeries(key: other, count: lease.requestedCount)
        }
        notifyChanged()
    }

    // MARK: - Older bars

    /// Whether a question for older bars of `key` would be asked now, and may have an answer.
    func mayHaveOlderBars(_ key: MarketBarSeriesKey) -> Bool {
        !inFlightLoadOlderKeys.contains(key) && !seriesStore.hasReachedEarliestHistory(for: key) && historySilence == nil
    }

    /// Whether the oldest bar there is has come.
    func hasOldestBar(_ key: MarketBarSeriesKey) -> Bool { seriesStore.hasReachedEarliestHistory(for: key) }

    /// `count` bars from before `earliest`: the kept ones, and the rest from the broker.
    func bringOlderBars(before earliest: Bar, for key: MarketBarSeriesKey, count: Int, isCurrent: @MainActor () -> Bool) async {
        let schedule = schedule(for: key.contract)
        let contract = symbolDirectory.knownContract(id: key.contract.id) ?? key.contract
        let series = CandleSeriesID(contract: contract, interval: key.interval, extendedHours: key.extendedHours)
        let isKept = candles != nil && KeptCandles.keeps(key.interval)
        var edge = earliest
        var missing = count
        if isKept {
            let day = BarStatistics.barTradeDate(of: earliest, schedule: schedule)
            let days = await keptDays(of: series, endingWith: day, count: count + candlesPerDay(key), schedule: schedule)
            guard isCurrent() else { return }
            let older = KeptCandles.bars(of: days, now: clock.now, schedule: schedule).prefix { $0.timestamp < earliest.timestamp }.suffix(count)
            if let first = older.first {
                if seriesStore.mergeOlderBars(Array(older), for: key, asOf: clock.now) { notifyChanged() }
                edge = first
                missing -= older.count
            }
        }
        guard missing > 0, historySilence == nil else { return }

        // One more than is missing: some brokers count the bar at the end, some do not, and the store drops what it has twice.
        let query = isKept && key.interval.isIntraday
            ? BarQuery.ending(at: edge.timestamp, durationTradingDays: daysHolding(missing, of: key, schedule: schedule))
            : BarQuery.ending(at: edge.timestamp, count: missing + 1)
        let older = MarketBarSeriesKey(contract: contract, interval: key.interval, extendedHours: key.extendedHours)
        guard let answer = (await log.attempt("ask") { try await ask(older, on: LiveBarLine(), query) }), isCurrent() else { return }
        let before = answer.bars.filter { $0.timestamp < edge.timestamp }
        if isKept, let answeredAt = seriesStore.answeredAt(for: key) {
            // The trade date that was cut off here is whole now.
            let day = BarStatistics.barTradeDate(of: edge, schedule: schedule)
            let rest = (seriesStore.reading(for: key).value ?? []).drop { $0.timestamp < edge.timestamp }
                .prefix { BarStatistics.barTradeDate(of: $0, schedule: schedule) == day }
            keep(
                BarAnswer(bars: before + rest, misses: answer.misses), answeredAt: answeredAt, startsWhole: false, of: series, schedule: schedule
            )
        }
        if seriesStore.mergeOlderBars(Array(before.suffix(missing)), for: key, asOf: clock.now) { notifyChanged() }
    }

    // MARK: - When the history does not answer

    nonisolated static let silence = BrokerError.gatewayError(code: 2_105, message: "The history of IBKR does not answer at the moment.")

    /// Whether the error says that nobody answers, and not that there is nothing to answer.
    nonisolated static func isSilence(_ error: BrokerError) -> Bool {
        guard case .gatewayError(let code, let message) = error else { return false }
        switch code {
        case 0: return message.contains("did not answer in time")
        case 162:
            return ["disconnect", "unavailable", "timed out", "timeout"].contains { message.localizedCaseInsensitiveContains($0) }
        case 2_103, 2_105: return true
        default: return false
        }
    }

    /// The bars of `key` did not come.
    func barsDidNotCome(_ error: BrokerError, key: MarketBarSeriesKey, count: Int) {
        guard connectionState.isConnected, Self.isSilence(error) else {
            let isLost = Self.saysNoConnection(error)
            if isLost || (!connectionState.isConnected && !seriesStore.reading(for: key).isReady) {
                // Also before the first connection (`G04`): the finished candles that are kept stand there, and their end comes with it.
                if !seriesStore.reading(for: key).isReady { seriesStore.storeSilence(isLost ? .notConnected : error, for: key) }
                // The broker has lost it again, and nobody has said so here yet (`A110`).
                if connectionState.isConnected { asksAgainLater(key, count: count) }
                return
            } else {
                seriesStore.storeFailure(error, for: key, preserveExistingReadyOnDisconnect: !connectionState.isConnected)
            }
            // It is refused, so the history answers: the others need not wait for this one (`A96`).
            if connectionState.isConnected, historySilence != nil, Self.isAnswerOfHistory(error) {
                historySilence?.waiting.removeAll { $0.key == key }
                historyCameBack(asked: key)
            }
            if connectionState.isConnected, Self.isRefusedForNow(error) { asksAgainLater(key, count: count) }
            return
        }
        seriesStore.storeSilence(Self.silence, for: key)
        log.write(.data, "history-silent", LogFields(contract: key.contract).with([
            "interval": key.interval, "tradeDate": key.tradeDate, "trials": historySilence?.trials ?? 0, "error": LogFields(error: error)
        ]))
        var silence = historySilence ?? HistorySilence(since: clock.now)
        silence.waiting.removeAll { $0.key == key }
        silence.waiting.append((key, count))
        historySilence = silence
        if silence.timer == nil { startTrials() }
    }

    /// Whether a question is on its way.
    func isAsking(_ genKey: String) -> Bool { activeTaskByGenerationKey[genKey] != nil }

    func startTrials() {
        historySilence?.timer = Task { @MainActor [weak self, clock] in
            while !Task.isCancelled, let trials = self?.historySilence?.trials {
                guard (try? await clock.sleep(seconds: HistorySilence.pause(afterTrials: trials))) != nil else { return }
                guard !Task.isCancelled, let trial = self?.tryHistoryAgain() else { return }
                await trial.value
            }
        }
    }

    /// The series that somebody looks at and that was asked for last asks for all.
    private func tryHistoryAgain() -> Task<Void, Never>? {
        guard isStarted, connectionState.isConnected, var silence = historySilence else { return nil }
        silence.waiting.removeAll { !isBarSeriesNeededNow($0.key) }
        // The farm is away and nobody has asked for anything: the first who does finds short pauses.
        if silence.waiting.isEmpty, historyFarm == .broken {
            silence.trials = 0
            historySilence = silence
            return Task {}
        }
        silence.trials += 1
        historySilence = silence
        log.write(.data, "history-trial", [
            "trial": silence.trials, "waiting": silence.waiting.count, "contract": silence.waiting.last?.key.contract.id,
            "nextIn": HistorySilence.pause(afterTrials: silence.trials)
        ])
        guard let next = silence.waiting.last else {
            endHistorySilence()
            return nil
        }
        fetchAgain(next.key, count: next.count, isTrial: true)
        return activeTaskByGenerationKey[Self.barsGenKey(for: next.key)]?.task
    }

    func fetchAgain(_ key: MarketBarSeriesKey, count: Int, isTrial: Bool = false) {
        guard let lease = barLeasesByKey[key] else { return }
        // Where no answer came, the broker has no reader of it.
        if lease.isLiveSubscribed, liveBarLines[key]?.isAsked == true { stopLiveBars(key) }
        fetchBarSeries(key: key, count: max(count, lease.requestedCount), isTrial: isTrial)
    }

    private func historyCameBack(asked: MarketBarSeriesKey) {
        log.write(.data, "history-answers-again", ["trials": historySilence?.trials ?? 0])
        let waiting = historySilence?.waiting ?? []
        endHistorySilence()
        // An answer weighs more than what was said of the farm.
        let wasAway = historyFarm == .broken
        if wasAway {
            historyFarm = .connected
            askScansAgain()
        }
        for one in waiting where one.key != asked && isBarSeriesNeededNow(one.key) { fetchAgain(one.key, count: one.count) }
        askHistoryQuestionsAgain()
        onHistoryBack?()
    }

    func endHistorySilence() {
        historySilence?.timer?.cancel()
        historySilence = nil
    }

    /// The Gateway says when it has lost the history farm and when it has it again.
    func historyFarmChanged(_ farms: [BrokerDataFarmStatus]) {
        // While there is no connection it is only remembered: its return tells (`takesHistoryFarmOfNow`).
        guard connectionState.isConnected, let farm = farms.historyFarm else { return }
        let before = historyFarm
        historyFarm = farm.connectivity
        if farm.connectivity != .broken { reportedHistoryFarm = nil }
        defer { if before == .broken, farm.connectivity != .broken { onHistoryBack?() } }
        if farm.connectivity == .broken {
            // An answer has come since this was said for the first time: only a new report counts.
            guard before != .connected || farm != reportedHistoryFarm else {
                historyFarm = before
                return
            }
            reportedHistoryFarm = farm
            beginSilenceOfFarm(farm.name)
        } else if let before, before != farm.connectivity, let silence = historySilence {
            // Every other change of the connection says again that the farm is there; the silence of a question weighs more than that.
            endHistorySilence()
            asksWhatTheFarmOwes(silence.waiting)
            askScansAgain()
            askHistoryQuestionsAgain()
            notifyChanged()
        }
    }
}

extension KeelStore {
    /// Paper and live look at the same market and share the candles; those of the simulated one lie in the folder of the sample day.
    nonisolated static func candleStore(on disk: DiskStore, clock: any KeelClock, isSimulated: Bool) -> CandleStore {
        CandleStore(diskStore: disk, source: isSimulated ? .simulated : .ibkr, clock: clock)
    }
}
