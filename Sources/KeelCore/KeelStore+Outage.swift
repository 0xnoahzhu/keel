import Foundation
import KeelDomain

/// What Keel says while a connection is lost and after it is back (`A99`): who is away, whether a try is running, and what was missed.
struct OutageDesk {
    enum Try { case running, failed }

    /// The try the person asked for with Reconnect Now, until the next one begins by itself.
    var ownTry: Try?
    var ownTries = 0

    /// Interruptions that follow each other closely. They have one entry at the bell.
    struct Series {
        let notificationId: String
        let firstLostAt: Date
        var count = 1
        /// `nil` while the connection is lost.
        var endedAt: Date?
        /// Whether only IBKR's servers were away, every time.
        var wasOnlyServers: Bool
        /// The same of the last time alone.
        var isOnlyServersNow: Bool
        /// Every time that is over (`A102`).
        var gaps: [DateInterval] = []
    }

    /// An interruption that begins sooner than this after the last one belongs to it.
    static let secondsOfOneSeries: TimeInterval = 600
    /// One that is over before this is not heard.
    static let secondsBeforeSound: TimeInterval = 5
    /// So long the line about a connection that is back stays.
    static let secondsOfLine: TimeInterval = 60

    var series: Series?
    /// The outage that is over last. The line about it leaves, its entry at the bell goes on telling what was found.
    var last: BrokerOutageRecoverySummary?
    var lastWasOnlyServers: Bool { series?.isOnlyServersNow == true }
    var sound: Task<Void, Never>?
    var leaving: Task<Void, Never>?
    /// The connection is back, and the broker still collects what came meanwhile. Until it says so the line of the outage stays: without
    /// it the page would jump up and down again (A117).
    var isWaitingForWord = false
    var waiting: Task<Void, Never>?
    /// Longer than this nobody waits for that word.
    static let secondsForWord: TimeInterval = 10

    mutating func endTasks() {
        sound?.cancel()
        leaving?.cancel()
        waiting?.cancel()
        (sound, leaving, waiting, isWaitingForWord) = (nil, nil, nil, false)
    }

    mutating func forget() {
        endTasks()
        (series, last) = (nil, nil)
    }
}

/// What the search has found so far of an outage that is over.
struct OutageFindings: Equatable {
    enum Alerts { case beingLookedUp, notLookedUp, lookedUp }

    var bars: Int
    var fills: Int
    var fillsWereRead: Bool
    var alerts: Alerts
    /// Alerts that came true while nobody watched.
    var alertsCameTrue: Int
    /// Alerts on something that no history tells, so that nobody knows what they missed (`A121`).
    var alertsNotChecked = 0

    /// Everything has been looked through, and nothing was found.
    var isNothing: Bool {
        bars == 0 && fills == 0 && fillsWereRead && alerts == .lookedUp && alertsCameTrue == 0 && alertsNotChecked == 0
    }
}

extension KeelStore {
    /// IB Gateway is there, and its own connection to IBKR is not. No attempt helps: it says by itself when that is back.
    public var areServersAway: Bool {
        guard case .reconnecting = connectionState else { return false }
        return gatewayInfo?.problem == .serversAway
    }

    /// The same before the first connection stands.
    var isWithoutServersFromStart: Bool { firstConnectionDesk.state == .refused(Self.serversAway) }

    // MARK: - At the Bell

    /// The connection is lost: an entry, or one more in the entry of the last interruption when that was a moment ago. The sound and the
    /// notice of macOS wait, so that a hiccup is not heard.
    func tellOfOutage(at lostAt: Date) async {
        outageDesk.endTasks()
        outageDesk.last = nil
        var series: OutageDesk.Series
        if let before = outageDesk.series, let endedAt = before.endedAt, lostAt.timeIntervalSince(endedAt) < OutageDesk.secondsOfOneSeries {
            series = before
            series.count += 1
            series.endedAt = nil
            (series.wasOnlyServers, series.isOnlyServersNow) = (series.wasOnlyServers && areServersAway, areServersAway)
        } else {
            series = OutageDesk.Series(
                notificationId: nextGeneratedNotificationId(prefix: "conn"), firstLostAt: lostAt, wasOnlyServers: areServersAway,
                isOnlyServersNow: areServersAway
            )
        }
        outageDesk.series = series
        activeOutageNotificationId = series.notificationId
        let item = NotificationItem(
            id: series.notificationId, timestamp: lostAt, kind: .connection, title: titleOfOutage(series, lasted: nil),
            body: "Prices are frozen since \(Localizer.english.standingTime(lostAt, now: lostAt)). Working orders stay live at IBKR.",
            actionGuidance: areServersAway ? "It comes back by itself." : "Keel keeps trying to reconnect.",
            isUnread: true, interruptions: series.gaps
        )
        await keepOutageEntry(item)
        await refreshNotificationsAndUndoState()
        outageDesk.sound = Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(OutageDesk.secondsBeforeSound))) != nil, let self, !Task.isCancelled,
                  !connectionState.isConnected, activeOutageNotificationId == item.id else { return }
            await deliverCategoryNotification(
                preferenceKind: .connection, soundCue: .connectionLost, owner: .everyone, item: item, isKept: true
            )
        }
    }

    /// Another word of an outage that is not over: it can have grown from IBKR's servers to IB Gateway itself.
    func outageGoesOn() {
        guard var series = outageDesk.series, series.endedAt == nil, !areServersAway else { return }
        (series.wasOnlyServers, series.isOnlyServersNow) = (false, false)
        outageDesk.series = series
    }

    /// Connected again after an outage that the person was told of.
    func waitForWordOfRecovery() {
        guard activeOutageNotificationId != nil else { return }
        outageDesk.waiting?.cancel()
        outageDesk.isWaitingForWord = true
        outageDesk.waiting = Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(OutageDesk.secondsForWord))) != nil, let self, !Task.isCancelled else { return }
            outageDesk.isWaitingForWord = false
            notifyT16StateChanged()
        }
    }

    /// The line of an outage that is over, until `Reconnected` is ready to take its place.
    var bannerBeforeWord: ConnectionBannerState? {
        guard connectionState.isConnected, outageDesk.isWaitingForWord, lastOutageRecovery == nil, let lost = lastDisconnectedAt,
              case .lost(let since, let attempt, let title, let body, _, _, let settings)? = phraseBook.connectionBanner(
                  connectionState: .disconnected, lastRecovery: nil, fallbackLostTime: lost, isAfterReset: false
              ) else { return nil }
        return .lost(
            sinceTimeText: since, attempt: attempt, title: outageDesk.lastWasOnlyServers ? localizer.format("outage.serversAway", since) : title,
            body: body, attemptSubtitle: localizer.string("start.connecting"), reconnectButtonTitle: "", settingsButtonTitle: settings
        )
    }

    /// The connection is back: the entry says how long it was, or how often, and the line above the pages leaves after a while.
    func tellOfRecovery(_ summary: BrokerOutageRecoverySummary) async {
        outageDesk.endTasks()
        outageDesk.last = summary
        outageDesk.leaving = Task { @MainActor [weak self, clock] in
            var pause = OutageDesk.secondsOfLine
            while (try? await clock.sleep(for: .seconds(pause))) != nil {
                guard let self, !Task.isCancelled, lastOutageRecovery == summary else { return }
                pause = 5
                // It has not said yet what it stands there for.
                if findings(of: summary).alerts == .beingLookedUp { continue }
                // The rows would move up under the pointer: a click then meets another position (A111).
                if activePage == .portfolio, portfolioState.isPositionsTableHovered { continue }
                lastOutageRecovery = nil
                return notifyT16StateChanged()
            }
        }
        guard let id = activeOutageNotificationId else { return }
        activeOutageNotificationId = nil
        guard var series = outageDesk.series, series.notificationId == id else { return }
        series.endedAt = summary.restoredAt
        series.gaps.append(DateInterval(start: summary.lostAt, end: max(summary.lostAt, summary.restoredAt)))
        outageDesk.series = series
        let restored = PhraseBook.easternClockLabel(for: summary.restoredAt)
        var entry = NotificationItem(
            id: id, timestamp: summary.restoredAt, kind: .connection, title: titleOfOutage(series, lasted: summary.formattedDuration),
            body: series.count == 1 ? "Back since \(restored)."
                : EngineText.englishTemplate("notifications.text.backAgain").filled([
                    "from": PhraseBook.easternClockLabel(for: series.firstLostAt), "t": restored
                ]),
            isUnread: true
        )
        entry.interruptions = series.gaps
        await keepOutageEntry(entry)
    }

    private func keepOutageEntry(_ item: NotificationItem) async {
        guard settings.channels(for: .connection).inKeel else { return }
        await log.attempt("keep a notification") { try await notificationStore.append(item, of: .everyone, asOf: clock.now) }
    }

    /// `IB Gateway connection lost`, `… for 0:42`, `… 3 times`; in English, as every entry is kept.
    private func titleOfOutage(_ series: OutageDesk.Series, lasted: String?) -> String {
        let ending = series.count > 1 ? "Times" : lasted == nil ? "" : "For"
        let key = "notifications.text.\(series.wasOnlyServers ? "serversLost" : "lost")\(ending)"
        return EngineText.englishTemplate(key).filled(["n": KeelFormat.integer(series.count), "span": lasted ?? ""])
    }

    /// The state changed by itself: what the person tried is over.
    func ownTryIsOver() { if outageDesk.ownTry == .failed { outageDesk.ownTry = nil } }

    /// One attempt that the person asked for. The line above the pages shows that it runs, and whether it reached the Gateway.
    func tryToReconnect(_ attempt: () async -> Bool) async {
        outageDesk.ownTries += 1
        let number = outageDesk.ownTries
        outageDesk.ownTry = .running
        notifyT16StateChanged()
        let isReached = await attempt()
        guard number == outageDesk.ownTries else { return }
        outageDesk.ownTry = isReached || connectionState.isConnected ? nil : .failed
        notifyT16StateChanged()
    }

    /// The line about a connection, with what only the store knows.
    func outageBanner(_ banner: ConnectionBannerState?) -> ConnectionBannerState? {
        switch banner {
        case .lost(let since, let attempt, let title, let body, let subtitle, let reconnect, let settings)?:
            if areServersAway {
                return .lost(
                    sinceTimeText: since, attempt: attempt, title: localizer.format("outage.serversAway", since), body: body,
                    attemptSubtitle: localizer.string("outage.serversComeBack"), reconnectButtonTitle: "", settingsButtonTitle: settings
                )
            }
            let told: String = switch outageDesk.ownTry {
            case nil: subtitle
            case .running?: localizer.string("start.connecting")
            case .failed?: localizer.format("outage.notReached", attempt)
            }
            return .lost(
                sinceTimeText: since, attempt: attempt, title: title, body: body, attemptSubtitle: told,
                reconnectButtonTitle: outageDesk.ownTry == .running ? "" : reconnect, settingsButtonTitle: settings
            )
        case .restored(let time, let summary, let title, _, let dismiss)?:
            return .restored(
                restoredAtTimeText: time, summary: summary, title: title, body: outageSentence(summary), dismissButtonTitle: dismiss
            )
        default: return banner
        }
    }

    func findings(of recovery: BrokerOutageRecoverySummary) -> OutageFindings {
        let owed = alertWatch.notLookedUp.contains { $0.why == .outage && $0.end >= recovery.lostAt }
        let sounded = alertEngineState.rules.filter { rule in
            rule.sounds.contains { $0.occurredDuringOutageGap && $0.timestamp >= recovery.lostAt }
        }
        return OutageFindings(
            bars: recovery.backfilledBarsCount, fills: recovery.missedFillsCount, fillsWereRead: recovery.fillsWereRead,
            alerts: alertWatch.gap != nil || alertWatch.search != nil ? .beingLookedUp : owed ? .notLookedUp : .lookedUp,
            alertsCameTrue: alertWatch.cameTrueInOutage.union(sounded.map(\.id)).count,
            alertsNotChecked: alertsNotChecked(since: recovery.lostAt)
        )
    }

    /// `The connection was down for 0:34. Caught up: 1 fill. 2 alerts came true.` Nothing that is 0 has a part of its own, and nothing is
    /// called complete before it is.
    private func outageSentence(_ recovery: BrokerOutageRecoverySummary) -> String {
        let found = findings(of: recovery), duration = recovery.formattedDuration
        if found.isNothing, let lost = trading.lastNotArrivedAt, lost >= recovery.lostAt {
            return tradingPhrases.together(
                [localizer.format("outage.downFor", duration), localizer.string("outage.orderNotArrived")],
                isFullWidth: localizer.language == .simplifiedChinese
            )
        }
        if found.isNothing { return phraseBook.outageRecoveryDetail(downFor: duration, bars: 0, fills: 0) }
        var parts: [String] = []
        switch (found.bars, found.fills) {
        case (0, 0): parts = [localizer.format("outage.downFor", duration)] + (found.fillsWereRead ? [localizer.string("outage.noFills")] : [])
        case (0, let fills):
            parts = [
                localizer.format("outage.downFor", duration),
                localizer.counted(fills, one: "outage.caughtUp.fill", many: "outage.caughtUp.fills")
            ]
        case (let bars, 0) where !found.fillsWereRead:
            parts = [
                localizer.format("outage.downFor", duration), localizer.counted(bars, one: "outage.caughtUp.bar", many: "outage.caughtUp.bars")
            ]
        case (let bars, let fills): parts = [phraseBook.outageRecoveryDetail(downFor: duration, bars: bars, fills: fills)]
        }
        if !found.fillsWereRead { parts.append(localizer.string("outage.fillsNotRead")) }
        if found.alertsCameTrue > 0 {
            parts.append(localizer.counted(found.alertsCameTrue, one: "outage.alert", many: "outage.alerts"))
        }
        if found.alertsNotChecked > 0 {
            parts.append(localizer.counted(found.alertsNotChecked, one: "outage.alertNotChecked", many: "outage.alertsNotChecked"))
        }
        switch found.alerts {
        case .beingLookedUp: parts.append(localizer.string("outage.lookingUp"))
        case .notLookedUp: parts.append(localizer.string("outage.notLookedUp"))
        case .lookedUp: break
        }
        return parts.joined(separator: localizer.language == .english ? " " : "")
    }
}
