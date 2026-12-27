import Foundation
import KeelDomain

// Candles are asked for once (`PLAN.md` `A100`): a running series stays open for some minutes after its page was left, after an outage
// only the gap is asked for, and a replay of today reads the candles that are there.

/// What is known about the candles of a series beside the candles.
struct HeldBars {
    /// Up to here the broker itself has told them. What came later was put together from prices, or is missing.
    var until: Date
    /// For so many candles it was asked.
    var count: Int
    /// Since then nobody has followed the prices for a series without a line of its own.
    var brokenAt: Date?
}

extension MarketHub {
    // MARK: - What Is Held

    /// The answer has come and is in the store.
    func holdBars(_ key: MarketBarSeriesKey, answeredAt: Date, count: Int) {
        heldBars[key] = HeldBars(until: answeredAt, count: count)
    }

    /// A running series ends here; its candles stay in the store.
    func holdRunningBars(_ key: MarketBarSeriesKey, until moment: Date) {
        guard key.isLive, seriesStore.reading(for: key).isReady, heldBars[key] != nil else { return }
        heldBars[key]?.until = moment
    }

    /// Nobody follows the prices for `key` from here on.
    func breakBars(_ key: MarketBarSeriesKey, at moment: Date) {
        guard !key.isLive, key.tradeDate == nil, heldBars[key]?.brokenAt == nil else { return }
        heldBars[key]?.brokenAt = moment
    }

    /// Whether as many candles are there as somebody wants, or as many as there are.
    func holdsBars(_ key: MarketBarSeriesKey, _ count: Int) -> Bool {
        guard let held = heldBars[key] else { return false }
        return held.count >= count || seriesStore.cachedBarCount(for: key) >= count || seriesStore.hasReachedEarliestHistory(for: key)
    }

    /// Whether a series that is there and up to date lacks nothing but older candles (`REH-T19`).
    func growsBack(_ key: MarketBarSeriesKey) -> Bool {
        connectionState.isConnected && key.tradeDate == nil && historySilence == nil && !isBehind(key)
            && seriesStore.olderRefusal(for: key) == nil
            && seriesStore.cachedBarCount(for: key) > 0 && (!key.isLive || barLeasesByKey[key]?.isLiveSubscribed == true)
    }

    /// Asks for the older candles only. When they do not come, the whole series is asked for as before, which is tried again by itself.
    func growBack(_ key: MarketBarSeriesKey, to count: Int) {
        guard growingBars.insert(key).inserted else { return }
        let had = seriesStore.cachedBarCount(for: key)
        loadOlder(key, count: count - had)
        let question = activeTaskByGenerationKey["older|" + Self.barsGenKey(for: key)]?.task
        track { [weak self] in
            await question?.value
            self?.growingBars.remove(key)
            // Whoever waited for all of them looks again, also when no older ones came.
            defer { self?.notifyChanged() }
            guard let self, let lease = barLeasesByKey[key], lease.graceTask == nil, !isFetchingBars(key), connectionState.isConnected,
                  !seriesStore.hasReachedEarliestHistory(for: key), seriesStore.olderRefusal(for: key) == nil else { return }
            let has = seriesStore.cachedBarCount(for: key)
            guard has < lease.requestedCount else { return }
            if has > had, growsBack(key) { return growBack(key, to: lease.requestedCount) }
            if lease.isLiveSubscribed { stopLiveBars(key) }
            fetchBarSeries(key: key, count: lease.requestedCount)
        }
    }

    /// Whether the candles of a series without a line lack something. One that was left within a candle and wanted again within the same
    /// one lacks nothing: the price goes on in it.
    func isBehind(_ key: MarketBarSeriesKey) -> Bool {
        guard let held = heldBars[key], seriesStore.reading(for: key).isReady else { return true }
        let now = clock.now
        let schedule = schedule(for: key.contract)
        if let day = key.tradeDate {
            // Of a day that was still running then, the end is missing. While it runs, a replay needs no more than its moment.
            guard day == schedule.tradeDate(at: now) else { return schedule.tradeDate(at: held.until) <= day }
            return (replayOfToday ?? now) > held.until
        }
        guard let brokenAt = held.brokenAt else { return false }
        guard key.interval.isIntraday, let length = key.interval.durationSeconds.map(TimeInterval.init) else {
            return schedule.tradeDate(at: brokenAt) != schedule.tradeDate(at: now)
        }
        return floor(brokenAt.timeIntervalSince1970 / length) != floor(now.timeIntervalSince1970 / length)
    }

    /// Whether a series without a line that comes back into sight can be shown as it is. Its prices are followed from here on.
    func comesBackWhole(_ key: MarketBarSeriesKey, count: Int) -> Bool {
        guard !key.isLive, holdsBars(key, count), !isBehind(key) else { return false }
        heldBars[key]?.brokenAt = nil
        return true
    }

    // MARK: - Only the Gap

    enum GapAnswer {
        case joined(AnsweredBars)
        /// The answer does not go on where the candles end: the whole series is asked for.
        case doesNotFit
        /// Nobody waits any more.
        case notWanted
        /// There is nothing to go on from.
        case notAsked
    }

    /// Asks for the candles since the last one that is surely finished, and joins them. Within one trade date and some hours only: over
    /// the end of a day the kept candles do it (`A43`).
    func askForGap(
        _ key: MarketBarSeriesKey, count: Int, isTrial: Bool, line: LiveBarLine, isCurrent: @MainActor () -> Bool
    ) async throws -> GapAnswer {
        let now = clock.now
        let schedule = schedule(for: key.contract)
        // Another place may have held the same candles, with a line or without one.
        let twin = MarketBarSeriesKey(
            contract: key.contract, interval: key.interval, extendedHours: key.extendedHours, isLive: !key.isLive, tradeDate: key.tradeDate
        )
        let source = heldBars[key] == nil && seriesStore.reading(for: twin).isReady ? twin : key
        let bars = seriesStore.reading(for: source).value ?? seriesStore.keptBars(for: source)
        guard key.interval.isIntraday, let length = key.interval.durationSeconds, (5...1_800).contains(length),
              let held = heldBars[source], held.count >= count || bars.count >= count,
              // The last update of a candle can come a few seconds after its end.
              let place = bars.lastIndex(where: { $0.timestamp.addingTimeInterval(TimeInterval(length) + 30) <= held.until })
        else { return .notAsked }
        let anchor = bars[place]
        let day = BarStatistics.barTradeDate(of: anchor, schedule: schedule)
        guard day == schedule.tradeDate(at: now), key.tradeDate.map({ $0 == day }) ?? true, now.timeIntervalSince(anchor.timestamp) <= 21_600
        else { return .notAsked }
        if historySilence != nil, !isTrial { throw Self.silence }
        let answer = try await ask(key, on: line, .since(anchor.timestamp)).bars
        guard isCurrent() else { return .notWanted }
        guard let first = answer.firstIndex(where: { $0.timestamp == anchor.timestamp }),
              abs(answer[first].close - anchor.close) <= abs(anchor.close) * 0.02 else { return .doesNotFit }
        return .joined(AnsweredBars(bars: Array(bars[..<place] + answer[first...]), answeredAt: clock.now))
    }

    // MARK: - Running Series That Nobody Sees

    /// How long a series is held after the last surface has left it. One that runs costs nothing more while it runs, and to open it again
    /// would be a question.
    func graceOfBars(_ lease: BarLease) -> TimeInterval {
        // What only waits for its turn has cost nothing yet: it is taken back at once.
        if barAttention[lease.key]?.onlyWaits == true { return 0 }
        // Its answer on the way is paid for as well: whoever comes back finds it (`REH-R9`).
        let isRunning = lease.isLiveSubscribed && (seriesStore.reading(for: lease.key).isReady || barAttention[lease.key]?.hasLeft == true)
        return isRunning ? configuration.runningGraceSeconds : configuration.releaseGraceSeconds
    }

    /// The lines of running series that nobody sees any more. A quote that needs a line gets one of theirs.
    var linesOfKeptSeries: Int {
        var needed: Set<MarketBarSeriesKey> = []
        for case .bars(let key, _) in needsBySurface.values.joined() where key.isLive { needed.insert(key) }
        return barLeasesByKey.values.count { $0.isLiveSubscribed && !needed.contains($0.key) }
    }

    /// Ends the oldest of the running series that nobody sees, as many as there are too many: IB's older documentation allows 50 open
    /// questions for history, and nobody knows for sure whether a running series counts as a market data line. So it never costs a
    /// quote its line. Returns what whoever needs a line has to wait for.
    func endKeptSeries(quotes: Int = 0, all: Bool = false) -> [Task<Void, Never>] {
        var needed: Set<MarketBarSeriesKey> = []
        for surface in activeSurfaces { for case .bars(let key, _) in needs(for: surface) where key.isLive { needed.insert(key) } }
        let kept = barLeasesByKey.values.filter { $0.isLiveSubscribed && !needed.contains($0.key) }
            .sorted { ($0.leftAt ?? .distantFuture, $0.key.contract.id) < ($1.leftAt ?? .distantFuture, $1.key.contract.id) }
        guard !kept.isEmpty else { return [] }
        let open = needed.count + kept.count + linesOfAlertBars
        let surplus = max(open - configuration.maxRunningSeries, open + quotes - marketDataLinesLimit * 9 / 10)
        return kept.prefix(all || contractIdsWithoutLine[.quote]?.isEmpty == false ? kept.count : max(0, surplus)).map { lease in
            lease.graceTask?.cancel()
            barLeasesByKey[lease.key] = nil
            holdRunningBars(lease.key, until: clock.now)
            // Its question can stay without an answer for a minute, and whoever needs the line would wait with it (`A110`).
            let genKey = Self.barsGenKey(for: lease.key)
            let question = activeTaskByGenerationKey[genKey]?.task
            cancelGenerationTask(for: genKey)
            let end = stopLiveBars(lease.key, after: question)
            leaveBarQuestion(lease.key)
            return end
        }
    }

    // MARK: - Running Through a List

    /// Whoever runs through a list with the arrow keys wants the candles of the last symbol only (`REH-T16`): each change of symbol
    /// waits a third of a second before it asks, and is taken back when the next one comes. What Keel holds is there meanwhile.
    func pauseBeforeAsking(for contractId: String, at now: Date) -> TimeInterval {
        let wantsIt = [MarketSurface.tradeChart, .peek].contains { surface in
            needs(for: surface).contains { if case .bars(let wanted, _) = $0 { wanted.contract.id == contractId } else { false } }
        } || isInDetails(contractId)
        guard wantsIt else { return 0 }
        let before = lastSymbolInFront
        if before?.contractId != contractId { lastSymbolInFront = (contractId, now, before != nil) }
        // The first one after the start follows nobody.
        guard let changed = lastSymbolInFront, changed.isChange else { return 0 }
        return max(0, configuration.symbolPauseSeconds - now.timeIntervalSince(changed.at))
    }

    /// The pause before a question. It throws when nobody wants the answer any more.
    func waits(_ pause: TimeInterval, _ attention: BrokerAttention?) async throws {
        guard pause > 0 else { return }
        // It waits for its turn: whoever leaves now takes it back.
        attention?.waits()
        let id = UUID()
        endsOfPauses[id] = clock.now.addingTimeInterval(pause)
        resumeSettledWaitersIfIdle()
        defer {
            endsOfPauses[id] = nil
            attention?.endsWait(hasLeft: false)
        }
        try await clock.sleep(seconds: pause)
    }

    // MARK: - After an Outage

    /// The connection is gone. What was in sight is asked for its gap when it is back; what nobody saw, when it comes into sight.
    /// `requests`: the questions that were on their way when it went.
    func leaveBarsBehind(_ requests: [String: Task<Void, Never>]) {
        let lostAt = if case .reconnecting(let lostAt, _) = connectionState { min(lostAt, clock.now) } else { clock.now }
        for (key, var lease) in barLeasesByKey {
            // The broker counts the readers of a running series, and the one after the outage counts anew.
            if lease.isLiveSubscribed {
                holdRunningBars(key, until: lostAt)
                stopLiveBars(lease.key, after: requests[Self.barsGenKey(for: key)])
            }
            breakBars(key, at: lostAt)
            lease.isLiveSubscribed = false
            if lease.leftAt != nil {
                lease.graceTask?.cancel()
                barLeasesByKey[key] = nil
            } else {
                barLeasesByKey[key] = lease
            }
        }
    }

    /// Whether the broker has a reader for a running series that was asked for after the loss, or its question is on its way: the loss
    /// has struck out every line of before (`leaveBarsBehind`).
    func runsSinceTheOutage(_ key: MarketBarSeriesKey) -> Bool {
        activeTaskByGenerationKey[Self.barsGenKey(for: key)] != nil || liveBarLines[key]?.isAsked == true
    }

    /// Whether the candles of what is out of sight still wait after an outage: one short interruption after the other would ask for
    /// them each time, and the ceiling is used up before anybody has looked at them.
    func waitsForCalm(_ key: MarketBarSeriesKey, rank: BrokerAttention.Rank?) -> Bool {
        guard let calmAt, clock.now < calmAt, rank == .outOfSight else { return false }
        return seriesStore.reading(for: key).isReady
    }

    func waitForCalm() {
        let calm = clock.now.addingTimeInterval(configuration.calmSeconds)
        calmAt = calm
        calmTask?.cancel()
        calmTask = Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(until: calm)) != nil, let self, self.isStarted, self.calmAt == calm else { return }
            self.calmAt = nil
            if self.connectionState.isConnected { self.reconcileBars(forceAfterReconnect: false) }
        }
    }

    // MARK: - A Replay of Today

    /// The moment of today that is replayed; `nil` when none is. The live series stay open meanwhile, and the candles of today are asked
    /// for only as far as the moment needs them.
    func replayStands(at moment: Date?) {
        replayOfToday = moment
        guard moment != nil, isStarted, connectionState.isConnected else { return }
        for (key, lease) in barLeasesByKey
        where key.tradeDate != nil && lease.leftAt == nil && !isFetchingBars(key) && seriesStore.reading(for: key).isReady && isBehind(key) {
            fetchBarSeries(key: key, count: lease.requestedCount)
        }
    }

    // MARK: - When Keel Itself Waits

    /// A wait that is over in so many seconds is told in seconds.
    nonisolated static let countedSeconds = 120.0

    /// The question for a series waits for Keel's own ceiling, or does not any more: whoever shows the series says so, and the seconds
    /// go on while nothing else changes on the screen.
    func waitChanged() {
        notifyChanged()
        guard waitTask == nil, barAttention.values.contains(where: { $0.waitsUntil != nil }) else { return }
        waitTask = Task { @MainActor [weak self, clock] in
            while (try? await clock.sleep(seconds: 5)) != nil, let self, self.isStarted {
                let left = self.barAttention.values.compactMap { $0.rank == .outOfSight ? nil : $0.waitsUntil?.timeIntervalSince(clock.now) }
                    .filter { $0 > -5 }
                guard !left.isEmpty else { break }
                if left.contains(where: { $0 <= Self.countedSeconds + 5 }) { self.notifyChanged() }
            }
            self?.waitTask = nil
        }
    }

    /// About when the question for `key` leaves, when Keel holds it back because it has asked for as many candles as it may in ten
    /// minutes; `nil` when it does not wait for that.
    func barsWaitUntil(_ key: MarketBarSeriesKey) -> Date? {
        guard isFetchingBars(key), let until = barAttention[key]?.waitsUntil, until > clock.now else { return nil }
        return until
    }
}

extension KeelStore {
    /// Why candles are missing when Keel holds its question back, and until about when; `nil` when it does not.
    func keelWaitsNote(_ key: MarketBarSeriesKey, lastBar: Bar? = nil) -> String? {
        guard let until = market.barsWaitUntil(key) else { return nil }
        return localizer.keelWaits(
            until: until, now: clock.now,
            lastDay: lastBar.map { chartDayLabel(BarStatistics.barTradeDate(of: $0, schedule: .usEquities)) }
        )
    }
}

extension Localizer {
    /// That Keel waits, for which limit and how long: the seconds of the last two minutes, the time of day of a longer wait.
    func keelWaits(until: Date, now: Date, lastDay: String? = nil) -> String {
        let left = until.timeIntervalSince(now)
        let isSoon = left <= MarketHub.countedSeconds
        let when = isSoon ? "\(max(5, Int((left / 5).rounded(.up)) * 5))" : formattedTime(of: until, relativeTo: clock.wallTime(of: now).date)
        let key = isSoon ? "Seconds" : ""
        guard let lastDay else { return format("history.keelWaits\(key)", when) }
        return format("history.keelWaitsUntil\(key)", lastDay, when)
    }
}
