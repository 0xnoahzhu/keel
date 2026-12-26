import Foundation

/// What the engine knows about the side an alert stands on, beside the last value it saw (`PLAN.md` A37).
///
/// An alert sounds for a crossing that Keel has seen: for that it has to know on which side the value was before.
public struct AlertWatchState: Sendable, Hashable, Codable {
    /// `false` for an alert that is new, was turned on or brought back, or was not watched for a while. Its first value then
    /// sets the side, without a sound.
    public var knowsSide: Bool
    /// What the side was measured against, for the kinds whose level itself can move: the previous close, an average, the price
    /// a position was bought at, a stop.
    public var level: [Double]
    /// The outage since which the alert has had no value.
    public var outageStart: Date?
    public var outageEnd: Date?
    /// The day's high and low as IB last named them, and as it named them before this day's regular session: those can still be
    /// the ones of the day before.
    public var namedHigh: Double?
    public var namedLow: Double?
    public var oldHigh: Double?
    public var oldLow: Double?
    /// The high and low of this day so far have been asked for and are not there yet.
    public var awaitsDayBars: Bool
    /// The trade date whose bars have been read for that.
    public var dayBarsOf: TradeDate?

    public init(
        knowsSide: Bool = true,
        level: [Double] = [],
        outageStart: Date? = nil,
        outageEnd: Date? = nil,
        namedHigh: Double? = nil,
        namedLow: Double? = nil,
        oldHigh: Double? = nil,
        oldLow: Double? = nil,
        awaitsDayBars: Bool = false,
        dayBarsOf: TradeDate? = nil
    ) {
        self.knowsSide = knowsSide
        self.level = level
        self.outageStart = outageStart
        self.outageEnd = outageEnd
        self.namedHigh = namedHigh
        self.namedLow = namedLow
        self.oldHigh = oldHigh
        self.oldLow = oldLow
        self.awaitsDayBars = awaitsDayBars
        self.dayBarsOf = dayBarsOf
    }

    func hasDayBars(of day: TradeDate) -> Bool { dayBarsOf == day }

    /// `"1:40 to 1:52 PM"`, while the alert has had no value since an outage.
    var outageLabel: String? {
        guard let outageStart, let outageEnd else { return nil }
        return MissedAlertScanner.formatGapWindow(from: outageStart, to: outageEnd)
    }

    /// Whether `level` is another one than the side was measured against. Bars that were asked for again may differ in the last digits.
    func isMoved(to level: [Double]) -> Bool {
        guard !self.level.isEmpty, !level.isEmpty else { return false }
        return self.level.count != level.count || zip(self.level, level).contains { abs($0 - $1) > 1e-6 }
    }
}

extension AlertRule {
    /// The same alert without a side: the next value sets it.
    func forgettingSide() -> AlertRule {
        var watch = watch
        watch.knowsSide = false
        watch.level = []
        // Its next value only takes the side, so it says nothing about an outage (`A107`).
        (watch.outageStart, watch.outageEnd) = (nil, nil)
        return copying(isArmed: true, lastEvaluatedValue: .some(nil), lastCrossSide: .some(nil), lastHaltedState: .some(nil), watch: watch)
    }

    /// The alert after an outage. It knows its last value, so the first one after the outage decides (`ALERTS.md` section 5). A fast
    /// move is measured on what was seen without a break, and IB does not say with the first quote whether trading is halted.
    func afterOutage(from lostAt: Date, to restoredAt: Date) -> AlertRule {
        // The Mac slept before or during the outage, or the alert is back with its account: the first value sounds for nothing.
        guard watch.knowsSide || !AlertEvaluator.hasSide(condition.kind) else { return self }
        var watch = watch
        watch.outageStart = watch.outageStart ?? lostAt
        watch.outageEnd = restoredAt
        let rule = copying(watch: watch)
        switch condition.kind {
        case .fastRise, .fastFall, .haltedOrResumed: return rule.forgettingSide()
        default: return rule
        }
    }

    /// What was changed by the person comes from `edited`; what the engine has seen since then stays.
    ///
    /// Undo writes an alert back with this: its sounds, its marks and its side are those of now (`ALERTS.md` 2.5 and 3.8).
    public func keepingRecord(from edited: AlertRule, changedFrom replaced: AlertRule) -> AlertRule {
        let measuresTheSame = edited.subject.contract?.id == subject.contract?.id
            && edited.subject.category == subject.category
            && edited.condition == condition
            && edited.hours == hours
        // The switch counts only when it was the person who used it: an alert that has turned itself off since then stays off.
        let isEnabled = edited.isEnabled == replaced.isEnabled ? self.isEnabled : edited.isEnabled
        let isSwitched = isEnabled != self.isEnabled
        let rule = (try? AlertRule(
            id: id,
            subject: measuresTheSame ? subject : edited.subject,
            condition: edited.condition,
            summaryText: edited.summaryText,
            repeatRule: edited.repeatRule,
            hours: edited.hours,
            note: edited.note,
            isEnabled: isEnabled,
            offReason: isSwitched ? edited.offReason : offReason,
            isArmed: isArmed,
            notAgainTodayTradeDate: edited.notAgainTodayTradeDate == replaced.notAgainTodayTradeDate
                ? notAgainTodayTradeDate : edited.notAgainTodayTradeDate,
            createdAt: createdAt,
            createdViaGesture: edited.createdViaGesture,
            chartLevelPrice: edited.chartLevelPrice,
            lastEvaluatedValue: lastEvaluatedValue,
            lastCrossSide: lastCrossSide,
            lastTriggeredBarTimestamp: lastTriggeredBarTimestamp,
            lastEvaluatedTradeDate: lastEvaluatedTradeDate,
            runningSessionHigh: runningSessionHigh,
            runningSessionLow: runningSessionLow,
            runningExtremeTradeDate: runningExtremeTradeDate,
            lastHaltedState: lastHaltedState,
            seenHeadlineIds: seenHeadlineIds,
            lastFiredReminderTradeDate: lastFiredReminderTradeDate,
            missedWhileClosedSummary: missedWhileClosedSummary,
            sounds: Self.record(edited.sounds, sounds, without: replaced.sounds),
            marks: Self.record(edited.marks, marks, without: replaced.marks),
            allowIndexAlerts: true,
            watch: watch
        )) ?? self
        return measuresTheSame && !(isSwitched && isEnabled) ? rule : rule.forgettingSide()
    }

    /// Applies only the user-visible changes from `base` to `target` onto `self`, keeping what the engine has seen
    /// (`sounds`, `marks`, `lastEvaluatedValue`, self-off) and any newer user edits to other fields (`A178`).
    public func mergingUserChange(from base: AlertRule, to target: AlertRule) -> AlertRule {
        let changedSubject = target.subject != base.subject
        let changedCondition = target.condition != base.condition
        let changedRepeat = target.repeatRule != base.repeatRule
        let changedHours = target.hours != base.hours
        let changedNote = target.note != base.note
        let changedEnabled = target.isEnabled != base.isEnabled
        let changedOffReason = target.offReason != base.offReason
        let changedQuiet = target.notAgainTodayTradeDate != base.notAgainTodayTradeDate
        let changedGesture = target.createdViaGesture != base.createdViaGesture

        let nextSubject = changedSubject ? target.subject : subject
        let nextCondition = changedCondition ? target.condition : condition
        let nextSummary = (changedSubject || changedCondition || target.summaryText != base.summaryText) ? target.summaryText : summaryText
        let nextLevel = (changedSubject || changedCondition || target.chartLevelPrice != base.chartLevelPrice) ? target.chartLevelPrice : chartLevelPrice
        let nextRepeat = changedRepeat ? target.repeatRule : repeatRule
        let nextHours = changedHours ? target.hours : hours
        let nextNote = changedNote ? target.note : note
        let nextEnabled = changedEnabled ? target.isEnabled : isEnabled
        let nextOffReason: AlertOffReason? = nextEnabled
            ? nil
            : ((changedEnabled || changedOffReason) ? target.offReason : offReason)
        let nextQuiet = changedQuiet ? target.notAgainTodayTradeDate : notAgainTodayTradeDate
        let nextGesture = changedGesture ? target.createdViaGesture : createdViaGesture

        let measuresTheSame = nextSubject.contract?.id == subject.contract?.id
            && nextSubject.category == subject.category
            && nextCondition == condition
            && nextHours == hours
        let reenabled = nextEnabled && !isEnabled
        let rule = (try? AlertRule(
            id: id,
            subject: nextSubject,
            condition: nextCondition,
            summaryText: nextSummary,
            repeatRule: nextRepeat,
            hours: nextHours,
            note: nextNote,
            isEnabled: nextEnabled,
            offReason: nextOffReason,
            isArmed: isArmed,
            notAgainTodayTradeDate: nextQuiet,
            createdAt: createdAt,
            createdViaGesture: nextGesture,
            chartLevelPrice: nextLevel,
            lastEvaluatedValue: lastEvaluatedValue,
            lastCrossSide: lastCrossSide,
            lastTriggeredBarTimestamp: lastTriggeredBarTimestamp,
            lastEvaluatedTradeDate: lastEvaluatedTradeDate,
            runningSessionHigh: runningSessionHigh,
            runningSessionLow: runningSessionLow,
            runningExtremeTradeDate: runningExtremeTradeDate,
            lastHaltedState: lastHaltedState,
            seenHeadlineIds: seenHeadlineIds,
            lastFiredReminderTradeDate: lastFiredReminderTradeDate,
            missedWhileClosedSummary: missedWhileClosedSummary,
            sounds: Self.record(target.sounds, sounds, without: base.sounds),
            marks: Self.record(target.marks, marks, without: base.marks),
            allowIndexAlerts: true,
            watch: watch
        )) ?? self
        return measuresTheSame && !reenabled ? rule : rule.forgettingSide()
    }

    /// An edit that starts afresh empties the record: its undo has the old one again, and what has come since the edit.
    private static func record<Entry: Hashable>(_ edited: [Entry], _ now: [Entry], without replaced: [Entry]) -> [Entry] {
        let known = Set(edited).union(replaced)
        return edited + now.filter { !known.contains($0) }
    }
}
