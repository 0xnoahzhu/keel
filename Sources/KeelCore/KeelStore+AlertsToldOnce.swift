import Foundation
import KeelDomain
import KeelStorage

/// A crossing that the history shows, of an alert whose first price after the stretch can still sound (`PLAN.md` A107).
struct AwaitedCrossing: Sendable {
    let crossing: MissedAlertCrossing
    /// The stretch, with this alert alone: the file keeps it as one that was not looked up.
    let stretch: AlertWatching.Stretch
    /// Whether it stood past its level at the end of the stretch.
    let isStanding: Bool
    let isLater: Bool
    var until: Date
    /// No price sounds for it any more: the entry has to say it.
    var isDecided = false

    /// Whether both stand in one entry.
    func isTold(with other: AwaitedCrossing) -> Bool {
        stretch.start == other.stretch.start && stretch.end == other.stretch.end && stretch.why == other.stretch.why
            && stretch.account == other.stretch.account && isLater == other.isLater
    }

    /// So long after the return of the connection a price is waited for. Then the entry says it, and no sound does.
    static let patience: TimeInterval = 120
}

extension AlertWatching.Stretch.Why {
    var gap: MissedAlertScanner.Gap {
        switch self {
        case .closed: .closed
        case .outage: .outage
        case .away: .away
        }
    }
}

extension KeelStore {
    // MARK: - Told Once

    /// A stretch of which a first price may still tell something. What is decided already waits with the rest for their one entry.
    func awaitFirstPrice(
        of result: MissedAlertScanResult, _ rules: [AlertRule], in stretch: AlertWatching.Stretch, account: AccountNumber?, isLater: Bool
    ) {
        for crossing in result.awaited + result.crossings {
            // One word about an alert is enough, also when it crossed in two stretches before the first price.
            guard let rule = rules.first(where: { $0.id == crossing.alertId }),
                  !alertWatch.awaited.contains(where: { $0.crossing.alertId == rule.id }) else { continue }
            var own = stretch
            (own.rules, own.account) = ([rule], account)
            alertWatch.awaited.append(AwaitedCrossing(
                crossing: crossing, stretch: own, isStanding: result.soundsNow.contains(rule.id), isLater: isLater,
                until: clock.now.addingTimeInterval(AwaitedCrossing.patience),
                isDecided: !result.soundsNow.contains(rule.id) && !result.undecided.contains(rule.id)
            ))
        }
    }

    /// The connection was away once more: the first price can only come now.
    func awaitedCrossingsWaitAgain() {
        let until = clock.now.addingTimeInterval(AwaitedCrossing.patience)
        for index in alertWatch.awaited.indices { alertWatch.awaited[index].until = until }
    }

    /// Called after every price and by the clock: what has sounded is told, and what will not sound any more the entry says.
    @discardableResult
    func settleAwaitedCrossings() async -> Bool {
        guard !alertWatch.awaited.isEmpty, connectionState.isConnected, alertEngineState.wasConnectedLastStep else { return false }
        let now = clock.now
        var open: [AwaitedCrossing] = [], decidedNow: Set<String> = []
        for var one in alertWatch.awaited {
            // Those of an account that is not signed in wait until it is back.
            if one.stretch.account == nil || one.stretch.account == shownAccount {
                guard let old = one.stretch.rules.first, let rule = alertEngineState.rules.first(where: { $0.id == old.id }),
                      rule.isEnabled, Self.isSame(old, rule) else { continue }
                if !one.isDecided {
                    switch rule.crossing(inGapEndedAt: one.stretch.end, at: now, schedule: MissedAlertScanner.schedule(of: rule)) {
                    case .sounded: continue
                    case .canStillSound where now < one.until: break
                    case .canStillSound, .hasToBeTold:
                        one.isDecided = true
                        if one.isStanding { decidedNow.insert(rule.id) }
                    }
                }
            }
            open.append(one)
        }
        // One stretch has one entry: it is written when the last one of it is decided. Kept before anything is waited for: the next price
        // comes while this is being told.
        let waiting = open.filter { one in open.contains { !$0.isDecided && $0.isTold(with: one) } }
        var told = open.filter { one in one.isDecided && !waiting.contains { $0.isTold(with: one) } }
        alertWatch.awaited = waiting
        changeAlertEngine { $0 = $0.crossingsWereTold(decidedNow) }
        guard !told.isEmpty else { return false }
        while let first = told.first {
            let together = told.filter(first.isTold)
            told.removeAll(where: first.isTold)
            await keepMissedEntry(
                together.map(\.crossing), in: first.stretch, account: first.stretch.account, isLater: first.isLater,
                suffix: "-\(first.crossing.alertId)"
            )
        }
        await saveWatchedUntil()
        return true
    }

    // MARK: - What Nobody Can Look Up

    /// No history tells the price of an option, a halt, a bid or the profit of a position: what happened to it in a stretch without a
    /// connection is not known. IBKR has the headlines, when it answers (`A121`).
    func noteNotChecked(_ stretch: AlertWatching.Stretch) {
        guard stretch.why != .closed else { return }
        // The headlines can be asked for: `tellMissedHeadlines`.
        for rule in stretch.rules where rule.isEnabled && rule.condition.kind != .newHeadline
            && MissedAlertScanner.leavesOpen(rule, from: stretch.start, to: stretch.end) { alertWatch.notChecked[rule.id] = stretch }
    }

    /// The alerts of which nobody knows what they missed in the outage that ended last. That stays so when one of them has sounded since,
    /// was changed or is off.
    func alertsNotChecked(since lostAt: Date) -> Int {
        alertWatch.notChecked.values.count { $0.why == .outage && $0.end >= lostAt }
    }

    private func notCheckedStretch(of rule: AlertRule) -> AlertWatching.Stretch? {
        guard rule.isEnabled, let stretch = alertWatch.notChecked[rule.id],
              stretch.rules.contains(where: { $0.id == rule.id && Self.isSame($0, rule) }) else { return nil }
        return stretch
    }

    /// `Watching. Not checked 1:40 to 1:52 PM: IBKR has no history of an option\u{2019}s price`, on the trade date of that stretch. Of
    /// everything else the first two sentences.
    func notCheckedStatus(_ rule: AlertRule) -> String? {
        guard let stretch = notCheckedStretch(of: rule),
              SessionSchedule.usEquities.tradeDate(at: stretch.end) == SessionSchedule.usEquities.tradeDate(at: clock.now),
              rule.lastSound.map({ $0.timestamp < stretch.end }) ?? true else { return nil }
        let (first, last) = (EasternWallTime(date: stretch.start).timeLabel, EasternWallTime(date: stretch.end).timeLabel)
        // Less than a minute has one time, not two that are the same.
        let isMoment = first == last && stretch.end.timeIntervalSince(stretch.start) < 60
        let window = isMoment ? last : MissedAlertScanner.formatGapWindow(from: stretch.start, to: stretch.end)
        return [.optionPriceAbove, .optionPriceBelow].contains(rule.condition.kind) ? Self.optionNotCheckedStatus(window)
            : "Watching. Not checked \(window)"
    }

    // MARK: - Headlines of an Outage

    /// Asks for the headlines that came while the line was away, and tells the alerts that waited for one in an entry of their own.
    func tellMissedHeadlines(of stretch: AlertWatching.Stretch) async {
        guard stretch.why != .closed else { return }
        let rules = stretch.rules.filter { rule in
            rule.isEnabled && rule.condition.kind == .newHeadline
                && alertEngineState.rules.contains { $0.id == rule.id && $0.isEnabled && Self.isSame($0, rule) }
        }
        guard !rules.isEmpty else { return }
        let found = await headlines(for: rules)
        for rule in rules where rule.subject.underlyingSymbol.map({ found[$0] == nil }) ?? true
            && MissedAlertScanner.leavesOpen(rule, from: stretch.start, to: stretch.end) { alertWatch.notChecked[rule.id] = stretch }
        let missed = missedHeadlines(found, of: rules, in: stretch)
        guard !missed.isEmpty else { return tradingDidChange() }
        if stretch.why == .outage { alertWatch.cameTrueInOutage.formUnion(missed.map(\.alertId)) }
        await keepMissedEntry(missed, in: stretch, account: nil, isLater: false, suffix: "-headlines")
    }

    /// The newest headlines of the symbols whose alerts wait for one.
    private func headlines(for rules: [AlertRule]) async -> [String: [NewsHeadline]] {
        var found: [String: [NewsHeadline]] = [:]
        let symbols = rules.filter { $0.isEnabled && $0.condition.kind == .newHeadline }.compactMap(\.subject.underlyingSymbol)
        for symbol in Set(symbols).sorted() {
            found[symbol] = await log.attempt("headlines for an alert") { try await broker.headlines(symbol: symbol, limit: 50) }
        }
        return found
    }

    /// The first headline of each alert that came while nobody listened. They are not told once more when the line brings them late.
    private func missedHeadlines(
        _ headlines: [String: [NewsHeadline]], of rules: [AlertRule], in stretch: AlertWatching.Stretch
    ) -> [MissedAlertCrossing] {
        rules.compactMap { rule in
            guard let symbol = rule.subject.underlyingSymbol, let known = headlines[symbol],
                  let present = alertEngineState.rules.first(where: { $0.id == rule.id }) else { return nil }
            let fresh = known.map {
                AlertHeadlineEvent(id: $0.id, symbol: symbol, provider: $0.providerCode, headline: $0.headline, timestamp: $0.timestamp)
            }
            guard let missed = MissedAlertScanner.missedHeadlines(fresh, of: present, from: stretch.start, to: stretch.end) else { return nil }
            changeAlertEngine { $0 = $0.headlinesWereTold(missed.ids, of: rule.id) }
            return missed.crossing
        }
    }

    static func optionNotCheckedStatus(_ window: String) -> String {
        "Watching. Not checked \(window): IBKR has no history of an option\u{2019}s price"
    }

    /// What the state line of an alert leaves out once it shows the distance to the market: it goes into the help of the row.
    func alertRemark(_ rule: AlertRule) -> String? {
        if hasNoHistory(rule) { return Self.noHistoryStatus }
        return notCheckedStatus(rule)
    }

    // MARK: - What Keel Knows

    /// IB Gateway is there and IBKR behind it is not, in an outage or since the start.
    var isOnlyIBKRAway: Bool { areServersAway || isWithoutServersFromStart }

    /// Where nothing can come, short.
    var noConnectionText: String { localizer.string(isOnlyIBKRAway ? "market.serversAway" : "market.notConnected") }

    /// Whether IBKR has named all positions of the shown account on this connection. Without it no position is closed, and none is not "none".
    public var arePositionsKnown: Bool { alertWatch.hasLivePositions }

    /// Whether IBKR has sent its list of open orders on this connection, and IB Gateway shows orders at all. Without it no stop is missing.
    public var areOrdersKnown: Bool { alertWatch.hasLiveOrders }

    /// Whether IBKR has also sent its list of finished orders on this connection (`A220`).
    public var areFinishedOrdersKnown: Bool { areOrdersKnown && gatewayInfo?.knowsFinishedOrders != false }

    /// Positions have come, or the broker has said that its list is whole: the one place that answers `arePositionsKnown`.
    func positionsCame() {
        alertWatch.hasLivePositions = connectionState.isConnected && gatewayInfo?.knowsPositions != false && alertWatch.havePositionsCome
        guard alertWatch.hasLivePositions else { return }
        alertWatch.positionsSeen.formUnion(livePositions.map(\.id))
        anotherMac.positionsCame()
    }

    /// The same for `areOrdersKnown`.
    func ordersCame() {
        alertWatch.hasLiveOrders = connectionState.isConnected && gatewayInfo?.showsOrders != false && gatewayInfo?.knowsOrders != false
            && alertWatch.haveOrdersCome
        watchForSilentOrders()
    }

    /// IB Gateway said something about itself: a list can be whole now that was not before, or orders are hidden.
    /// Returns whether an answer is another one than before.
    func listsMayBeWhole() -> Bool {
        let before = (alertWatch.hasLivePositions, alertWatch.hasLiveOrders)
        let arePositionsWhole = connectionState.isConnected && gatewayInfo?.knowsPositions != false && alertWatch.havePositionsCome
        if arePositionsWhole != before.0 { positionsCame() }
        ordersCame()
        return before != (alertWatch.hasLivePositions, alertWatch.hasLiveOrders)
    }
}
