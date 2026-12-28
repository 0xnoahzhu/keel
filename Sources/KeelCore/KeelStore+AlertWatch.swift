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

    /// A stretch that has to be looked up in the history: what the alerts missed in it (`A74`).
    struct Stretch: Sendable, Equatable, Codable {
        enum Why: String, Sendable, Codable { case closed, outage, away }
        let start: Date
        let end: Date
        let why: Why
        /// The alerts as they stood at `end`: what they saw afterwards is no part of it.
        var rules: [AlertRule]
        /// The account of `rules`, when they are those on its positions.
        var account: AccountNumber?
    }

    /// What the history shows and the first price after the stretch may still tell by a sound (`KeelStore+AlertsToldOnce.swift`).
    var awaited: [AwaitedCrossing] = []
    /// The alerts on something that no history tells, such as the price of an option or a halt, with the last stretch that nobody watched.
    var notChecked: [String: Stretch] = [:]
    /// What the history did not answer for. It stands in the file too, until it is looked up.
    var notLookedUp: [Stretch] = []
    /// The symbols for which IBKR said that it has no history. They are not asked for again before the next start (`A84`).
    var withoutHistory: Set<String> = []
    /// How the questions of the search stand: Keel may hold them back itself (`A100`).
    var attention: BrokerAttention?
    /// When it is asked for again, after a pause that grows.
    var nextLook: Date?
    var looks = 0
    /// Questions about the day so far for alerts that are new.
    var questionsOfNewAlerts = 0
    /// Until when the alerts on the positions of the other accounts were watched.
    var accountsLeft: [AccountNumber: Date] = [:]
    /// When the file of the alerts was written last for the values that change with every price, and whether newer ones wait.
    var valuesSaved: Date?
    var hasUnsavedValues = false
    /// A side of a level, or a halt, is among them: after a crash the alert has to know on which side it stood.
    var hasUnsavedSide = false

    /// The contracts whose quote came on the line that is open now. The others stay on screen, but no alert is measured on them.
    var contractsWithLiveQuote: Set<String> = []
    /// Those of before the outage: IB keeps the lines when only its own servers were away, and then repeats no number.
    var contractsBeforeOutage: Set<String> = []
    /// From then on a kept line that has said nothing counts again: nothing has changed on it (`A121`).
    var keptLinesCountFrom: Date?
    var hasLiveAccount = false
    var hasLiveDayPnL = false
    var hasLivePositions = false
    /// Only then a stop that is missing is gone.
    var hasLiveOrders = false
    /// A list has come on this connection. The broker's word that it knows them comes one message before the lists: those on show are still
    /// the ones of before the loss (A114).
    var havePositionsCome = false
    var haveOrdersCome = false
    /// Since when the list of open orders of this connection is awaited (`A116`).
    var ordersAwaitedSince: Date?
    /// The positions the account had at some moment of this run.
    var positionsSeen: Set<String> = []
    /// What has not been searched for missed alerts yet.
    var gap: Gap?
    var search: Task<Void, Never>?
    /// The alerts as they were when Keel closed or the Mac fell asleep: what they saw last is where the search begins (`A99`).
    var seenBeforeClosing: [String: AlertRule] = [:]
    /// The minute of the last crossing that was told as missed, by the alert: two outages can share it.
    var toldUntil: [String: Date] = [:]
    /// The alerts that came true in the last outage, whether told as missed or sounding with their first value.
    var cameTrueInOutage: Set<String> = []
    var clockTask: Task<Void, Never>?
    var lastTradeDate: TradeDate?
    var lastDayBlock: ChartDayBlock?
    var lastSaved: Date?
    /// Whether this connection has read what the last run left in the file. Before that nothing is written over it: it says since when
    /// nothing was watched, also for the other accounts.
    var hasReadWatchedFile = false
    /// The alerts on something that no history tells, after a stretch in which Keel was closed: until their next value.
    var unwatchedWhileClosed: Set<String> = []

    mutating func forgetUnwatched(measuredIn measurements: [AlertMeasurement]) {
        guard !unwatchedWhileClosed.isEmpty else { return }
        for measured in measurements where measured.value != nil { unwatchedWhileClosed.remove(measured.alertId) }
    }

    mutating func lineWasLost() {
        contractsBeforeOutage.formUnion(contractsWithLiveQuote)
        contractsWithLiveQuote = []
        keptLinesCountFrom = nil
        (hasLiveAccount, hasLiveDayPnL, hasLivePositions, hasLiveOrders) = (false, false, false, false)
        (havePositionsCome, haveOrdersCome) = (false, false)
        ordersAwaitedSince = nil
    }
}

extension KeelStore {
    /// `data/alerts-watched.json`: until when alerts were watched.
    private struct WatchedUntil: Codable {
        let date: Date
        /// Each account for its own positions. A file of before `A74` has neither this nor the next.
        var accounts: [AccountNumber: Date]?
        var notLookedUp: [AlertWatching.Stretch]?
    }

    var watchedFileURL: URL { marketDisk.alerts.alertsWatchedFileURL }

    // MARK: - Gaps

    /// The alerts of the last run have no side: nobody watched since.
    func resumeAlertWatch() async {
        rememberWhatAlertsSaw()
        changeAlertEngine { $0 = $0.forgettingSides().forgettingMissed() }
        let watched = await log.attempt("read a file") { try await marketDisk.alerts.readJSON(WatchedUntil.self, at: watchedFileURL) }
        if let date = watched?.date, date < clock.now {
            alertWatch.gap = AlertWatching.Gap(start: date, isOutage: false)
        }
        alertWatch.accountsLeft = watched?.accounts ?? [:]
        alertWatch.notLookedUp = watched?.notLookedUp ?? []
        alertWatch.hasReadWatchedFile = true
        guard connectionState.isConnected else { return }
        alertWatch.hasLiveAccount = liveAccount != nil
        (alertWatch.havePositionsCome, alertWatch.haveOrdersCome) = (true, true)
        ordersCame()
        positionsCame()
        searchForMissedAlerts()
    }

    func alertWatchWasInterrupted(at lostAt: Date) {
        alertWatch.lineWasLost()
        alertWatch.search?.cancel()
        alertWatch.search = nil
        if alertWatch.gap?.isOutage != true { alertWatch.cameTrueInOutage = [] }
        // The words of an alert name the same start as the line above the pages.
        changeAlertEngine { engine in
            guard engine.wasConnectedLastStep else { return }
            (engine.wasConnectedLastStep, engine.disconnectedAt) = (false, lostAt)
        }
        if alertWatch.gap == nil { alertWatch.gap = AlertWatching.Gap(start: lostAt, isOutage: true) }
    }

    func quoteWasReleased(_ contractId: String) {
        alertWatch.contractsWithLiveQuote.remove(contractId)
        alertWatch.contractsBeforeOutage.remove(contractId)
    }

    /// The end of an outage. A price of before it is none of now, also on a line that IB has kept: measured before the first new one it
    /// would use up the word of the outage, and the alert be told twice (`A121`). A line that stays quiet counts again after a while.
    func alertLinesAreOpen(kept: Bool) {
        if !kept { alertWatch.contractsBeforeOutage = [] }
        alertWatch.keptLinesCountFrom = kept ? clock.now.addingTimeInterval(AwaitedCrossing.patience) : nil
    }

    /// What IB has not said again is as it was. Not so where the candles have shown a crossing, or have not come yet: there the price on
    /// screen is known to be an old one, or may be.
    private func keptLinesCountAgain() async -> Bool {
        guard let from = alertWatch.keptLinesCountFrom, clock.now >= from, alertWatch.gap == nil, alertWatch.search == nil else { return false }
        alertWatch.keptLinesCountFrom = nil
        let owed = Set(alertWatch.notLookedUp.filter { $0.why == .outage }.flatMap(\.rules).map(\.id))
        let moved = Set(alertEngineState.rules.filter { alertWatch.cameTrueInOutage.contains($0.id) || owed.contains($0.id) }.flatMap { rule in
            [rule.subject.contract?.id, rule.subject.underlyingSymbol.flatMap { equityOrIndexContract(forSymbol: $0)?.id }].compactMap(\.self)
        })
        let quiet = alertWatch.contractsBeforeOutage.subtracting(moved)
        alertWatch.contractsBeforeOutage = []
        guard !quiet.isEmpty else { return false }
        alertWatch.contractsWithLiveQuote.formUnion(quiet)
        return await runLiveAlertEvaluation()
    }

    /// Nothing is measured here: the numbers in the store are still those from before the outage.
    func alertWatchCameBack() {
        let now = clock.now
        changeAlertEngine { $0 = $0.connectionCameBack(at: now) }
        awaitedCrossingsWaitAgain()
        searchForMissedAlerts()
    }

    /// The Mac is about to sleep: alerts are watched until here.
    public func macWillSleep() async {
        releaseUpdate.willSleep()
        // A search that is still running would forget the gap, and with it the sleep. It is made again after waking.
        alertWatch.search?.cancel()
        alertWatch.search = nil
        if alertWatch.gap == nil { alertWatch.gap = AlertWatching.Gap(start: clock.now, isOutage: false) }
        await saveRunningAlertValues()
        await saveWatchedUntil()
    }

    /// What happened while the Mac slept is told like what happened while Keel was closed.
    public func macDidWake() {
        releaseUpdate.didWake()
        guard isStarted else { return }
        let start = alertWatch.gap?.start ?? clock.now
        alertWatch.gap = AlertWatching.Gap(start: start, isOutage: false)
        alertWatch.contractsWithLiveQuote = []
        rememberWhatAlertsSaw()
        changeAlertEngine { $0 = $0.forgettingSides().forgettingMissed() }
        if connectionState.isConnected { searchForMissedAlerts() }
    }

    private func rememberWhatAlertsSaw() {
        for rule in alertEngineState.rules where rule.lastEvaluatedValue != nil { alertWatch.seenBeforeClosing[rule.id] = rule }
    }

    /// The alert as it was when the gap began. One that was changed since then begins without a value.
    private func asItWasBeforeClosing(_ rule: AlertRule) -> AlertRule {
        guard let old = alertWatch.seenBeforeClosing[rule.id], rule.lastEvaluatedValue == nil, Self.isSame(old, rule) else { return rule }
        return rule.seeingAgain(what: old)
    }

    func saveWatchedUntil() async {
        guard alertWatch.hasReadWatchedFile, !alertEngineState.rules.isEmpty || !alertWatch.accountsLeft.isEmpty else { return }
        alertWatch.lastSaved = clock.now
        let date = alertWatch.gap?.start ?? clock.now
        var accounts = alertWatch.accountsLeft
        // The time of an account that has just come back stands until its alerts are looked up.
        if let shownAccount, accounts[shownAccount] == nil { accounts[shownAccount] = date }
        // What still waits for a first price is looked up again by the next start, when this run ends before that.
        let open = alertWatch.notLookedUp + alertWatch.awaited.map(\.stretch)
        let watched = WatchedUntil(date: date, accounts: accounts.isEmpty ? nil : accounts, notLookedUp: open.isEmpty ? nil : open)
        await log.attempt("write a file") { try await marketDisk.alerts.writeJSON(watched, to: watchedFileURL) }
    }

    // MARK: - Values That Change With Every Price (`A74`)

    /// Writes the alerts at once when something has changed that a person or the next start needs. The side of a level can wait for ten
    /// seconds, and what they saw last for five minutes (`A103`); both until the Mac sleeps, the account changes or Keel ends.
    func saveAlertRules(changedFrom before: [AlertRule]) async {
        let rules = alertEngineState.rules
        guard rules != before else { return }
        let isOnlyRunning = rules.count == before.count
            && zip(rules, before).allSatisfy { $0 == $1 || $0.differsOnlyInRunningValues(from: $1) }
        alertWatch.hasUnsavedValues = true
        if zip(rules, before).contains(where: { $0.lastCrossSide != $1.lastCrossSide || $0.lastHaltedState != $1.lastHaltedState }) {
            alertWatch.hasUnsavedSide = true
        }
        if !isOnlyRunning || areRunningAlertValuesDue { await saveRunningAlertValues() }
        // The search after a crash begins behind what has sounded: nothing is told twice.
        let sounded = Dictionary(before.map { ($0.id, $0.sounds.count) }, uniquingKeysWith: { one, _ in one })
        if rules.contains(where: { $0.sounds.count > sounded[$0.id] ?? $0.sounds.count }) { await saveWatchedUntil() }
    }

    private var areRunningAlertValuesDue: Bool {
        guard alertWatch.hasUnsavedValues else { return false }
        return alertWatch.valuesSaved.map { abs(clock.now.timeIntervalSince($0)) >= (alertWatch.hasUnsavedSide ? 10 : 300) } ?? true
    }

    func saveRunningAlertValues() async {
        guard alertWatch.hasUnsavedValues else { return }
        alertWatch.hasUnsavedValues = false
        alertWatch.hasUnsavedSide = false
        alertWatch.valuesSaved = clock.now
        await log.attempt("save alerts") { try await saveAlertRules() }
    }

    func stopAlertWatch() async {
        await saveRunningAlertValues()
        await saveWatchedUntil()
        alertWatch.search?.cancel()
        stopAlertClock()
        alertWatch = AlertWatching()
    }

    // MARK: - The Clock

    /// Reminders, the end of a bar, the minutes of a fast move and the change of the day come without a message of the broker.
    func startAlertClock() {
        guard alertWatch.clockTask == nil else { return }
        alertWatch.lastDayBlock = ChartDayBlock.of(wallTime: EasternWallTime(date: clock.now), schedule: marketSchedule)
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
        if isStarted, market.firstPriceWaitsEnded() { bumpVersion() }
        guard isStarted, connectionState.isConnected else { return }
        let now = clock.now
        let day = SessionSchedule.usEquities.tradeDate(at: now)
        let isNewDay = alertWatch.lastTradeDate.map { $0 != day } ?? false
        alertWatch.lastTradeDate = day
        let dayBlock = ChartDayBlock.of(wallTime: EasternWallTime(date: now), schedule: marketSchedule)
        let isNewDayBlock = alertWatch.lastDayBlock.map { $0 != dayBlock } ?? false
        alertWatch.lastDayBlock = dayBlock
        if isNewDayBlock {
            replayEngine.updateLiveClock(date: liveMoment)
            bumpVersion()
        }
        if isNewDay || alertEngineState.rules.contains(where: { $0.isEnabled && AlertEvaluator.dependsOnClock($0.condition.kind) }),
           await runLiveAlertEvaluation() {
            tradingDidChange()
        }
        if optionRiskWatch.hasDayChanged(to: optionRiskDay) || optionRiskWatch.isDue, await lookAtOptionRisks() { tradingDidChange() }
        if areRunningAlertValuesDue { await saveRunningAlertValues() }
        lookAgainWhenDue()
        await settleAwaitedCrossings()
        if await keptLinesCountAgain() { tradingDidChange() }
        if alertWatch.lastSaved.map({ now.timeIntervalSince($0) >= 60 }) ?? true {
            await saveWatchedUntil()
        }
    }

    /// Reset Keel ended the connection: what the alerts knew of the market goes, and they are watched until here. The clock goes
    /// on, it belongs to the bell.
    func restartAlertWatch() async {
        await saveRunningAlertValues()
        await saveWatchedUntil()
        alertWatch.search?.cancel()
        alertWatch = AlertWatching(clockTask: alertWatch.clockTask)
    }

    // MARK: - What Was Missed (`ALERTS.md` Section 5)

    /// Reads the one-minute bars of the gap for the symbols with alerts and tells in one silent entry what was crossed.
    func searchForMissedAlerts() {
        alertWatch.search?.cancel()
        alertWatch.search = nil
        let left = shownAccount.flatMap { alertWatch.accountsLeft[$0] }
        guard isStarted || connectionState.isConnected, alertWatch.gap != nil || left != nil else { return }
        guard alertEngineState.rules.contains(where: \.isEnabled) else {
            alertWatch.gap = nil
            if let shownAccount { alertWatch.accountsLeft[shownAccount] = nil }
            return
        }
        let now = clock.now
        let gap = alertWatch.gap
        if let gap { changeAlertEngine { $0 = $0.waitingForDayBars(at: now, ofRunningToo: !gap.isOutage) } }
        let rules = alertEngineState.rules.filter(\.isEnabled)
        var stretches: [AlertWatching.Stretch] = []
        // The alerts on positions were watched as long as their account was signed in, which can have ended before the others.
        let isBackLater = left.map { $0 < gap?.start ?? now } ?? false
        if let left, isBackLater {
            stretches.append(.init(start: left, end: now, why: .away, rules: rules.filter(\.belongsToAccount), account: shownAccount))
        }
        if let gap {
            stretches.append(.init(
                start: gap.start, end: now, why: gap.isOutage ? .outage : .closed,
                rules: (isBackLater ? rules.filter { !$0.belongsToAccount } : rules).map { gap.isOutage ? $0 : asItWasBeforeClosing($0) },
                account: nil
            ))
        }
        alertWatch.search = Task { @MainActor [weak self] in
            await self?.search(stretches, until: now, learnsDay: gap != nil)
        }
    }

    /// The account that IB Gateway is signed in to has changed: its alerts on positions were not watched in between.
    func alertsOfAccountCame() {
        guard isStarted, connectionState.isConnected, let shownAccount else { return }
        guard alertWatch.gap != nil || alertWatch.accountsLeft[shownAccount] != nil else { return }
        // The account can be read before the return of the connection is told to the alerts: they have to know of the outage first, or the
        // search tells what then sounds as well (`A107`).
        let now = clock.now
        changeAlertEngine { $0 = $0.connectionCameBack(at: now) }
        searchForMissedAlerts()
    }

    func noteAccountLeft(for next: AccountNumber) {
        guard let shownAccount, shownAccount != next, alertWatch.accountsLeft[shownAccount] == nil else { return }
        alertWatch.accountsLeft[shownAccount] = alertWatch.gap?.start ?? clock.now
    }

    private func search(_ stretches: [AlertWatching.Stretch], until end: Date, learnsDay: Bool) async {
        let account = shownAccount
        var found: [LookedUp] = []
        for stretch in stretches {
            // The newest one is of everything, so the bars of today come with it.
            let isLast = stretch == stretches.last
            let day = learnsDay && isLast ? alertEngineState.rules.filter { $0.isEnabled && AlertEvaluator.measuresDayExtreme($0.condition.kind) } : []
            let isWanted = stretch.why != .closed || settings.alertConfiguration.scanMissedWhileClosed
            var wanted = stretch
            if !isWanted { wanted.rules = [] }
            found.append(await lookUp(wanted, alsoFor: Set(day.compactMap(\.subject.underlyingSymbol))))
            guard !Task.isCancelled else { return }
            if !day.isEmpty, let bars = found.last?.bars { changeAlertEngine { $0 = $0.learningDayExtremes(from: bars, at: end) } }
        }
        // From here on nothing is told a second time, whatever comes between.
        alertWatch.gap = nil
        alertWatch.search = nil
        if let account { alertWatch.accountsLeft[account] = nil }
        let missing = found.flatMap(\.missing)
        remember(missing)
        alertWatch.seenBeforeClosing = [:]
        for looked in found { noteNotChecked(looked.stretch) }
        for looked in found { await tellMissedAlerts(looked, again: false) }
        await saveWatchedUntil()
        // The line above the pages waited for this.
        tradingDidChange()
        // The connection is back and nothing of this stretch is missing: what an earlier one still owes is looked up now (`REH-X7`).
        if missing.isEmpty { historyIsBack() }
        // Last of all: a question about headlines that gets no answer holds back nothing of the prices.
        for looked in found { await tellMissedHeadlines(of: looked.stretch) }
    }

    /// The connection or the history is back: what could not be looked up does not wait for the end of its pause.
    func historyIsBack() {
        guard isStarted, connectionState.isConnected, alertWatch.nextLook != nil else { return }
        (alertWatch.looks, alertWatch.nextLook) = (0, clock.now)
        lookAgainWhenDue()
    }

    // MARK: - What Could Not Be Looked Up (`A74`)

    private struct LookedUp {
        var stretch: AlertWatching.Stretch
        /// The stretch again with the alerts for which the history did not answer, those of the account apart.
        var missing: [AlertWatching.Stretch]
        var bars: [String: [Bar]]
        var previousCloses: [String: [TradeDate: Double]]
        /// The candles of days, for a stretch that is longer than the one-minute candles.
        var daily: [String: [Bar]] = [:]
    }

    private static let tradeDatesByMinutes = 10

    /// Whether the hours of `rule` reach into a part of the stretch that is traded on `EARLY` only: from 8:00 to 9:00 PM and at weekends.
    private static func reachesNightVenue(_ rule: AlertRule, from start: Date, to end: Date) -> Bool {
        let schedule = SessionSchedule.usEquities, nights: [SessionKind] = [.early, .weekend]
        guard nights.contains(where: { rule.hours.covers($0, subject: rule.subject, conditionKind: rule.condition.kind) }) else { return false }
        var moment = start
        while moment < end {
            if nights.contains(schedule.session(at: moment)) { return true }
            moment += 1_800
        }
        return nights.contains(schedule.session(at: end))
    }

    private func scan(_ looked: LookedUp, _ rules: [AlertRule]) -> MissedAlertScanResult {
        let stretch = looked.stretch
        let positions = Dictionary(livePositions.map { ($0.id, $0) }) { first, _ in first }
        let present = Dictionary(alertEngineState.rules.map { ($0.id, $0) }) { first, _ in first }
        return switch stretch.why {
        case .outage:
            MissedAlertScanner.scanOutageGap(
                rules: rules, lostAt: stretch.start, restoredAt: stretch.end, oneMinuteBarsBySymbol: looked.bars,
                previousCloseBySymbolAndTradeDate: looked.previousCloses, positionsById: positions,
                toldUntil: alertWatch.toldUntil, dailyBarsBySymbol: looked.daily, present: present, now: clock.now
            )
        case .closed:
            MissedAlertScanner.scanClosedGap(
                rules: rules, closedAt: stretch.start, openedAt: stretch.end, oneMinuteBarsBySymbol: looked.bars,
                previousCloseBySymbolAndTradeDate: looked.previousCloses, positionsById: positions,
                toldUntil: alertWatch.toldUntil, dailyBarsBySymbol: looked.daily, present: present, now: clock.now
            )
        case .away:
            MissedAlertScanner.scanAwayGap(
                rules: rules, leftAt: stretch.start, backAt: stretch.end, oneMinuteBarsBySymbol: looked.bars,
                previousCloseBySymbolAndTradeDate: looked.previousCloses, positionsById: positions,
                toldUntil: alertWatch.toldUntil, dailyBarsBySymbol: looked.daily, present: present, now: clock.now
            )
        }
    }

    static let notWatchedWhileClosedStatus = "Not watched while Keel was closed"
    static let notLookedUpStatus = "Missed alerts not checked yet: IBKR\u{2019}s history does not answer"
    static let noHistoryStatus = "Watching. Missed alerts not checked: IBKR gives no history for this symbol"

    /// Whether IBKR said that there is nothing to look back in for `rule`, which would be looked back for otherwise.
    func hasNoHistory(_ rule: AlertRule) -> Bool {
        guard rule.isEnabled, let symbol = rule.subject.underlyingSymbol, alertWatch.withoutHistory.contains(symbol) else { return false }
        return MissedAlertScanner.readsBars(of: rule.condition.kind) || AlertEvaluator.measuresDayExtreme(rule.condition.kind)
    }

    /// Whether the refusal is IBKR's last word: it knows no such stock, or has no history of it for this login. Everything else is asked again.
    nonisolated static func saysThereIsNoHistory(_ error: any Error) -> Bool {
        switch error as? BrokerError {
        case .unknownSymbol: true
        case .gatewayError(200, _): true
        case .gatewayError(162, let message):
            ["no data", "no historical data", "no market data permissions"].contains { message.localizedCaseInsensitiveContains($0) }
        default: false
        }
    }

    /// The same when Keel itself holds the questions back, because it has asked for as many candles as it may in ten minutes.
    var notLookedUpStatusNow: String {
        guard let until = alertWatch.attention?.waitsUntil, until > clock.now else { return Self.notLookedUpStatus }
        return "Missed alerts not checked yet: Keel asks IBKR for the candles again at about \(EasternWallTime(date: until).timeLabel)"
    }

    /// Whether the history still owes what happened to `rule`: in a stretch that nobody watched, or today before now.
    func isNotLookedUp(_ rule: AlertRule) -> Bool {
        if rule.isEnabled, alertWatch.search != nil, MissedAlertScanner.readsBars(of: rule.condition.kind),
           let until = alertWatch.attention?.waitsUntil, until > clock.now { return true }
        guard rule.isEnabled, alertWatch.nextLook != nil || !alertWatch.notLookedUp.isEmpty else { return false }
        if rule.watch.awaitsDayBars, AlertEvaluator.measuresDayExtreme(rule.condition.kind) { return alertWatch.nextLook != nil }
        return alertWatch.notLookedUp.contains { stretch in
            !Self.hasSounded(rule, since: stretch) && stretch.rules.contains { $0.id == rule.id && Self.isSame($0, rule) }
        }
    }

    /// What has sounded since a stretch is not missed.
    private static func hasSounded(_ rule: AlertRule, since stretch: AlertWatching.Stretch) -> Bool {
        rule.lastSound.map { $0.timestamp >= stretch.end } ?? false
    }

    /// Whether it still is the alert that it was when the stretch ended.
    static func isSame(_ old: AlertRule, _ rule: AlertRule) -> Bool {
        old.condition == rule.condition && old.hours == rule.hours && old.subject.underlyingSymbol == rule.subject.underlyingSymbol
            && old.subject.contract?.id == rule.subject.contract?.id
    }

    private func remember(_ missing: [AlertWatching.Stretch]) {
        // More than a dozen outages without an answer in between is no history that comes back soon: the oldest go.
        alertWatch.notLookedUp = (alertWatch.notLookedUp + missing).suffix(12)
        if missing.isEmpty, !isWaitingForHistory { (alertWatch.looks, alertWatch.nextLook) = (0, nil) } else { lookAgainLater() }
    }

    private func lookAgainLater() {
        let pause = min(300, 30 * pow(2, Double(min(alertWatch.looks, 5))))
        alertWatch.looks += 1
        alertWatch.nextLook = clock.now.addingTimeInterval(pause)
    }

    private var rulesAwaitingDay: [AlertRule] {
        alertEngineState.rules.filter { $0.isEnabled && $0.watch.awaitsDayBars && AlertEvaluator.measuresDayExtreme($0.condition.kind) }
    }

    private var isWaitingForHistory: Bool {
        !rulesAwaitingDay.isEmpty || alertWatch.notLookedUp.contains { $0.account == nil || $0.account == shownAccount }
    }

    private func lookAgainWhenDue() {
        guard alertWatch.search == nil, alertWatch.gap == nil, alertWatch.questionsOfNewAlerts == 0 else { return }
        guard isWaitingForHistory else { return (alertWatch.looks, alertWatch.nextLook) = (0, nil) }
        guard let next = alertWatch.nextLook else { return lookAgainLater() }
        guard clock.now >= next else { return }
        alertWatch.search = Task { @MainActor [weak self] in await self?.lookAgain() }
    }

    private func lookAgain() async {
        let now = clock.now, account = shownAccount
        let symbols = Set(rulesAwaitingDay.compactMap(\.subject.underlyingSymbol))
        if !symbols.isEmpty {
            let bars = await alertBars(of: symbols, interval: .minute1, query: .ending(at: now, durationTradingDays: 1))
            guard !Task.isCancelled else { return }
            changeAlertEngine { $0 = $0.learningDayExtremes(from: bars, at: now) }
        }
        let asked = alertWatch.notLookedUp.filter { $0.account == nil || $0.account == account }
        var found: [LookedUp] = []
        for stretch in asked { found.append(await lookUp(stretch, alsoFor: [])) }
        guard !Task.isCancelled else { return }
        alertWatch.search = nil
        alertWatch.notLookedUp.removeAll(where: asked.contains)
        remember(found.flatMap(\.missing))
        for looked in found { await tellMissedAlerts(looked, again: true) }
        if !asked.isEmpty { await saveWatchedUntil() }
        tradingDidChange()
    }

    /// Asks for the bars of a stretch, and of `others` in the same question. An alert whose bars did not come is missing.
    private func lookUp(_ stretch: AlertWatching.Stretch, alsoFor others: Set<String>) async -> LookedUp {
        let calendar = SessionSchedule.usEquities
        func tradeDates(from start: Date, to end: Date, atMost most: Int) -> Int {
            var (day, count) = (calendar.tradeDate(at: start), 1)
            let last = calendar.tradeDate(at: end)
            while day < last, count < most {
                day = calendar.nextTradingDay(after: day)
                count += 1
            }
            return count
        }
        let reading = stretch.rules.filter { MissedAlertScanner.readsBars(of: $0.condition.kind) }
        // One-minute candles of ten trade dates; what lies before them is looked through by days, for a year (`A107`).
        let all = tradeDates(from: stretch.start, to: stretch.end, atMost: 250), days = min(all, Self.tradeDatesByMinutes)
        func needsDays(_ rule: AlertRule) -> Bool { all > days || MissedAlertScanner.needsPreviousClose(rule.condition.kind) }
        let (bars, partly) = await alertBarAnswers(
            of: others.union(reading.compactMap(\.subject.underlyingSymbol)), interval: .minute1,
            query: .ending(at: stretch.end, durationTradingDays: days)
        )
        let daily = await alertBars(
            of: Set(reading.filter(needsDays).compactMap(\.subject.underlyingSymbol)), interval: .day1,
            query: .dailyHistory(days: all + tradeDates(from: stretch.end, to: clock.now, atMost: 10) + 4)
        )
        var looked = LookedUp(
            stretch: stretch, missing: [], bars: bars, previousCloses: daily.mapValues(Self.previousCloses), daily: all > days ? daily : [:]
        )
        let missing = reading.filter { rule in
            guard let symbol = rule.subject.underlyingSymbol else { return false }
            if bars[symbol] == nil || (needsDays(rule) && daily[symbol] == nil) { return true }
            // The hour from 8:00 PM or the weekend did not come: what the rest shows is told, else the question stays open.
            guard partly.contains(symbol), Self.reachesNightVenue(rule, from: stretch.start, to: stretch.end) else { return false }
            let result = scan(looked, [rule])
            return result.crossings.isEmpty && result.soundsNow.isEmpty
        }
        let missingIds = Set(missing.map(\.id))
        looked.stretch.rules.removeAll { missingIds.contains($0.id) }
        for (rules, account) in [
            (missing.filter { !$0.belongsToAccount }, AccountNumber?.none), (missing.filter(\.belongsToAccount), stretch.account ?? shownAccount),
        ] where !rules.isEmpty {
            var rest = stretch
            (rest.rules, rest.account) = (rules, account)
            looked.missing.append(rest)
        }
        return looked
    }

    private func tellMissedAlerts(_ looked: LookedUp, again: Bool) async {
        // What an alert on a position missed belongs to its account, the rest to nobody: two entries, when both have something.
        await tellMissedAlerts(ofAccount: nil, looked, again: again)
        guard let account = looked.stretch.account ?? shownAccount, account == shownAccount else { return }
        await tellMissedAlerts(ofAccount: account, looked, again: again)
    }

    private func tellMissedAlerts(ofAccount account: AccountNumber?, _ looked: LookedUp, again: Bool) async {
        let stretch = looked.stretch
        let present = Dictionary(alertEngineState.rules.map { ($0.id, $0) }) { first, _ in first }
        let rules = stretch.rules.filter { rule in
            // An alert that is gone, off or another one now has nothing to tell.
            guard rule.belongsToAccount == (account != nil), let now = present[rule.id], now.isEnabled, Self.isSame(rule, now) else { return false }
            return !Self.hasSounded(now, since: stretch)
        }
        guard !rules.isEmpty else { return }
        let result = scan(looked, rules)
        // After an outage or in another account Keel was open: the words are of a closed one.
        if stretch.why == .closed, !again {
            let unwatched = Set(result.unwatchedAlertNotesById.keys)
            if !unwatched.isSubset(of: alertWatch.unwatchedWhileClosed) {
                alertWatch.unwatchedWhileClosed.formUnion(unwatched)
                tradingDidChange()
            }
        }
        if stretch.why == .outage {
            alertWatch.cameTrueInOutage.formUnion(result.soundsNow.union(result.crossings.map(\.alertId)))
        }
        // What the first price may still tell by a sound waits for it. What is told of an alert that stands past its level does not sound any more.
        changeAlertEngine { $0 = $0.crossingsWereTold(result.standing) }
        guard result.awaited.isEmpty, result.undecided.isEmpty else {
            return awaitFirstPrice(of: result, rules, in: stretch, account: account, isLater: again)
        }
        await keepMissedEntry(result.crossings, in: stretch, account: account, isLater: again)
    }

    /// Keeps the one silent entry about crossings that no sound tells.
    func keepMissedEntry(
        _ crossings: [MissedAlertCrossing], in stretch: AlertWatching.Stretch, account: AccountNumber?, isLater: Bool, suffix: String = ""
    ) async {
        for crossing in crossings { alertWatch.toldUntil[crossing.alertId] = crossing.timestamp }
        guard let found = MissedAlertScanner.summary(of: crossings, from: stretch.start, to: stretch.end, why: stretch.why.gap) else { return }
        // The same stretch can have two entries, when a part of it was looked up later.
        let later = isLater ? "-later-\(Int(clock.now.timeIntervalSince1970))" : ""
        let entry = found.named("\(found.id)\(account == nil ? "" : "-account")\(later)\(suffix)")
        // The line in the list says "while Keel was closed", which is true of nothing else.
        if stretch.why == .closed {
            let told = MissedAlertScanResult(rules: [], crossings: crossings, unwatchedAlertNotesById: [:], silentSummaryNotification: nil)
            changeAlertEngine { $0 = $0.notingMissed(in: told) }
            await log.attempt("save alerts") { try await saveAlertRules() }
        }
        if settings.channels(for: .priceAlert).inKeel {
            await log.attempt("keep a notification") {
                try await notificationStore.append(entry, of: account.map(DataOwner.account) ?? .everyone, asOf: clock.now)
            }
            if account == nil || account == shownAccount { tellOfEntry(entry, orderId: nil, isKept: true) }
        }
        await refreshNotificationsAndUndoState()
        tradingDidChange()
    }

    /// Bars of the symbols, three questions at a time: the charts share the same allowance. A symbol for which IB has nothing has an empty
    /// list, also when it said so with a refusal, and is not asked for again; one whose question failed is not in the answer, and has to be
    /// asked for again.
    private func alertBars(of symbols: Set<String>, interval: BarInterval, query: BarQuery) async -> [String: [Bar]] {
        await alertBarAnswers(of: symbols, interval: interval, query: query).bars
    }

    /// `partly`: the symbols whose candles of the exchange `EARLY` did not come (`BarAnswer.misses`).
    private func alertBarAnswers(
        of symbols: Set<String>, interval: BarInterval, query: BarQuery
    ) async -> (bars: [String: [Bar]], partly: Set<String>) {
        // After a start nobody may have asked for the symbol yet; the alert itself still knows its stock.
        let ofAlerts = Dictionary(
            alertEngineState.rules.compactMap(\.subject.contract).filter { $0.kind != .option }.map { ($0.symbol, $0) }
        ) { first, _ in first }
        let known = alertWatch.withoutHistory
        var waiting = symbols.subtracting(known).sorted().map { ($0, equityOrIndexContract(forSymbol: $0) ?? ofAlerts[$0]) }[...]
        var found = Dictionary(uniqueKeysWithValues: symbols.intersection(known).map { ($0, [Bar]()) })
        var without: Set<String> = [], partly: Set<String> = []
        // While the farm is away no question is answered: they are missing, and looked up when it is back (`A110`).
        guard !market.isHistoryFarmAway else { return (found, partly) }
        // First of all (`A100`): what was missed cannot wait until the charts have their candles. Two questions a stock.
        let attention = BrokerAttention(.inFront) { [weak self] in Task { @MainActor in self?.tradingDidChange() } }
        alertWatch.attention = attention
        await withTaskGroup(of: (String, BarAnswer?, isWithout: Bool).self) { [broker, log] group in
            func askNext() {
                while let (symbol, contract) = waiting.popFirst() {
                    guard let contract else {
                        log.missed("bars for an alert: no contract")
                        continue
                    }
                    group.addTask {
                        do {
                            return (symbol, try await BrokerAsker.$attention.withValue(attention) {
                                try await broker.barAnswer(
                                    contract: contract, interval: interval, query: query, extendedHours: interval != .day1, keepUpToDate: false
                                )
                            }, false)
                        } catch {
                            log.failed("bars for an alert", error)
                            return (symbol, nil, Self.saysThereIsNoHistory(error))
                        }
                    }
                    return
                }
            }
            for _ in 0..<3 { askNext() }
            while let (symbol, answer, isWithout) = await group.next() {
                if let answer { found[symbol] = answer.bars }
                if answer?.misses == true { partly.insert(symbol) }
                if isWithout { (found[symbol], _) = ([], without.insert(symbol)) }
                askNext()
            }
        }
        // A search that was ended belongs to an account that has left.
        if !Task.isCancelled { alertWatch.withoutHistory.formUnion(without) }
        return (found, partly)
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
        try await commitAlertChange(id: edited.id, tellOnFailure: true) { engine in
            if let place = engine.rules.firstIndex(where: { $0.id == edited.id }) {
                let before = engine.rules[place]
                engine.rules[place] = before.keepingRecord(from: edited, changedFrom: replaced ?? edited)
                if !engine.rules[place].watch.knowsSide {
                    engine = engine.takingSide(id: edited.id, snapshot: snapshot)
                }
                return AlertChangePlan(old: before, proposed: engine.rules[place], index: place)
            }
            let targetIndex = min(index ?? engine.rules.count, engine.rules.count)
            engine.rules.insert(edited, at: targetIndex)
            engine = engine.takingSide(id: edited.id, snapshot: snapshot)
            return AlertChangePlan(old: nil, proposed: engine.rules[targetIndex], index: targetIndex)
        }
    }

    /// Before the open a new alert on the day's high or low has to be told what the day has done so far.
    func learnDayExtremes(for rule: AlertRule) {
        let now = clock.now
        guard connectionState.isConnected, rule.isEnabled, AlertEvaluator.measuresDayExtreme(rule.condition.kind),
              let symbol = rule.subject.underlyingSymbol, alertWatch.gap == nil else { return }
        changeAlertEngine { $0 = $0.waitingForDayBars(at: now, ofRunningToo: false) }
        guard alertEngineState.rules.first(where: { $0.id == rule.id })?.watch.awaitsDayBars == true else { return }
        alertWatch.questionsOfNewAlerts += 1
        market.track { [weak self] in
            guard let self else { return }
            let bars = await self.alertBars(of: [symbol], interval: .minute1, query: .ending(at: now, durationTradingDays: 1))
            self.alertWatch.questionsOfNewAlerts = max(0, self.alertWatch.questionsOfNewAlerts - 1)
            self.changeAlertEngine { $0 = $0.learningDayExtremes(from: bars, at: now) }
            if bars[symbol] == nil, self.alertWatch.nextLook == nil {
                self.lookAgainLater()
                self.tradingDidChange()
            }
        }
    }
}
