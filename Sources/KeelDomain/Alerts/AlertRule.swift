import Foundation

// MARK: - Repeat Rules, Hours Choices, Off Reasons & Post-Fire Actions

/// Humane repeat rule choosing what happens after an alert sounds once (`ALERTS2.md`, `ALERTS.md` §3, `ANSWERS.md` Q2).
public enum AlertRepeatRule: String, Sendable, Hashable, Codable, CaseIterable {
    /// Sounds once, then turns itself off (`"Only Once"` in `ALERTS2.md`, `"Turn Itself Off"` in `ALERTS.md`).
    case onlyOnce = "off"
    /// Sounds at most once per New York trading day (`8:00 PM` ET roll, `"Once a Day"` in `ALERTS2.md`, `"Once a Trading Day"` in `ALERTS.md`).
    case onceADay = "day"
    /// Sounds each time the condition goes back past its re-arm band and becomes true again, subject to the quiet window (`"Every Time"`).
    case everyTime = "every"

    /// Label used in the `New Alert` window (`ALERTS2.md`, `alertwin.js` `RULES`).
    public var label: String {
        switch self {
        case .onlyOnce: return "Only Once"
        case .onceADay: return "Once a Day"
        case .everyTime: return "Every Time"
        }
    }

    /// Descriptive pop-up label used in `ALERTS.md` §3.2 (`qa-model.js` `RULES`).
    public var cardLabel: String {
        switch self {
        case .onlyOnce: return "Turn Itself Off"
        case .onceADay: return "Once a Trading Day"
        case .everyTime: return "Every Time"
        }
    }

    /// Hint sentence explaining this repeat choice (`alertwin.js` `RULES`).
    public func hint(quietMinutes: Int = 5) -> String {
        switch self {
        case .onlyOnce:
            return "Sounds once, then turns itself off."
        case .onceADay:
            return "At most once a trading day. The trading day starts at 8:00 PM ET the evening before."
        case .everyTime:
            if quietMinutes <= 0 {
                return "Each time it becomes true again. It must clearly go back first."
            }
            let unit = (quietMinutes == 1) ? "minute" : "minutes"
            return "Each time it becomes true again. It must clearly go back first, and sounds at most once every \(quietMinutes) \(unit)."
        }
    }
}

/// Active session filter for an alert (`ALERTS2.md`, `ALERTS.md` §2.3, `ANSWERS.md` Q2).
public enum AlertHoursChoice: Sendable, Hashable, Codable {
    /// Pre-market, Regular, and After-hours (`4:00 AM–8:00 PM ET`, default per `ANSWERS.md` Q2).
    case preMarketToAfterHours
    /// Regular trading hours only (`9:30 AM–4:00 PM ET`, earlier on a half day).
    case regularOnly
    /// All five US equity sessions (`Early`, `Overnight`, `Pre-market`, `Regular`, `After-hours`).
    case allSessions
    /// User-picked subset of sessions (`ALERTS.md` §2.3 `"Choose Sessions…"`), keeping at least `.regular` if passed empty.
    case custom(Set<SessionKind>)

    /// Standard three choices shown in the `ALERTS2.md` `Hours` pop-up (`alertwin.js` `HOURS`).
    public static let standardChoices: [AlertHoursChoice] = [
        .preMarketToAfterHours,
        .regularOnly,
        .allSessions
    ]

    public var id: String {
        switch self {
        case .preMarketToAfterHours: return "ext"
        case .regularOnly: return "reg"
        case .allSessions: return "all"
        case .custom: return "custom"
        }
    }

    public var label: String {
        switch self {
        case .preMarketToAfterHours: return "Pre-market to After-hours"
        case .regularOnly: return "Regular Hours Only"
        case .allSessions: return "All Sessions"
        case .custom: return "Choose Sessions\u{2026}"
        }
    }

    public var subtitle: String {
        switch self {
        case .preMarketToAfterHours:
            return "4:00 AM\u{2013}8:00 PM ET"
        case .regularOnly:
            return "9:30 AM\u{2013}4:00 PM ET, earlier on a half day"
        case .allSessions:
            return "Day and night, weekends too"
        case .custom(let sessions):
            let ordered = SessionKind.orderedTradingSessions.filter { sessions.contains($0) }.map(\.label)
            guard !ordered.isEmpty else { return "Regular" }
            if ordered.count == 1 { return ordered[0] }
            return ordered.dropLast().joined(separator: ", ") + " and " + (ordered.last ?? "")
        }
    }

    /// Active trading sessions covered by this choice in chronological order.
    public var coveredSessions: [SessionKind] {
        switch self {
        case .preMarketToAfterHours:
            return [.pre, .regular, .after]
        case .regularOnly:
            return [.regular]
        case .allSessions:
            return SessionKind.orderedTradingSessions
        case .custom(let customSet):
            let filtered = SessionKind.orderedTradingSessions.filter { customSet.contains($0) }
            return filtered.isEmpty ? [.regular] : filtered
        }
    }

    /// Effective covered sessions taking into account contract-driven option session rules (`ALERTS.md` §2.3, §5, `ALERTS2.md` §Sentences, `HOURS-SPEC.md` §1–§2).
    public func effectiveSessions(
        for subject: AlertSubject,
        conditionKind: AlertKindId,
        schedule: SessionSchedule? = nil
    ) -> [SessionKind] {
        if subject.category == .account || conditionKind == .newHeadline {
            return SessionKind.orderedTradingSessions
        }
        if subject.category == .option && conditionKind.watchesOptionContract {
            let optSchedule = Self.resolvedSchedule(
                schedule ?? .usOptions,
                subject: subject,
                conditionKind: conditionKind
            )
            guard optSchedule.hasExtendedSessions else {
                return [.regular]
            }
            let optionActiveSessions: Set<SessionKind> = [.pre, .regular, .after]
            let filtered = coveredSessions.filter { optionActiveSessions.contains($0) }
            return filtered.isEmpty ? [.regular] : filtered
        }
        return coveredSessions
    }

    private static func resolvedSchedule(
        _ schedule: SessionSchedule,
        subject: AlertSubject,
        conditionKind: AlertKindId
    ) -> SessionSchedule {
        if subject.category == .option && conditionKind.watchesOptionContract {
            if let contract = subject.contract,
               (contract.tradingHours != nil || contract.liquidHours != nil) {
                return SessionSchedule.schedule(for: contract)
            }
            return (schedule.profile != .usEquities) ? schedule : .usOptions
        }
        if let contract = subject.contract,
           contract.kind != .option,
           (contract.tradingHours != nil || contract.liquidHours != nil) {
            return SessionSchedule.schedule(for: contract)
        }
        return schedule
    }

    /// Whether an alert with `subject` and `conditionKind` is active during `session`.
    public func covers(
        _ session: SessionKind,
        subject: AlertSubject,
        conditionKind: AlertKindId,
        schedule: SessionSchedule? = nil
    ) -> Bool {
        if subject.category == .account || conditionKind == .newHeadline || conditionKind == .reminderAtTime {
            return true
        }
        guard session != .closed else { return false }
        return effectiveSessions(for: subject, conditionKind: conditionKind, schedule: schedule).contains(session)
    }

    /// Whether the alert is watched at `now`, by the hours of its own contract (`A103`).
    public func isWatched(at now: Date, subject: AlertSubject, conditionKind: AlertKindId) -> Bool {
        let schedule = Self.resolvedSchedule(.usEquities, subject: subject, conditionKind: conditionKind)
        return covers(schedule.session(at: now), subject: subject, conditionKind: conditionKind, schedule: schedule)
    }

    /// Formats the first covered opening moment on the next trading day after `currentTradeDate` (`e.g. "Mon 4:00 AM ET"`, `"Sun 6:00 PM ET"`, `"Mon 9:30 AM ET"`, `ALERTS.md` §3.4).
    public func firstOpenOnNextTradeDateLabel(
        after currentTradeDate: TradeDate,
        schedule: SessionSchedule = .usEquities,
        subject: AlertSubject,
        conditionKind: AlertKindId
    ) -> String {
        let baseSchedule = Self.resolvedSchedule(schedule, subject: subject, conditionKind: conditionKind)
        let nextTD = baseSchedule.nextTradingDay(after: currentTradeDate)
        let allowed = Set(effectiveSessions(for: subject, conditionKind: conditionKind, schedule: baseSchedule))
        let segs = baseSchedule.segments(for: nextTD)
        if let firstSeg = segs.first(where: { allowed.contains($0.kind) }) {
            return "\(firstSeg.start.calendarDate.weekday.shortName) \(firstSeg.start.timeLabel) ET"
        }
        let fallbackOpenMin = baseSchedule.regularOpenMinute(on: nextTD) ?? baseSchedule.defaultRegularOpenMinute
        return "\(nextTD.weekday.shortName) \(KeelFormat.timeOfDay(minute: fallbackOpenMin)) ET"
    }

    /// Formats the next covered session opening from `now` (either later on the same trade date, such as `"4:00 PM ET"`, or on the next trade date, such as `"Mon 4:00 AM ET"`, `qa-model.js` `stateLine`).
    public func nextOpenFromNowLabel(
        at now: Date,
        schedule: SessionSchedule = .usEquities,
        subject: AlertSubject,
        conditionKind: AlertKindId
    ) -> String {
        let baseSchedule = Self.resolvedSchedule(schedule, subject: subject, conditionKind: conditionKind)
        let wallNow = EasternWallTime(date: now)
        let currentTD = baseSchedule.tradeDate(wallTime: wallNow)
        let allowed = Set(effectiveSessions(for: subject, conditionKind: conditionKind, schedule: baseSchedule))
        for seg in baseSchedule.segments(for: currentTD) where allowed.contains(seg.kind) {
            if seg.start > wallNow {
                if seg.start.calendarDate == wallNow.calendarDate {
                    return "\(seg.start.timeLabel) ET"
                }
                return "\(seg.start.calendarDate.weekday.shortName) \(seg.start.timeLabel) ET"
            }
        }
        return firstOpenOnNextTradeDateLabel(
            after: currentTD,
            schedule: baseSchedule,
            subject: subject,
            conditionKind: conditionKind
        )
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case id
        case sessions
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        switch id {
        case "ext":
            self = .preMarketToAfterHours
        case "reg":
            self = .regularOnly
        case "all":
            self = .allSessions
        default:
            let sessions = try container.decodeIfPresent([SessionKind].self, forKey: .sessions) ?? [.regular]
            self = .custom(Set(sessions.filter { $0 != .closed }))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        if case .custom(let set) = self {
            let ordered = SessionKind.orderedTradingSessions.filter { set.contains($0) }
            try container.encode(ordered, forKey: .sessions)
        }
    }
}

/// Distinguishes why an inactive alert is not currently watching (`ALERTS.md` §3.8 & §5).
public enum AlertOffReason: Sendable, Hashable, Codable {
    /// Turned itself off after sounding once (`Only Once` / `Turn Itself Off`: row reads `"Sounded 1:53 PM at 185.02 · off"`).
    case turnedItselfOff
    /// Explicitly switched off by the user (row reads `"Off"`).
    case turnedOffByUser
    /// Option contract reached expiration (`"Ended · contract expired Dec 18"`).
    case contractExpired(expiryLabel: String)
    /// Watched position was closed in full (`"Ended · position closed"`).
    case positionClosed

    public var isPermanentlyEnded: Bool {
        switch self {
        case .contractExpired, .positionClosed:
            return true
        case .turnedItselfOff, .turnedOffByUser:
            return false
        }
    }
}

/// Post-fire decision buttons offered on a sounded notification entry and alert row (`ALERTS.md` §3.6, `qa-model.js` `decide`).
public enum AlertPostFireAction: String, Sendable, Hashable, Codable, CaseIterable {
    case watchAgain = "watch"
    case moveLevel = "move"
    case notAgainToday = "quiet"
    case turnOff = "turnOff"

    public var label: String {
        switch self {
        case .watchAgain: return "Watch Again"
        case .moveLevel: return "Move Level\u{2026}"
        case .notAgainToday: return "Not Again Today"
        case .turnOff: return "Turn Off"
        }
    }
}

/// Recorded occurrence when an alert sounded (`ALERTS.md` §3.7).
public struct AlertSoundRecord: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let minuteOfDayET: Int
    public let value: Double?
    public let formattedValue: String
    public let occurredDuringOutageGap: Bool
    public let outageGapLabel: String?
    /// `Do Not Disturb` was on: it was noted, and nothing sounded.
    public let wasSilenced: Bool?

    public init(
        timestamp: Date,
        tradeDate: TradeDate,
        minuteOfDayET: Int,
        value: Double?,
        formattedValue: String,
        occurredDuringOutageGap: Bool = false,
        outageGapLabel: String? = nil,
        wasSilenced: Bool? = nil
    ) {
        self.timestamp = timestamp
        self.tradeDate = tradeDate
        self.minuteOfDayET = minuteOfDayET
        self.value = value
        self.formattedValue = formattedValue
        self.occurredDuringOutageGap = occurredDuringOutageGap
        self.outageGapLabel = outageGapLabel
        self.wasSilenced = wasSilenced
    }

    public var timeLabelET: String {
        KeelFormat.timeOfDay(minute: minuteOfDayET)
    }
}

/// Visual mark on an alert's chart line (`didSound == true` -> filled dot; `false` -> hollow silent ring with tooltip reason, `ALERTS.md` §3.5).
public struct AlertCrossingMark: Sendable, Hashable, Codable {
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let minuteOfDayET: Int
    public let value: Double?
    public let didSound: Bool
    public let reason: String

    public init(
        timestamp: Date,
        tradeDate: TradeDate,
        minuteOfDayET: Int,
        value: Double?,
        didSound: Bool,
        reason: String
    ) {
        self.timestamp = timestamp
        self.tradeDate = tradeDate
        self.minuteOfDayET = minuteOfDayET
        self.value = value
        self.didSound = didSound
        self.reason = reason
    }
}

// MARK: - AlertRule

/// Immutable `Sendable` alert rule storing both its specification and its live event-semantics state (`PLAN.md` §1.1 & T06, `ALERTS2.md`, `ALERTS.md`).
public struct AlertRule: Sendable, Hashable, Codable, Identifiable {
    public static let maxNoteLength = 80

    public private(set) var id: String
    public let subject: AlertSubject
    public let condition: AlertCondition
    public let summaryText: String
    public let repeatRule: AlertRepeatRule
    public let hours: AlertHoursChoice
    public let note: String
    public let isEnabled: Bool
    public let offReason: AlertOffReason?
    public let isArmed: Bool
    /// When set to the current `TradeDate`, suppresses sounds until the next `8:00 PM` ET trade-date roll (`Not Again Today`, `ALERTS.md` §3.6).
    public let notAgainTodayTradeDate: TradeDate?
    public let createdAt: Date
    /// True for one-gesture `"Alert at <price>"` or chart-dragged alerts (`ALERTS2.md` §Open points).
    public let createdViaGesture: Bool
    public let chartLevelPrice: Double?

    // Evaluation state across steps
    public let lastEvaluatedValue: Double?
    public let lastCrossSide: Int?
    public let lastTriggeredBarTimestamp: Date?
    public let lastEvaluatedTradeDate: TradeDate?
    public let runningSessionHigh: Double?
    public let runningSessionLow: Double?
    public let runningExtremeTradeDate: TradeDate?
    public let lastHaltedState: Bool?
    public let seenHeadlineIds: Set<String>
    public let lastFiredReminderTradeDate: TradeDate?
    public let missedWhileClosedSummary: String?
    public let sounds: [AlertSoundRecord]
    public let marks: [AlertCrossingMark]
    /// What is known of the side the alert stands on (A37).
    public let watch: AlertWatchState

    public init(
        id: String,
        subject: AlertSubject,
        condition: AlertCondition,
        summaryText: String? = nil,
        repeatRule: AlertRepeatRule = .onlyOnce,
        hours: AlertHoursChoice = .preMarketToAfterHours,
        note: String = "",
        isEnabled: Bool = true,
        offReason: AlertOffReason? = nil,
        isArmed: Bool = true,
        notAgainTodayTradeDate: TradeDate? = nil,
        createdAt: Date = Date(timeIntervalSince1970: 0),
        createdViaGesture: Bool = false,
        chartLevelPrice: Double? = nil,
        lastEvaluatedValue: Double? = nil,
        lastCrossSide: Int? = nil,
        lastTriggeredBarTimestamp: Date? = nil,
        lastEvaluatedTradeDate: TradeDate? = nil,
        runningSessionHigh: Double? = nil,
        runningSessionLow: Double? = nil,
        runningExtremeTradeDate: TradeDate? = nil,
        lastHaltedState: Bool? = nil,
        seenHeadlineIds: Set<String> = [],
        lastFiredReminderTradeDate: TradeDate? = nil,
        missedWhileClosedSummary: String? = nil,
        sounds: [AlertSoundRecord] = [],
        marks: [AlertCrossingMark] = [],
        allowIndexAlerts: Bool = false,
        watch: AlertWatchState = AlertWatchState()
    ) throws(DomainScopeError) {
        try subject.validateScope(allowIndexAlerts: allowIndexAlerts)
        let trimmedNote = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxNoteLength))
        let resolvedContext = Self.fallbackContext(
            for: subject, condition: condition, lastEvaluatedValue: lastEvaluatedValue, createdAt: createdAt
        )
        let resolvedSummary = summaryText
            ?? AlertKindCatalog.shared.summaryText(
                for: condition.kind,
                parameters: condition.parameters,
                context: resolvedContext
            )
        let fallbackBreakeven = (condition.kind == .stockCrossesBreakeven) ? condition.capturedReferencePrice : nil
        let resolvedLevel = chartLevelPrice
            ?? fallbackBreakeven
            ?? AlertKindCatalog.shared.chartLevelPrice(
                for: condition.kind,
                parameters: condition.parameters,
                context: resolvedContext
            )

        self.id = id
        self.subject = subject
        self.condition = condition
        self.summaryText = resolvedSummary
        self.repeatRule = repeatRule
        self.hours = hours
        self.note = trimmedNote
        self.isEnabled = isEnabled
        self.offReason = isEnabled ? nil : (offReason ?? .turnedOffByUser)
        self.isArmed = isArmed
        self.notAgainTodayTradeDate = notAgainTodayTradeDate
        self.createdAt = createdAt
        self.createdViaGesture = createdViaGesture
        self.chartLevelPrice = resolvedLevel
        self.lastEvaluatedValue = lastEvaluatedValue
        self.lastCrossSide = lastCrossSide
        self.lastTriggeredBarTimestamp = lastTriggeredBarTimestamp
        self.lastEvaluatedTradeDate = lastEvaluatedTradeDate
        self.runningSessionHigh = runningSessionHigh
        self.runningSessionLow = runningSessionLow
        self.runningExtremeTradeDate = runningExtremeTradeDate
        self.lastHaltedState = lastHaltedState
        self.seenHeadlineIds = seenHeadlineIds
        self.lastFiredReminderTradeDate = lastFiredReminderTradeDate
        self.missedWhileClosedSummary = missedWhileClosedSummary
        self.sounds = sounds
        self.marks = marks
        self.watch = watch
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let subject = try c.decode(AlertSubject.self, forKey: .subject)
        let allowIndex = (subject.contract?.kind == .index)
        try self.init(
            id: try c.decode(String.self, forKey: .id),
            subject: subject,
            condition: try c.decode(AlertCondition.self, forKey: .condition),
            summaryText: try c.decode(String.self, forKey: .summaryText),
            repeatRule: try c.decode(AlertRepeatRule.self, forKey: .repeatRule),
            hours: try c.decode(AlertHoursChoice.self, forKey: .hours),
            note: try c.decodeIfPresent(String.self, forKey: .note) ?? "",
            isEnabled: try c.decode(Bool.self, forKey: .isEnabled),
            offReason: try c.decodeIfPresent(AlertOffReason.self, forKey: .offReason),
            isArmed: try c.decode(Bool.self, forKey: .isArmed),
            notAgainTodayTradeDate: try c.decodeIfPresent(AlertTradeDateBox.self, forKey: .notAgainTodayTradeDate)?.tradeDate,
            createdAt: try c.decode(Date.self, forKey: .createdAt),
            createdViaGesture: try c.decodeIfPresent(Bool.self, forKey: .createdViaGesture) ?? false,
            chartLevelPrice: try c.decodeIfPresent(Double.self, forKey: .chartLevelPrice),
            lastEvaluatedValue: try c.decodeIfPresent(Double.self, forKey: .lastEvaluatedValue),
            lastCrossSide: try c.decodeIfPresent(Int.self, forKey: .lastCrossSide),
            lastTriggeredBarTimestamp: try c.decodeIfPresent(Date.self, forKey: .lastTriggeredBarTimestamp),
            lastEvaluatedTradeDate: try c.decodeIfPresent(AlertTradeDateBox.self, forKey: .lastEvaluatedTradeDate)?.tradeDate,
            runningSessionHigh: try c.decodeIfPresent(Double.self, forKey: .runningSessionHigh),
            runningSessionLow: try c.decodeIfPresent(Double.self, forKey: .runningSessionLow),
            runningExtremeTradeDate: try c.decodeIfPresent(AlertTradeDateBox.self, forKey: .runningExtremeTradeDate)?.tradeDate,
            lastHaltedState: try c.decodeIfPresent(Bool.self, forKey: .lastHaltedState),
            seenHeadlineIds: try c.decodeIfPresent(Set<String>.self, forKey: .seenHeadlineIds) ?? [],
            lastFiredReminderTradeDate: try c.decodeIfPresent(AlertTradeDateBox.self, forKey: .lastFiredReminderTradeDate)?.tradeDate,
            missedWhileClosedSummary: try c.decodeIfPresent(String.self, forKey: .missedWhileClosedSummary),
            sounds: try c.decodeIfPresent([AlertSoundRecord].self, forKey: .sounds) ?? [],
            marks: try c.decodeIfPresent([AlertCrossingMark].self, forKey: .marks) ?? [],
            allowIndexAlerts: allowIndex,
            watch: try c.decodeIfPresent(AlertWatchState.self, forKey: .watch) ?? AlertWatchState()
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(subject, forKey: .subject)
        try c.encode(condition, forKey: .condition)
        try c.encode(summaryText, forKey: .summaryText)
        try c.encode(repeatRule, forKey: .repeatRule)
        try c.encode(hours, forKey: .hours)
        try c.encode(note, forKey: .note)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encodeIfPresent(offReason, forKey: .offReason)
        try c.encode(isArmed, forKey: .isArmed)
        try c.encodeIfPresent(notAgainTodayTradeDate.map(AlertTradeDateBox.init), forKey: .notAgainTodayTradeDate)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(createdViaGesture, forKey: .createdViaGesture)
        try c.encodeIfPresent(chartLevelPrice, forKey: .chartLevelPrice)
        try c.encodeIfPresent(lastEvaluatedValue, forKey: .lastEvaluatedValue)
        try c.encodeIfPresent(lastCrossSide, forKey: .lastCrossSide)
        try c.encodeIfPresent(lastTriggeredBarTimestamp, forKey: .lastTriggeredBarTimestamp)
        try c.encodeIfPresent(lastEvaluatedTradeDate.map(AlertTradeDateBox.init), forKey: .lastEvaluatedTradeDate)
        try c.encodeIfPresent(runningSessionHigh, forKey: .runningSessionHigh)
        try c.encodeIfPresent(runningSessionLow, forKey: .runningSessionLow)
        try c.encodeIfPresent(runningExtremeTradeDate.map(AlertTradeDateBox.init), forKey: .runningExtremeTradeDate)
        try c.encodeIfPresent(lastHaltedState, forKey: .lastHaltedState)
        try c.encode(seenHeadlineIds, forKey: .seenHeadlineIds)
        try c.encodeIfPresent(lastFiredReminderTradeDate.map(AlertTradeDateBox.init), forKey: .lastFiredReminderTradeDate)
        try c.encodeIfPresent(missedWhileClosedSummary, forKey: .missedWhileClosedSummary)
        try c.encode(sounds, forKey: .sounds)
        try c.encode(marks, forKey: .marks)
        try c.encode(watch, forKey: .watch)
    }

    private enum CodingKeys: String, CodingKey {
        case id, subject, condition, summaryText, repeatRule, hours, note
        case isEnabled, offReason, isArmed, notAgainTodayTradeDate, createdAt
        case createdViaGesture, chartLevelPrice, lastEvaluatedValue, lastCrossSide
        case lastTriggeredBarTimestamp, lastEvaluatedTradeDate
        case runningSessionHigh, runningSessionLow, runningExtremeTradeDate
        case lastHaltedState, seenHeadlineIds, lastFiredReminderTradeDate
        case missedWhileClosedSummary, sounds, marks, watch
    }

    // MARK: - Queries

    /// An alert on a position or on a figure of the account belongs to the account it was made in and is watched while that is shown.
    /// All others are about a symbol and are watched in every account (`FEATURE-SPEC.md` 9.8).
    public var belongsToAccount: Bool {
        subject.position != nil || subject.category == .account
    }

    /// Sounds recorded on `tradeDate`.
    public func sounds(on tradeDate: TradeDate) -> [AlertSoundRecord] {
        sounds.filter { $0.tradeDate == tradeDate }
    }

    /// Most recent sound record, if any.
    public var lastSound: AlertSoundRecord? {
        sounds.last
    }

    /// Whether `Not Again Today` is active on `tradeDate`.
    public func isQuietForToday(on tradeDate: TradeDate) -> Bool {
        notAgainTodayTradeDate == tradeDate
    }

    /// Post-fire decision buttons offered for this alert's current state (`ALERTS.md` §3.6, `qa-model.js` `decide`).
    public func postFireActions(on tradeDate: TradeDate) -> [AlertPostFireAction] {
        if !isEnabled {
            if offReason?.isPermanentlyEnded == true {
                return []
            }
            return [.watchAgain, .moveLevel]
        }
        if isQuietForToday(on: tradeDate) {
            return [.turnOff, .moveLevel]
        }
        if repeatRule == .everyTime {
            return [.notAgainToday, .turnOff]
        }
        return [.turnOff, .moveLevel]
    }

    /// Suggested next price level when clicking `Move Level…` (`ALERTS.md` §3.6: `185.02 -> 191.00`), snapped to `subject.minTick`.
    public func suggestedMoveLevel(
        from currentPrice: Double,
        existingLevelsOnSameSide: [Double] = []
    ) -> Double {
        let minTick = subject.minTick
        let isBelow = (condition.kind == .fallsBelow || condition.kind == .askFallsBelow || condition.kind == .optionPriceBelow)
        if !isBelow {
            return AlertKindCatalog.quickPopoverDefaultPrice(
                from: currentPrice,
                existingLevelsOnSameSide: existingLevelsOnSameSide,
                minTick: minTick
            )
        } else {
            let rawStep: Double = currentPrice >= 50.0 ? 1.0 : (currentPrice >= 10.0 ? 0.5 : 0.05)
            let step = max(rawStep, minTick)
            var candidate = AlertKindCatalog.snapToTick(((currentPrice * 0.97) / step).rounded() * step, minTick: minTick)
            while candidate > step && existingLevelsOnSameSide.contains(where: { abs($0 - candidate) < 1e-6 }) {
                candidate = AlertKindCatalog.snapToTick(candidate - step, minTick: minTick)
            }
            return max(minTick, candidate)
        }
    }

    // MARK: - Humane State Transitions (ALERTS.md §2.5, §3.6, §3.8)

    /// Toggles `isEnabled` (`Turn Off` / `Turn On` / `Watch Again`).
    ///
    /// Per `ALERTS.md` §3.8, turning on an alert whose condition is already true NEVER fires immediately: `isArmed` is set to `!currentlyMet` so it waits to go back past its re-arm band first.
    public func toggled(isEnabled newEnabled: Bool, currentlyMet: Bool = false) -> AlertRule {
        guard offReason?.isPermanentlyEnded != true else { return self }
        return copying(
            isEnabled: newEnabled,
            offReason: newEnabled ? nil : .turnedOffByUser,
            isArmed: newEnabled ? !currentlyMet : isArmed,
            notAgainTodayTradeDate: newEnabled ? nil : notAgainTodayTradeDate
        )
    }

    /// Re-enables a self-off alert (`Watch Again`, `ALERTS.md` §3.6 & §3.8).
    public func watchingAgain(currentlyMet: Bool = false) -> AlertRule {
        toggled(isEnabled: true, currentlyMet: currentlyMet)
    }

    /// Silences the alert for the remainder of `tradeDate`, automatically resuming on the next trade-date roll (`Not Again Today`, `ALERTS.md` §3.6).
    public func applyingNotAgainToday(on tradeDate: TradeDate) -> AlertRule {
        copying(notAgainTodayTradeDate: tradeDate)
    }

    /// Moves a price alert to `newLevel` (`Move Level…`), updating above/below direction against `currentPrice` and preserving `repeatRule`, `hours`, `note`, and sound history (`ALERTS.md` §3.6).
    public func movingLevel(
        to newLevel: Double,
        currentPrice: Double?,
        catalog: AlertKindCatalog = .shared,
        context: AlertSubjectContext? = nil
    ) -> AlertRule {
        let roundedLevel = AlertKindCatalog.snapToTick(newLevel, minTick: subject.minTick)
        let updatedKind: AlertKindId
        switch condition.kind {
        case .risesAbove, .fallsBelow:
            if let currentPrice {
                updatedKind = (roundedLevel >= currentPrice) ? .risesAbove : .fallsBelow
            } else {
                updatedKind = condition.kind
            }
        case .bidRisesAbove, .askFallsBelow:
            updatedKind = condition.kind
        case .optionPriceAbove, .optionPriceBelow:
            if let currentPrice {
                updatedKind = (roundedLevel >= currentPrice) ? .optionPriceAbove : .optionPriceBelow
            } else {
                updatedKind = condition.kind
            }
        default:
            updatedKind = condition.kind
        }

        var nextParams = condition.parameters
        nextParams[.value] = .number(roundedLevel)
        let nextCondition = AlertCondition(
            kind: updatedKind,
            parameters: nextParams,
            priceBasis: condition.priceBasis,
            indicatorTiming: condition.indicatorTiming,
            capturedReferencePrice: condition.capturedReferencePrice
        )
        let ctx = context ?? AlertSubjectContext(
            subject: subject,
            quote: currentPrice.map { Quote(symbol: subject.underlyingSymbol ?? "", last: $0, bid: $0, ask: $0) },
            currentTradeDate: Self.creationDay(createdAt)
        )
        let nextSummary = catalog.summaryText(
            for: nextCondition.kind,
            parameters: nextCondition.parameters,
            context: ctx
        )
        let currentlyMet: Bool
        if let currentPrice {
            switch updatedKind {
            case .risesAbove, .bidRisesAbove, .optionPriceAbove:
                currentlyMet = currentPrice >= roundedLevel
            case .fallsBelow, .askFallsBelow, .optionPriceBelow:
                currentlyMet = currentPrice <= roundedLevel
            default:
                currentlyMet = false
            }
        } else {
            currentlyMet = false
        }

        return copying(
            condition: nextCondition,
            summaryText: nextSummary,
            isEnabled: true,
            offReason: nil,
            isArmed: !currentlyMet,
            notAgainTodayTradeDate: nil,
            chartLevelPrice: roundedLevel,
            lastEvaluatedValue: currentPrice
        )
    }

    /// Applies an edit from the `Edit Alert` sheet (`ALERTS.md` §2.5: changing `subject`, `condition`, or `hours` starts fresh; changing `repeatRule` or `note` keeps its record).
    public func updatingFromEditor(
        subject newSubject: AlertSubject,
        condition newCondition: AlertCondition,
        repeatRule newRepeat: AlertRepeatRule,
        hours newHours: AlertHoursChoice,
        note newNote: String,
        currentlyMet: Bool = false,
        catalog: AlertKindCatalog = .shared,
        context: AlertSubjectContext? = nil,
        allowIndexAlerts: Bool = false
    ) throws(DomainScopeError) -> AlertRule {
        try newSubject.validateScope(allowIndexAlerts: allowIndexAlerts)
        let startsFresh = (newSubject != subject) || (newCondition != condition) || (newHours != hours)
        let ctx = context ?? AlertSubjectContext(subject: newSubject, currentTradeDate: Self.creationDay(createdAt))
        let nextSummary = catalog.summaryText(
            for: newCondition.kind,
            parameters: newCondition.parameters,
            context: ctx
        )
        let nextLevel = catalog.chartLevelPrice(
            for: newCondition.kind,
            parameters: newCondition.parameters,
            context: ctx
        )

        let wakesFromSelfOff = (!startsFresh && !isEnabled && offReason == .turnedItselfOff && newRepeat != .onlyOnce)
        let nextEnabled = startsFresh ? true : (wakesFromSelfOff ? true : isEnabled)
        let nextOffReason: AlertOffReason? = (startsFresh || wakesFromSelfOff) ? nil : offReason
        let nextArmed = (startsFresh || wakesFromSelfOff) ? !currentlyMet : isArmed

        return try AlertRule(
            id: id,
            subject: newSubject,
            condition: newCondition,
            summaryText: nextSummary,
            repeatRule: newRepeat,
            hours: newHours,
            note: newNote,
            isEnabled: nextEnabled,
            offReason: nextOffReason,
            isArmed: nextArmed,
            notAgainTodayTradeDate: startsFresh ? nil : notAgainTodayTradeDate,
            createdAt: createdAt,
            createdViaGesture: false,
            chartLevelPrice: nextLevel,
            lastEvaluatedValue: startsFresh ? nil : lastEvaluatedValue,
            lastCrossSide: startsFresh ? nil : lastCrossSide,
            lastTriggeredBarTimestamp: startsFresh ? nil : lastTriggeredBarTimestamp,
            lastEvaluatedTradeDate: startsFresh ? nil : lastEvaluatedTradeDate,
            runningSessionHigh: startsFresh ? nil : runningSessionHigh,
            runningSessionLow: startsFresh ? nil : runningSessionLow,
            runningExtremeTradeDate: startsFresh ? nil : runningExtremeTradeDate,
            lastHaltedState: startsFresh ? nil : lastHaltedState,
            seenHeadlineIds: startsFresh ? [] : seenHeadlineIds,
            lastFiredReminderTradeDate: startsFresh ? nil : lastFiredReminderTradeDate,
            missedWhileClosedSummary: startsFresh ? nil : missedWhileClosedSummary,
            sounds: startsFresh ? [] : sounds,
            marks: startsFresh ? [] : marks,
            allowIndexAlerts: allowIndexAlerts,
            watch: startsFresh ? AlertWatchState() : watch
        )
    }

    /// The day of a context that carries no market data: nothing in it is counted from that day.
    private static func creationDay(_ createdAt: Date) -> TradeDate {
        EasternWallTime(date: createdAt).calendarDate
    }

    private static func fallbackContext(
        for subject: AlertSubject,
        condition: AlertCondition,
        lastEvaluatedValue: Double?,
        createdAt: Date
    ) -> AlertSubjectContext {
        let sym = subject.underlyingSymbol
        let pos = subject.position
        let cap = condition.capturedReferencePrice
        var quote: Quote? = nil
        if let sym {
            let prev: Double?
            switch condition.kind {
            case .crossesPreviousClose, .upMoreThanPct, .downMoreThanPct, .losesMoreThanToday:
                prev = pos?.previousClose ?? cap
            default:
                prev = pos?.previousClose
            }
            let high = (condition.kind == .breaksTodayHigh) ? cap : nil
            let low = (condition.kind == .breaksTodayLow) ? cap : nil
            let last: Double?
            if subject.category == .option {
                last = pos?.greeks?.underlyingPrice ?? ((condition.kind == .stockNearStrike) ? cap : lastEvaluatedValue)
            } else {
                last = pos?.marketPrice ?? lastEvaluatedValue
            }
            if prev != nil || high != nil || low != nil || last != nil {
                quote = Quote(symbol: sym, last: last, high: high, low: low, previousClose: prev)
            }
        }
        let stopPx = (condition.kind == .nearMyStop) ? cap : nil
        return AlertSubjectContext(
            subject: subject,
            quote: quote,
            position: pos,
            workingStopPrice: stopPx,
            currentTradeDate: creationDay(createdAt)
        )
    }

    // MARK: - Internal Copy Helper

    /// The same alert under another id (`PLAN.md` `A50`: ids are random, so that two Macs never give one to two alerts).
    public func withId(_ id: String) -> AlertRule {
        var copy = self
        copy.id = id
        return copy
    }

    /// Whether only what goes on with every price differs from `other`: the value seen last, its side, and the high and low of the day.
    /// All of that is measured again after a start, so it need not be on the disk at once (`A74`).
    public func differsOnlyInRunningValues(from other: AlertRule) -> Bool {
        func still(_ rule: AlertRule) -> AlertRule {
            rule.copying(
                lastEvaluatedValue: .some(nil), lastCrossSide: .some(nil), lastEvaluatedTradeDate: .some(nil), runningSessionHigh: .some(nil),
                runningSessionLow: .some(nil), runningExtremeTradeDate: .some(nil), lastHaltedState: .some(nil), watch: AlertWatchState()
            )
        }
        return still(self) == still(other)
    }

    internal func copying(
        condition: AlertCondition? = nil,
        summaryText: String? = nil,
        repeatRule: AlertRepeatRule? = nil,
        hours: AlertHoursChoice? = nil,
        note: String? = nil,
        isEnabled: Bool? = nil,
        offReason: AlertOffReason?? = nil,
        isArmed: Bool? = nil,
        notAgainTodayTradeDate: TradeDate?? = nil,
        chartLevelPrice: Double?? = nil,
        lastEvaluatedValue: Double?? = nil,
        lastCrossSide: Int?? = nil,
        lastTriggeredBarTimestamp: Date?? = nil,
        lastEvaluatedTradeDate: TradeDate?? = nil,
        runningSessionHigh: Double?? = nil,
        runningSessionLow: Double?? = nil,
        runningExtremeTradeDate: TradeDate?? = nil,
        lastHaltedState: Bool?? = nil,
        seenHeadlineIds: Set<String>? = nil,
        lastFiredReminderTradeDate: TradeDate?? = nil,
        missedWhileClosedSummary: String?? = nil,
        sounds: [AlertSoundRecord]? = nil,
        marks: [AlertCrossingMark]? = nil,
        watch: AlertWatchState? = nil
    ) -> AlertRule {
        let resolvedEnabled = isEnabled ?? self.isEnabled
        let resolvedOffReason: AlertOffReason?
        if let offReason {
            resolvedOffReason = offReason
        } else {
            resolvedOffReason = resolvedEnabled ? nil : self.offReason
        }

        // Safe non-throwing copy because `self.subject` was already validated on initialization.
        return (try? AlertRule(
            id: id,
            subject: subject,
            condition: condition ?? self.condition,
            summaryText: summaryText ?? self.summaryText,
            repeatRule: repeatRule ?? self.repeatRule,
            hours: hours ?? self.hours,
            note: note ?? self.note,
            isEnabled: resolvedEnabled,
            offReason: resolvedOffReason,
            isArmed: isArmed ?? self.isArmed,
            notAgainTodayTradeDate: notAgainTodayTradeDate ?? self.notAgainTodayTradeDate,
            createdAt: createdAt,
            createdViaGesture: createdViaGesture,
            chartLevelPrice: chartLevelPrice ?? self.chartLevelPrice,
            lastEvaluatedValue: lastEvaluatedValue ?? self.lastEvaluatedValue,
            lastCrossSide: lastCrossSide ?? self.lastCrossSide,
            lastTriggeredBarTimestamp: lastTriggeredBarTimestamp ?? self.lastTriggeredBarTimestamp,
            lastEvaluatedTradeDate: lastEvaluatedTradeDate ?? self.lastEvaluatedTradeDate,
            runningSessionHigh: runningSessionHigh ?? self.runningSessionHigh,
            runningSessionLow: runningSessionLow ?? self.runningSessionLow,
            runningExtremeTradeDate: runningExtremeTradeDate ?? self.runningExtremeTradeDate,
            lastHaltedState: lastHaltedState ?? self.lastHaltedState,
            seenHeadlineIds: seenHeadlineIds ?? self.seenHeadlineIds,
            lastFiredReminderTradeDate: lastFiredReminderTradeDate ?? self.lastFiredReminderTradeDate,
            missedWhileClosedSummary: missedWhileClosedSummary ?? self.missedWhileClosedSummary,
            sounds: sounds ?? self.sounds,
            marks: marks ?? self.marks,
            allowIndexAlerts: true,
            watch: watch ?? self.watch
        )) ?? self
    }
}

private struct AlertTradeDateBox: Sendable, Hashable, Codable {
    let tradeDate: TradeDate
}
