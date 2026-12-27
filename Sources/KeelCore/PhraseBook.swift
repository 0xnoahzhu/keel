import Foundation
import KeelDomain
import KeelStorage

/// Typed reason explaining why order placement, modification, or cancellation is currently disabled (`core.js` `gate`).
public enum TradeGateBlockReason: Sendable, Hashable, Codable {
    case locked
    case replayingPastDay(tradeDateLabel: String)
    case replayingToday(minuteET: Int)
    case disconnected
    case readOnlyAPI
    /// Keel's own switch, or a copy that was opened for reading only (`H02`).
    case viewOnlyInKeel(isForced: Bool)
    case indexNotTradable(symbol: String)
}

/// Gate result evaluated before opening an order review or submitting an order/cancel action (`FEATURE-SPEC.md` §3, §8, `core.js` `gate`).
public struct TradeActionGate: Sendable, Hashable, Codable {
    public let isAllowed: Bool
    public let blockReason: TradeGateBlockReason?
    public let reason: String

    public init(isAllowed: Bool, blockReason: TradeGateBlockReason? = nil, reason: String = "") {
        self.isAllowed = isAllowed
        self.blockReason = blockReason
        self.reason = reason
    }

    public static let allowed = TradeActionGate(isAllowed: true, blockReason: nil, reason: "")
}

/// Persistent top-of-content connection banner state (`FEATURE-SPEC.md` §9.6, `chrome.js` `bannerVm`).
///
/// No always-on connection indicator exists when connected and writable; the banner appears only during an outage,
/// after reconnect or a change of the account by IB Gateway (until explicitly dismissed by the user), or when IB Gateway's Read-Only API is active.
public enum ConnectionBannerState: Sendable, Hashable, Codable {
    case lost(
        sinceTimeText: String,
        attempt: Int,
        title: String,
        body: String,
        attemptSubtitle: String,
        reconnectButtonTitle: String,
        settingsButtonTitle: String
    )
    case restored(
        restoredAtTimeText: String,
        summary: BrokerOutageRecoverySummary,
        title: String,
        body: String,
        dismissButtonTitle: String
    )
    case viewOnly(
        title: String,
        body: String,
        settingsButtonTitle: String
    )
    /// IB Gateway is signed in to another account, and Keel has gone there with it (A49).
    case accountChanged(title: String, body: String, dismissButtonTitle: String)
    /// What an export or an import for another Mac did (A50), and that a problem is noted (A53).
    case anotherMac(title: String, body: String, isProblem: Bool, dismissButtonTitle: String)
    /// Another session of the login has taken the prices (10197), as long as it has them (A94).
    case quotesPaused(title: String, body: String, settingsButtonTitle: String)

    /// Somebody can take it away; the others go with their cause.
    public var canBeDismissed: Bool {
        switch self {
        case .restored, .accountChanged, .anotherMac: true
        case .lost, .viewOnly, .quotesPaused: false
        }
    }

    public var title: String {
        switch self {
        case .lost(_, _, let title, _, _, _, _),
             .restored(_, _, let title, _, _),
             .viewOnly(let title, _, _),
             .accountChanged(let title, _, _), .anotherMac(let title, _, _, _), .quotesPaused(let title, _, _):
            return title
        }
    }

    public var body: String {
        switch self {
        case .lost(_, _, _, let body, _, _, _),
             .restored(_, _, _, let body, _),
             .viewOnly(_, let body, _),
             .accountChanged(_, let body, _), .anotherMac(_, let body, _, _), .quotesPaused(_, let body, _):
            return body
        }
    }
}

/// Canonical honest-copy phrase book (`GLASS-KIT.md` §6 `KG.TEXT`, `FEATURE-SPEC.md` §8, `ANSWERS.md`, `T23`),
/// building localized user-facing text from raw domain values while omitting obsolete pre-23x5 `KG.TEXT.hours` strings.
public struct PhraseBook: Sendable, Hashable {
    public static let english = PhraseBook(localizer: .english)

    public let localizer: Localizer

    public init(localizer: Localizer = .english) {
        self.localizer = localizer
    }

    // MARK: - Honest Provenance & Status Phrases (`KG.TEXT`)

    public var ibPreview: String { localizer.string("phrase.ibPreview") }
    public var est: String { localizer.string("phrase.est") }
    public var estimate: String { localizer.string("phrase.estimate") }
    public var todayFromIBKR: String { localizer.string("phrase.todayFromIBKR") }
    public var ibGateway: String { localizer.string("phrase.ibGateway") }
    public var cancelledTodayOnly: String { localizer.string("phrase.cancelledTodayOnly") }
    public var delayed: String { localizer.string("phrase.delayed") }
    public var delayed15To20Min: String { localizer.string("phrase.delayed15To20Min") }
    public var frozen: String { localizer.string("phrase.frozen") }
    public var ordersStayLive: String { localizer.string("phrase.ordersStayLive") }
    public var viewOnlyTitle: String { localizer.string("phrase.viewOnlyTitle") }
    public var viewOnlyBody: String { localizer.string("phrase.viewOnlyBody") }
    public var reconnectNow: String { localizer.string("phrase.reconnectNow") }
    public var connectionSettings: String { localizer.string("phrase.connectionSettings") }
    public var dismiss: String { localizer.string("phrase.dismiss") }
    public var cancelling: String { localizer.string("phrase.cancelling") }
    public var arming: String { localizer.string("phrase.arming") }
    public var watchesWhileOpen: String { localizer.string("phrase.watchesWhileOpen") }
    public var makeOrderCondition: String { localizer.string("phrase.makeOrderCondition") }
    public var alertProvenanceFull: String { watchesWhileOpen + (localizer.language == .simplifiedChinese ? "" : " ") + makeOrderCondition }
    public var heldAtIB: String { localizer.string("phrase.heldAtIB") }
    public var outsideKeel: String { localizer.string("phrase.outsideKeel") }
    public var scanner: String { localizer.string("phrase.scanner") }
    public var level2: String { localizer.string("phrase.level2") }
    public var topOnly: String { localizer.string("phrase.topOnly") }
    public var streaming: String { localizer.string("phrase.streaming") }
    public var waitingHistory: String { localizer.string("phrase.waitingHistory") }
    public var lockAuth: String { localizer.string("phrase.lockAuth") }
    public var indexNotTradable: String { localizer.string("phrase.indexNotTradable") }
    /// Why an index has no option chain here, with the fund that has one.
    public func indexHasNoChain(of fund: String?) -> String {
        fund.map { localizer.format("phrase.indexNotTradable.fundHasChain", $0) } ?? indexNotTradable
    }
    public var indexNoAlerts: String { localizer.string("phrase.indexNoAlerts") }

    // MARK: - Parameterized Phrases

    public func frozenSince(_ timeText: String) -> String {
        localizer.format("phrase.frozenSince", timeText)
    }

    public func asOf(_ timeText: String) -> String {
        localizer.format("phrase.asOf", timeText)
    }

    public func asOf(minuteET: Int) -> String {
        asOf(localizer.clock.time(minute: minuteET))
    }

    /// Formats `"as of <time>"` for a known instant relative to `tradeDate`, prepending the local weekday when the date differs (`TIME.md` §4).
    public func asOf(date: Date, relativeTo tradeDate: TradeDate) -> String {
        asOf(localizer.formattedTime(of: date, relativeTo: tradeDate))
    }

    public func lostConnection(since timeText: String) -> String {
        localizer.format("phrase.lostConnection", timeText)
    }

    public func tryingToReconnect(attempt: Int) -> String {
        localizer.format("phrase.tryingToReconnect", max(1, attempt))
    }

    public func reconnected(at timeText: String) -> String {
        localizer.format("phrase.reconnectedAt", timeText)
    }

    /// Formats the reconnect catch-up detail matching `chrome.js` line 207.
    public func outageRecoveryDetail(downFor: String, bars: Int, fills: Int) -> String {
        let clampedBars = max(0, bars)
        let clampedFills = max(0, fills)
        if clampedBars == 0 && clampedFills == 0 {
            return localizer.format("phrase.connectionDownNothingMissed", downFor)
        }
        if clampedFills == 0 {
            let key = clampedBars == 1
                ? "phrase.connectionDownBarsOnlyOne"
                : "phrase.connectionDownBarsOnlyMany"
            return localizer.format(key, downFor, clampedBars)
        }
        let barWord = localizer.string(clampedBars == 1 ? "phrase.word.bar" : "phrase.word.bars")
        let fillWord = localizer.string(clampedFills == 1 ? "phrase.word.fill" : "phrase.word.fills")
        return localizer.format(
            "phrase.connectionDownBarsAndFills",
            downFor,
            clampedBars,
            barWord,
            clampedFills,
            fillWord
        )
    }

    /// `PAPER DU•••0000`: how an account is named wherever it is shown or read aloud (`G04`). Nothing but the broker and the files has its
    /// whole number.
    public func accountName(_ number: AccountNumber) -> String { "\(accountModeLabel(number.mode)) \(number.masked)" }

    /// Evaluates the top-of-pane connection banner (`chrome.js` `bannerVm`).
    public func connectionBanner(
        connectionState: BrokerConnectionState,
        lastRecovery: BrokerOutageRecoverySummary?,
        fallbackLostTime: Date? = nil,
        isAfterReset: Bool = false,
        readOnlyReasons: Set<ReadOnlyReason> = [.gateway],
        isTryingOn: Bool = true
    ) -> ConnectionBannerState? {
        switch connectionState {
        case .reconnecting(let lostAt, let attempt):
            let timeText = localizer.formattedTime(of: lostAt, seconds: true)
            return .lost(
                sinceTimeText: timeText,
                attempt: max(1, attempt),
                title: lostConnection(since: timeText),
                body: ordersStayLive,
                attemptSubtitle: isTryingOn ? tryingToReconnect(attempt: max(1, attempt)) : "",
                reconnectButtonTitle: reconnectNow,
                settingsButtonTitle: connectionSettings
            )
        case .disconnected:
            // Without a time none is said; after Reset Keel nothing was lost.
            let timeText = (isAfterReset ? nil : fallbackLostTime).map { localizer.formattedTime(of: $0, seconds: true) }
            return .lost(
                sinceTimeText: timeText ?? "",
                attempt: 1,
                title: timeText.map(lostConnection(since:)) ?? localizer.string("start.notConnected"),
                body: isAfterReset ? localizer.string("phrase.afterReset") : ordersStayLive,
                attemptSubtitle: isAfterReset || !isTryingOn ? "" : tryingToReconnect(attempt: 1),
                reconnectButtonTitle: isAfterReset ? localizer.string("start.connect") : reconnectNow,
                settingsButtonTitle: connectionSettings
            )
        case .connected(_, _, _, let readOnly, _):
            if let recovery = lastRecovery {
                let restoredTime = localizer.formattedTime(of: recovery.restoredAt, seconds: true)
                return .restored(
                    restoredAtTimeText: restoredTime,
                    summary: recovery,
                    title: reconnected(at: restoredTime),
                    body: outageRecoveryDetail(
                        downFor: recovery.formattedDuration,
                        bars: recovery.backfilledBarsCount,
                        fills: recovery.missedFillsCount
                    ),
                    dismissButtonTitle: dismiss
                )
            }
            if readOnly {
                return .viewOnly(
                    title: viewOnlyTitle,
                    body: viewOnlyBody(readOnlyReasons),
                    settingsButtonTitle: connectionSettings
                )
            }
            return nil
        }
    }

    /// The cause that the person meets first: what nothing undoes, then Keel's own switch, then the one of IB Gateway.
    private static func viewOnlyKey(_ key: String, _ reasons: Set<ReadOnlyReason>) -> String {
        reasons.contains(.forced) ? "\(key).forced" : reasons.contains(.keel) ? "\(key).keel" : key
    }

    func viewOnlyBody(_ reasons: Set<ReadOnlyReason>) -> String {
        localizer.string(Self.viewOnlyKey("phrase.viewOnlyBody", reasons))
    }

    /// Evaluates the order-submission gate across lock, replay, disconnection, Read-Only API, and index scope (`core.js` `gate`).
    public func tradeGate(
        isLocked: Bool,
        isReplaying: Bool,
        replayDayOffset: Int,
        replayDayLabel: String,
        replayCalendarMinuteET: Int,
        replayTimestamp: Date? = nil,
        isConnected: Bool,
        areServersAway: Bool = false,
        isReadOnly: Bool,
        readOnlyReasons: Set<ReadOnlyReason> = [.gateway],
        targetAssetKind: AssetKind? = nil,
        targetSymbol: String? = nil
    ) -> TradeActionGate {
        if isLocked {
            return TradeActionGate(
                isAllowed: false,
                blockReason: .locked,
                reason: localizer.string("phrase.gateLocked")
            )
        }
        if targetAssetKind == .index {
            return TradeActionGate(
                isAllowed: false,
                blockReason: .indexNotTradable(symbol: targetSymbol ?? ""),
                reason: indexNotTradable
            )
        }
        if isReplaying {
            if replayDayOffset != 0 {
                return TradeActionGate(
                    isAllowed: false,
                    blockReason: .replayingPastDay(tradeDateLabel: replayDayLabel),
                    reason: localizer.format(
                        "phrase.gateReplayingDay",
                        WorkspaceDayNames(language: localizer.language).translated(replayDayLabel)
                    )
                )
            }
            if localizer.clock.isDefault {
                let hm = KeelFormat.timeOfDay(minute: replayCalendarMinuteET)
                return TradeActionGate(
                    isAllowed: false,
                    blockReason: .replayingToday(minuteET: replayCalendarMinuteET),
                    reason: localizer.format("phrase.gateReplayingTodayAt", hm)
                )
            }
            let shownTime = replayTimestamp.map { localizer.formattedTimeWithZone(of: $0) }
                ?? localizer.clock.withZone(localizer.clock.time(minute: replayCalendarMinuteET), isChinese: localizer.isChinese)
            return TradeActionGate(
                isAllowed: false,
                blockReason: .replayingToday(minuteET: replayCalendarMinuteET),
                reason: localizer.format("time.phrase.gateReplayingTodayAt", shownTime)
            )
        }
        if !isConnected {
            return TradeActionGate(
                isAllowed: false,
                blockReason: .disconnected,
                reason: localizer.string(areServersAway ? "phrase.gateServersAway" : "phrase.gateDisconnected")
            )
        }
        if isReadOnly {
            return TradeActionGate(
                isAllowed: false,
                blockReason: readOnlyReasons.contains(.forced) ? .viewOnlyInKeel(isForced: true)
                    : readOnlyReasons.contains(.keel) ? .viewOnlyInKeel(isForced: false) : .readOnlyAPI,
                reason: localizer.string(Self.viewOnlyKey("phrase.gateViewOnly", readOnlyReasons))
            )
        }
        return .allowed
    }

    // MARK: - Raw-Value Localized Formatters (`ANSWERS.md`)

    public func pageTitle(_ page: WorkspacePageId) -> String {
        switch page {
        case .portfolio: return localizer.string("page.portfolio")
        case .trade: return localizer.string("page.trade")
        case .charts: return localizer.string("page.charts")
        case .history: return localizer.string("page.history")
        case .notifications: return localizer.string("page.notifications")
        }
    }

    public func settingsPaneTitle(_ pane: SettingsPane) -> String {
        switch pane {
        case .general: return localizer.string("settings.pane.general")
        case .trading: return localizer.string("settings.pane.trading")
        case .notifications: return localizer.string("settings.pane.notifications")
        case .privacyAndSecurity: return localizer.string("settings.pane.privacy")
        case .connection: return localizer.string("settings.pane.connection")
        case .dataBudget: return localizer.string("settings.pane.budget")
        case .about: return localizer.string("settings.pane.about")
        }
    }

    /// The begin or the end of a session as a coverage bar names it: `"Fri 8:00 PM"` with its day in the user's language.
    public func sessionEdge(_ label: String) -> String {
        guard let match = label.wholeMatch(of: #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat)( .+)/#) else { return label }
        return "\(WorkspaceDayNames(language: localizer.language).translated(String(match.1)))\(match.2)"
    }

    /// Localized start and end labels of a session span; when `start` and `end` lie more than a day apart, both carry their weekday in the chosen zone (`A198`/`A162`).
    public func sessionEdges(from start: EasternWallTime, to end: EasternWallTime) -> (start: String, end: String) {
        let namesDay = SessionSegment.spansMoreThanADay(from: start, to: end)
        if localizer.clock.isDefault {
            return (
                sessionEdge(SessionSegment.edgeLabel(of: start, namesDay: namesDay)),
                sessionEdge(SessionSegment.edgeLabel(of: end, namesDay: namesDay))
            )
        }
        let sLocal = localizer.clock.wallTime(of: start.toDate())
        let eLocal = localizer.clock.wallTime(of: end.toDate())
        let sTime = localizer.clock.time(minute: sLocal.minuteOfDay)
        let eTime = localizer.clock.time(minute: eLocal.minuteOfDay)
        if namesDay {
            return (
                "\(localizer.shortWeekday(sLocal.date.weekday)) \(sTime)",
                "\(localizer.shortWeekday(eLocal.date.weekday)) \(eTime)"
            )
        }
        return (sTime, eTime)
    }

    /// Localized start and end labels of `segment` (`A198`/`A162`).
    public func sessionEdges(_ segment: SessionSegment) -> (start: String, end: String) {
        sessionEdges(from: segment.start, to: segment.end)
    }

    /// Localized trading-hours row span (`"Fri 8:00 PM to Sun 9:00 PM ET"` / `"Sat 9:00 AM to Mon 10:00 AM HKT"`) (`A198`/`A162`).
    public func sessionSpanET(_ segment: SessionSegment) -> String {
        let (start, end) = sessionEdges(segment)
        if localizer.clock.isDefault {
            return localizer.format("tradeDetail.fact.hoursSpanET", start, end)
        }
        return localizer.format("time.range.toZone", start, end, localizer.clockZoneName)
    }

    public func sessionName(_ session: SessionKind) -> String {
        switch session {
        case .weekend: return localizer.string("session.weekend")
        case .early: return localizer.string("session.early")
        case .overnight: return localizer.string("session.overnight")
        case .pre: return localizer.string("session.pre")
        case .regular: return localizer.string("session.regular")
        case .after: return localizer.string("session.after")
        case .closed: return localizer.string("session.closed")
        }
    }

    /// The name in a narrow piece of the bar of trading hours: `"Pre"`, `"After"`.
    public func shortSessionName(_ session: SessionKind) -> String {
        switch session {
        case .pre: localizer.string("session.short.pre")
        case .regular: localizer.string("session.short.regular")
        case .after: localizer.string("session.short.after")
        case .weekend, .early, .overnight, .closed: sessionName(session)
        }
    }

    public func tradingHoursLabel(_ choice: TradingHoursChoice) -> String {
        switch choice {
        case .regular: return localizer.string("hours.choice.regular")
        case .extended: return localizer.string("hours.choice.extended")
        case .always: return localizer.string("hours.choice.always")
        case .earlyVenueOnly: return localizer.string("hours.choice.earlyVenueOnly")
        }
    }

    public func accountModeLabel(_ mode: AccountMode) -> String {
        switch mode {
        case .paper: return localizer.string("toolbar.paper")
        case .live: return localizer.string("toolbar.live")
        }
    }

    public func permissionLabel(_ permission: BrokerMarketDataPermission) -> String {
        switch permission {
        case .streaming: return streaming
        case .delayed: return delayed15To20Min
        case .unsubscribed: return localizer.string("price.why.notSubscribed")
        case .competingSessionPaused: return localizer.string("settings.data.paused")
        case .unknown: return localizer.string("settings.data.unknown")
        }
    }

    /// Builds the bare toolbar session status phrase from raw schedule data (`HOURS-SPEC.md` §3, `core.js` `session`).
    public func toolbarSessionStatus(
        schedule: SessionSchedule = .usEquities,
        at date: Date
    ) -> String {
        let info = schedule.sessionInfo(at: date)
        let td = schedule.tradeDate(at: date)
        if localizer.clock.isDefault {
            switch info.kind {
            case .regular:
                let closeMin = schedule.regularCloseMinute(on: td) ?? info.closesAtMinute
                return localizer.format("session.toolbar.regularCloses", KeelFormat.timeOfDay(minute: closeMin))
            case .after:
                let afterCloseMin = schedule.afterHoursCloseMinute(on: td) ?? info.closesAtMinute
                return localizer.format("session.toolbar.afterUntil", KeelFormat.timeOfDay(minute: afterCloseMin))
            case .weekend:
                let end = KeelFormat.timeOfDay(minute: info.closesAtMinute)
                guard let last = info.closesAt?.calendarDate, last != EasternWallTime(date: date).calendarDate else {
                    return localizer.format("session.toolbar.weekendUntil", end)
                }
                let day = WorkspaceDayNames(language: localizer.language).longWeekday(last)
                return localizer.format("session.weekendUntilDay", day, end)
            case .early:
                return localizer.format("session.toolbar.earlyUntil", KeelFormat.timeOfDay(minute: info.closesAtMinute))
            case .overnight:
                return localizer.format("session.toolbar.overnightUntilPre", KeelFormat.timeOfDay(minute: info.closesAtMinute))
            case .pre:
                let regOpen = schedule.regularOpenMinute(on: td) ?? info.closesAtMinute
                return localizer.format("session.toolbar.preOpens", KeelFormat.timeOfDay(minute: regOpen))
            case .closed:
                if localizer.language == .english {
                    return "\(info.toolbarText) ET"
                }
                let nextPhrase = sessionName(info.nextKind) + TradingPhrases(localizer: localizer, now: date).term("\(info.closesAtLabel) ET")
                return localizer.format("session.toolbar.closedNext", nextPhrase)
            }
        }
        let transitionDate = info.closesAt?.toDate() ?? date
        func boundary(_ target: Date, longWeekday: Bool) -> String {
            localizer.formattedBoundary(
                target,
                relativeToNow: date,
                includeZone: true,
                useLongWeekday: longWeekday,
                allowTomorrowInNewYork: false
            )
        }
        switch info.kind {
        case .regular:
            let target = schedule.regularCloseMinute(on: td).map { td.easternDate(minuteOfDay: $0) } ?? transitionDate
            return localizer.format("time.session.toolbar.regularCloses", boundary(target, longWeekday: false))
        case .after:
            let target = schedule.afterHoursCloseMinute(on: td).map { td.easternDate(minuteOfDay: $0) } ?? transitionDate
            return localizer.format("time.session.toolbar.afterUntil", boundary(target, longWeekday: false))
        case .weekend:
            return localizer.format("time.session.toolbar.weekendUntil", boundary(transitionDate, longWeekday: true))
        case .early:
            return localizer.format("time.session.toolbar.earlyUntil", boundary(transitionDate, longWeekday: false))
        case .overnight:
            return localizer.format("time.session.toolbar.overnightUntilPre", boundary(transitionDate, longWeekday: false))
        case .pre:
            let target = schedule.regularOpenMinute(on: td).map { td.easternDate(minuteOfDay: $0) } ?? transitionDate
            return localizer.format("time.session.toolbar.preOpens", boundary(target, longWeekday: false))
        case .closed:
            let opens = localizer.format("time.session.opensAt", sessionName(info.nextKind), boundary(transitionDate, longWeekday: true))
            return localizer.format("session.toolbar.closedNext", opens)
        }
    }

    internal static func easternClockLabel(for date: Date) -> String {
        let wall = EasternWallTime(date: date)
        return KeelFormat.timeOfDay(minute: wall.minuteOfDay, second: wall.second)
    }
}
