import Foundation

/// What the silent entry says of an alert that came true while nobody watched (`PLAN.md` A121). English, as everything the engine writes.
enum MissedSentences {
    /// `"your NVDA P&L rose above +$9,000 (at 191.20)"` for the alerts whose level is a price that the person has never set: the entry says
    /// what the alert says, and the price behind it. `nil` for every other kind.
    static func ownWords(of rule: AlertRule, symbol: String, level: Double) -> String? {
        let amount = rule.condition.parameters.number(for: .value), at = "(at \(rule.subject.priceText(level)))"
        switch rule.condition.kind {
        case .positionPnLAbove: return amount.map { "your \(symbol) P&L rose above \(AlertKindCatalog.formatUSD($0, signed: true)) \(at)" }
        case .positionPnLBelow: return amount.map { "your \(symbol) P&L fell below \(AlertKindCatalog.formatUSD($0, signed: true)) \(at)" }
        case .losesMoreThanToday:
            return amount.map { "your \(symbol) position lost more than \(AlertKindCatalog.formatUSD($0, signed: false)) in the day \(at)" }
        case .backToMyCost: return "\(symbol) came back to your cost \(rule.subject.priceText(level))"
        case .nearMyStop: return amount.map { "\(symbol) came within \(KeelFormat.decimal($0, decimals: 1) + "%") of your stop \(at)" }
        default: return nil
        }
    }

    /// `"2:30 PM"`, and with its day when the stretch ended on another one: `"Tue 2:30 PM"`, `"Dec 23 4:03 AM"` after a week.
    static func time(_ moment: EasternWallTime, inGapEndedAt end: Date) -> String {
        let last = EasternWallTime(date: end).calendarDate, day = moment.calendarDate
        return day == last ? moment.timeLabel : "\(name(of: day, seenFrom: last)) \(moment.timeLabel)"
    }

    /// The weekday, or the date when the weekday alone could be another week's.
    static func name(of day: TradeDate, seenFrom last: TradeDate) -> String {
        last.calendarDays(from: day) < 7 ? day.weekday.shortName : day.shortLabel
    }
}

extension AlertEvaluator {
    /// Whether an alert of this kind stands on one side of something: it then can be true already, and has to go back before it sounds.
    static func hasState(_ kind: AlertKindId) -> Bool {
        hasSide(kind) && kind != .haltedOrResumed && (!measuresDayExtreme(kind) || kind == .pullbackFromHigh || kind == .bounceFromLow)
    }

    /// The first value after a stretch without a connection says for these kinds all that happened in it: they only grow within a day.
    static func onlyGrows(_ kind: AlertKindId) -> Bool { [.volumeAbove, .turnoverAbove, .daysBeforeExpiry].contains(kind) }
}

extension MissedAlertScanner {
    /// Whether nobody can say what happened to `rule` in a stretch: it is no price of the candles, its hours reach into the stretch, and its
    /// next value does not tell it.
    public static func leavesOpen(_ rule: AlertRule, from start: Date, to end: Date) -> Bool {
        let kind = rule.condition.kind
        guard !readsBars(of: kind), kind != .reminderAtTime, !AlertEvaluator.onlyGrows(kind) else { return false }
        // An indicator is judged at the end of a candle: the last one is there after the stretch.
        let schedule = schedule(of: rule)
        if [.rsi, .macd, .bollinger, .kdj].contains(kind), rule.condition.indicatorTiming != .live,
           endsOneCandleAtMost(rule.condition.indicatorBarInterval, from: start, to: end, schedule: schedule) { return false }
        func isWatched(_ moment: Date) -> Bool {
            rule.hours.covers(schedule.session(at: moment), subject: rule.subject, conditionKind: kind, schedule: schedule)
        }
        return isWatched(end) || stride(from: start, to: min(end, start.addingTimeInterval(7 * 86_400)), by: 1_800).contains(where: isWatched)
    }

    /// The last candle of a session can be short: a stretch of less than an hour may hold the ends of two (`SessionCandles`).
    private static func endsOneCandleAtMost(_ interval: BarInterval, from start: Date, to end: Date, schedule: SessionSchedule) -> Bool {
        guard end.timeIntervalSince(start) < Double(interval.durationSeconds ?? 300) else { return false }
        guard var candles = SessionCandles(interval, schedule: schedule), let first = candles.slot(at: start) else { return true }
        return candles.slot(at: first.end).map { $0.end > end } ?? true
    }

    /// The headlines from `start` on that `rule` has not sounded for, as one crossing at the time of the first.
    public static func missedHeadlines(
        _ headlines: [AlertHeadlineEvent], of rule: AlertRule, from start: Date, to end: Date
    ) -> (crossing: MissedAlertCrossing, ids: Set<String>)? {
        guard rule.isEnabled, rule.condition.kind == .newHeadline else { return nil }
        let schedule = schedule(of: rule)
        let missed = headlines.filter { headline in
            let day = schedule.tradeDate(at: headline.timestamp)
            return headline.timestamp > start && headline.timestamp > rule.createdAt && !rule.seenHeadlineIds.contains(headline.id)
                && !rule.isQuietForToday(on: day) && !(rule.repeatRule == .onceADay && !rule.sounds(on: day).isEmpty)
                && rule.hours.covers(
                    schedule.session(at: headline.timestamp), subject: rule.subject, conditionKind: .newHeadline, schedule: schedule
                )
        }.sorted { $0.timestamp < $1.timestamp }
        guard let first = missed.first else { return nil }
        let wall = EasternWallTime(date: first.timestamp), time = MissedSentences.time(wall, inGapEndedAt: end)
        let clause = missed.count == 1 ? "\(first.symbol) had a new headline at about \(time)"
            : "\(first.symbol) had \(missed.count) new headlines, the first at about \(time)"
        return (MissedAlertCrossing(
            alertId: rule.id, symbol: first.symbol, timestamp: first.timestamp, tradeDate: schedule.tradeDate(at: first.timestamp),
            minuteOfDayET: wall.minuteOfDay, crossingPrice: 0, descriptionClause: clause
        ), Set(missed.map(\.id)))
    }
}

extension AlertEngineState {
    /// The entry about an outage has told these headlines: the line does not tell them again.
    public func headlinesWereTold(_ ids: Set<String>, of ruleId: String) -> AlertEngineState {
        var copy = self
        copy.rules = rules.map { $0.id == ruleId ? $0.copying(seenHeadlineIds: $0.seenHeadlineIds.union(ids)) : $0 }
        return copy
    }

    /// Keel was opened again: what an earlier start told of is no news of this one.
    public func forgettingMissed() -> AlertEngineState {
        var copy = self
        copy.rules = rules.map { $0.missedWhileClosedSummary == nil ? $0 : $0.copying(missedWhileClosedSummary: .some(nil)) }
        return copy
    }
}
