import Foundation

// MARK: - Do Not Disturb, Configuration, Inputs & Engine State

/// Temporary Do Not Disturb window silencing user-alert chimes and OS banners while continuing to record fires in the bell (`ALERTS.md` §5 & §7).
public enum AlertDoNotDisturbMode: Sendable, Hashable, Codable {
    case off
    case until(Date)

    /// Silences user alerts for 1 hour from `now` (`"For 1 Hour"`).
    public static func forOneHour(from now: Date) -> AlertDoNotDisturbMode {
        .until(now.addingTimeInterval(3_600))
    }

    /// Silences user alerts until the next `9:00 AM` ET (`"Until 9:00 AM ET"`).
    public static func untilNineAMET(from now: Date) -> AlertDoNotDisturbMode {
        let wall = EasternWallTime(date: now)
        let targetDate: TradeDate
        if wall.minuteOfDay < 540 {
            targetDate = wall.calendarDate
        } else {
            targetDate = wall.calendarDate.addingCalendarDays(1)
        }
        return .until(targetDate.easternDate(hour: 9, minute: 0))
    }

    /// True when Do Not Disturb is active at `now`.
    public func isActive(at now: Date) -> Bool {
        switch self {
        case .off:
            return false
        case .until(let deadline):
            return now < deadline
        }
    }

    /// Collapses expired `.until` deadlines back to `.off` (`ALERTS.md` §5: `"ends by itself"`).
    public func normalized(at now: Date) -> AlertDoNotDisturbMode {
        isActive(at: now) ? self : .off
    }

    /// Header status text shown in the Bell `Alerts` tab while active (`"Quiet until 3:10 PM"`, `ALERTS.md` §5).
    public func headerStatusText(at now: Date) -> String? {
        guard case .until(let deadline) = self, now < deadline else {
            return nil
        }
        let wall = EasternWallTime(date: deadline)
        return "Quiet until \(wall.timeLabel)"
    }
}

/// Configurable engine settings (`ANSWERS.md` Q2: `"Each of these is a setting, not a constant"`).
public struct AlertEngineConfiguration: Sendable, Hashable, Codable {
    public var defaultRepeatRule: AlertRepeatRule
    public var defaultHours: AlertHoursChoice
    public var defaultQuietMinutes: Int
    public var redactLockedNotifications: Bool
    public var redactBalancesInNotifications: Bool
    public var allowIndexAlerts: Bool
    public var letAlertsThroughFocus: Bool
    public var scanMissedWhileClosed: Bool
    public var coalesceLimitPerMinute: Int

    public init(
        defaultRepeatRule: AlertRepeatRule = .onlyOnce,
        defaultHours: AlertHoursChoice = .preMarketToAfterHours,
        defaultQuietMinutes: Int = 5,
        redactLockedNotifications: Bool = true,
        redactBalancesInNotifications: Bool = false,
        allowIndexAlerts: Bool = false,
        letAlertsThroughFocus: Bool = false,
        scanMissedWhileClosed: Bool = true,
        coalesceLimitPerMinute: Int = 20
    ) {
        self.defaultRepeatRule = defaultRepeatRule
        self.defaultHours = defaultHours
        self.defaultQuietMinutes = max(0, defaultQuietMinutes)
        self.redactLockedNotifications = redactLockedNotifications
        self.redactBalancesInNotifications = redactBalancesInNotifications
        self.allowIndexAlerts = allowIndexAlerts
        self.letAlertsThroughFocus = letAlertsThroughFocus
        self.scanMissedWhileClosed = scanMissedWhileClosed
        self.coalesceLimitPerMinute = max(1, coalesceLimitPerMinute)
    }
}

/// Lookup key for historical/live bar series supplied to indicator alerts (`symbol`, or the `Contract.id` of a stock or ETF, + `BarInterval`).
public struct AlertBarSeriesKey: Sendable, Hashable, Codable {
    public let symbol: String
    public let interval: BarInterval

    public init(symbol: String, interval: BarInterval) {
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.interval = interval
    }
}

/// Incoming IB news headline event evaluated against `New Headline` (`news`) alerts (`ALERTS2.md`, `ALERTS.md` §3.3).
public struct AlertHeadlineEvent: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let symbol: String
    public let provider: String
    public let headline: String
    public let timestamp: Date

    public init(
        id: String,
        symbol: String,
        provider: String,
        headline: String,
        timestamp: Date
    ) {
        self.id = id
        self.symbol = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.provider = provider
        self.headline = headline
        self.timestamp = timestamp
    }
}

/// Complete market, account, position, bar, and app-state input for one step of `AlertEvaluator`.
public struct AlertMarketSnapshot: Sendable, Hashable {
    public let timestamp: Date
    public let isConnected: Bool
    public let isLocked: Bool
    public let isAppInForeground: Bool
    public let quotesBySymbol: [String: Quote]
    public let quotesByContractId: [String: Quote]
    public let positionsById: [String: Position]
    /// `true` once IB has sent the positions on the line that is open now: only then one that is missing is closed.
    public let arePositionsKnown: Bool
    public let workingOrders: [Order]
    /// `true` once the orders of this login have come on the line that is open now: only then a stop that is missing is gone.
    public let areOrdersKnown: Bool
    public let account: AccountFigures?
    /// `false` until IB has sent the day's profit and loss: before that `AccountFigures` carries a zero.
    public let isDayPnLKnown: Bool
    public let barsBySeries: [AlertBarSeriesKey: [Bar]]
    public let usualSlotVolumeBySymbolAndMinute: [String: [Int: Double]]
    public let headlines: [AlertHeadlineEvent]
    public let unwatchedAlertIdsNoLine: Set<String>
    public let hasNewsProviders: Bool
    public let expiredContractLabelsById: [String: String]
    public let closedPositionIds: Set<String>
    public let schedule: SessionSchedule

    public init(
        timestamp: Date,
        isConnected: Bool = true,
        isLocked: Bool = false,
        isAppInForeground: Bool = true,
        quotesBySymbol: [String: Quote] = [:],
        quotesByContractId: [String: Quote] = [:],
        positionsById: [String: Position] = [:],
        workingOrders: [Order] = [],
        account: AccountFigures? = nil,
        barsBySeries: [AlertBarSeriesKey: [Bar]] = [:],
        usualSlotVolumeBySymbolAndMinute: [String: [Int: Double]] = [:],
        headlines: [AlertHeadlineEvent] = [],
        unwatchedAlertIdsNoLine: Set<String> = [],
        hasNewsProviders: Bool = true,
        expiredContractLabelsById: [String: String] = [:],
        closedPositionIds: Set<String> = [],
        schedule: SessionSchedule = .usEquities,
        isDayPnLKnown: Bool = true,
        arePositionsKnown: Bool = false,
        areOrdersKnown: Bool = false
    ) {
        self.timestamp = timestamp
        self.isConnected = isConnected
        self.isLocked = isLocked
        self.isAppInForeground = isAppInForeground
        self.quotesBySymbol = quotesBySymbol
        self.quotesByContractId = quotesByContractId
        self.positionsById = positionsById
        self.workingOrders = workingOrders
        self.account = account
        self.barsBySeries = barsBySeries
        self.usualSlotVolumeBySymbolAndMinute = usualSlotVolumeBySymbolAndMinute
        self.headlines = headlines
        self.unwatchedAlertIdsNoLine = unwatchedAlertIdsNoLine
        self.hasNewsProviders = hasNewsProviders
        self.expiredContractLabelsById = expiredContractLabelsById
        self.closedPositionIds = closedPositionIds
        self.schedule = schedule
        self.isDayPnLKnown = isDayPnLKnown
        self.arePositionsKnown = arePositionsKnown
        self.areOrdersKnown = areOrdersKnown
    }
}

/// Immutable `Sendable` container holding the complete live alert engine state (`PLAN.md` T06).
public struct AlertEngineState: Sendable, Hashable, Codable {
    public var rules: [AlertRule]
    public var configuration: AlertEngineConfiguration
    public var doNotDisturb: AlertDoNotDisturbMode
    public var fastMoveWindows: [String: FastMoveWindow]
    /// In-app Bell / Notifications entries ordered newest-first, coalescing same-alert same-trade-date fires (`ALERTS.md` §3.7).
    public var notifications: [NotificationItem]
    public var recentSoundTimestamps: [Date]
    public var wasConnectedLastStep: Bool
    public var disconnectedAt: Date?
    public var reportedNoLineThisRun: Bool

    public init(
        rules: [AlertRule] = [],
        configuration: AlertEngineConfiguration = AlertEngineConfiguration(),
        doNotDisturb: AlertDoNotDisturbMode = .off,
        fastMoveWindows: [String: FastMoveWindow] = [:],
        notifications: [NotificationItem] = [],
        recentSoundTimestamps: [Date] = [],
        wasConnectedLastStep: Bool = true,
        disconnectedAt: Date? = nil,
        reportedNoLineThisRun: Bool = false
    ) {
        self.rules = rules
        self.configuration = configuration
        self.doNotDisturb = doNotDisturb
        self.fastMoveWindows = fastMoveWindows
        self.notifications = notifications
        self.recentSoundTimestamps = recentSoundTimestamps
        self.wasConnectedLastStep = wasConnectedLastStep
        self.disconnectedAt = disconnectedAt
        self.reportedNoLineThisRun = reportedNoLineThisRun
    }

    /// Validates scope against `configuration.allowIndexAlerts` and appends `rule` (disarming if `snapshot` shows the condition is already met so new alerts never fire at once, `ALERTS.md` §2.3 & §3.8).
    public func addingRule(
        _ rule: AlertRule,
        snapshot: AlertMarketSnapshot? = nil,
        catalog: AlertKindCatalog = .shared
    ) throws(DomainScopeError) -> AlertEngineState {
        try rule.subject.validateScope(allowIndexAlerts: configuration.allowIndexAlerts)
        var prepared = rule
        if let snapshot, prepared.isEnabled {
            let side = AlertEvaluator.takingSide(prepared, snapshot: snapshot, fastMoveWindows: fastMoveWindows, catalog: catalog)
            // One that was made to wait goes on waiting.
            prepared = prepared.isArmed ? side : side.copying(isArmed: false)
        }
        var copy = self
        copy.rules.append(prepared)
        return copy
    }

    /// Removes the rule with `id`.
    public func removingRule(id: String) -> AlertEngineState {
        var copy = self
        copy.rules.removeAll { $0.id == id }
        return copy
    }

    /// Toggles `isEnabled` on `id`, disarming if the condition is already met so turning on never fires at once (`ALERTS.md` §3.8).
    public func togglingRule(
        id: String,
        isEnabled: Bool,
        snapshot: AlertMarketSnapshot? = nil,
        catalog: AlertKindCatalog = .shared
    ) -> AlertEngineState {
        var copy = self
        guard let idx = copy.rules.firstIndex(where: { $0.id == id }) else { return copy }
        copy.rules[idx] = copy.rules[idx].toggled(isEnabled: isEnabled)
        guard isEnabled, let snapshot else { return copy }
        return copy.takingSide(id: id, snapshot: snapshot, catalog: catalog)
    }

    /// Lets the alert take its side from what the market shows now, without a sound. Where that is not known yet, its first value
    /// does it (`PLAN.md` A37).
    public func takingSide(
        id: String,
        snapshot: AlertMarketSnapshot,
        catalog: AlertKindCatalog = .shared
    ) -> AlertEngineState {
        var copy = self
        guard let idx = copy.rules.firstIndex(where: { $0.id == id }), copy.rules[idx].offReason?.isPermanentlyEnded != true else {
            return copy
        }
        copy.rules[idx] = AlertEvaluator.takingSide(
            copy.rules[idx], snapshot: snapshot, fastMoveWindows: fastMoveWindows, catalog: catalog
        )
        return copy
    }

    /// What was not watched has no side: Keel was closed, or the Mac slept. The count of days to an expiry and the time of a
    /// reminder go on by themselves, and a headline has no side.
    public func forgettingSides() -> AlertEngineState {
        var copy = self
        copy.rules = rules.map { AlertEvaluator.hasSide($0.condition.kind) ? $0.forgettingSide() : $0 }
        for key in copy.fastMoveWindows.keys { copy.fastMoveWindows[key]?.reset() }
        return copy
    }

    /// The connection is back: every alert keeps the words of the outage until its own first value after it.
    public func connectionCameBack(at now: Date) -> AlertEngineState {
        var copy = self
        if !wasConnectedLastStep, let lostAt = disconnectedAt {
            copy.rules = rules.map { $0.afterOutage(from: lostAt, to: now) }
        }
        copy.wasConnectedLastStep = true
        copy.disconnectedAt = nil
        return copy
    }

    /// The line of the row for an alert that was crossed while Keel was closed.
    public func notingMissed(in result: MissedAlertScanResult) -> AlertEngineState {
        let clauses = Dictionary(result.crossings.map { ($0.alertId, $0.descriptionClause) }) { first, _ in first }
        var copy = self
        copy.rules = rules.map { rule in clauses[rule.id].map { rule.copying(missedWhileClosedSummary: .some($0)) } ?? rule }
        return copy
    }

    /// Alerts on the day's high and low wait for the bars of the day so far while IB's own ticks can still be those of the day
    /// before: until the regular session opens. `ofRunningToo` is for alerts that were not watched for a while.
    public func waitingForDayBars(at now: Date, ofRunningToo: Bool) -> AlertEngineState {
        let schedule = SessionSchedule.usEquities
        guard [.weekend, .early, .overnight, .pre].contains(schedule.session(at: now)) else { return self }
        let day = schedule.tradeDate(at: now)
        var copy = self
        copy.rules = rules.map { rule in
            guard rule.isEnabled, AlertEvaluator.measuresDayExtreme(rule.condition.kind), ofRunningToo || !rule.watch.hasDayBars(of: day) else {
                return rule
            }
            var watch = rule.watch
            watch.awaitsDayBars = true
            return rule.copying(watch: watch)
        }
        return copy
    }

    /// Takes the high and low of the trade date at `now` out of bars, for the alerts that measure on them.
    public func learningDayExtremes(from barsBySymbol: [String: [Bar]], at now: Date) -> AlertEngineState {
        var copy = self
        copy.rules = rules.map { rule in
            guard AlertEvaluator.measuresDayExtreme(rule.condition.kind), let symbol = rule.subject.underlyingSymbol,
                  let bars = barsBySymbol[symbol] else { return rule }
            let schedule = SessionSchedule.usEquities
            let day = schedule.tradeDate(at: now)
            let isRunning = rule.runningExtremeTradeDate == day
            // Once the regular session has begun its own high and low count, as the window shows them.
            let isRegular = [.regular, .after].contains(schedule.session(at: now)) && !isRunning
            let today = bars.filter {
                $0.timestamp <= now && schedule.tradeDate(at: $0.timestamp) == day
                    && (!isRegular || [.regular, .after].contains(schedule.session(at: $0.timestamp)))
            }
            var watch = rule.watch
            watch.awaitsDayBars = false
            watch.dayBarsOf = day
            guard let high = today.map(\.high).max(), let low = today.map(\.low).min() else { return rule.copying(watch: watch) }
            return rule.copying(
                runningSessionHigh: max(high, isRunning ? rule.runningSessionHigh ?? high : high),
                runningSessionLow: min(low, isRunning ? rule.runningSessionLow ?? low : low),
                runningExtremeTradeDate: day,
                watch: watch
            )
        }
        return copy
    }

    /// Re-enables a self-off rule (`Watch Again`, `ALERTS.md` §3.6 & §3.8).
    public func watchingAgain(
        id: String,
        snapshot: AlertMarketSnapshot? = nil,
        catalog: AlertKindCatalog = .shared
    ) -> AlertEngineState {
        togglingRule(id: id, isEnabled: true, snapshot: snapshot, catalog: catalog)
    }

    /// Applies `Not Again Today` on `id` for the trade date owning `timestamp` (`ALERTS.md` §3.6).
    public func applyingNotAgainToday(
        id: String,
        at timestamp: Date,
        schedule: SessionSchedule = .usEquities
    ) -> AlertEngineState {
        var copy = self
        guard let idx = copy.rules.firstIndex(where: { $0.id == id }) else { return copy }
        let td = schedule.tradeDate(at: timestamp)
        copy.rules[idx] = copy.rules[idx].applyingNotAgainToday(on: td)
        return copy
    }

    /// Moves a price alert to `newLevel` (`Move Level…`), keeping its repeat rule, hours, note, and sound record (`ALERTS.md` §3.6).
    public func movingLevel(
        id: String,
        to newLevel: Double,
        currentPrice: Double?,
        catalog: AlertKindCatalog = .shared
    ) -> AlertEngineState {
        var copy = self
        guard let idx = copy.rules.firstIndex(where: { $0.id == id }) else { return copy }
        copy.rules[idx] = copy.rules[idx].movingLevel(
            to: newLevel,
            currentPrice: currentPrice,
            catalog: catalog
        )
        return copy
    }

    /// Updates the Do Not Disturb mode.
    public func settingDoNotDisturb(_ mode: AlertDoNotDisturbMode) -> AlertEngineState {
        var copy = self
        copy.doNotDisturb = mode
        return copy
    }
}

// MARK: - Step Outcomes & Deliveries

/// Kind of state transition observed for a single `AlertRule` during an evaluation step.
public enum AlertStepTransitionKind: String, Sendable, Hashable, Codable {
    case sounded
    case silentCrossing
    case rearmed
    case ended
}

/// Outcome record emitted when an alert crosses, sounds, stays silent with a reason, re-arms, or ends (`qa-model.js` `stepAlert`).
public struct AlertStepOutcome: Sendable, Hashable, Codable {
    public let alertId: String
    public let kind: AlertStepTransitionKind
    public let didSound: Bool
    public let silencedByDoNotDisturb: Bool
    public let silentReason: String?
    public let triggerValue: Double?
    public let timestamp: Date

    public init(
        alertId: String,
        kind: AlertStepTransitionKind,
        didSound: Bool,
        silencedByDoNotDisturb: Bool = false,
        silentReason: String? = nil,
        triggerValue: Double? = nil,
        timestamp: Date
    ) {
        self.alertId = alertId
        self.kind = kind
        self.didSound = didSound
        self.silencedByDoNotDisturb = silencedByDoNotDisturb
        self.silentReason = silentReason
        self.triggerValue = triggerValue
        self.timestamp = timestamp
    }
}

/// Notification and sound delivery instruction produced by `AlertEvaluator` (`ALERTS.md` §3.6, §3.7, §5, `LOCK-SPEC.md` §1 & §6).
public struct AlertNotificationDelivery: Sendable, Hashable, Codable {
    public let alertId: String?
    /// Full unredacted entry stored inside Keel's Bell & `⇧⌘N` Notifications list (visible only when unlocked).
    public let inAppNotification: NotificationItem
    /// System macOS notification payload (`nil` when Keel is in the foreground, when silenced by Do Not Disturb, or when suppressed by 20/min burst coalescing; redacted when locked or when balance-privacy is on).
    public let systemNotification: NotificationItem?
    /// True when the single alert chime should play (`false` under Do Not Disturb or silent system notices).
    public let shouldPlaySound: Bool
    /// Stable replacement key (`alertId + tradeDate`) so repeats replace rather than stack macOS banners (`ALERTS.md` §3.7).
    public let replacementKey: String
    /// True when `"Let alerts through Focus"` is enabled (`Time Sensitive`, `ALERTS.md` §5 & §7).
    public let isTimeSensitive: Bool
    /// Post-fire decision buttons attached to the notification (`Watch Again`, `Move Level…`, `Not Again Today`, `Turn Off`).
    public let actions: [AlertPostFireAction]
    /// True when this delivery is a `"N more alerts triggered"` burst-coalesced summary (`ALERT-CONDITIONS.md`).
    public let isCoalescedOverflowSummary: Bool
    /// The alerts that a collective notice is about: all of one account, or none of any (`A107`).
    public let collectedAlertIds: [String]

    public init(
        alertId: String?,
        inAppNotification: NotificationItem,
        systemNotification: NotificationItem?,
        shouldPlaySound: Bool,
        replacementKey: String,
        isTimeSensitive: Bool,
        actions: [AlertPostFireAction],
        collectedAlertIds: [String] = [],
        isCoalescedOverflowSummary: Bool = false
    ) {
        self.alertId = alertId
        self.collectedAlertIds = collectedAlertIds
        self.inAppNotification = inAppNotification
        self.systemNotification = systemNotification
        self.shouldPlaySound = shouldPlaySound
        self.replacementKey = replacementKey
        self.isTimeSensitive = isTimeSensitive
        self.actions = actions
        self.isCoalescedOverflowSummary = isCoalescedOverflowSummary
    }
}

/// Why an alert was not measured in a step.
public enum AlertNotMeasured: String, Sendable, Hashable, Codable {
    case notConnected = "not connected"
    case ended = "it has ended"
    case noLine = "no market data line"
    case outsideItsHours = "outside its hours"
    case waitsForCandles = "waits for the candles of the day"
    case noPrice = "no live price yet"
    case notLive = "the price is not live"
    case valueMissing = "a value is missing"
    case sideNotKnown = "the side is not known yet"
    case levelMoved = "the level has moved"
}

/// What one step made of one alert. The log keeps it, so that an alert that did not sound can be explained.
public struct AlertMeasurement: Sendable, Hashable, Codable {
    public let alertId: String
    /// `nil`: it was measured.
    public let why: AlertNotMeasured?
    public let before: Double?
    public let value: Double?
    public let level: Double?
    /// 1 above, -1 below, as the alert remembers it.
    public let side: Int?
    public let isArmed: Bool
}

/// Complete output of `AlertEvaluator.evaluate(state:snapshot:)`.
public struct AlertEvaluationStepResult: Sendable, Hashable, Codable {
    public let state: AlertEngineState
    public let outcomes: [AlertStepOutcome]
    public let deliveries: [AlertNotificationDelivery]
    public let evaluatedRuleCount: Int
    /// The alerts this step looked at, those that it passed over too.
    public let measurements: [AlertMeasurement]

    public init(
        state: AlertEngineState,
        outcomes: [AlertStepOutcome],
        deliveries: [AlertNotificationDelivery],
        evaluatedRuleCount: Int = 0,
        measurements: [AlertMeasurement] = []
    ) {
        self.measurements = measurements
        self.state = state
        self.outcomes = outcomes
        self.deliveries = deliveries
        self.evaluatedRuleCount = evaluatedRuleCount
    }
}

// MARK: - AlertEvaluator

/// Deterministic pure-function live alert evaluation engine (`PLAN.md` T06, `ALERTS.md`, `ALERTS2.md`, `ALERT-CONDITIONS.md`, `LOCK-SPEC.md`).
public enum AlertEvaluator: Sendable {
    private struct ConditionProbe {
        let isEvaluatable: Bool
        let isMet: Bool
        let wasPreviouslyMet: Bool
        let isClearlyBack: Bool
        let currentValue: Double?
        let formattedValue: String
        let rearmMissingReason: String
        let dipPhrase: String
        let barTimestamp: Date?
        let updatedCrossSide: Int?
        let updatedHigh: Double?
        let updatedLow: Double?
        let updatedHalted: Bool?
        let matchedHeadlineIds: [String]
        let matchedHeadlineCount: Int
        let isDelayedFeed: Bool
        let indicatorRearmedSinceLastTrigger: Bool
        /// The level of a kind whose level can move.
        var level: [Double] = []
        /// When the bar that was measured closed.
        var barEnd: Date?
        /// Whether the present value is past its level, for the kinds whose `isMet` is the crossing itself (`A121`).
        var isPast: Bool?
        /// For `.reminderAtTime`, the exact trade date whose reminder fired (including when grace crosses 8:00 PM ET, `A162`).
        var reminderTradeDate: TradeDate? = nil

        var isPastNow: Bool { isPast ?? isMet }
    }

    /// How long after the end of a bar its hours still count as now: a bar that closes at 4:00 PM is one of the regular session.
    private static let barCloseGraceSeconds: TimeInterval = 60

    /// Evaluates one market snapshot across all rules (or only the rules matching `onlySymbol` / `onlyAccount`) in `state`.
    public static func evaluate(
        state initialState: AlertEngineState,
        snapshot: AlertMarketSnapshot,
        catalog: AlertKindCatalog = .shared,
        onlySymbol: String? = nil,
        onlyAccount: Bool = false
    ) -> AlertEvaluationStepResult {
        var nextState = initialState
        nextState.doNotDisturb = initialState.doNotDisturb.normalized(at: snapshot.timestamp)
        let dndActive = nextState.doNotDisturb.isActive(at: snapshot.timestamp)

        // Connection outage handling (ALERTS.md §5): freeze alerts & reset fast-move windows while disconnected.
        if !snapshot.isConnected {
            if nextState.wasConnectedLastStep {
                nextState.disconnectedAt = snapshot.timestamp
            }
            nextState.wasConnectedLastStep = false
            for key in nextState.fastMoveWindows.keys {
                nextState.fastMoveWindows[key]?.reset()
            }
            let passedOver = nextState.rules.filter { rule in
                (!onlyAccount || rule.subject.category == .account) && (onlySymbol == nil || rule.subject.underlyingSymbol == onlySymbol)
            }.map { measurement(of: $0, why: $0.offReason?.isPermanentlyEnded == true ? .ended : .notConnected) }
            return AlertEvaluationStepResult(state: nextState, outcomes: [], deliveries: [], measurements: passedOver)
        }

        nextState = nextState.connectionCameBack(at: snapshot.timestamp)

        // Record 1-second samples into FastMoveWindows for every relevant live quote.
        if !onlyAccount {
            for (sym, quote) in snapshot.quotesBySymbol {
                if let onlySymbol, sym != onlySymbol { continue }
                var win = nextState.fastMoveWindows[sym] ?? FastMoveWindow()
                win.record(price: quote.last ?? quote.midpoint, timestamp: snapshot.timestamp, feedKind: quote.feedKind)
                nextState.fastMoveWindows[sym] = win
            }
            for (cid, quote) in snapshot.quotesByContractId {
                if let onlySymbol, quote.symbol != onlySymbol { continue }
                var win = nextState.fastMoveWindows[cid] ?? FastMoveWindow()
                // The last trade of an option can be hours old, so the middle of its bid and ask counts; elsewhere the last price does.
                let price = Contract.isOptionId(cid) ? (quote.midpoint ?? quote.last) : (quote.last ?? quote.midpoint)
                win.record(price: price, timestamp: snapshot.timestamp, feedKind: quote.feedKind)
                nextState.fastMoveWindows[cid] = win
            }
        }

        var outcomes: [AlertStepOutcome] = []
        var deliveries: [AlertNotificationDelivery] = []

        // One system notice per run when IB error 101 sheds alert market-data lines (ALERTS.md §5).
        if !snapshot.unwatchedAlertIdsNoLine.isEmpty && !nextState.reportedNoLineThisRun {
            // What an alert on a position says belongs to its account, the rest to nobody (`A107`).
            for group in groups(of: nextState.rules.filter { snapshot.unwatchedAlertIdsNoLine.contains($0.id) }) {
                let affected = group.rules.map(\.summaryText)
                nextState.reportedNoLineThisRun = true
                let notice = NotificationItem(
                    id: "alert-noline-\(Int(snapshot.timestamp.timeIntervalSince1970))\(group.suffix)",
                    timestamp: snapshot.timestamp,
                    kind: .system,
                    symbol: nil,
                    title: "Alerts not watched: no market data line",
                    body: "Not watched: \(affected.joined(separator: ", ")). Show fewer charts or free a line in Settings \u{203A} Data Budget.",
                    destination: "settings.budget",
                    actionLabel: "Free a Line\u{2026}",
                    needsAction: false,
                    isUnread: true
                )
                nextState.notifications.insert(notice, at: 0)
                deliveries.append(
                    AlertNotificationDelivery(
                        alertId: nil,
                        inAppNotification: notice,
                        systemNotification: nil,
                        shouldPlaySound: false,
                        replacementKey: notice.id,
                        isTimeSensitive: false,
                        actions: [],
                        collectedAlertIds: group.rules.map(\.id)
                    )
                )
            }
        }

        // Prune sound timestamps older than 60 seconds for 20/min burst coalescing.
        let oneMinuteAgo = snapshot.timestamp.addingTimeInterval(-60.0)
        nextState.recentSoundTimestamps.removeAll { $0 <= oneMinuteAgo }
        var overflowSoundedRules: [AlertRule] = []
        var overflowEntries: [String: NotificationItem] = [:]
        var evaluatedRuleCount = 0
        var measurements: [AlertMeasurement] = []

        for idx in nextState.rules.indices {
            var rule = nextState.rules[idx]
            if onlyAccount, rule.subject.category != .account {
                continue
            }
            if let onlySymbol, rule.subject.underlyingSymbol != onlySymbol {
                continue
            }

            // Permanent endings: expired option contract or closed position (ALERTS.md §5).
            if rule.offReason?.isPermanentlyEnded != true {
                if let cid = rule.subject.contract?.id,
                   let expLabel = snapshot.expiredContractLabelsById[cid] {
                    rule = rule.copying(
                        isEnabled: false,
                        offReason: .some(.contractExpired(expiryLabel: expLabel))
                    )
                    nextState.rules[idx] = rule
                    outcomes.append(
                        AlertStepOutcome(
                            alertId: rule.id,
                            kind: .ended,
                            didSound: false,
                            silentReason: "Ended \u{00B7} contract expired \(expLabel)",
                            timestamp: snapshot.timestamp
                        )
                    )
                    continue
                }
                if let posId = rule.subject.position?.id,
                   snapshot.closedPositionIds.contains(posId) {
                    rule = rule.copying(
                        isEnabled: false,
                        offReason: .some(.positionClosed)
                    )
                    nextState.rules[idx] = rule
                    outcomes.append(
                        AlertStepOutcome(
                            alertId: rule.id,
                            kind: .ended,
                            didSound: false,
                            silentReason: "Ended \u{00B7} position closed",
                            timestamp: snapshot.timestamp
                        )
                    )
                    continue
                }
            }

            if rule.offReason?.isPermanentlyEnded == true || snapshot.unwatchedAlertIdsNoLine.contains(rule.id) {
                measurements.append(measurement(of: rule, why: rule.offReason?.isPermanentlyEnded == true ? .ended : .noLine))
                continue
            }

            // An alert that is off is not judged (`A103`). Turned on again it takes its side from the market of that moment.
            guard rule.isEnabled else { continue }

            let ruleSchedule = scheduleForRule(rule, fallback: snapshot.schedule)
            let wallNow = EasternWallTime(date: snapshot.timestamp)
            let currentTD = ruleSchedule.tradeDate(wallTime: wallNow)
            let currentSession = ruleSchedule.session(wallTime: wallNow)
            let spec = catalog.spec(for: rule.condition.kind)

            // Automatically clear expired `Not Again Today` when trade date rolls at 8:00 PM ET (ALERTS.md §3.4 & §3.6).
            if let quietTD = rule.notAgainTodayTradeDate, quietTD != currentTD {
                rule = rule.copying(notAgainTodayTradeDate: .some(nil))
            }

            // Reset daily-only state on a new trade date (`8:00 PM` ET roll) for cumulative volume/turnover, day-move/extremes, daily P&L, and reminders.
            let isNewTradeDate = (rule.lastEvaluatedTradeDate != nil && rule.lastEvaluatedTradeDate != currentTD)
            if isNewTradeDate {
                // What was missed has been told for a day.
                if rule.watch.knowsSide, rule.missedWhileClosedSummary != nil {
                    rule = rule.copying(missedWhileClosedSummary: .some(nil))
                }
                let resetsDaily: Bool
                switch spec.family {
                case .cumulativeVolume, .dayMove, .dayExtreme, .pullback, .reminder:
                    resetsDaily = true
                default:
                    resetsDaily = (rule.condition.kind == .losesMoreThanToday
                        || rule.condition.kind == .accountDayPnLAbove
                        || rule.condition.kind == .accountDayPnLBelow)
                }
                if resetsDaily {
                    var watch = rule.watch
                    watch.level = []
                    (watch.oldHigh, watch.oldLow) = (watch.namedHigh, watch.namedLow)
                    // At 8:00 PM IB's numbers can still be those of the old day, and an outage over the change of the day hides where
                    // the new one started: the first value sets the side.
                    let isEvening = [.weekend, .early, .overnight, .closed].contains(currentSession)
                    if spec.family != .reminder, isEvening || watch.outageStart != nil { watch.knowsSide = false }
                    rule = rule.copying(
                        isArmed: true,
                        lastEvaluatedValue: .some(nil),
                        runningSessionHigh: .some(nil),
                        runningSessionLow: .some(nil),
                        runningExtremeTradeDate: .some(currentTD),
                        watch: watch
                    )
                }
            }

            let inSession = rule.hours.covers(
                currentSession,
                subject: rule.subject,
                conditionKind: rule.condition.kind,
                schedule: ruleSchedule
            )
            // The count of days changes at midnight, when options do not trade: it is told in the alert's own hours.
            if rule.condition.kind == .daysBeforeExpiry, !inSession {
                measurements.append(measurement(of: rule, why: .outsideItsHours))
                nextState.rules[idx] = rule
                continue
            }

            evaluatedRuleCount += 1
            let probe = probeCondition(
                rule: rule,
                spec: spec,
                currentTD: currentTD,
                currentSession: currentSession,
                wallNow: wallNow,
                ruleSchedule: ruleSchedule,
                snapshot: snapshot,
                fastMoveWindows: nextState.fastMoveWindows,
                catalog: catalog
            )

            guard probe.isEvaluatable else {
                measurements.append(measurement(of: rule, why: whyNotMeasured(rule, snapshot: snapshot), value: probe.currentValue))
                if !rule.watch.knowsSide, isCalmSoFar(rule, in: nextState.fastMoveWindows, now: snapshot.timestamp) {
                    var watch = rule.watch
                    watch.knowsSide = true
                    rule = rule.copying(watch: watch)
                }
                nextState.rules[idx] = rule
                continue
            }

            // Nothing sounds without a crossing that Keel has seen, and a level that has moved is not a price that has crossed it.
            if (!rule.watch.knowsSide && hasSide(rule.condition.kind)) || rule.watch.isMoved(to: probe.level) {
                let isSideKnown = rule.watch.knowsSide || !hasSide(rule.condition.kind)
                measurements.append(measurement(
                    of: rule, why: isSideKnown ? .levelMoved : .sideNotKnown, value: probe.currentValue, level: probe.level.first
                ))
                nextState.rules[idx] = takingSide(
                    rule, snapshot: snapshot, fastMoveWindows: nextState.fastMoveWindows, catalog: catalog
                )
                continue
            }
            measurements.append(measurement(
                of: rule, why: nil, value: probe.currentValue, level: probe.level.first, side: probe.updatedCrossSide
            ))
            let outageGapLabel = rule.watch.outageLabel
            rule = rule.copying(watch: watchState(of: rule, after: probe, snapshot: snapshot))

            if !rule.isArmed && probe.indicatorRearmedSinceLastTrigger {
                rule = rule.copying(isArmed: true)
            }

            // Persist running tracking fields (`high`, `low`, `halted`, `tradeDate`).
            let nextHigh = probe.updatedHigh ?? rule.runningSessionHigh
            let nextLow = probe.updatedLow ?? rule.runningSessionLow
            let nextExtremeTD = (probe.updatedHigh != nil || probe.updatedLow != nil) ? currentTD : rule.runningExtremeTradeDate
            let nextHalted = probe.updatedHalted ?? rule.lastHaltedState
            var nextSeenHeadlines = rule.seenHeadlineIds
            for hid in probe.matchedHeadlineIds {
                nextSeenHeadlines.insert(hid)
            }

            let quietMins = spec.quietMinutes(
                for: rule.condition.parameters,
                defaultQuietMinutes: nextState.configuration.defaultQuietMinutes
            )
            let inHours = inSession
                || probe.barEnd.map { snapshot.timestamp.timeIntervalSince($0) <= barCloseGraceSeconds } == true

            if probe.isMet && rule.isArmed {
                // Disarm on crossing, except where each time is its own event: a batch of headlines, a halt and the resumption after it.
                let disarmed = spec.family == .news || rule.condition.kind == .haltedOrResumed
                var suppressionReason: String? = nil

                if rule.isQuietForToday(on: currentTD) {
                    suppressionReason = "Silent: you chose Not Again Today"
                } else if !inHours {
                    suppressionReason = "Silent: outside its hours"
                } else if let barTS = probe.barTimestamp, rule.lastTriggeredBarTimestamp == barTS {
                    suppressionReason = "Silent: already sounded on this bar"
                } else if rule.repeatRule == .onceADay && !rule.sounds(on: currentTD).isEmpty {
                    suppressionReason = "Silent: it already sounded this trading day"
                } else if rule.repeatRule == .everyTime,
                          quietMins > 0,
                          let lastSnd = rule.lastSound,
                          snapshot.timestamp.timeIntervalSince(lastSnd.timestamp) < Double(quietMins * 60) - 1e-6 {
                    let unit = (quietMins == 1) ? "minute" : "minutes"
                    suppressionReason = "Silent: within \(quietMins) \(unit) of the last sound"
                }

                if let reason = suppressionReason {
                    var nextMarks = rule.marks
                    nextMarks.append(
                        AlertCrossingMark(
                            timestamp: snapshot.timestamp,
                            tradeDate: currentTD,
                            minuteOfDayET: wallNow.minuteOfDay,
                            value: probe.currentValue,
                            didSound: false,
                            reason: reason
                        )
                    )
                    rule = rule.copying(
                        isArmed: disarmed,
                        lastEvaluatedValue: .some(probe.currentValue),
                        lastCrossSide: .some(probe.updatedCrossSide ?? rule.lastCrossSide),
                        lastEvaluatedTradeDate: .some(currentTD),
                        runningSessionHigh: .some(nextHigh),
                        runningSessionLow: .some(nextLow),
                        runningExtremeTradeDate: .some(nextExtremeTD),
                        lastHaltedState: .some(nextHalted),
                        seenHeadlineIds: nextSeenHeadlines,
                        marks: nextMarks
                    )
                    nextState.rules[idx] = rule
                    outcomes.append(
                        AlertStepOutcome(
                            alertId: rule.id,
                            kind: .silentCrossing,
                            didSound: false,
                            silentReason: reason,
                            triggerValue: probe.currentValue,
                            timestamp: snapshot.timestamp
                        )
                    )
                } else {
                    // Alert fires!
                    let soundRec = AlertSoundRecord(
                        timestamp: snapshot.timestamp,
                        tradeDate: currentTD,
                        minuteOfDayET: wallNow.minuteOfDay,
                        value: probe.currentValue,
                        formattedValue: probe.formattedValue,
                        occurredDuringOutageGap: outageGapLabel != nil,
                        outageGapLabel: outageGapLabel,
                        wasSilenced: dndActive ? true : nil
                    )
                    var nextSounds = rule.sounds
                    nextSounds.append(soundRec)

                    let markReason = "\(dndActive ? "Silenced" : "Sounded") \(wallNow.timeLabel)\(AlertSentences.atValue(soundRec, of: rule.condition.kind))"
                    var nextMarks = rule.marks
                    nextMarks.append(
                        AlertCrossingMark(
                            timestamp: snapshot.timestamp,
                            tradeDate: currentTD,
                            minuteOfDayET: wallNow.minuteOfDay,
                            value: probe.currentValue,
                            didSound: true,
                            reason: markReason
                        )
                    )

                    let turnsSelfOff = (rule.repeatRule == .onlyOnce)
                    let nextReminderTD = (rule.condition.kind == .reminderAtTime) ? (probe.reminderTradeDate ?? currentTD) : rule.lastFiredReminderTradeDate

                    rule = rule.copying(
                        isEnabled: turnsSelfOff ? false : rule.isEnabled,
                        offReason: turnsSelfOff ? .some(.turnedItselfOff) : .some(nil),
                        isArmed: disarmed,
                        lastEvaluatedValue: .some(probe.currentValue),
                        lastCrossSide: .some(probe.updatedCrossSide ?? rule.lastCrossSide),
                        lastTriggeredBarTimestamp: .some(probe.barTimestamp ?? rule.lastTriggeredBarTimestamp),
                        lastEvaluatedTradeDate: .some(currentTD),
                        runningSessionHigh: .some(nextHigh),
                        runningSessionLow: .some(nextLow),
                        runningExtremeTradeDate: .some(nextExtremeTD),
                        lastHaltedState: .some(nextHalted),
                        seenHeadlineIds: nextSeenHeadlines,
                        lastFiredReminderTradeDate: .some(nextReminderTD),
                        missedWhileClosedSummary: .some(nil),
                        sounds: nextSounds,
                        marks: nextMarks
                    )
                    nextState.rules[idx] = rule

                    outcomes.append(
                        AlertStepOutcome(
                            alertId: rule.id,
                            kind: .sounded,
                            didSound: !dndActive,
                            silencedByDoNotDisturb: dndActive,
                            silentReason: nil,
                            triggerValue: probe.currentValue,
                            timestamp: snapshot.timestamp
                        )
                    )

                    let inApp = upsertInAppNotification(
                        for: rule,
                        soundRecord: soundRec,
                        currentTD: currentTD,
                        ruleSchedule: ruleSchedule,
                        dipPhrase: probe.dipPhrase,
                        headlineCount: probe.matchedHeadlineCount,
                        isDelayed: probe.isDelayedFeed,
                        level: soundedLevel(of: rule, value: probe.currentValue, snapshot: snapshot),
                        existingNotifications: &nextState.notifications
                    )

                    let withinMinuteCap = nextState.recentSoundTimestamps.count < nextState.configuration.coalesceLimitPerMinute
                    if !dndActive {
                        nextState.recentSoundTimestamps.append(snapshot.timestamp)
                    }

                    if !withinMinuteCap && !dndActive {
                        overflowSoundedRules.append(rule)
                        overflowEntries[rule.id] = inApp
                    } else {
                        let sysNotif = buildSystemNotification(
                            from: inApp,
                            rule: rule,
                            snapshot: snapshot,
                            configuration: nextState.configuration,
                            dndActive: dndActive
                        )
                        deliveries.append(
                            AlertNotificationDelivery(
                                alertId: rule.id,
                                inAppNotification: inApp,
                                systemNotification: sysNotif,
                                shouldPlaySound: !dndActive,
                                replacementKey: "\(rule.id):\(currentTD.yyyymmdd)",
                                isTimeSensitive: nextState.configuration.letAlertsThroughFocus,
                                actions: rule.postFireActions(on: currentTD)
                            )
                        )
                    }
                }
            } else if probe.isMet && !probe.wasPreviouslyMet && !rule.isArmed {
                // Crossed back over threshold without having dipped past the re-arm band first (qa-model.js line 401).
                var nextMarks = rule.marks
                nextMarks.append(
                    AlertCrossingMark(
                        timestamp: snapshot.timestamp,
                        tradeDate: currentTD,
                        minuteOfDayET: wallNow.minuteOfDay,
                        value: probe.currentValue,
                        didSound: false,
                        reason: probe.rearmMissingReason
                    )
                )
                rule = rule.copying(
                    lastEvaluatedValue: .some(probe.currentValue),
                    lastCrossSide: .some(probe.updatedCrossSide ?? rule.lastCrossSide),
                    lastEvaluatedTradeDate: .some(currentTD),
                    runningSessionHigh: .some(nextHigh),
                    runningSessionLow: .some(nextLow),
                    runningExtremeTradeDate: .some(nextExtremeTD),
                    lastHaltedState: .some(nextHalted),
                    seenHeadlineIds: nextSeenHeadlines,
                    marks: nextMarks
                )
                nextState.rules[idx] = rule
                outcomes.append(
                    AlertStepOutcome(
                        alertId: rule.id,
                        kind: .silentCrossing,
                        didSound: false,
                        silentReason: probe.rearmMissingReason,
                        triggerValue: probe.currentValue,
                        timestamp: snapshot.timestamp
                    )
                )
            } else if !probe.isMet && probe.isClearlyBack && !rule.isArmed {
                // Clearly went back past the metric's re-arm band (even outside its hours, ALERTS.md §5).
                rule = rule.copying(
                    isArmed: true,
                    lastEvaluatedValue: .some(probe.currentValue),
                    lastCrossSide: .some(probe.updatedCrossSide ?? rule.lastCrossSide),
                    lastEvaluatedTradeDate: .some(currentTD),
                    runningSessionHigh: .some(nextHigh),
                    runningSessionLow: .some(nextLow),
                    runningExtremeTradeDate: .some(nextExtremeTD),
                    lastHaltedState: .some(nextHalted),
                    seenHeadlineIds: nextSeenHeadlines
                )
                nextState.rules[idx] = rule
                outcomes.append(
                    AlertStepOutcome(
                        alertId: rule.id,
                        kind: .rearmed,
                        didSound: false,
                        triggerValue: probe.currentValue,
                        timestamp: snapshot.timestamp
                    )
                )
            } else {
                rule = rule.copying(
                    lastEvaluatedValue: .some(probe.currentValue ?? rule.lastEvaluatedValue),
                    lastCrossSide: .some(probe.updatedCrossSide ?? rule.lastCrossSide),
                    lastEvaluatedTradeDate: .some(currentTD),
                    runningSessionHigh: .some(nextHigh),
                    runningSessionLow: .some(nextLow),
                    runningExtremeTradeDate: .some(nextExtremeTD),
                    lastHaltedState: .some(nextHalted),
                    seenHeadlineIds: nextSeenHeadlines
                )
                nextState.rules[idx] = rule
            }
        }

        // Fold > 20 alerts/min overflow into one coalesced summary notification (`"N more alerts triggered"`, ALERT-CONDITIONS.md).
        // Those of the account apart; and whoever is not named in it keeps an entry of its own (`A107`).
        for (place, group) in groups(of: overflowSoundedRules).enumerated() {
            let overflowSoundedRules = group.rules
            for rule in overflowSoundedRules.dropFirst(namedInSummary) {
                guard let entry = overflowEntries[rule.id] else { continue }
                deliveries.append(AlertNotificationDelivery(
                    alertId: rule.id, inAppNotification: entry, systemNotification: nil, shouldPlaySound: false,
                    replacementKey: "\(rule.id):\(TradeDate(easternCalendarDateOf: snapshot.timestamp).yyyymmdd)", isTimeSensitive: false, actions: []
                ))
            }
            let extraCount = overflowSoundedRules.count
            let summaryId = "alert-coalesced-\(Int(snapshot.timestamp.timeIntervalSince1970))\(group.suffix)"
            let summaryItem = NotificationItem(
                id: summaryId,
                timestamp: snapshot.timestamp,
                kind: .priceAlert,
                symbol: nil,
                title: "\(extraCount) more \(extraCount == 1 ? "alert" : "alerts") triggered",
                body: overflowSoundedRules.prefix(namedInSummary).map(\.summaryText).joined(separator: ", "),
                destination: "notifications",
                actionLabel: "See All",
                needsAction: false,
                isUnread: true
            )
            let sysSummary: NotificationItem?
            if snapshot.isAppInForeground, !snapshot.isLocked {
                sysSummary = nil
            } else if snapshot.isLocked && nextState.configuration.redactLockedNotifications {
                sysSummary = NotificationItem(
                    id: summaryId,
                    timestamp: snapshot.timestamp,
                    kind: .priceAlert,
                    symbol: nil,
                    title: "An alert sounded",
                    body: "Unlock Keel to see it.",
                    destination: "none",
                    needsAction: false,
                    isUnread: true
                )
            } else if nextState.configuration.redactBalancesInNotifications {
                sysSummary = NotificationItem(
                    id: summaryId,
                    timestamp: snapshot.timestamp,
                    kind: .priceAlert,
                    symbol: nil,
                    title: summaryItem.title,
                    body: overflowSoundedRules.filter { !tellsOfMoney($0) && $0.condition.kind != .backToMyCost }.prefix(4).map(\.summaryText).joined(separator: ", "),
                    destination: summaryItem.destination,
                    needsAction: false,
                    isUnread: true
                )
            } else {
                sysSummary = summaryItem
            }

            deliveries.append(
                AlertNotificationDelivery(
                    alertId: nil,
                    inAppNotification: summaryItem,
                    systemNotification: sysSummary,
                    shouldPlaySound: place == 0 && nextState.recentSoundTimestamps.count <= nextState.configuration.coalesceLimitPerMinute,
                    replacementKey: "alert-coalesced-burst\(group.suffix)",
                    isTimeSensitive: nextState.configuration.letAlertsThroughFocus,
                    actions: [],
                    collectedAlertIds: overflowSoundedRules.map(\.id),
                    isCoalescedOverflowSummary: true
                )
            )
        }

        return AlertEvaluationStepResult(
            state: nextState,
            outcomes: outcomes,
            deliveries: deliveries,
            evaluatedRuleCount: evaluatedRuleCount,
            measurements: measurements
        )
    }

    // MARK: - Collective Notices

    /// How many alerts a collective notice names.
    private static let namedInSummary = 4

    /// The alerts that everybody may see, and those of the account, for a notice each.
    private static func groups(of rules: [AlertRule]) -> [(rules: [AlertRule], suffix: String)] {
        [(rules.filter { !$0.belongsToAccount }, ""), (rules.filter(\.belongsToAccount), "-account")].filter { !$0.0.isEmpty }
    }

    // MARK: - The Side an Alert Stands On (A37)

    private static func measurement(
        of rule: AlertRule, why: AlertNotMeasured?, value: Double? = nil, level: Double? = nil, side: Int? = nil
    ) -> AlertMeasurement {
        AlertMeasurement(
            alertId: rule.id, why: why, before: rule.lastEvaluatedValue, value: value, level: level ?? rule.chartLevelPrice,
            side: side ?? rule.lastCrossSide, isArmed: rule.isArmed
        )
    }

    private static func whyNotMeasured(_ rule: AlertRule, snapshot: AlertMarketSnapshot) -> AlertNotMeasured {
        guard rule.subject.category != .account else { return .valueMissing }
        guard let quote = resolvePrimaryQuote(for: rule, snapshot: snapshot) else { return .noPrice }
        if quote.feedKind != .live { return .notLive }
        if rule.watch.awaitsDayBars { return .waitsForCandles }
        return .valueMissing
    }

    /// Whether an alert of this kind has to know where the value was before: a headline and a reminder are events, and the days to
    /// an expiry only count down.
    static func hasSide(_ kind: AlertKindId) -> Bool {
        kind != .newHeadline && kind != .reminderAtTime && kind != .daysBeforeExpiry
    }

    /// Whether something can change for this kind without a message of the broker.
    public static func dependsOnClock(_ kind: AlertKindId) -> Bool {
        [.reminderAtTime, .fastRise, .fastFall, .rsi, .macd, .bollinger, .kdj, .daysBeforeExpiry].contains(kind)
    }

    public static func measuresDayExtreme(_ kind: AlertKindId) -> Bool {
        [.breaksTodayHigh, .breaksTodayLow, .pullbackFromHigh, .bounceFromLow].contains(kind)
    }

    /// The alert with the side that the market shows now, or without one while that cannot be said. It never sounds.
    static func takingSide(
        _ rule: AlertRule,
        snapshot: AlertMarketSnapshot,
        fastMoveWindows: [String: FastMoveWindow],
        catalog: AlertKindCatalog
    ) -> AlertRule {
        let fresh = rule.forgettingSide()
        let schedule = scheduleForRule(fresh, fallback: snapshot.schedule)
        let wall = EasternWallTime(date: snapshot.timestamp)
        let day = schedule.tradeDate(wallTime: wall)
        let probe = probeCondition(
            rule: fresh, spec: catalog.spec(for: fresh.condition.kind), currentTD: day, currentSession: schedule.session(wallTime: wall),
            wallNow: wall, ruleSchedule: schedule, snapshot: snapshot, fastMoveWindows: fastMoveWindows, catalog: catalog
        )
        var watch = fresh.watch
        guard probe.isEvaluatable else {
            watch.knowsSide = isCalmSoFar(fresh, in: fastMoveWindows, now: snapshot.timestamp)
            return fresh.copying(watch: watch)
        }
        watch = watchState(of: fresh, after: probe, snapshot: snapshot)
        watch.knowsSide = true
        let hasExtremes = probe.updatedHigh != nil || probe.updatedLow != nil
        return fresh.copying(
            isArmed: !probe.isMet,
            lastEvaluatedValue: .some(probe.currentValue),
            lastCrossSide: .some(probe.updatedCrossSide),
            lastEvaluatedTradeDate: .some(day),
            runningSessionHigh: .some(probe.updatedHigh ?? fresh.runningSessionHigh),
            runningSessionLow: .some(probe.updatedLow ?? fresh.runningSessionLow),
            runningExtremeTradeDate: .some(hasExtremes ? day : fresh.runningExtremeTradeDate),
            lastHaltedState: .some(probe.updatedHalted),
            watch: watch
        )
    }

    /// What is known after a value: the outage is over for this alert, and the level belongs to the side.
    private static func watchState(of rule: AlertRule, after probe: ConditionProbe, snapshot: AlertMarketSnapshot) -> AlertWatchState {
        var watch = rule.watch
        (watch.outageStart, watch.outageEnd) = (nil, nil)
        watch.level = probe.level
        guard measuresDayExtreme(rule.condition.kind), let quote = resolvePrimaryQuote(for: rule, snapshot: snapshot) else { return watch }
        (watch.namedHigh, watch.namedLow) = (quote.high, quote.low)
        if [.weekend, .early, .overnight, .pre, .closed].contains(scheduleForRule(rule, fallback: snapshot.schedule).session(at: snapshot.timestamp)) {
            (watch.oldHigh, watch.oldLow) = (quote.high, quote.low)
        }
        return watch
    }

    /// A fast move that has not covered its minutes yet: what has been seen of it stays under its limit.
    private static func isCalmSoFar(_ rule: AlertRule, in windows: [String: FastMoveWindow], now: Date) -> Bool {
        let kind = rule.condition.kind
        guard kind == .fastRise || kind == .fastFall, let threshold = rule.condition.parameters.number(for: .value),
              let window = fastMoveWindow(for: rule, in: windows),
              let change = window.changeSoFar(windowMinutes: rule.condition.parameters.int(for: .windowMinutes, default: 5) ?? 5, now: now)
        else { return false }
        return (kind == .fastRise ? change : -change) < threshold
    }

    /// The day's high and low as far as this alert knows them. Until the regular session has made its own, IB's ticks can still name
    /// those of the day before.
    private static func dayExtremes(
        for rule: AlertRule, quote: Quote, price: Double, day: TradeDate, session: SessionKind, schedule: SessionSchedule
    ) -> (seedHigh: Double, seedLow: Double, high: Double, low: Double) {
        let isNamedToday = session == .regular || session == .after
        let namedHigh = isNamedToday && quote.high != rule.watch.oldHigh ? quote.high : nil
        let namedLow = isNamedToday && quote.low != rule.watch.oldLow ? quote.low : nil
        let isRunning = rule.runningExtremeTradeDate == day
        // What the window showed as the day's high when the alert was made counts on that day.
        let isMadeToday = rule.createdAt == Date(timeIntervalSince1970: 0) || (schedule.tradeDate(at: rule.createdAt) == day
            && [.regular, .after].contains(schedule.session(at: rule.createdAt)))
        let captured = isMadeToday && (rule.lastEvaluatedTradeDate ?? day) == day ? rule.condition.capturedReferencePrice : nil
        let seedHigh = (isRunning ? rule.runningSessionHigh : nil)
            ?? (rule.condition.kind == .breaksTodayHigh ? captured : nil) ?? namedHigh ?? price
        let seedLow = (isRunning ? rule.runningSessionLow : nil)
            ?? (rule.condition.kind == .breaksTodayLow ? captured : nil) ?? namedLow ?? price
        return (seedHigh, seedLow, max(seedHigh, price, namedHigh ?? price), min(seedLow, price, namedLow ?? price))
    }

    /// Checks whether `rule`'s condition currently holds in `snapshot` (used when toggling/creating an alert so already-true alerts wait for the next event, `ALERTS.md` §3.8).
    public static func isConditionCurrentlyMet(
        rule: AlertRule,
        snapshot: AlertMarketSnapshot,
        fastMoveWindows: [String: FastMoveWindow] = [:],
        catalog: AlertKindCatalog = .shared
    ) -> Bool {
        let ruleSchedule = scheduleForRule(rule, fallback: snapshot.schedule)
        let wallNow = EasternWallTime(date: snapshot.timestamp)
        let currentTD = ruleSchedule.tradeDate(wallTime: wallNow)
        let currentSession = ruleSchedule.session(wallTime: wallNow)
        let spec = catalog.spec(for: rule.condition.kind)
        let probe = probeCondition(
            rule: rule,
            spec: spec,
            currentTD: currentTD,
            currentSession: currentSession,
            wallNow: wallNow,
            ruleSchedule: ruleSchedule,
            snapshot: snapshot,
            fastMoveWindows: fastMoveWindows,
            catalog: catalog
        )
        return probe.isEvaluatable && probe.isMet
    }

    // MARK: - Human-Readable Row Status Sentence (ALERTS.md §6.2 & qa-model.js)

    /// The state of an alert for whose quote IB has no market data line left.
    public static let noLineStatus = "Not watched: no market data line"

    /// Exact one-line alert status sentence for the Bell `Alerts` tab and alert card (`ALERTS.md` §6.2, `qa-model.js` `stateLine`).
    public static func statusLine(
        for rule: AlertRule,
        snapshot: AlertMarketSnapshot,
        fastMoveWindows: [String: FastMoveWindow] = [:],
        catalog: AlertKindCatalog = .shared,
        defaultQuietMinutes: Int = 5,
        disconnectedSince: Date? = nil
    ) -> String {
        if let offReason = rule.offReason, !rule.isEnabled {
            switch offReason {
            case .contractExpired(let exp):
                return "Ended \u{00B7} contract expired \(exp)"
            case .positionClosed:
                return "Ended \u{00B7} position closed"
            case .turnedItselfOff:
                if let last = rule.sounds.last {
                    let time = AlertSentences.time(of: last, now: snapshot.timestamp)
                    let verb = (last.wasSilenced == true) ? "Silenced" : "Sounded"
                    return "\(verb) \(time)\(AlertSentences.atValue(last, of: rule.condition.kind)) \u{00B7} off"
                }
                return "Off"
            case .turnedOffByUser:
                return "Off"
            }
        }
        if !rule.isEnabled {
            return "Off"
        }

        if !snapshot.isConnected {
            if let lost = disconnectedSince {
                return "Not watching: no connection since \(EasternWallTime(date: lost).timeLabel)"
            }
            return "Not watching: no connection"
        }

        if snapshot.unwatchedAlertIdsNoLine.contains(rule.id) {
            return noLineStatus
        }

        if rule.condition.kind == .newHeadline && !snapshot.hasNewsProviders {
            return "Not watching: no news providers on this login"
        }

        if rule.condition.kind == .reminderAtTime,
           AlertReminderSpec.parse(rule.condition.parameters.choice(for: .value)).isUnknown {
            return "Cannot be read"
        }

        // The position may have been closed while Keel was not running: the alert stays, and says why it is silent.
        if rule.condition.kind.needsPosition, snapshot.arePositionsKnown,
           let position = rule.subject.position, snapshot.positionsById[position.id] == nil {
            return "Not watching: the \(position.contract.symbol) position is closed"
        }

        if rule.condition.kind == .nearMyStop, snapshot.areOrdersKnown, let position = resolvePosition(for: rule, snapshot: snapshot),
           resolveWorkingStopPrice(for: rule, pos: position, snapshot: snapshot) == nil {
            return "Not watching: no working stop order on \(position.contract.symbol)"
        }

        let ruleSchedule = scheduleForRule(rule, fallback: snapshot.schedule)
        let wallNow = EasternWallTime(date: snapshot.timestamp)
        let currentTD = ruleSchedule.tradeDate(wallTime: wallNow)
        let currentSession = ruleSchedule.session(wallTime: wallNow)
        let nextTDLabel = rule.hours.firstOpenOnNextTradeDateLabel(
            after: currentTD,
            schedule: ruleSchedule,
            subject: rule.subject,
            conditionKind: rule.condition.kind
        )

        if rule.isQuietForToday(on: currentTD) {
            return "Not again today \u{00B7} from \(nextTDLabel)"
        }

        let inHours = rule.hours.covers(
            currentSession,
            subject: rule.subject,
            conditionKind: rule.condition.kind,
            schedule: ruleSchedule
        )
        if !inHours {
            let nextOpen = rule.hours.nextOpenFromNowLabel(
                at: snapshot.timestamp,
                schedule: ruleSchedule,
                subject: rule.subject,
                conditionKind: rule.condition.kind
            )
            if rule.subject.category == .option
                && rule.condition.kind.watchesOptionContract
                && !ruleSchedule.hasExtendedSessions {
                return "Options trade in regular hours only \u{00B7} from \(nextOpen)"
            }
            return "Outside its hours \u{00B7} from \(nextOpen)"
        }

        let spec = catalog.spec(for: rule.condition.kind)
        if let quote = resolvePrimaryQuote(for: rule, snapshot: snapshot), quote.feedKind.isDelayed {
            if spec.requiresLiveData {
                return "Waiting for live data"
            }
        }

        if spec.family == .fastMove,
           let window = fastMoveWindow(for: rule, in: fastMoveWindows) {
            let winMins = rule.condition.parameters.int(for: .windowMinutes, default: 5) ?? 5
            if case .warmingUp(_, _, let statusText) = window.evaluate(windowMinutes: winMins, now: snapshot.timestamp) {
                return statusText
            }
        }

        let probe = probeCondition(
            rule: rule,
            spec: spec,
            currentTD: currentTD,
            currentSession: currentSession,
            wallNow: wallNow,
            ruleSchedule: ruleSchedule,
            snapshot: snapshot,
            fastMoveWindows: fastMoveWindows,
            catalog: catalog
        )

        let todaySounds = rule.sounds(on: currentTD)
        if let lastSnd = todaySounds.last {
            let lastTime = AlertSentences.time(of: lastSnd, now: snapshot.timestamp)
            if rule.repeatRule == .onceADay {
                let verb = (lastSnd.wasSilenced == true) ? "Silenced" : "Sounded"
                return "\(verb) \(lastTime) \u{00B7} can sound again from \(nextTDLabel)"
            }
            if rule.repeatRule == .everyTime {
                let count = todaySounds.count
                let silentCount = todaySounds.filter { $0.wasSilenced == true }.count
                let soundedCount = count - silentCount
                let head: String
                if count == 1 {
                    head = (silentCount == 1) ? "Silenced \(lastTime)" : "Sounded \(lastTime)"
                } else if silentCount == 0 {
                    head = "Sounded \(count) times today \u{00B7} last \(lastTime)"
                } else if soundedCount == 0 {
                    head = "Silenced \(count) times today \u{00B7} last \(lastTime)"
                } else {
                    head = "Sounded \(soundedCount), silenced \(silentCount) today \u{00B7} last \(lastTime)"
                }
                if !rule.isArmed {
                    return "\(head) \u{00B7} again after \(probe.dipPhrase)"
                }
                let quietMins = spec.quietMinutes(
                    for: rule.condition.parameters,
                    defaultQuietMinutes: defaultQuietMinutes
                )
                let elapsedSec = snapshot.timestamp.timeIntervalSince(lastSnd.timestamp)
                if quietMins > 0 && elapsedSec < Double(quietMins * 60) {
                    let quietEnd = EasternWallTime(date: lastSnd.timestamp.addingTimeInterval(Double(quietMins * 60)))
                    return "\(head) \u{00B7} watching, quiet until \(quietEnd.timeLabel)"
                }
                return "\(head) \u{00B7} watching"
            }
        }

        // Only as long as it has to go back first: an alert that watches again says how far it is (`A121`).
        if let missed = rule.missedWhileClosedSummary, !missed.isEmpty {
            if !rule.isArmed, hasState(rule.condition.kind) { return "Crossed while Keel was closed. Sounds after \(probe.dipPhrase)." }
            if !rule.watch.knowsSide || !hasState(rule.condition.kind) { return "Crossed while Keel was closed" }
        }

        if let level = effectiveChartLevelPrice(for: rule, snapshot: snapshot),
           let cur = statusPriceValue(for: rule, probe: probe, snapshot: snapshot),
           cur > 0,
           (spec.family == .priceLevel || spec.family == .dayMove || spec.family == .nearStrike || rule.condition.kind == .losesMoreThanToday || rule.condition.kind == .positionPnLAbove || rule.condition.kind == .positionPnLBelow) {
            let sym = rule.subject.underlyingSymbol ?? rule.subject.title
            let isUp = isUpperDirection(for: rule, currentPrice: cur)
            let met = isUp ? (cur >= level) : (cur <= level)
            if !rule.isArmed && met {
                return "On \u{00B7} " + AlertSentences.beyondNow(sym, level: level, isUp: isUp, dipPhrase: probe.dipPhrase)
            }
            let rawPct = ((level / cur - 1.0) * 100.0 * 100.0).rounded() / 100.0
            let distStr = "\(KeelFormat.decimal(abs(rawPct), decimals: 1))% \(rawPct < 0 ? "below" : "above") the market"
            if probe.isDelayedFeed {
                return "\(distStr) \u{00B7} Delayed 15 min"
            }
            return distStr
        }

        // It cannot sound before it has gone back, and nothing else in the row says so (`A121`).
        if hasState(rule.condition.kind), probe.isEvaluatable, probe.isPast ?? (!rule.isArmed && probe.isMet) {
            return "On \u{00B7} True already. Sounds after \(probe.dipPhrase)."
        }

        if probe.isDelayedFeed {
            return "Watching \u{00B7} Delayed 15 min"
        }
        return "Watching"
    }

    /// What New Alert says before `Add Alert` when the condition holds already: that nothing sounds now, and after what it will
    /// (`ALERTS.md` 3.3, `A103`). `nil` while it does not hold or cannot be measured, and for events, which have no state.
    public static func alreadyTrueText(
        for rule: AlertRule, snapshot: AlertMarketSnapshot, fastMoveWindows: [String: FastMoveWindow] = [:], catalog: AlertKindCatalog = .shared
    ) -> String? {
        let kind = rule.condition.kind
        guard hasState(kind) else { return nil }
        let schedule = scheduleForRule(rule, fallback: snapshot.schedule)
        let wall = EasternWallTime(date: snapshot.timestamp)
        let probe = probeCondition(
            rule: rule.forgettingSide(), spec: catalog.spec(for: kind), currentTD: schedule.tradeDate(wallTime: wall),
            currentSession: schedule.session(wallTime: wall), wallNow: wall, ruleSchedule: schedule, snapshot: snapshot,
            fastMoveWindows: fastMoveWindows, catalog: catalog
        )
        guard probe.isEvaluatable, probe.isPastNow else { return nil }
        if [.risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow].contains(kind), let level = rule.condition.parameters.number(for: .value) {
            return AlertSentences.beyondNow(
                rule.subject.underlyingSymbol ?? "", level: level,
                isUp: kind == .risesAbove || kind == .bidRisesAbove, dipPhrase: probe.dipPhrase
            )
        }
        return "True already. Sounds after \(probe.dipPhrase)."
    }

    // MARK: - Internal Condition Probing Across All 44 Kinds

    private static func scheduleForRule(_ rule: AlertRule, fallback: SessionSchedule) -> SessionSchedule {
        if case .option(let contract, _) = rule.subject {
            if rule.condition.kind.watchesOptionContract {
                if contract.tradingHours != nil || contract.liquidHours != nil {
                    return SessionSchedule.schedule(for: contract)
                }
                return (fallback.profile != .usEquities) ? fallback : .usOptions
            }
            return fallback
        }
        if let contract = rule.subject.contract {
            if contract.tradingHours != nil || contract.liquidHours != nil {
                return SessionSchedule.schedule(for: contract)
            }
        }
        return fallback
    }

    private static func resolvePrimaryQuote(for rule: AlertRule, snapshot: AlertMarketSnapshot) -> Quote? {
        if case .option(let contract, _) = rule.subject {
            if rule.condition.kind.watchesOptionContract {
                return snapshot.quotesByContractId[contract.id] ?? snapshot.quotesBySymbol[contract.displayLabel]
            }
            return underlyingQuote(contract.symbol, in: snapshot)
        }
        if let cid = rule.subject.contract?.id, let q = snapshot.quotesByContractId[cid] {
            return q
        }
        if let sym = rule.subject.underlyingSymbol {
            return underlyingQuote(sym, in: snapshot)
        }
        return nil
    }

    private static func underlyingQuote(_ symbol: String, in snapshot: AlertMarketSnapshot) -> Quote? {
        snapshot.quotesBySymbol.value(forUnderlying: symbol) ?? snapshot.quotesByContractId.value(forUnderlying: symbol)
    }

    private static func barSeries(for symbol: String, interval: BarInterval, in snapshot: AlertMarketSnapshot) -> [Bar] {
        let names = [symbol] + [AssetKind.stock, .etf].map { "\($0.rawValue):\(symbol)" }
        return names.lazy.compactMap { snapshot.barsBySeries[AlertBarSeriesKey(symbol: $0, interval: interval)] }.first ?? []
    }

    /// The position as it is now. The copy inside the alert is the one of the day it was made.
    private static func resolvePosition(for rule: AlertRule, snapshot: AlertMarketSnapshot) -> Position? {
        if let pos = rule.subject.position {
            return snapshot.positionsById[pos.id]
        }
        if let sym = rule.subject.underlyingSymbol {
            return snapshot.positionsById[sym]
        }
        return nil
    }

    private static func resolveWorkingStopPrice(for rule: AlertRule, pos: Position?, snapshot: AlertMarketSnapshot) -> Double? {
        if let sym = rule.subject.underlyingSymbol {
            let isLong = (pos?.quantity ?? 1) > 0
            let expectedSide: OrderSide = isLong ? .sell : .buy
            for order in snapshot.workingOrders where order.contract.symbol == sym && order.contract.kind != .option
                && order.side == expectedSide && order.status.isWorking {
                let upper = order.orderType.uppercased()
                if upper.hasPrefix("STP") || upper.hasPrefix("TRAIL") {
                    if let px = order.trailStopPrice ?? order.auxPrice ?? order.limitPrice {
                        return px
                    }
                }
            }
        }
        // What the alert was made with stands only until the orders have come: a stop that is gone protects nothing.
        if snapshot.areOrdersKnown, pos != nil { return nil }
        return rule.condition.capturedReferencePrice
    }

    private static func fastMoveWindow(for rule: AlertRule, in windows: [String: FastMoveWindow]) -> FastMoveWindow? {
        if case .option(let contract, _) = rule.subject, rule.condition.kind.watchesOptionContract {
            return windows[contract.id]
        }
        return rule.subject.underlyingSymbol.flatMap { windows.value(forUnderlying: $0) }
    }

    private static func statusPriceValue(
        for rule: AlertRule,
        probe: ConditionProbe,
        snapshot: AlertMarketSnapshot
    ) -> Double? {
        switch rule.condition.kind {
        case .upMoreThanPct, .downMoreThanPct, .losesMoreThanToday, .positionPnLAbove, .positionPnLBelow:
            return resolvePrimaryQuote(for: rule, snapshot: snapshot)?.last
        default:
            return probe.currentValue
        }
    }

    private static func effectiveChartLevelPrice(
        for rule: AlertRule,
        snapshot: AlertMarketSnapshot
    ) -> Double? {
        let v = rule.condition.parameters
        let minTick = rule.subject.minTick
        let q = resolvePrimaryQuote(for: rule, snapshot: snapshot)
        let pos = resolvePosition(for: rule, snapshot: snapshot) ?? rule.subject.position
        switch rule.condition.kind {
        case .upMoreThanPct:
            if let prev = q?.previousClose ?? q?.regularClose, let pct = v.number(for: .value) {
                return AlertKindCatalog.snapToTick(prev * (1.0 + pct / 100.0), minTick: minTick)
            }
        case .downMoreThanPct:
            if let prev = q?.previousClose ?? q?.regularClose, let pct = v.number(for: .value) {
                return AlertKindCatalog.snapToTick(prev * (1.0 - pct / 100.0), minTick: minTick)
            }
        case .backToMyCost:
            return pos?.averagePrice ?? rule.condition.capturedReferencePrice ?? rule.chartLevelPrice
        case .positionPnLAbove, .positionPnLBelow:
            if let pos, pos.quantity != 0, let target = v.number(for: .value) {
                let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
                return AlertKindCatalog.snapToTick(pos.averagePrice + target / scale, minTick: minTick)
            }
        case .nearMyStop:
            if let stop = resolveWorkingStopPrice(for: rule, pos: pos, snapshot: snapshot),
               let pct = v.number(for: .value) {
                let isShort = (pos?.quantity ?? 1) < 0
                let raw = isShort ? stop * (1.0 - pct / 100.0) : stop * (1.0 + pct / 100.0)
                return AlertKindCatalog.snapToTick(raw, minTick: minTick)
            }
        case .losesMoreThanToday:
            if let pos, pos.quantity != 0,
               let loss = v.number(for: .value) {
                let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
                // From where the day's number is now; from the previous close while IB has not sent it.
                if let last = q?.last, let day = pos.dayPnL {
                    return AlertKindCatalog.snapToTick(last - (day + abs(loss)) / scale, minTick: minTick)
                }
                guard let prev = q?.previousClose ?? pos.previousClose else { break }
                return AlertKindCatalog.snapToTick(prev - abs(loss) / scale, minTick: minTick)
            }
        case .stockNearStrike:
            if let strike = rule.subject.contract?.option?.strike,
               let pct = v.number(for: .value) {
                let cur = q?.last ?? rule.lastEvaluatedValue ?? strike
                let sign = cur >= strike ? 1.0 : -1.0
                return AlertKindCatalog.snapToTick(strike * (1.0 + sign * pct / 100.0), minTick: minTick)
            }
        default:
            break
        }
        return rule.chartLevelPrice
    }

    private static func isUpperDirection(for rule: AlertRule, currentPrice: Double) -> Bool {
        switch rule.condition.kind {
        case .risesAbove, .bidRisesAbove, .upMoreThanPct, .breaksTodayHigh, .optionPriceAbove:
            return true
        case .fallsBelow, .askFallsBelow, .downMoreThanPct, .breaksTodayLow, .optionPriceBelow:
            return false
        case .backToMyCost:
            let avg = rule.condition.capturedReferencePrice ?? rule.subject.position?.averagePrice ?? currentPrice
            return (rule.lastEvaluatedValue ?? currentPrice) < avg
        case .positionPnLAbove:
            return (rule.subject.position?.quantity ?? 1) > 0
        case .positionPnLBelow, .losesMoreThanToday:
            return (rule.subject.position?.quantity ?? 1) < 0
        case .nearMyStop:
            return (rule.subject.position?.quantity ?? 1) < 0
        case .stockNearStrike:
            let strike = rule.subject.contract?.option?.strike ?? currentPrice
            return currentPrice < strike
        default:
            return true
        }
    }

    private static func probeCondition(
        rule: AlertRule,
        spec: AlertKindSpec,
        currentTD: TradeDate,
        currentSession: SessionKind,
        wallNow: EasternWallTime,
        ruleSchedule: SessionSchedule,
        snapshot: AlertMarketSnapshot,
        fastMoveWindows: [String: FastMoveWindow],
        catalog: AlertKindCatalog
    ) -> ConditionProbe {
        let notReady = ConditionProbe(
            isEvaluatable: false,
            isMet: false,
            wasPreviouslyMet: false,
            isClearlyBack: false,
            currentValue: nil,
            formattedValue: "",
            rearmMissingReason: "",
            dipPhrase: "it goes back",
            barTimestamp: nil,
            updatedCrossSide: nil,
            updatedHigh: nil,
            updatedLow: nil,
            updatedHalted: nil,
            matchedHeadlineIds: [],
            matchedHeadlineCount: 0,
            isDelayedFeed: false,
            indicatorRearmedSinceLastTrigger: false
        )

        let kind = rule.condition.kind
        let v = rule.condition.parameters
        let minTick = rule.subject.minTick
        let sym = rule.subject.underlyingSymbol ?? rule.subject.title
        let quote = resolvePrimaryQuote(for: rule, snapshot: snapshot)

        if let quote {
            if quote.feedKind.isFrozen {
                return notReady
            }
            if quote.feedKind.isDelayed && spec.requiresLiveData {
                return notReady
            }
        }
        let isDelayed = quote?.feedKind.isDelayed == true
        let livePosition = resolvePosition(for: rule, snapshot: snapshot)
        switch kind {
        case _ where kind.needsPosition:
            if rule.subject.position != nil, livePosition == nil { return notReady }
        case .breaksTodayHigh, .breaksTodayLow, .pullbackFromHigh, .bounceFromLow:
            if rule.watch.awaitsDayBars { return notReady }
        default:
            break
        }

        /// A level that can move belongs to the side that was measured against it.
        func movingLevelProbe(price: Double?, level: Double?, up: Bool, measuredAgainst: Double? = nil) -> ConditionProbe {
            var probe = priceLevelProbe(price: price, level: level, up: up)
            probe.level = [measuredAgainst ?? level].compactMap(\.self)
            return probe
        }

        func priceLevelProbe(price: Double?, level: Double?, up: Bool) -> ConditionProbe {
            guard let price, price > 0, let level, level.isFinite else { return notReady }
            let bd = AlertKindCatalog.priceRearmBand(forLevel: level, minTick: minTick)
            let rearmPx = AlertKindCatalog.snapToTick(up ? (level - bd) : (level + bd), minTick: minTick)
            let rearmStr = rule.subject.priceText(rearmPx)
            let dipPhrase = up ? "a dip to \(rearmStr)" : "a rise to \(rearmStr)"
            let missing = "Silent: \(sym) had not \(up ? "dipped to" : "risen to") \(rearmStr)"
            let met = up ? (price >= level) : (price <= level)
            let wasMet = rule.lastEvaluatedValue.map { up ? ($0 >= level) : ($0 <= level) } ?? false
            let back = up ? (price <= rearmPx) : (price >= rearmPx)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: price,
                formattedValue: rule.subject.priceText(price),
                rearmMissingReason: missing,
                dipPhrase: dipPhrase,
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false
            )
        }

        func crossLevelProbe(price: Double?, level: Double?) -> ConditionProbe {
            var probe = unlevelledCrossProbe(price: price, level: level)
            probe.level = [level].compactMap(\.self)
            return probe
        }

        func unlevelledCrossProbe(price: Double?, level: Double?) -> ConditionProbe {
            guard let price, price > 0, let level, level.isFinite else { return notReady }
            let bd = AlertKindCatalog.priceRearmBand(forLevel: level, minTick: minTick)
            let currentSide = (price >= level) ? 1 : -1
            guard let prevSide = rule.lastCrossSide else {
                return ConditionProbe(
                    isEvaluatable: true,
                    isMet: false,
                    wasPreviouslyMet: false,
                    isClearlyBack: false,
                    currentValue: price,
                    formattedValue: rule.subject.priceText(price),
                    rearmMissingReason: "",
                    dipPhrase: "it clearly goes back past \(rule.subject.priceText(level))",
                    barTimestamp: nil,
                    updatedCrossSide: currentSide,
                    updatedHigh: nil,
                    updatedLow: nil,
                    updatedHalted: nil,
                    matchedHeadlineIds: [],
                    matchedHeadlineCount: 0,
                    isDelayedFeed: isDelayed,
                    indicatorRearmedSinceLastTrigger: false
                )
            }
            let swapped = (currentSide != prevSide)
            let farEnough = abs(price - level) >= bd
            return ConditionProbe(
                isEvaluatable: true,
                isMet: swapped,
                wasPreviouslyMet: false,
                isClearlyBack: !swapped && farEnough,
                currentValue: price,
                formattedValue: rule.subject.priceText(price),
                rearmMissingReason: "Silent: \(sym) had not moved away from \(rule.subject.priceText(level))",
                dipPhrase: "it clearly goes back past \(rule.subject.priceText(level))",
                barTimestamp: nil,
                updatedCrossSide: currentSide,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false
            )
        }

        switch kind {
        case .risesAbove:
            let basis = rule.condition.priceBasis ?? .last
            return priceLevelProbe(price: quote.flatMap(basis.extractPrice), level: v.number(for: .value), up: true)

        case .fallsBelow:
            let basis = rule.condition.priceBasis ?? .last
            return priceLevelProbe(price: quote.flatMap(basis.extractPrice), level: v.number(for: .value), up: false)

        case .bidRisesAbove:
            return priceLevelProbe(price: quote.flatMap(AlertPriceBasis.bid.extractPrice), level: v.number(for: .value), up: true)

        case .askFallsBelow:
            return priceLevelProbe(price: quote.flatMap(AlertPriceBasis.ask.extractPrice), level: v.number(for: .value), up: false)

        case .entersRange:
            guard let price = quote?.last, price > 0,
                  let a = v.number(for: .low),
                  let b = v.number(for: .high) else { return notReady }
            let lo = min(a, b)
            let hi = max(a, b)
            let loBand = AlertKindCatalog.priceRearmBand(forLevel: lo, minTick: minTick)
            let hiBand = AlertKindCatalog.priceRearmBand(forLevel: hi, minTick: minTick)
            let inside = (price >= lo && price <= hi)
            let gapped: Bool
            if let prev = rule.lastEvaluatedValue {
                gapped = (prev < lo && price > hi) || (prev > hi && price < lo)
            } else {
                gapped = false
            }
            let met = inside || gapped
            let wasMet = rule.lastEvaluatedValue.map { $0 >= lo && $0 <= hi } ?? false
            let back = (price < lo - loBand) || (price > hi + hiBand)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: price,
                formattedValue: rule.subject.priceText(price),
                rearmMissingReason: "Silent: \(sym) had not left \(rule.subject.priceText(lo))\u{2013}\(rule.subject.priceText(hi))",
                dipPhrase: "leaving \(rule.subject.priceText(lo)) to \(rule.subject.priceText(hi))",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false
            )

        case .upMoreThanPct, .downMoreThanPct:
            let up = (kind == .upMoreThanPct)
            guard let q = quote,
                  let price = q.last,
                  let refClose = q.previousClose ?? q.regularClose,
                  refClose > 0,
                  let threshold = v.number(for: .value) else { return notReady }
            let chgPct = ((price - refClose) / refClose) * 100.0
            let signedMove = up ? chgPct : -chgPct
            let rearmBandPct = max(0.2, abs(threshold) * 0.10)
            let rearmPct = threshold - rearmBandPct
            let prevMove = rule.lastEvaluatedValue
            return ConditionProbe(
                isEvaluatable: true,
                isMet: signedMove >= threshold,
                wasPreviouslyMet: prevMove.map { $0 >= threshold } ?? false,
                isClearlyBack: signedMove <= rearmPct,
                currentValue: signedMove,
                formattedValue: KeelFormat.percent(chgPct, decimals: 2, signed: true),
                rearmMissingReason: "Silent: \(sym) move had not fallen under \(KeelFormat.decimal(rearmPct, decimals: 2))%",
                dipPhrase: "the move falls under \(KeelFormat.decimal(rearmPct, decimals: 2))%",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false,
                level: [refClose]
            )

        case .breaksTodayHigh, .breaksTodayLow:
            let up = (kind == .breaksTodayHigh)
            guard let q = quote, let price = q.last, price > 0 else { return notReady }
            let day = dayExtremes(for: rule, quote: q, price: price, day: currentTD, session: currentSession, schedule: ruleSchedule)
            let refLevel = up ? day.seedHigh : day.seedLow
            let beyond = up ? (price > refLevel) : (price < refLevel)
            let (newHigh, newLow) = (day.high, day.low)
            let bd = AlertKindCatalog.priceRearmBand(forLevel: refLevel, minTick: minTick)
            let back = up ? (price <= refLevel - bd) : (price >= refLevel + bd)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: beyond,
                wasPreviouslyMet: false,
                isClearlyBack: back,
                currentValue: price,
                formattedValue: rule.subject.priceText(price),
                rearmMissingReason: "Silent: \(sym) had not pulled back from the extreme",
                dipPhrase: up ? "a pullback from the high" : "a bounce from the low",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: newHigh,
                updatedLow: newLow,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false
            )

        case .crossesPreviousClose:
            let ref = quote?.previousClose ?? rule.condition.capturedReferencePrice
            return crossLevelProbe(price: quote?.last, level: ref)

        case .fastRise, .fastFall:
            let up = (kind == .fastRise)
            guard let win = fastMoveWindow(for: rule, in: fastMoveWindows),
                  let threshold = v.number(for: .value) else { return notReady }
            let winMins = v.int(for: .windowMinutes, default: 5) ?? 5
            guard case .ready(_, _, let pctChange) = win.evaluate(windowMinutes: winMins, now: snapshot.timestamp) else {
                return notReady
            }
            let signedMove = up ? pctChange : -pctChange
            let rearmPct = threshold - max(0.2, abs(threshold) * 0.10)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: signedMove >= threshold,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { $0 >= threshold } ?? false,
                isClearlyBack: signedMove <= rearmPct,
                currentValue: signedMove,
                formattedValue: KeelFormat.percent(pctChange, decimals: 2, signed: true),
                rearmMissingReason: "Silent: \(sym) fast move had not fallen under \(KeelFormat.decimal(rearmPct, decimals: 2))%",
                dipPhrase: "the move falls under \(KeelFormat.decimal(rearmPct, decimals: 2))%",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .pullbackFromHigh, .bounceFromLow:
            let fromHigh = (kind == .pullbackFromHigh)
            guard let q = quote, let price = q.last, price > 0,
                  let pct = v.number(for: .value) else { return notReady }
            let frac = pct / 100.0
            let day = dayExtremes(for: rule, quote: q, price: price, day: currentTD, session: currentSession, schedule: ruleSchedule)
            let (runHigh, runLow) = (day.high, day.low)
            let ref = fromHigh ? runHigh : runLow
            let triggerPx = fromHigh ? ref * (1.0 - frac) : ref * (1.0 + frac)
            let rearmPx = fromHigh ? ref * (1.0 - frac / 2.0) : ref * (1.0 + frac / 2.0)
            let met = fromHigh ? (price <= triggerPx) : (price >= triggerPx)
            let wasMet = rule.lastEvaluatedValue.map { fromHigh ? ($0 <= triggerPx) : ($0 >= triggerPx) } ?? false
            let back = fromHigh ? (price >= rearmPx) : (price <= rearmPx)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: price,
                formattedValue: rule.subject.priceText(price),
                rearmMissingReason: "Silent: \(sym) had not recovered halfway toward the \(fromHigh ? "high" : "low")",
                dipPhrase: "recovering within \(KeelFormat.decimal(pct / 2.0, decimals: 1))% of the \(fromHigh ? "high" : "low")",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: runHigh,
                updatedLow: runLow,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .volumeAbove:
            guard let vol = quote?.volume, let threshold = v.number(for: .value) else { return notReady }
            let cur = Double(vol)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: cur >= threshold,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { $0 >= threshold } ?? false,
                isClearlyBack: cur < threshold,
                currentValue: cur,
                formattedValue: AlertKindCatalog.formatBigReading(cur),
                rearmMissingReason: "Silent: volume only grows during a trading day",
                dipPhrase: "the start of the next trading day",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .usualFiveMinVolume:
            guard let rawSym = rule.subject.underlyingSymbol,
                  let multiple = v.number(for: .value) else { return notReady }
            let bars5m = barSeries(for: rawSym, interval: .minute5, in: snapshot)
            guard let lastBar = bars5m.last else { return notReady }
            let barWall = EasternWallTime(date: lastBar.timestamp)
            guard let usual = snapshot.usualSlotVolumeBySymbolAndMinute.value(forUnderlying: rawSym)?[barWall.minuteOfDay], usual > 0 else {
                return notReady
            }
            let curVol = Double(lastBar.volume)
            let threshold = multiple * usual
            return ConditionProbe(
                isEvaluatable: true,
                isMet: curVol >= threshold,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { $0 >= threshold } ?? false,
                isClearlyBack: curVol < threshold,
                currentValue: curVol,
                formattedValue: AlertKindCatalog.formatBigReading(curVol),
                rearmMissingReason: "Silent: 5-minute volume stayed elevated",
                dipPhrase: "a quieter 5-minute bar",
                barTimestamp: lastBar.timestamp,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .turnoverAbove:
            guard let q = quote,
                  let vol = q.volume,
                  let px = q.vwap ?? q.last,
                  let threshold = v.number(for: .value) else { return notReady }
            let turnover = Double(vol) * px
            return ConditionProbe(
                isEvaluatable: true,
                isMet: turnover >= threshold,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { $0 >= threshold } ?? false,
                isClearlyBack: turnover < threshold,
                currentValue: turnover,
                formattedValue: "$" + AlertKindCatalog.formatBigReading(turnover),
                rearmMissingReason: "Silent: turnover only grows during a trading day",
                dipPhrase: "the start of the next trading day",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .bidSizeAbove, .askSizeAbove:
            let isBid = (kind == .bidSizeAbove)
            guard let rawSize = isBid ? quote?.bidSize : quote?.askSize,
                  let threshold = v.number(for: .value),
                  threshold > 0 else { return notReady }
            let cur = Double(rawSize)
            let rearmFloor = threshold * 0.80
            return ConditionProbe(
                isEvaluatable: true,
                isMet: cur >= threshold,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { $0 >= threshold } ?? false,
                isClearlyBack: cur < rearmFloor,
                currentValue: cur,
                formattedValue: KeelFormat.integer(rawSize),
                rearmMissingReason: "Silent: \(isBid ? "bid" : "ask") size had not fallen below \(KeelFormat.decimal(rearmFloor, decimals: 0))",
                dipPhrase: "the size falls under \(KeelFormat.decimal(rearmFloor, decimals: 0))",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .movingAverage, .exponentialMovingAverage:
            let isEMA = (kind == .exponentialMovingAverage)
            let up = (v.choice(for: .direction) == "up")
            let n = v.int(for: .period, default: 20) ?? 20
            guard let rawSym = rule.subject.underlyingSymbol else { return notReady }
            let daily = barSeries(for: rawSym, interval: .day1, in: snapshot)
            guard let level = AlertKindCatalog.liveDailyMovingAverageThreshold(
                dailyBars: daily,
                period: n,
                exponential: isEMA,
                forTradeDate: currentTD
            ) else {
                return notReady
            }
            return movingLevelProbe(price: quote?.last, level: level, up: up)

        case .rsi:
            guard let rawSym = rule.subject.underlyingSymbol else { return notReady }
            let iv = rule.condition.indicatorBarInterval
            let (bars, barEnd) = indicatorBars(for: rule, symbol: rawSym, interval: iv, quote: quote, schedule: ruleSchedule, in: snapshot)
            guard bars.count >= 2 else { return notReady }
            let rsiSeries = Indicators.rsi(bars, period: 14)
            guard let curr = rsiSeries.last ?? nil,
                  let prev = rsiSeries.dropLast().last ?? nil else { return notReady }
            let up = (v.choice(for: .direction) != "down")
            let threshold = v.number(for: .value) ?? 70.0
            let crossed = up ? (prev <= threshold && curr > threshold) : (prev >= threshold && curr < threshold)
            let back = up ? (curr <= threshold - 2.0) : (curr >= threshold + 2.0)
            let rearmedInPriorBars = hasIndicatorRearmedSinceTrigger(
                bars: bars,
                lastTriggeredTimestamp: rule.lastTriggeredBarTimestamp
            ) { idx in
                guard let val = rsiSeries[idx] else { return false }
                return up ? (val <= threshold - 2.0) : (val >= threshold + 2.0)
            }
            return ConditionProbe(
                isEvaluatable: true,
                isMet: crossed,
                wasPreviouslyMet: false,
                isClearlyBack: back,
                currentValue: curr,
                formattedValue: KeelFormat.decimal(curr, decimals: 1),
                rearmMissingReason: "Silent: RSI 14 had not moved back by 2 points",
                dipPhrase: "RSI leaves \(KeelFormat.decimal(threshold, decimals: 0)) by 2 points",
                barTimestamp: bars.last?.timestamp,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: rearmedInPriorBars,
                barEnd: barEnd,
                isPast: up ? curr > threshold : curr < threshold
            )

        case .macd:
            guard let rawSym = rule.subject.underlyingSymbol else { return notReady }
            let iv = rule.condition.indicatorBarInterval
            let (bars, barEnd) = indicatorBars(for: rule, symbol: rawSym, interval: iv, quote: quote, schedule: ruleSchedule, in: snapshot)
            guard bars.count >= 2 else { return notReady }
            let pts = Indicators.macd(bars, fast: 12, slow: 26, signal: 9)
            let prev = pts[pts.count - 2]
            let curr = pts[pts.count - 1]
            let up = (v.choice(for: .direction) != "down")
            let crossed = up ? (prev.dif <= prev.dea && curr.dif > curr.dea) : (prev.dif >= prev.dea && curr.dif < curr.dea)
            let back = up ? (curr.dif <= curr.dea) : (curr.dif >= curr.dea)
            let rearmedInPriorBars = hasIndicatorRearmedSinceTrigger(
                bars: bars,
                lastTriggeredTimestamp: rule.lastTriggeredBarTimestamp
            ) { idx in
                up ? (pts[idx].dif <= pts[idx].dea) : (pts[idx].dif >= pts[idx].dea)
            }
            return ConditionProbe(
                isEvaluatable: true,
                isMet: crossed,
                wasPreviouslyMet: false,
                isClearlyBack: back,
                currentValue: curr.dif,
                formattedValue: KeelFormat.decimal(curr.dif, decimals: 2),
                rearmMissingReason: "Silent: MACD lines had not crossed back",
                dipPhrase: "the MACD lines cross back",
                barTimestamp: bars.last?.timestamp,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: rearmedInPriorBars,
                barEnd: barEnd,
                isPast: up ? curr.dif > curr.dea : curr.dif < curr.dea
            )

        case .bollinger:
            guard let rawSym = rule.subject.underlyingSymbol else { return notReady }
            let iv = rule.condition.indicatorBarInterval
            let (bars, barEnd) = indicatorBars(for: rule, symbol: rawSym, interval: iv, quote: quote, schedule: ruleSchedule, in: snapshot)
            guard let lastBar = bars.last else { return notReady }
            let bb = Indicators.bollinger(bars, period: 20, width: 2.0, useSampleStdDev: false)
            guard let point = bb.last ?? nil else { return notReady }
            let up = (v.choice(for: .direction) != "down")
            let px: Double
            let met: Bool
            if rule.condition.indicatorTiming == .live, let livePx = quote?.last, livePx > 0 {
                px = livePx
                met = up ? (max(livePx, lastBar.high) >= point.upper) : (min(livePx, lastBar.low) <= point.lower)
            } else {
                px = up ? lastBar.high : lastBar.low
                met = up ? (lastBar.high >= point.upper) : (lastBar.low <= point.lower)
            }
            let bandLevel = up ? point.upper : point.lower
            let back = up ? (px < bandLevel) : (px > bandLevel)
            let rearmedInPriorBars = hasIndicatorRearmedSinceTrigger(
                bars: bars,
                lastTriggeredTimestamp: rule.lastTriggeredBarTimestamp
            ) { idx in
                guard let bPoint = bb[idx] else { return false }
                return up ? (bars[idx].high < bPoint.upper) : (bars[idx].low > bPoint.lower)
            }
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: false,
                isClearlyBack: back,
                currentValue: px,
                formattedValue: rule.subject.priceText(px),
                rearmMissingReason: "Silent: \(sym) stayed outside the Bollinger band",
                dipPhrase: "moving back inside the band",
                barTimestamp: lastBar.timestamp,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: rearmedInPriorBars,
                barEnd: barEnd,
                isPast: met
            )

        case .kdj:
            guard let rawSym = rule.subject.underlyingSymbol else { return notReady }
            let iv = rule.condition.indicatorBarInterval
            let (bars, barEnd) = indicatorBars(for: rule, symbol: rawSym, interval: iv, quote: quote, schedule: ruleSchedule, in: snapshot)
            guard bars.count >= 2 else { return notReady }
            let pts = Indicators.kdj(bars, period: 9, kSmooth: 3, dSmooth: 3)
            let prev = pts[pts.count - 2]
            let curr = pts[pts.count - 1]
            let up = (v.choice(for: .direction) != "down")
            let crossed = up ? (prev.k <= prev.d && curr.k > curr.d) : (prev.k >= prev.d && curr.k < curr.d)
            let back = up ? (curr.k <= curr.d) : (curr.k >= curr.d)
            let rearmedInPriorBars = hasIndicatorRearmedSinceTrigger(
                bars: bars,
                lastTriggeredTimestamp: rule.lastTriggeredBarTimestamp
            ) { idx in
                up ? (pts[idx].k <= pts[idx].d) : (pts[idx].k >= pts[idx].d)
            }
            return ConditionProbe(
                isEvaluatable: true,
                isMet: crossed,
                wasPreviouslyMet: false,
                isClearlyBack: back,
                currentValue: curr.k,
                formattedValue: KeelFormat.decimal(curr.k, decimals: 1),
                rearmMissingReason: "Silent: K and D had not crossed back",
                dipPhrase: "K and D cross back",
                barTimestamp: bars.last?.timestamp,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: rearmedInPriorBars,
                barEnd: barEnd,
                isPast: up ? curr.k > curr.d : curr.k < curr.d
            )

        case .backToMyCost:
            let pos = livePosition
            let cost = pos?.averagePrice ?? rule.condition.capturedReferencePrice
            guard let price = quote?.last, let cost else { return notReady }
            let baseline = rule.lastEvaluatedValue ?? price
            let up = (baseline < cost)
            return movingLevelProbe(price: price, level: cost, up: up)

        case .positionPnLAbove, .positionPnLBelow:
            let above = (kind == .positionPnLAbove)
            guard let pos = livePosition,
                  let threshold = v.number(for: .value) else { return notReady }
            let livePrice = quote?.last ?? pos.marketPrice
            let unreal: Double?
            if let livePrice {
                unreal = (livePrice - pos.averagePrice) * Double(pos.quantity) * Double(pos.multiplier)
            } else {
                unreal = pos.unrealizedPnL
            }
            guard let pnl = unreal else { return notReady }
            let band = max(50.0, abs(threshold) * 0.10)
            let met = above ? (pnl >= threshold) : (pnl <= threshold)
            let wasMet = rule.lastEvaluatedValue.map { above ? ($0 >= threshold) : ($0 <= threshold) } ?? false
            let back = above ? (pnl <= threshold - band) : (pnl >= threshold + band)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: pnl,
                formattedValue: AlertKindCatalog.formatUSD(pnl, signed: true),
                rearmMissingReason: "Silent: position P&L had not moved back by 10%",
                dipPhrase: "P&L comes back by \(AlertKindCatalog.formatUSD(band, signed: false))",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false,
                level: [pos.averagePrice, Double(pos.quantity)]
            )

        case .nearMyStop:
            let pos = livePosition
            guard let stopPx = resolveWorkingStopPrice(for: rule, pos: pos, snapshot: snapshot),
                  let pct = v.number(for: .value) else { return notReady }
            let isShort = (pos?.quantity ?? 1) < 0
            let triggerPx = isShort ? stopPx * (1.0 - pct / 100.0) : stopPx * (1.0 + pct / 100.0)
            return movingLevelProbe(price: quote?.last, level: triggerPx, up: isShort, measuredAgainst: stopPx)

        case .losesMoreThanToday:
            guard let pos = livePosition,
                  let lossAmount = v.number(for: .value) else { return notReady }
            let todayPnL: Double?
            // The previous close is where the day began only for what was held since yesterday: IB's own number comes first.
            if let day = pos.dayPnL {
                todayPnL = day
            } else if let q = quote, let last = q.last, let prev = q.previousClose {
                todayPnL = (last - prev) * Double(pos.quantity) * Double(pos.multiplier)
            } else {
                todayPnL = nil
            }
            guard let pnl = todayPnL else { return notReady }
            let threshold = -abs(lossAmount)
            let band = max(50.0, abs(threshold) * 0.10)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: pnl <= threshold,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { $0 <= threshold } ?? false,
                isClearlyBack: pnl >= threshold + band,
                currentValue: pnl,
                formattedValue: AlertKindCatalog.formatUSD(pnl, signed: true),
                rearmMissingReason: "Silent: today\u{2019}s loss had not recovered by 10%",
                dipPhrase: "today\u{2019}s P&L recovers above \(AlertKindCatalog.formatUSD(threshold + band, signed: true))",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false
            )

        case .stockNearStrike:
            guard let option = rule.subject.contract?.option,
                  let price = quote?.last,
                  price > 0,
                  let pct = v.number(for: .value) else { return notReady }
            let strike = option.strike
            let strikeText = option.strikeLabel
            let distPoints = abs(price - strike)
            let thresholdPoints = strike * (pct / 100.0)
            let rearmPoints = thresholdPoints + max(0.5, thresholdPoints * 0.25)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: distPoints <= thresholdPoints + 1e-9,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { abs($0 - strike) <= thresholdPoints + 1e-9 } ?? false,
                isClearlyBack: distPoints >= rearmPoints - 1e-9,
                currentValue: price,
                formattedValue: rule.subject.priceText(price),
                rearmMissingReason: "Silent: \(sym) had not moved away from the \(strikeText) strike",
                dipPhrase: "moving at least \(KeelFormat.priceDistance(rearmPoints, near: strike)) away from \(strikeText)",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: isDelayed,
                indicatorRearmedSinceLastTrigger: false
            )

        case .stockCrossesBreakeven:
            let pos = livePosition
            let ctx = AlertSubjectContext(
                subject: rule.subject,
                quote: quote,
                position: pos,
                currentTradeDate: currentTD
            )
            let be = rule.condition.capturedReferencePrice ?? ctx.optionBreakevenPrice
            return crossLevelProbe(price: quote?.last, level: be)

        case .deltaBeyond:
            let pos = livePosition
            guard let delta = quote?.greeks?.delta ?? pos?.greeks?.delta,
                  let threshold = v.number(for: .value) else { return notReady }
            let isNegativeTarget = threshold < 0
            let met = isNegativeTarget ? (delta <= threshold) : (delta >= threshold)
            let wasMet = rule.lastEvaluatedValue.map { isNegativeTarget ? ($0 <= threshold) : ($0 >= threshold) } ?? false
            let back = isNegativeTarget ? (delta >= threshold + 0.05) : (delta <= threshold - 0.05)
            let sign = delta < 0 ? KeelFormat.minusSign : ""
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: delta,
                formattedValue: sign + KeelFormat.decimal(abs(delta), decimals: 2),
                rearmMissingReason: "Silent: delta had not come back by 0.05",
                dipPhrase: "delta comes back by 0.05",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .impliedVolAbove, .impliedVolBelow:
            let up = (kind == .impliedVolAbove)
            let pos = livePosition
            guard let rawIV = quote?.greeks?.impliedVolatility
                    ?? quote?.optionImpliedVolatility
                    ?? pos?.greeks?.impliedVolatility,
                  let threshold = v.number(for: .value) else { return notReady }
            // IB sends a fraction, also when it is above 3.
            let ivPct = rawIV * 100.0
            let band = max(1.0, abs(threshold) * 0.05)
            let met = up ? (ivPct >= threshold) : (ivPct <= threshold)
            let wasMet = rule.lastEvaluatedValue.map { up ? ($0 >= threshold) : ($0 <= threshold) } ?? false
            let back = up ? (ivPct <= threshold - band) : (ivPct >= threshold + band)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: ivPct,
                formattedValue: "\(KeelFormat.decimal(ivPct, decimals: 1))%",
                rearmMissingReason: "Silent: IV had not moved back",
                dipPhrase: "IV moves back by \(KeelFormat.decimal(band, decimals: 1)) points",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .daysBeforeExpiry:
            guard let expiryStr = rule.subject.contract?.option?.expiry,
                  let expiryDate = TradeDate(yyyymmdd: expiryStr),
                  let targetDays = v.int(for: .value) else { return notReady }
            let dte = OptionExpiryTime.days(until: expiryDate, at: snapshot.timestamp)
            let cur = Double(dte)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: dte >= 0 && dte <= targetDays,
                wasPreviouslyMet: rule.lastEvaluatedValue.map { Int($0) <= targetDays } ?? false,
                isClearlyBack: dte > targetDays,
                currentValue: cur,
                formattedValue: dte == 1 ? "1 day" : "\(dte) days",
                rearmMissingReason: "Silent: expiry countdown only decreases",
                dipPhrase: "choosing another contract",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .optionPriceAbove, .optionPriceBelow:
            let up = (kind == .optionPriceAbove)
            let basis = rule.condition.priceBasis ?? .midpoint
            let px = quote.flatMap { basis.extractPrice(from: $0) ?? $0.midpoint ?? $0.markPrice }
            return priceLevelProbe(price: px, level: v.number(for: .value), up: up)

        case .accountDayPnLAbove, .accountDayPnLBelow:
            let above = (kind == .accountDayPnLAbove)
            guard let acct = snapshot.account, snapshot.isDayPnLKnown,
                  let threshold = v.number(for: .value) else { return notReady }
            let pnl = acct.dayPnL
            let band = max(50.0, abs(threshold) * 0.10)
            let met = above ? (pnl >= threshold) : (pnl <= threshold)
            let wasMet = rule.lastEvaluatedValue.map { above ? ($0 >= threshold) : ($0 <= threshold) } ?? false
            let back = above ? (pnl <= threshold - band) : (pnl >= threshold + band)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: pnl,
                formattedValue: AlertKindCatalog.formatUSD(pnl, signed: true),
                rearmMissingReason: "Silent: account day P&L had not moved back by 10%",
                dipPhrase: "day P&L comes back by \(AlertKindCatalog.formatUSD(band, signed: false))",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .marginCushionBelow:
            guard let acct = snapshot.account, !acct.missing.contains(.excessLiquidity),
                  let threshold = v.number(for: .value) else { return notReady }
            let cushionPct = acct.computedCushionPercent
            let met = cushionPct <= threshold
            let wasMet = rule.lastEvaluatedValue.map { $0 <= threshold } ?? false
            let back = cushionPct >= threshold + 2.0
            return ConditionProbe(
                isEvaluatable: true,
                isMet: met,
                wasPreviouslyMet: wasMet,
                isClearlyBack: back,
                currentValue: cushionPct,
                formattedValue: "\(KeelFormat.decimal(cushionPct, decimals: 1))%",
                rearmMissingReason: "Silent: margin cushion had not recovered by 2 points",
                dipPhrase: "cushion recovers to \(KeelFormat.decimal(threshold + 2.0, decimals: 0))%",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .haltedOrResumed:
            guard let q = quote else { return notReady }
            let curHalted = q.isHalted
            guard let prevHalted = rule.lastHaltedState else {
                return ConditionProbe(
                    isEvaluatable: true,
                    isMet: false,
                    wasPreviouslyMet: false,
                    isClearlyBack: true,
                    currentValue: curHalted ? 1.0 : 0.0,
                    formattedValue: curHalted ? "Halted" : "Resumed",
                    rearmMissingReason: "",
                    dipPhrase: curHalted ? "trading resumes" : "trading halts",
                    barTimestamp: nil,
                    updatedCrossSide: nil,
                    updatedHigh: nil,
                    updatedLow: nil,
                    updatedHalted: curHalted,
                    matchedHeadlineIds: [],
                    matchedHeadlineCount: 0,
                    isDelayedFeed: false,
                    indicatorRearmedSinceLastTrigger: false
                )
            }
            let changed = (curHalted != prevHalted)
            return ConditionProbe(
                isEvaluatable: true,
                isMet: changed,
                wasPreviouslyMet: false,
                isClearlyBack: !changed,
                currentValue: curHalted ? 1.0 : 0.0,
                formattedValue: curHalted ? "Halted" : "Resumed",
                rearmMissingReason: "",
                dipPhrase: curHalted ? "trading resumes" : "trading halts",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: curHalted,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .newHeadline:
            guard snapshot.hasNewsProviders,
                  let rawSym = rule.subject.underlyingSymbol else { return notReady }
            // Never announce headlines from before the alert was created, and never repeat seen headlines (ALERTS.md §3.3).
            let fresh = snapshot.headlines.filter { h in
                h.symbol == rawSym
                    && h.timestamp > rule.createdAt
                    && !rule.seenHeadlineIds.contains(h.id)
            }
            guard let latest = fresh.last else {
                return ConditionProbe(
                    isEvaluatable: true,
                    isMet: false,
                    wasPreviouslyMet: false,
                    isClearlyBack: true,
                    currentValue: nil,
                    formattedValue: "",
                    rearmMissingReason: "",
                    dipPhrase: "a new headline arrives",
                    barTimestamp: nil,
                    updatedCrossSide: nil,
                    updatedHigh: nil,
                    updatedLow: nil,
                    updatedHalted: nil,
                    matchedHeadlineIds: [],
                    matchedHeadlineCount: 0,
                    isDelayedFeed: false,
                    indicatorRearmedSinceLastTrigger: false
                )
            }
            return ConditionProbe(
                isEvaluatable: true,
                isMet: true,
                wasPreviouslyMet: false,
                isClearlyBack: true,
                currentValue: Double(fresh.count),
                formattedValue: latest.headline,
                rearmMissingReason: "",
                dipPhrase: "a new headline arrives",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: fresh.map(\.id),
                matchedHeadlineCount: fresh.count,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )

        case .reminderAtTime:
            let spec = AlertReminderSpec.parse(v.choice(for: .value))
            guard !spec.isUnknown else {
                return notReady
            }
            let graceSeconds = Double(AlertReminderTiming.graceMinutes * 60)
            // Check both `currentTD` and the previous trading day so grace windows crossing 8:00 PM ET (e.g. 7:58 PM -> 8:01 PM)
            // or midnight (11:58 PM -> 12:01 AM) fire once for the exact trade date they belong to (`A162`).
            let candidates = [currentTD, ruleSchedule.previousTradingDay(before: currentTD)]
            for td in candidates {
                guard let due = spec.dueDate(on: td, schedule: ruleSchedule) else { continue }
                let graceEnd = due.addingTimeInterval(graceSeconds)
                guard snapshot.timestamp >= due && snapshot.timestamp < graceEnd else { continue }
                let alreadyFired = (rule.lastFiredReminderTradeDate == td)
                let createdAfterTarget = (rule.createdAt > due.addingTimeInterval(59))
                if !alreadyFired && !createdAfterTarget {
                    var fired = ConditionProbe(
                        isEvaluatable: true,
                        isMet: true,
                        wasPreviouslyMet: false,
                        isClearlyBack: false,
                        currentValue: Double(wallNow.minuteOfDay),
                        formattedValue: wallNow.timeLabel,
                        rearmMissingReason: "Silent: reminder already sounded today",
                        dipPhrase: "the start of the next trading day",
                        barTimestamp: nil,
                        updatedCrossSide: nil,
                        updatedHigh: nil,
                        updatedLow: nil,
                        updatedHalted: nil,
                        matchedHeadlineIds: [],
                        matchedHeadlineCount: 0,
                        isDelayedFeed: false,
                        indicatorRearmedSinceLastTrigger: false
                    )
                    fired.reminderTradeDate = td
                    return fired
                }
            }
            guard let dueToday = spec.dueDate(on: currentTD, schedule: ruleSchedule) else {
                return notReady
            }
            let alreadyFiredToday = (rule.lastFiredReminderTradeDate == currentTD)
            let createdAfterTarget = (rule.createdAt > dueToday.addingTimeInterval(59))
            let beforeTargetMoment = snapshot.timestamp < dueToday
            return ConditionProbe(
                isEvaluatable: true,
                isMet: false,
                wasPreviouslyMet: alreadyFiredToday || createdAfterTarget,
                isClearlyBack: !alreadyFiredToday && beforeTargetMoment,
                currentValue: Double(wallNow.minuteOfDay),
                formattedValue: wallNow.timeLabel,
                rearmMissingReason: "Silent: reminder already sounded today",
                dipPhrase: "the start of the next trading day",
                barTimestamp: nil,
                updatedCrossSide: nil,
                updatedHigh: nil,
                updatedLow: nil,
                updatedHalted: nil,
                matchedHeadlineIds: [],
                matchedHeadlineCount: 0,
                isDelayedFeed: false,
                indicatorRearmedSinceLastTrigger: false
            )
        }
    }

    /// The bars an indicator is measured on: those of the alert's hours, as the preview of the alert window has them. On closed bars
    /// the one that is still forming does not count (`endedAt` is when the last one closed); live, the last price is in it.
    private static func indicatorBars(
        for rule: AlertRule, symbol: String, interval: BarInterval, quote: Quote?, schedule: SessionSchedule, in snapshot: AlertMarketSnapshot
    ) -> (bars: [Bar], endedAt: Date?) {
        func isOfItsHours(_ time: Date) -> Bool {
            rule.hours.covers(schedule.session(at: time), subject: rule.subject, conditionKind: rule.condition.kind, schedule: schedule)
        }
        func series(_ interval: BarInterval) -> [Bar] {
            barSeries(for: symbol, interval: interval, in: snapshot).filter { isOfItsHours($0.timestamp) }
        }
        let now = snapshot.timestamp
        let length = Double(interval.durationSeconds ?? 300)
        var bars = series(interval)
        var end = bars.last?.timestamp.addingTimeInterval(length)
        if interval == .hour1, bars.isEmpty {
            // Hours from half to half, so that the first one starts with the opening.
            let five = series(.minute5)
            bars = AlertPreviewDataset.hourBars(of: five, schedule: schedule)
            if let last = five.last, let start = bars.last?.timestamp {
                let lastEnd = last.timestamp.addingTimeInterval(300)
                // The hours of the alert can end inside a bar: at 4:00 PM nothing comes to the one of 3:30 any more.
                let full = AlertPreviewDataset.hourBarEnd(startingAt: start)
                end = isOfItsHours(lastEnd) && schedule.tradeDate(at: lastEnd) == schedule.tradeDate(at: start) ? full : min(full, lastEnd)
            }
        }
        guard rule.condition.indicatorTiming == .live else {
            guard let last = end, last > now else { return (bars, end) }
            bars.removeLast()
            return (bars, nil)
        }
        guard let price = quote?.last, price.isFinite, price > 0, let last = bars.last, let end, isOfItsHours(now) else { return (bars, nil) }
        if now >= end {
            let start = end.addingTimeInterval(floor(now.timeIntervalSince(end) / length) * length)
            bars.append(Bar(
                timestamp: start, open: price, high: price, low: price, close: price, volume: 0, interval: interval, session: last.session
            ))
        } else {
            bars[bars.count - 1] = Bar(
                timestamp: last.timestamp, open: last.open, high: max(last.high, price), low: min(last.low, price), close: price,
                volume: last.volume, vwap: last.vwap, tradeCount: last.tradeCount, interval: last.interval, session: last.session,
                tradeDayOffset: last.tradeDayOffset
            )
        }
        return (bars, nil)
    }

    private static func hasIndicatorRearmedSinceTrigger(
        bars: [Bar],
        lastTriggeredTimestamp: Date?,
        predicate: (Int) -> Bool
    ) -> Bool {
        guard let lastTriggeredTimestamp, bars.count >= 2 else { return false }
        for idx in 0..<(bars.count - 1) where bars[idx].timestamp > lastTriggeredTimestamp {
            if predicate(idx) {
                return true
            }
        }
        return false
    }

    // MARK: - Coalesced In-App & Redacted System Notifications (ALERTS.md §3.6, §3.7, §5 & LOCK-SPEC.md)

    /// The price the alert stood at when it sounded, on the chart it belongs to. `nil` for what no price stands for, such as RSI.
    private static func soundedLevel(of rule: AlertRule, value: Double?, snapshot: AlertMarketSnapshot) -> AlertedLevel? {
        let parameters = rule.condition.parameters
        switch rule.condition.kind {
        case .optionPriceAbove, .optionPriceBelow:
            guard let contract = rule.subject.contract, let price = parameters.number(for: .value) else { return nil }
            return AlertedLevel(price: price, optionContract: contract)
        case .bidRisesAbove, .askFallsBelow:
            return parameters.number(for: .value).map { AlertedLevel(price: $0) }
        case .entersRange:
            // The end it came in by.
            let ends = [parameters.number(for: .low), parameters.number(for: .high)].compactMap(\.self)
            let price = value.flatMap { value in ends.min { abs($0 - value) < abs($1 - value) } } ?? ends.first
            return price.map { AlertedLevel(price: $0) }
        case let kind where kind.watchesOptionContract:
            return nil
        default:
            return effectiveChartLevelPrice(for: rule, snapshot: snapshot).map { AlertedLevel(price: $0) }
        }
    }

    private static func upsertInAppNotification(
        for rule: AlertRule,
        soundRecord: AlertSoundRecord,
        currentTD: TradeDate,
        ruleSchedule: SessionSchedule,
        dipPhrase: String,
        headlineCount: Int,
        isDelayed: Bool,
        level: AlertedLevel?,
        existingNotifications: inout [NotificationItem]
    ) -> NotificationItem {
        let entryId = "alert-\(rule.id)-\(currentTD.yyyymmdd)"
        let todaySounds = rule.sounds(on: currentTD)
        let count = todaySounds.count

        let baseTitle: String
        if rule.condition.kind == .newHeadline, headlineCount > 1, let sym = rule.subject.underlyingSymbol {
            baseTitle = "\(sym) \u{00B7} \(headlineCount) headlines"
        } else if let through = AlertSentences.passedThrough(rule, value: soundRecord.value) {
            baseTitle = through
        } else {
            baseTitle = rule.summaryText
        }

        let titleWithRepeats: String
        if count > 1 {
            titleWithRepeats = "\(baseTitle) \u{00B7} \(count) times \u{00B7} last \(soundRecord.timeLabelET)"
        } else if !rule.note.isEmpty {
            titleWithRepeats = "\(baseTitle) \u{00B7} \(rule.note)"
        } else {
            titleWithRepeats = baseTitle
        }

        let outageClause = soundRecord.outageGapLabel.map { " while the connection was down (\($0))" } ?? ""
        let delayedClause = isDelayed ? " (Delayed 15 min)" : ""
        let valHead = AlertSentences.whatHappened(
            soundRecord, rule: rule, moment: "\(soundRecord.timeLabelET) ET\(outageClause)\(delayedClause)"
        )

        let tail: String
        if !rule.isEnabled {
            tail = "Now off."
        } else if rule.repeatRule == .onceADay || rule.isQuietForToday(on: currentTD) {
            let nextOpen = rule.hours.firstOpenOnNextTradeDateLabel(
                after: currentTD,
                schedule: ruleSchedule,
                subject: rule.subject,
                conditionKind: rule.condition.kind
            )
            tail = "Can sound again from \(nextOpen)."
        } else {
            tail = "Sounds again after \(dipPhrase)."
        }

        let notePrefix = (!rule.note.isEmpty && count > 1) ? "\(rule.note) \u{00B7} " : ""
        let body = notePrefix + valHead + tail

        let soundHistoryFacts: [NotificationFact] = todaySounds.enumerated().map { index, rec in
            NotificationFact(
                label: todaySounds.count == 1 ? "Triggered" : "\(rec.wasSilenced == true ? "Silent" : "Sound") \(index + 1)",
                value: AlertSentences.fact(of: rec, kind: rule.condition.kind)
            )
        }
        var facts = [NotificationFact(label: "Alert", value: rule.summaryText)]
        if !rule.note.isEmpty {
            facts.append(NotificationFact(label: "Note", value: rule.note))
        }
        facts.append(contentsOf: soundHistoryFacts)
        if isDelayed {
            facts.append(NotificationFact(label: "Data", value: "Delayed 15 min"))
        }

        let sym = rule.subject.underlyingSymbol
        let item = NotificationItem(
            id: entryId,
            timestamp: soundRecord.timestamp,
            kind: .priceAlert,
            symbol: sym,
            title: titleWithRepeats,
            body: body,
            lead: rule.note,
            actionGuidance: "",
            destination: sym != nil ? "chart" : "notifications",
            actionLabel: sym.map { "Show \($0) Chart" } ?? "",
            facts: facts,
            needsAction: false,
            isUnread: true,
            alertedLevel: level
        )

        // Replace existing entry for the same alert & trade date and move to top (ALERTS.md §3.7).
        existingNotifications.removeAll { $0.id == entryId }
        existingNotifications.insert(item, at: 0)
        return item
    }

    /// Whether the words of an alert name an amount of money of the account. A price of the market is none, so an alert near a stop says
    /// what it is about (`A103`).
    private static func tellsOfMoney(_ rule: AlertRule) -> Bool {
        [.positionPnLAbove, .positionPnLBelow, .losesMoreThanToday, .accountDayPnLAbove, .accountDayPnLBelow].contains(rule.condition.kind)
    }

    private static func buildSystemNotification(
        from inApp: NotificationItem,
        rule: AlertRule,
        snapshot: AlertMarketSnapshot,
        configuration: AlertEngineConfiguration,
        dndActive: Bool
    ) -> NotificationItem? {
        guard !dndActive else { return nil }
        // While unlocked and in front, feedback is shown strictly in place with no banner/toast (ALERTS.md §5, Rule 17).
        if snapshot.isAppInForeground && !snapshot.isLocked {
            return nil
        }

        // Locked redaction: zero symbol, price, note, or balance leakage (ANSWERS.md Q2, ALERTS.md §5, LOCK-SPEC.md §1 & §6).
        if snapshot.isLocked && configuration.redactLockedNotifications {
            return NotificationItem(
                id: inApp.id,
                timestamp: inApp.timestamp,
                kind: .priceAlert,
                symbol: nil,
                title: "An alert sounded",
                body: "Unlock Keel to see it.",
                destination: "none",
                facts: [],
                needsAction: false,
                isUnread: true
            )
        }

        // What the person paid is said to be reached, and not told.
        if configuration.redactBalancesInNotifications, rule.condition.kind == .backToMyCost, let symbol = rule.subject.underlyingSymbol {
            return NotificationItem(
                id: inApp.id, timestamp: inApp.timestamp, kind: .priceAlert, symbol: symbol, title: "\(symbol) is back at your cost",
                body: "Open Keel to see it.", destination: "chart", facts: [], needsAction: false, isUnread: true
            )
        }

        // `Leave balances and positions out of macOS notifications` (ALERTS.md §5).
        if configuration.redactBalancesInNotifications, tellsOfMoney(rule) {
            switch rule.subject.category {
            case .stockPosition:
                let sym = rule.subject.underlyingSymbol ?? "Position"
                return NotificationItem(
                    id: inApp.id,
                    timestamp: inApp.timestamp,
                    kind: .priceAlert,
                    symbol: sym,
                    title: "Alert on Your \(sym) Position",
                    body: "Its P&L alert was reached. Open Keel to see it.",
                    destination: "chart",
                    facts: [],
                    needsAction: false,
                    isUnread: true
                )
            case .account:
                return NotificationItem(
                    id: inApp.id,
                    timestamp: inApp.timestamp,
                    kind: .priceAlert,
                    symbol: nil,
                    title: "Alert on Your Account",
                    body: "An account alert was reached. Open Keel to see it.",
                    destination: "portfolio",
                    facts: [],
                    needsAction: false,
                    isUnread: true
                )
            case .option where rule.subject.position != nil && (rule.condition.kind == .positionPnLAbove || rule.condition.kind == .positionPnLBelow):
                return NotificationItem(
                    id: inApp.id,
                    timestamp: inApp.timestamp,
                    kind: .priceAlert,
                    symbol: rule.subject.underlyingSymbol,
                    title: "Alert on Your Option Position",
                    body: "Its P&L alert was reached. Open Keel to see it.",
                    destination: "chart",
                    facts: [],
                    needsAction: false,
                    isUnread: true
                )
            default:
                break
            }
        }

        return inApp
    }
}
