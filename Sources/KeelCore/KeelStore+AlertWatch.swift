import Foundation
import KeelDomain
import KeelStorage

/// What the store knows about its own watching: which numbers are of now, and since when nothing was watched (`PLAN.md` A37).
struct AlertWatching {
    /// A stretch in which nothing was watched: Keel was closed or the Mac slept, or the connection was down.
    struct Gap: Equatable {
        var start: Date
        var isOutage: Bool
    }

    /// The contracts whose quote came on the line that is open now. The others stay on screen, but no alert is measured on them.
    var contractsWithLiveQuote: Set<String> = []
    /// Those of before the outage: IB keeps the lines when only its own servers were away, and then repeats no number.
    var contractsBeforeOutage: Set<String> = []
    var hasLiveAccount = false
    var hasLiveDayPnL = false
    var hasLivePositions = false
    /// The positions the account had at some moment of this run.
    var positionsSeen: Set<String> = []
    /// What has not been searched for missed alerts yet.
    var gap: Gap?
    var search: Task<Void, Never>?
    var clockTask: Task<Void, Never>?
    var lastTradeDate: TradeDate?
    var lastSaved: Date?

    mutating func lineWasLost() {
        contractsBeforeOutage.formUnion(contractsWithLiveQuote)
        contractsWithLiveQuote = []
        (hasLiveAccount, hasLiveDayPnL, hasLivePositions) = (false, false, false)
    }
}

extension KeelStore {
    /// `data/alerts-watched.json`: until when alerts were watched.
    private struct WatchedUntil: Codable {
        let date: Date
    }

    var watchedFileURL: URL {
        diskStore.dataDirectory.appendingPathComponent("alerts-watched.json", isDirectory: false)
    }

    // MARK: - Gaps

    /// The alerts of the last run have no side: nobody watched since.
    func resumeAlertWatch() async {
        changeAlertEngine { $0 = $0.forgettingSides() }
        let watched = await log.attempt("read a file") { try await diskStore.readJSON(WatchedUntil.self, at: watchedFileURL) }
        if let date = watched?.date, date < clock.now {
            alertWatch.gap = AlertWatching.Gap(start: date, isOutage: false)
        }
        guard connectionState.isConnected else { return }
        alertWatch.hasLiveAccount = liveAccount != nil
        positionsCame()
        searchForMissedAlerts()
    }

    func alertWatchWasInterrupted(at lostAt: Date) {
        alertWatch.lineWasLost()
        alertWatch.search?.cancel()
        if alertWatch.gap == nil { alertWatch.gap = AlertWatching.Gap(start: lostAt, isOutage: true) }
    }

    func quoteWasReleased(_ contractId: String) {
        alertWatch.contractsWithLiveQuote.remove(contractId)
        alertWatch.contractsBeforeOutage.remove(contractId)
    }

    /// The end of an outage: what IB has not said again is as it was, if the lines were kept.
    func alertLinesAreOpen(kept: Bool) {
        if kept { alertWatch.contractsWithLiveQuote.formUnion(alertWatch.contractsBeforeOutage) }
        alertWatch.contractsBeforeOutage = []
    }

    /// Nothing is measured here: the numbers in the store are still those from before the outage.
    func alertWatchCameBack() {
        let now = clock.now
        changeAlertEngine { $0 = $0.connectionCameBack(at: now) }
        searchForMissedAlerts()
    }

    /// The Mac is about to sleep: alerts are watched until here.
    public func macWillSleep() async {
        if alertWatch.gap == nil { alertWatch.gap = AlertWatching.Gap(start: clock.now, isOutage: false) }
        await saveWatchedUntil()
    }

    /// What happened while the Mac slept is told like what happened while Keel was closed.
    public func macDidWake() {
        guard isStarted else { return }
        let start = alertWatch.gap?.start ?? clock.now
        alertWatch.gap = AlertWatching.Gap(start: start, isOutage: false)
        alertWatch.contractsWithLiveQuote = []
        changeAlertEngine { $0 = $0.forgettingSides() }
        if connectionState.isConnected { searchForMissedAlerts() }
    }

    func saveWatchedUntil() async {
        guard !alertEngineState.rules.isEmpty else { return }
        alertWatch.lastSaved = clock.now
        await log.attempt("write a file") { try await diskStore.writeJSON(WatchedUntil(date: alertWatch.gap?.start ?? clock.now), to: watchedFileURL) }
    }

    func stopAlertWatch() async {
        // Without a connection nothing was watched: what was missed still begins where the last run ended.
        if !isAwaitingFirstConnection { await saveWatchedUntil() }
        alertWatch.search?.cancel()
        stopAlertClock()
        alertWatch = AlertWatching()
    }

    // MARK: - The Clock

    /// Reminders, the end of a bar, the minutes of a fast move and the change of the day come without a message of the broker.
    func startAlertClock() {
        guard alertWatch.clockTask == nil else { return }
        let clock = clock
        alertWatch.clockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(for: .seconds(5)) } catch { return }
                guard !Task.isCancelled, let self else { return }
                await self.alertClockTicked()
            }
        }
    }

    func stopAlertClock() {
        alertWatch.clockTask?.cancel()
        alertWatch.clockTask = nil
    }

    func alertClockTicked() async {
        guard isStarted, connectionState.isConnected else { return }
        let now = clock.now
        let day = SessionSchedule.usEquities.tradeDate(at: now)
        let isNewDay = alertWatch.lastTradeDate.map { $0 != day } ?? false
        alertWatch.lastTradeDate = day
        if isNewDay || alertEngineState.rules.contains(where: { $0.isEnabled && AlertEvaluator.dependsOnClock($0.condition.kind) }),
           await runLiveAlertEvaluation() {
            tradingDidChange()
        }
        if isNewDay || optionRiskWatch.isDue, await lookAtOptionRisks() { tradingDidChange() }
        if alertWatch.lastSaved.map({ now.timeIntervalSince($0) >= 60 }) ?? true {
            await saveWatchedUntil()
        }
    }

    /// Reset Keel ended the connection: what the alerts knew of the market goes, and they are watched until here. The clock goes
    /// on, it belongs to the bell.
    func restartAlertWatch() async {
        await saveWatchedUntil()
        alertWatch.search?.cancel()
        alertWatch = AlertWatching(clockTask: alertWatch.clockTask)
    }

    // MARK: - What Was Missed (`ALERTS.md` Section 5)

    /// Reads the one-minute bars of the gap for the symbols with alerts and tells in one silent entry what was crossed.
    func searchForMissedAlerts() {
        alertWatch.search?.cancel()
        guard isStarted || connectionState.isConnected, let gap = alertWatch.gap else { return }
        guard alertEngineState.rules.contains(where: \.isEnabled) else {
            alertWatch.gap = nil
            return
        }
        let now = clock.now
        changeAlertEngine { $0 = $0.waitingForDayBars(at: now, ofRunningToo: !gap.isOutage) }
        alertWatch.search = Task { @MainActor [weak self] in
            await self?.search(gap, until: now)
        }
    }

    private func search(_ gap: AlertWatching.Gap, until end: Date) async {
        let isWanted = gap.isOutage || settings.alertConfiguration.scanMissedWhileClosed
        let rules = alertEngineState.rules.filter(\.isEnabled)
        let symbols = Set(rules.filter {
            AlertEvaluator.measuresDayExtreme($0.condition.kind) || (isWanted && MissedAlertScanner.readsBars(of: $0.condition.kind))
        }.compactMap(\.subject.underlyingSymbol))
        let calendar = SessionSchedule.usEquities
        var (first, days) = (calendar.tradeDate(at: gap.start), 1)
        let last = calendar.tradeDate(at: end)
        while first < last, days < 10 {
            first = calendar.nextTradingDay(after: first)
            days += 1
        }
        let bars = await alertBars(of: symbols, interval: .minute1, query: .ending(at: end, durationTradingDays: days))
        guard !Task.isCancelled else { return }
        changeAlertEngine { $0 = $0.learningDayExtremes(from: bars, at: end) }

        if isWanted {
            let measuredOnClose = Set(rules.filter { MissedAlertScanner.needsPreviousClose($0.condition.kind) }
                .compactMap(\.subject.underlyingSymbol))
            let daily = await alertBars(of: measuredOnClose, interval: .day1, query: .dailyHistory(days: days + 5))
            guard !Task.isCancelled else { return }
            await tellMissedAlerts(in: gap, until: end, bars: bars, previousCloses: daily.mapValues(Self.previousCloses))
            guard !Task.isCancelled else { return }
        }
        alertWatch.gap = nil
        alertWatch.search = nil
        await saveWatchedUntil()
    }

    private func tellMissedAlerts(
        in gap: AlertWatching.Gap, until end: Date, bars: [String: [Bar]], previousCloses: [String: [TradeDate: Double]]
    ) async {
        // What an alert on a position missed belongs to its account, the rest to nobody: two entries, when both have something.
        await tellMissedAlerts(ofAccount: nil, in: gap, until: end, bars: bars, previousCloses: previousCloses)
        guard let account = shownAccount, !Task.isCancelled else { return }
        await tellMissedAlerts(ofAccount: account, in: gap, until: end, bars: bars, previousCloses: previousCloses)
    }

    private func tellMissedAlerts(
        ofAccount account: AccountNumber?, in gap: AlertWatching.Gap, until end: Date, bars: [String: [Bar]],
        previousCloses: [String: [TradeDate: Double]]
    ) async {
        let rules = alertEngineState.rules.filter { rule in
            // What has sounded since is not missed.
            rule.belongsToAccount == (account != nil) && rule.isEnabled && !(rule.lastSound.map { $0.timestamp >= end } ?? false)
        }
        let positions = Dictionary(livePositions.map { ($0.id, $0) }) { first, _ in first }
        let result = gap.isOutage
            ? MissedAlertScanner.scanOutageGap(
                rules: rules, lostAt: gap.start, restoredAt: end, oneMinuteBarsBySymbol: bars,
                previousCloseBySymbolAndTradeDate: previousCloses, positionsById: positions
            )
            : MissedAlertScanner.scanClosedGap(
                rules: rules, closedAt: gap.start, openedAt: end, oneMinuteBarsBySymbol: bars,
                previousCloseBySymbolAndTradeDate: previousCloses, positionsById: positions
            )
        guard let entry = result.silentSummaryNotification.map({ account == nil ? $0 : $0.named("\($0.id)-account") }) else { return }
        if !gap.isOutage {
            changeAlertEngine { $0 = $0.notingMissed(in: result) }
            await log.attempt("save alerts") { try await saveAlertRules() }
        }
        if settings.channels(for: .priceAlert).inKeel {
            await log.attempt("keep a notification") {
                try await notificationStore.append(entry, of: account.map(DataOwner.account) ?? .everyone, asOf: clock.now)
            }
        }
        await refreshNotificationsAndUndoState()
        tradingDidChange()
    }

    /// Bars of the symbols, three questions at a time: the charts share the same allowance. A symbol IB does not answer for has none.
    private func alertBars(of symbols: Set<String>, interval: BarInterval, query: BarQuery) async -> [String: [Bar]] {
        var waiting = symbols.sorted().map { ($0, equityOrIndexContract(forSymbol: $0)) }[...]
        var found = Dictionary(uniqueKeysWithValues: symbols.map { ($0, [Bar]()) })
        await withTaskGroup(of: (String, [Bar]).self) { [broker] group in
            func askNext() {
                while let (symbol, contract) = waiting.popFirst() {
                    guard let contract else { continue }
                    group.addTask {
                        let bars = try? await broker.bars(
                            contract: contract, interval: interval, query: query, extendedHours: interval != .day1, keepUpToDate: false
                        )
                        return (symbol, bars ?? [])
                    }
                    return
                }
            }
            for _ in 0..<3 { askNext() }
            while let (symbol, bars) = await group.next() {
                found[symbol] = bars
                askNext()
            }
        }
        return found
    }

    /// The close each trade date is measured from: that of the daily bar before it.
    private static func previousCloses(of daily: [Bar]) -> [TradeDate: Double] {
        let sorted = daily.sorted { $0.timestamp < $1.timestamp }
        var closes: [TradeDate: Double] = [:]
        for (index, bar) in sorted.enumerated() {
            let day = TradeDate(easternCalendarDateOf: bar.timestamp)
            if index > 0 { closes[day] = sorted[index - 1].close }
            closes[SessionSchedule.usEquities.nextTradingDay(after: day)] = bar.close
        }
        return closes
    }

    // MARK: - Positions and Contracts That Are Gone

    func positionsCame() {
        alertWatch.hasLivePositions = connectionState.isConnected
        alertWatch.positionsSeen.formUnion(livePositions.map(\.id))
        anotherMac.positionsCame()
    }

    /// The positions of alerts that the account had and no longer has. One that was never seen is not taken for closed: a Gateway
    /// that is slow at the start names fewer positions than there are.
    var closedAlertPositionIds: Set<String> {
        guard alertWatch.hasLivePositions else { return [] }
        let ofAlerts = Set(alertEngineState.rules.compactMap(\.subject.position?.id))
        return ofAlerts.intersection(alertWatch.positionsSeen).subtracting(livePositions.map(\.id))
    }

    var expiredAlertContractLabels: [String: String] {
        let today = SessionSchedule.usEquities.tradeDate(at: clock.now)
        let expired = alertEngineState.rules.compactMap(\.subject.contract).filter { contract in
            contract.option.flatMap { TradeDate(yyyymmdd: $0.expiry) }.map { $0 < today } ?? false
        }
        return Dictionary(expired.map { ($0.id, $0.option?.shortExpiryLabel ?? "") }) { first, _ in first }
    }

    // MARK: - Undo (`ALERTS.md` 2.5 and 3.8)

    /// Writes back what the person had changed. What the engine has seen since stays, and an alert that is on again takes its side
    /// from the market of now.
    func restoreAlert(_ edited: AlertRule, insteadOf replaced: AlertRule?, at index: Int? = nil) async throws(StorageError) {
        let snapshot = makeCurrentAlertMarketSnapshot()
        changeAlertEngine { engine in
            if let place = engine.rules.firstIndex(where: { $0.id == edited.id }) {
                engine.rules[place] = engine.rules[place].keepingRecord(from: edited, changedFrom: replaced ?? edited)
                guard !engine.rules[place].watch.knowsSide else { return }
            } else {
                engine.rules.insert(edited, at: min(index ?? engine.rules.count, engine.rules.count))
            }
            engine = engine.takingSide(id: edited.id, snapshot: snapshot)
        }
        try await saveAlertRules()
        tradingDidChange()
    }

    /// Before the open a new alert on the day's high or low has to be told what the day has done so far.
    func learnDayExtremes(for rule: AlertRule) {
        let now = clock.now
        guard connectionState.isConnected, rule.isEnabled, AlertEvaluator.measuresDayExtreme(rule.condition.kind),
              let symbol = rule.subject.underlyingSymbol, alertWatch.gap == nil else { return }
        changeAlertEngine { $0 = $0.waitingForDayBars(at: now, ofRunningToo: false) }
        guard alertEngineState.rules.first(where: { $0.id == rule.id })?.watch.awaitsDayBars == true else { return }
        market.track { [weak self] in
            guard let self else { return }
            let bars = await self.alertBars(of: [symbol], interval: .minute1, query: .ending(at: now, durationTradingDays: 1))
            self.changeAlertEngine { $0 = $0.learningDayExtremes(from: bars, at: now) }
        }
    }
}
