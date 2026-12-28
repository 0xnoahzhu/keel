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

    /// Whether the last of them was put together from candles of a day (`A205`).
    func endsWithDays(_ key: MarketBarSeriesKey) -> Bool { seriesStore.endsWithDays(key) }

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

    /// The week or month that runs is not kept, and the broker may be silent for hours: until it answers, the days that Keel has
    /// make it, so that a chart of months does not end a month before one of days (`A205`). They are shown only, never kept or compared.
    private func periodsFromDays(after last: Bar?, of key: MarketBarSeriesKey, schedule: SessionSchedule) async -> [Bar] {
        guard let last, key.interval == .week1 || key.interval == .month1 else { return [] }
        // What was on show before the silence reaches farther, and has the prices of the broker.
        if let shown = seriesStore.keptBars(for: key).last, shown.timestamp > last.timestamp { return [] }
        let missing = schedule.tradeDate(at: clock.now).calendarDays(from: TradeDate(easternCalendarDateOf: last.timestamp))
        guard missing > 0 else { return [] }
        let kept = await keptDays(
            of: CandleSeriesID(contract: key.contract, interval: .day1, extendedHours: false), endingWith: nil, count: missing + 1,
            schedule: schedule
        )
        var days = KeptCandles.bars(of: kept, now: clock.now, schedule: schedule)
        // The day that runs, and those that came a moment ago, are in the series of a chart of days.
        for isLive in [false, true] {
            let daily = MarketBarSeriesKey(contract: key.contract, interval: .day1, isLive: isLive)
            let there = seriesStore.reading(for: daily).value ?? seriesStore.keptBars(for: daily)
            guard let first = there.first, let end = there.last, end.timestamp > (days.last?.timestamp ?? .distantPast) else { continue }
            // Between two rows that do not touch a day may be missing.
            days = days.isEmpty || days.contains { $0.timestamp == first.timestamp } || first.timestamp < days[0].timestamp
                ? KeptCandles.joined(days, there) : there
        }
        return KeptCandles.periods(after: last, of: key.interval, from: days, schedule: schedule)
    }

    /// The bars of `key`: those that are kept, joined with the answer for the missing end. `nil` when nobody waits any more.
    func askForBars(
        _ key: MarketBarSeriesKey, count: Int, isTrial: Bool, line: LiveBarLine,
        requestedDays: Int? = nil, isCurrent: @MainActor () -> Bool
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
        let isExtendedIndex = key.contract.kind == .index && key.extendedHours && key.interval.isIntraday
        let wholeTail = wholeSuffix(of: kept, key: key, series: series)
        let wholeTailBars = wholeTail.count == kept.count
            ? keptBars
            : KeptCandles.bars(of: wholeTail, now: clock.now, schedule: schedule)

        if let day = key.tradeDate {
            let needsMultiDayIntraday = key.interval.isIntraday && count > candlesPerDay(key)
            // A finished day does not change, and of less than a day the broker gives this day only.
            let hasWholeDay = wholeTail.last?.tradeDate == day
            if wholeTailBars.count >= count || (key.interval.isIntraday && !needsMultiDayIntraday && hasWholeDay && !wholeTailBars.isEmpty) {
                return AnsweredBars(bars: Array(wholeTailBars.suffix(count)), answeredAt: clock.now)
            }
            if seriesStore.storeKept(keptBars, for: key) { notifyChanged() }
            if historySilence != nil, !isTrial { throw Self.silence }
            let query: BarQuery = needsMultiDayIntraday
                ? BarQuery.ending(
                    at: day.easternDate(minuteOfDay: TradeDate.rollMinuteET),
                    durationTradingDays: daysHolding(count, of: key, schedule: schedule)
                )
                : .tradeDay(day, count: count)
            let answer = try await ask(key, on: line, query)
            let now = clock.now
            if isExtendedIndex, answer.bars.isEmpty, !keptBars.isEmpty {
                return AnsweredBars(bars: Array(keptBars.suffix(count)), answeredAt: now)
            }
            let updatedSchedule = self.schedule(for: key.contract)
            let startsWhole = needsMultiDayIntraday
                ? indexStartsWhole(
                    answer.bars, requestedDays: query.durationTradingDays, kept: kept,
                    isExtendedIndex: isExtendedIndex, schedule: updatedSchedule
                ) || answer.bars.count < count
                : answer.bars.count < count
            await keep(
                answer, answeredAt: now, startsWhole: startsWhole, of: series,
                key: key, schedule: updatedSchedule, wait: isExtendedIndex
            )
            return AnsweredBars(bars: Array(KeptCandles.joined(wholeTailBars, answer.bars).suffix(count)), answeredAt: now)
        }

        let newerPeriods = await periodsFromDays(after: keptBars.last, of: key, schedule: schedule)
        guard isCurrent() else { return nil }
        if seriesStore.storeKept(keptBars + newerPeriods, madeOfDaysFrom: newerPeriods.first?.timestamp, for: key) { notifyChanged() }
        if historySilence != nil, !isTrial { throw Self.silence }

        let days = requestedDays ?? daysHolding(wanted, of: key, schedule: schedule)
        if let newest = wholeTail.last?.tradeDate {
            let reach = KeptCandles.reach(since: newest, interval: key.interval, now: clock.now, schedule: schedule)
            let isIntraday = key.interval.isIntraday
            let isLongEnough = isIntraday
                ? (requestedDays != nil ? wholeTail.count + reach >= days : (wholeTailBars.count >= wanted || wholeTail.count + reach >= days))
                : wholeTailBars.count + reach - KeptCandles.overlap > wanted
            if isLongEnough, isIntraday ? reach < days : reach < wanted {
                let answer = try await ask(
                    key, on: line, isIntraday ? BarQuery(durationTradingDays: reach) : .latest(count: reach), keepsUpToDate: !isRunning
                )
                isRunning = true
                // Whoever is gone keeps the answer all the same: it has cost a question.
                let now = clock.now
                if isExtendedIndex, answer.bars.isEmpty, !keptBars.isEmpty {
                    guard isCurrent() else { return nil }
                    return AnsweredBars(bars: Array(keptBars.suffix(wantedNow(wanted, key))), answeredAt: now)
                }
                let updatedSchedule = self.schedule(for: key.contract)
                switch KeptCandles.compare(wholeTail, with: answer.bars, schedule: updatedSchedule) {
                case .fits(let corrected):
                    await replace(
                        corrected, of: series, key: key, with: answer, answeredAt: now,
                        kept: wholeTail, schedule: updatedSchedule
                    )
                    guard isCurrent() else { return nil }
                    return AnsweredBars(bars: Array(KeptCandles.joined(wholeTailBars, answer.bars).suffix(wantedNow(wanted, key))), answeredAt: now)
                case .split:
                    await forgetEverything(of: key)
                case .doesNotFit:
                    if !isExtendedIndex {
                        keptDoNotFit(series, days: kept.count)
                        await log.attempt("forget candles") { try await candles.forget(kept.map(\.tradeDate), of: series) }
                    }
                }
                guard isCurrent() else { return nil }
            }
        }

        // The whole of it. A series that runs since the first question is not opened a second time.
        let answer = try await ask(
            key, on: line, key.interval.isIntraday ? BarQuery(durationTradingDays: days) : .latest(count: wanted), keepsUpToDate: !isRunning
        )
        let now = clock.now
        if isExtendedIndex, answer.bars.isEmpty, !keptBars.isEmpty {
            guard isCurrent() else { return nil }
            return AnsweredBars(bars: Array(keptBars.suffix(wantedNow(wanted, key))), answeredAt: now)
        }
        let updatedSchedule = self.schedule(for: key.contract)
        let wholeStart = indexStartsWhole(
            answer.bars, requestedDays: key.interval.isIntraday ? days : nil, kept: kept,
            isExtendedIndex: isExtendedIndex, schedule: updatedSchedule
        )
        var didKeep = false
        if !kept.isEmpty, !isRunning {
            switch KeptCandles.compare(kept, with: answer.bars, schedule: updatedSchedule) {
            case .fits(let corrected):
                await replace(
                    corrected, of: series, key: key, with: answer, answeredAt: now,
                    kept: kept, schedule: updatedSchedule, forceStartsWhole: wholeStart
                )
                didKeep = true
            case .split:
                await forgetEverything(of: key)
            case .doesNotFit:
                if !isExtendedIndex {
                    keptDoNotFit(series, days: kept.count)
                    await log.attempt("forget candles") { try await candles.forget(kept.map(\.tradeDate), of: series) }
                }
            }
        }
        if !didKeep {
            await keep(
                answer, answeredAt: now, startsWhole: wholeStart, of: series,
                key: key, schedule: updatedSchedule, wait: isExtendedIndex
            )
        }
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
        takenHistoryAnswered(asked: key)
        noteLateCandles(of: key.contract, answer.isDelayed)
        observeIndexExtendedHours(answer, key: key, query: query)
        return answer
    }

    /// True when `day` on disk counts as whole without asking the broker again.
    /// Stocks, ETFs, options, non-intraday series, and regular-hours series are untouched.
    /// An intraday extended-hours index day holding regular-only bars counts as not whole unless
    /// the index is proven regular-hours-only today or the broker already answered for this trade date with extended hours in this session.
    private func isKeptDayWhole(_ day: CandleDay, key: MarketBarSeriesKey, series: CandleSeriesID) -> Bool {
        guard key.contract.kind == .index, key.extendedHours, key.interval.isIntraday else { return true }
        if isProvenRegularHoursOnly(key.contract) { return true }
        if verifiedIndexDaysBySeries[series]?.contains(day.tradeDate) == true { return true }
        let regSchedule = SessionSchedule.usIndices
        return day.bars.contains { regSchedule.session(at: $0.timestamp) != .regular }
    }

    /// Contiguous newest suffix of `days` (returned oldest first) whose kept days are all whole.
    private func wholeSuffix(of days: [CandleDay], key: MarketBarSeriesKey, series: CandleSeriesID) -> [CandleDay] {
        guard key.contract.kind == .index, key.extendedHours, key.interval.isIntraday else { return days }
        var whole: [CandleDay] = []
        for day in days.reversed() {
            guard isKeptDayWhole(day, key: key, series: series) else { break }
            whole.append(day)
        }
        return whole.reversed()
    }

    /// Records finished trade dates answered by the broker for an extended-hours intraday index series in this session.
    private func markVerifiedIndexDays(_ days: [CandleDay], key: MarketBarSeriesKey, series: CandleSeriesID) {
        guard key.contract.kind == .index, key.extendedHours, key.interval.isIntraday, !days.isEmpty else { return }
        verifiedIndexDaysBySeries[series, default: []].formUnion(days.map(\.tradeDate))
    }

    /// True when the oldest trade date of an intraday extended-hours index answer is known to start whole
    /// (either fewer trading days came back than requested, or its first bar starts at or before what was kept on disk).
    private func indexStartsWhole(
        _ bars: [Bar], requestedDays: Int?, kept: [CandleDay], isExtendedIndex: Bool, schedule: SessionSchedule
    ) -> Bool {
        guard isExtendedIndex, let first = bars.first else { return false }
        if let requestedDays {
            let returnedDays = Set(bars.map { BarStatistics.barTradeDate(of: $0, schedule: schedule) }).count
            if returnedDays < requestedDays { return true }
        }
        let firstDay = BarStatistics.barTradeDate(of: first, schedule: schedule)
        return kept.first { $0.tradeDate == firstDay }?.bars.first.map { first.timestamp <= $0.timestamp } ?? false
    }

    /// Observes a whole, non-empty, non-error, non-cancelled intraday extended-hours answer for an index contract.
    /// Records `.hasExtended` as soon as any bar lies outside regular hours, or `.regularHoursOnly` only after a span
    /// covering at least one finished normal (non-half-day) trading day returns zero bars outside regular hours.
    private func observeIndexExtendedHours(_ answer: BarAnswer, key: MarketBarSeriesKey, query: BarQuery) {
        guard key.contract.kind == .index,
              key.extendedHours,
              key.interval.isIntraday,
              KeptCandles.keeps(key.interval),
              !answer.misses,
              !answer.bars.isEmpty,
              query.since == nil else {
            return
        }
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        let regSchedule = SessionSchedule.usIndices
        let extendedBars = answer.bars.filter { regSchedule.session(at: $0.timestamp) != .regular }
        if !extendedBars.isEmpty {
            let minutes = extendedBars.map { EasternWallTime(date: $0.timestamp).minuteOfDay }
            let earlyOpen = minutes.filter { $0 < regSchedule.defaultRegularOpenMinute }.min()
            let lateClose = minutes.filter { $0 >= regSchedule.defaultRegularCloseMinute }
                .map { min(TradeDate.rollMinuteET, $0 + max(1, (key.interval.durationSeconds ?? 60) / 60)) }
                .max()
            let existing = indexExtendedHoursByContractId[key.contract.id]
            let mergedPre: Int?
            let mergedExt: Int?
            if case .hasExtended(let day, let oldPre, let oldExt) = existing, day == today {
                mergedPre = [oldPre, earlyOpen].compactMap { $0 }.min()
                mergedExt = [oldExt, lateClose].compactMap { $0 }.max()
            } else {
                mergedPre = earlyOpen
                mergedExt = lateClose
            }
            let next = IndexExtendedHoursEvidence.hasExtended(tradeDate: today, preOpenMinute: mergedPre, extCloseMinute: mergedExt)
            if existing != next {
                indexExtendedHoursByContractId[key.contract.id] = next
                notifyChanged()
            }
            return
        }

        // All bars in this answer are inside regular hours. Never overwrite `.hasExtended` for today or extended ContractDetails.
        if case .hasExtended(let day, _, _) = indexExtendedHoursByContractId[key.contract.id], day == today {
            return
        }
        if facts(key.contract).value?.schedule.hasExtendedSessions == true {
            return
        }

        // Require at least one whole, finished, normal (non-half-day) trading day in the returned span.
        let parts = KeptCandles.byTradeDate(answer.bars, schedule: regSchedule)
        let normalWholeDayExists = parts.enumerated().contains { index, part in
            let day = part.day
            guard regSchedule.isTradingDay(day), !regSchedule.isHalfDay(day) else { return false }
            let dayFinished = KeptCandles.isFinished(day, interval: key.interval, at: clock.now, schedule: SessionSchedule.usEquities)
            guard dayFinished else { return false }
            if let end = query.endTimestamp, end < day.easternDate(minuteOfDay: TradeDate.rollMinuteET) {
                return false
            }
            if parts.count == 1, let maxCount = query.maxCount, answer.bars.count >= maxCount {
                return false
            }
            return index > 0 || query.maxCount == nil || answer.bars.count < (query.maxCount ?? .max)
        }
        guard normalWholeDayExists else { return }
        let next = IndexExtendedHoursEvidence.regularHoursOnly(tradeDate: today)
        if indexExtendedHoursByContractId[key.contract.id] != next {
            indexExtendedHoursByContractId[key.contract.id] = next
            notifyChanged()
        }
    }

    /// The candles of the last `days` trade dates for a reader that holds the series itself: the kept ones and the missing end (`G07`).
    func bars(ofDays days: Int, _ key: MarketBarSeriesKey) async throws -> [Bar]? {
        let isIntraday = key.interval.isIntraday
        let isExtendedIndex = key.contract.kind == .index && key.extendedHours && isIntraday
        // One day more: a Monday begins on Sunday, two hours early, and after a short day as many candles reach farther back.
        let perDay: Int
        if isExtendedIndex {
            let step = max(60, key.interval.durationSeconds ?? 82_800)
            perDay = max(candlesPerDay(key) + 4, 82_800 / step + 4)
        } else {
            perDay = candlesPerDay(key)
        }
        let count = isIntraday ? (days + 1) * perDay : days
        // The reader ends the running series itself, so nobody has to remember here that it was asked for.
        let line = LiveBarLine()
        let answer: AnsweredBars?
        do {
            answer = try await askForBars(
                key, count: count, isTrial: false, line: line,
                requestedDays: isExtendedIndex ? days + 2 : nil,
                isCurrent: { true }
            )
        } catch {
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
        let sched = schedule(for: key.contract)
        let seconds = sched.normalDayTradingSeconds(extendedHours: key.extendedHours)
        return max(1, seconds / max(60, key.interval.durationSeconds ?? seconds))
    }

    // MARK: - Keeping

    private func keep(
        _ answer: BarAnswer, answeredAt: Date, startsWhole: Bool, of series: CandleSeriesID,
        key: MarketBarSeriesKey? = nil, schedule: SessionSchedule, wait: Bool = false
    ) async {
        guard let candles, !answer.misses else { return }
        let days = KeptCandles.finishedDays(
            of: answer.bars, answeredAt: answeredAt, startsWhole: startsWhole, interval: series.interval, schedule: schedule
        )
        guard !days.isEmpty else { return }
        if let key { markVerifiedIndexDays(days, key: key, series: series) }
        if wait {
            await log.attempt("keep candles") { try await candles.keep(days, of: series) }
        } else {
            track { [log] in await log.attempt("keep candles") { try await candles.keep(days, of: series) } }
        }
    }

    /// Keeps what the answer has, and forgets a corrected trade date that it has only a part of.
    private func replace(
        _ corrected: [TradeDate], of series: CandleSeriesID, key: MarketBarSeriesKey, with answer: BarAnswer, answeredAt: Date,
        kept: [CandleDay], schedule: SessionSchedule, forceStartsWhole: Bool = false
    ) async {
        if !corrected.isEmpty {
            log.write(.data, "candles-corrected", [
                "contract": series.contractId, "interval": series.interval, "tradeDates": corrected
            ])
        }
        guard let first = answer.bars.first else { return }
        let isExtendedIndex = key.contract.kind == .index && key.extendedHours && key.interval.isIntraday
        let day = BarStatistics.barTradeDate(of: first, schedule: schedule)
        let startsWhole = forceStartsWhole || (kept.first { $0.tradeDate == day }?.bars.first.map { first.timestamp <= $0.timestamp } ?? false)
        if !isExtendedIndex, series.interval.isIntraday, corrected.contains(day), !startsWhole || answer.misses {
            await log.attempt("forget candles") { try await candles?.forget([day], of: series) }
        }
        await keep(
            answer, answeredAt: answeredAt, startsWhole: startsWhole, of: series,
            key: key, schedule: schedule, wait: isExtendedIndex
        )
    }

    private func keptDoNotFit(_ series: CandleSeriesID, days: Int) {
        log.write(.data, "candles-thrown-away", [
            "contract": series.contractId, "interval": series.interval, "days": days, "why": "they do not fit the answer"
        ])
    }

    /// The shares of a contract were split: what is known of its earlier prices is wrong in every series.
    private func forgetEverything(of key: MarketBarSeriesKey) async {
        log.write(.data, "candles-thrown-away", LogFields(contract: key.contract).with(["interval": key.interval, "why": "split"]))
        verifiedIndexDaysBySeries = verifiedIndexDaysBySeries.filter { $0.key.contractId != key.contract.id }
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
        !inFlightLoadOlderKeys.contains(key)
            && !seriesStore.hasReachedEarliestHistory(for: key)
            && seriesStore.olderRefusal(for: key) == nil
            && historySilence == nil
            && takenHistory.noOlderBefore.map { clock.now >= $0 } ?? true
    }

    /// True when `error` is IBKR's `162` "no data" reply (meaning history has ended before the first trading day).
    static func isNoData162(_ error: BrokerError) -> Bool {
        guard case .gatewayError(162, let message) = error else { return false }
        return message.localizedCaseInsensitiveContains("no data")
    }

    /// True when repeating the same older-bar request cannot yield a different answer (e.g. `321` invalid duration, `10314` invalid zone/time).
    static func isPermanentOlderBarRefusal(_ error: BrokerError) -> Bool {
        switch error {
        case .gatewayError(let code, let message):
            switch code {
            case 321, 322, 10_314, 200:
                return true
            case 420:
                return !message.localizedCaseInsensitiveContains("pacing violation")
            case 162:
                return !isSilence(error) && !isRefusedForNow(error) && !isNoData162(error)
            default:
                return false
            }
        case .unknownSymbol, .scopeViolation:
            return true
        default:
            return false
        }
    }

    /// Whether the oldest bar there is has come.
    func hasOldestBar(_ key: MarketBarSeriesKey) -> Bool { seriesStore.hasReachedEarliestHistory(for: key) }

    /// How many older candles one question brings at most. A screen of years is several hundred candles, each of them twelve months:
    /// nobody has prices of four hundred years, and IB refuses to look for them (`A205`). Twenty years are what a chart of months begins
    /// with; whoever goes on to the left asks for the next twenty.
    nonisolated static func olderAtOnce(_ interval: BarInterval) -> Int {
        switch interval {
        case .month1: 240
        case .week1: 1_040
        default: .max
        }
    }

    /// `count` bars from before `earliest`, or as many as come at once: the kept ones, and the rest from the broker.
    func bringOlderBars(before earliest: Bar, for key: MarketBarSeriesKey, count: Int, isCurrent: @MainActor () -> Bool) async {
        let count = min(count, Self.olderAtOnce(key.interval))
        let schedule = schedule(for: key.contract)
        let contract = symbolDirectory.knownContract(id: key.contract.id) ?? key.contract
        let series = CandleSeriesID(contract: contract, interval: key.interval, extendedHours: key.extendedHours)
        let isKept = candles != nil && KeptCandles.keeps(key.interval)
        let isExtendedIndex = contract.kind == .index && key.extendedHours && key.interval.isIntraday
        var edge = earliest
        var missing = count
        var keptDaysRead: [CandleDay] = []
        var fallbackOlder: [Bar] = []
        if isKept {
            let day = BarStatistics.barTradeDate(of: earliest, schedule: schedule)
            let days = await keptDays(of: series, endingWith: day, count: count + candlesPerDay(key), schedule: schedule)
            guard isCurrent() else { return }
            keptDaysRead = days
            let allOlder = KeptCandles.bars(of: days, now: clock.now, schedule: schedule).prefix { $0.timestamp < earliest.timestamp }
            fallbackOlder = Array(allOlder.suffix(count))
            let priorDays = days.filter { $0.bars.contains { $0.timestamp < earliest.timestamp } }
            let wholeOlderDays = wholeSuffix(of: priorDays, key: key, series: series)
            let older = KeptCandles.bars(of: wholeOlderDays, now: clock.now, schedule: schedule)
                .prefix { $0.timestamp < earliest.timestamp }
                .suffix(count)
            if let first = older.first {
                if seriesStore.mergeOlderBars(Array(older), for: key, asOf: clock.now) { notifyChanged() }
                edge = first
                missing -= older.count
            }
        }
        guard missing > 0 else { return }
        let fallbackRemainder = Array(fallbackOlder.filter { $0.timestamp < edge.timestamp }.suffix(missing))
        guard connectionState.isConnected, historySilence == nil else {
            if isExtendedIndex, !fallbackRemainder.isEmpty {
                if seriesStore.mergeOlderBars(fallbackRemainder, for: key, asOf: clock.now) { notifyChanged() }
            }
            return
        }

        // One more than is missing: some brokers count the bar at the end, some do not, and the store drops what it has twice.
        let query = isKept && key.interval.isIntraday
            ? BarQuery.ending(at: edge.timestamp, durationTradingDays: daysHolding(missing, of: key, schedule: schedule))
            : BarQuery.ending(at: edge.timestamp, count: missing + 1)
        let older = MarketBarSeriesKey(contract: contract, interval: key.interval, extendedHours: key.extendedHours)
        let answer: BarAnswer
        do {
            answer = try await ask(older, on: LiveBarLine(), query)
        } catch is CancellationError {
            return
        } catch {
            log.failed("ask", error)
            guard isCurrent() else { return }
            let brokerError = Self.asBrokerError(error)
            if Self.isTakenElsewhere(brokerError) { olderBarsWereTaken() }
            if isExtendedIndex, !fallbackRemainder.isEmpty {
                _ = seriesStore.mergeOlderBars(fallbackRemainder, for: key, asOf: clock.now)
                if Self.isPermanentOlderBarRefusal(brokerError) {
                    seriesStore.recordOlderRefusal(brokerError, at: edge.timestamp, for: key)
                }
                notifyChanged()
                return
            }
            if Self.isNoData162(brokerError) {
                seriesStore.markReachedEarliestHistory(for: key)
                notifyChanged()
            } else if Self.isPermanentOlderBarRefusal(brokerError) {
                seriesStore.recordOlderRefusal(brokerError, at: edge.timestamp, for: key)
                notifyChanged()
            }
            return
        }
        guard isCurrent() else { return }
        let updatedSchedule = self.schedule(for: key.contract)
        let before = KeptCandles.before(edge, in: answer.bars, interval: key.interval)
        if isExtendedIndex, before.isEmpty, !fallbackRemainder.isEmpty {
            if seriesStore.mergeOlderBars(fallbackRemainder, for: key, asOf: clock.now) { notifyChanged() }
            return
        }
        if isKept, let answeredAt = seriesStore.answeredAt(for: key) {
            // The trade date that was cut off here is whole now.
            let day = BarStatistics.barTradeDate(of: edge, schedule: updatedSchedule)
            let rest = (seriesStore.reading(for: key).value ?? []).drop { $0.timestamp < edge.timestamp }
                .prefix { BarStatistics.barTradeDate(of: $0, schedule: updatedSchedule) == day }
            let startsWhole = indexStartsWhole(
                before, requestedDays: query.durationTradingDays, kept: keptDaysRead,
                isExtendedIndex: isExtendedIndex, schedule: updatedSchedule
            )
            await keep(
                BarAnswer(bars: before + rest, misses: answer.misses), answeredAt: answeredAt, startsWhole: startsWhole,
                of: series, key: key, schedule: updatedSchedule, wait: isExtendedIndex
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
        case 0: return error == .noAnswerInTime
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
            } else if Self.isTakenElsewhere(error) {
                barsWereTaken(error, key: key, count: count)
            } else if key.contract.kind == .index, key.extendedHours,
                      !seriesStore.reading(for: key).isReady, !seriesStore.keptBars(for: key).isEmpty {
                // Keep kept candles on show when an extended-hours index request is refused.
                seriesStore.storeSilence(error, for: key)
            } else {
                seriesStore.storeFailure(error, for: key, preserveExistingReadyOnDisconnect: !connectionState.isConnected)
            }
            // It is refused, so the history answers: the others need not wait for this one (`A96`).
            if connectionState.isConnected, historySilence != nil, Self.isAnswerOfHistory(error) {
                historySilence?.waiting.removeAll { $0.key == key }
                historyCameBack(asked: key)
            }
            if connectionState.isConnected, Self.isRefusedForNow(error), !Self.isTakenElsewhere(error) { asksAgainLater(key, count: count) }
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
