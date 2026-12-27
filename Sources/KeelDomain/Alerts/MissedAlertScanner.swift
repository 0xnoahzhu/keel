import Foundation

// MARK: - Missed-Alert Scan Models

/// Single crossing discovered in 1-minute historical bars while Keel was closed or offline (`ALERTS.md` §5 & §7).
public struct MissedAlertCrossing: Sendable, Hashable, Codable {
    public let alertId: String
    public let symbol: String
    public let timestamp: Date
    public let tradeDate: TradeDate
    public let minuteOfDayET: Int
    public let crossingPrice: Double
    /// Human-readable clause (`e.g. "NVDA rose above 190.00 at about 9:47 AM"`).
    public let descriptionClause: String

    public init(
        alertId: String,
        symbol: String,
        timestamp: Date,
        tradeDate: TradeDate,
        minuteOfDayET: Int,
        crossingPrice: Double,
        descriptionClause: String
    ) {
        self.alertId = alertId
        self.symbol = symbol
        self.timestamp = timestamp
        self.tradeDate = tradeDate
        self.minuteOfDayET = minuteOfDayET
        self.crossingPrice = crossingPrice
        self.descriptionClause = descriptionClause
    }
}

/// Complete output of `MissedAlertScanner` across a closed-app or connection-outage gap (`ALERTS.md` §5 & §7).
public struct MissedAlertScanResult: Sendable, Hashable, Codable {
    /// Rules with updated `missedWhileClosedSummary` notes while keeping their active/repeat state intact (`ALERTS.md` §5: `"Alerts keep their state"`).
    public let rules: [AlertRule]
    public let crossings: [MissedAlertCrossing]
    /// Alert IDs whose condition kinds cannot be reconstructed from 1-minute price bars (`"Not watched while Keel was closed."`).
    public let unwatchedAlertNotesById: [String: String]
    /// Single silent Bell / Notifications summary entry (`nil` when no alerts crossed during the gap or when disabled in Settings).
    public let silentSummaryNotification: NotificationItem?
    /// Alerts that are still past their level: their first live value sounds, so they are not told as missed (`A99`).
    public var soundsNow: Set<String> = []
    /// What to tell of `soundsNow` when that first value does not sound after all (`A107`).
    public var awaited: [MissedAlertCrossing] = []
    /// Those of `crossings` whose first value can still sound for a price that came back once more.
    public var undecided: Set<String> = []
    /// Those of `crossings` that stand past their level at the end.
    public var standing: Set<String> = []

    public init(
        rules: [AlertRule],
        crossings: [MissedAlertCrossing],
        unwatchedAlertNotesById: [String: String],
        silentSummaryNotification: NotificationItem?
    ) {
        self.rules = rules
        self.crossings = crossings
        self.unwatchedAlertNotesById = unwatchedAlertNotesById
        self.silentSummaryNotification = silentSummaryNotification
    }
}

// MARK: - MissedAlertScanner

/// Scans 1-minute historical bars over a closed-app or sleep gap for active price and day-move alerts (`PLAN.md` T06, `ALERTS.md` §5 & §7).
public enum MissedAlertScanner: Sendable {
    /// Scans `(closedAt, openedAt]` using `oneMinuteBarsBySymbol` and produces one silent summary entry while preserving every alert's state (`ALERTS.md` §5).
    public static func scanClosedGap(
        rules: [AlertRule],
        closedAt: Date,
        openedAt: Date,
        oneMinuteBarsBySymbol: [String: [Bar]],
        previousCloseBySymbolAndTradeDate: [String: [TradeDate: Double]] = [:],
        schedule: SessionSchedule = .usEquities,
        isEnabled: Bool = true,
        positionsById: [String: Position] = [:],
        toldUntil: [String: Date] = [:],
        dailyBarsBySymbol: [String: [Bar]] = [:],
        present: [String: AlertRule] = [:],
        now: Date? = nil
    ) -> MissedAlertScanResult {
        guard isEnabled, openedAt > closedAt else {
            return MissedAlertScanResult(
                rules: rules,
                crossings: [],
                unwatchedAlertNotesById: [:],
                silentSummaryNotification: nil
            )
        }

        return performGapScan(
            rules: rules,
            from: closedAt,
            to: openedAt,
            oneMinuteBarsBySymbol: oneMinuteBarsBySymbol,
            previousCloseBySymbolAndTradeDate: previousCloseBySymbolAndTradeDate,
            schedule: schedule,
            why: .closed,
            positionsById: positionsById,
            toldUntil: toldUntil,
            dailyBarsBySymbol: dailyBarsBySymbol,
            present: present,
            now: now
        )
    }

    /// What alerts on the positions of an account missed while Keel was signed in to another one (`A74`).
    public static func scanAwayGap(
        rules: [AlertRule],
        leftAt: Date,
        backAt: Date,
        oneMinuteBarsBySymbol: [String: [Bar]],
        previousCloseBySymbolAndTradeDate: [String: [TradeDate: Double]] = [:],
        schedule: SessionSchedule = .usEquities,
        positionsById: [String: Position] = [:],
        toldUntil: [String: Date] = [:],
        dailyBarsBySymbol: [String: [Bar]] = [:],
        present: [String: AlertRule] = [:],
        now: Date? = nil
    ) -> MissedAlertScanResult {
        guard backAt > leftAt else {
            return MissedAlertScanResult(rules: rules, crossings: [], unwatchedAlertNotesById: [:], silentSummaryNotification: nil)
        }
        return performGapScan(
            rules: rules,
            from: leftAt,
            to: backAt,
            oneMinuteBarsBySymbol: oneMinuteBarsBySymbol,
            previousCloseBySymbolAndTradeDate: previousCloseBySymbolAndTradeDate,
            schedule: schedule,
            why: .away,
            positionsById: positionsById,
            toldUntil: toldUntil,
            dailyBarsBySymbol: dailyBarsBySymbol,
            present: present,
            now: now
        )
    }

    /// Scans transient crossings that came and went inside a connection outage `(lostAt, restoredAt]` (`ALERTS.md` §5).
    public static func scanOutageGap(
        rules: [AlertRule],
        lostAt: Date,
        restoredAt: Date,
        oneMinuteBarsBySymbol: [String: [Bar]],
        previousCloseBySymbolAndTradeDate: [String: [TradeDate: Double]] = [:],
        schedule: SessionSchedule = .usEquities,
        positionsById: [String: Position] = [:],
        toldUntil: [String: Date] = [:],
        dailyBarsBySymbol: [String: [Bar]] = [:],
        present: [String: AlertRule] = [:],
        now: Date? = nil
    ) -> MissedAlertScanResult {
        guard restoredAt > lostAt else {
            return MissedAlertScanResult(
                rules: rules,
                crossings: [],
                unwatchedAlertNotesById: [:],
                silentSummaryNotification: nil
            )
        }

        return performGapScan(
            rules: rules,
            from: lostAt,
            to: restoredAt,
            oneMinuteBarsBySymbol: oneMinuteBarsBySymbol,
            previousCloseBySymbolAndTradeDate: previousCloseBySymbolAndTradeDate,
            schedule: schedule,
            why: .outage,
            positionsById: positionsById,
            toldUntil: toldUntil,
            dailyBarsBySymbol: dailyBarsBySymbol,
            present: present,
            now: now
        )
    }

    /// Formats a gap interval (`"Thu 8:12 PM to Fri 7:40 AM"`, `"1:40 to 1:52 PM"`, or `"11:50 AM to 12:10 PM"`).
    public static func formatGapWindow(from start: Date, to end: Date) -> String {
        let w0 = EasternWallTime(date: start)
        let w1 = EasternWallTime(date: end)
        if w0.calendarDate == w1.calendarDate {
            let t0 = w0.timeLabel
            let t1 = w1.timeLabel
            let mer0 = (w0.minuteOfDay < 720) ? " AM" : " PM"
            let mer1 = (w1.minuteOfDay < 720) ? " AM" : " PM"
            if mer0 == mer1 && t0.hasSuffix(mer0) {
                let stripped0 = String(t0.dropLast(mer0.count))
                return "\(stripped0) to \(t1)"
            }
            return "\(t0) to \(t1)"
        }
        let (day0, day1) = (w0.calendarDate, w1.calendarDate)
        // After a week the weekday alone says another day (`A121`).
        let isLong = day1.calendarDays(from: day0) >= 7
        return "\(isLong ? day0.shortLabel : day0.weekday.shortName) \(w0.timeLabel) to \(isLong ? day1.shortLabel : day1.weekday.shortName) \(w1.timeLabel)"
    }

    /// Whether missed alerts of this kind are searched in one-minute bars.
    public static func readsBars(of kind: AlertKindId) -> Bool {
        isScannableFromOneMinuteBars(kind)
    }

    /// Whether the level of this kind is made from the close of the day before.
    public static func needsPreviousClose(_ kind: AlertKindId) -> Bool {
        [.upMoreThanPct, .downMoreThanPct, .crossesPreviousClose, .losesMoreThanToday].contains(kind)
    }

    // MARK: - Internal Scan Engine

    private static func performGapScan(
        rules: [AlertRule],
        from start: Date,
        to end: Date,
        oneMinuteBarsBySymbol: [String: [Bar]],
        previousCloseBySymbolAndTradeDate: [String: [TradeDate: Double]],
        schedule: SessionSchedule,
        why: Gap,
        positionsById: [String: Position],
        toldUntil: [String: Date],
        dailyBarsBySymbol: [String: [Bar]],
        present: [String: AlertRule],
        now: Date?
    ) -> MissedAlertScanResult {
        var updatedRules = rules
        var crossings: [MissedAlertCrossing] = []
        var unwatchedNotes: [String: String] = [:]
        var soundsNow: Set<String> = []
        var awaited: [MissedAlertCrossing] = []
        var (undecided, standing) = (Set<String>(), Set<String>())

        for idx in updatedRules.indices {
            let rule = updatedRules[idx]
            guard rule.isEnabled else { continue }

            if rule.condition.kind == .reminderAtTime {
                if let missed = missedReminder(rule, from: start, to: end, schedule: schedule) {
                    crossings.append(missed)
                    updatedRules[idx] = rule.copying(missedWhileClosedSummary: .some(missed.descriptionClause))
                }
                continue
            }

            guard isScannableFromOneMinuteBars(rule.condition.kind),
                  let sym = rule.subject.underlyingSymbol else {
                unwatchedNotes[rule.id] = "Not watched while Keel was closed."
                continue
            }

            let rawBars = (oneMinuteBarsBySymbol[sym] ?? []).sorted { $0.timestamp < $1.timestamp }
            let ruleSchedule = Self.schedule(of: rule, else: schedule)

            let previousCloses = previousCloseBySymbolAndTradeDate[sym] ?? [:]
            let position = rule.subject.position.map { positionsById[$0.id] ?? $0 }
            // Every candle that ends after the start of the gap. The first of them can hold minutes that the alert has seen.
            let minuteBars = rawBars.filter { $0.timestamp.addingTimeInterval(barSeconds) > start && $0.timestamp <= end }
            // Of a stretch longer than the one-minute candles that were asked for, the part before them is looked through by days (`A107`).
            let dayBars = days(of: dailyBarsBySymbol[sym] ?? [], from: start, to: end, before: rawBars.first?.timestamp, schedule: ruleSchedule)
            let gapBars = dayBars + minuteBars
            guard !gapBars.isEmpty else { continue }
            let baselinePrice = lastPrice(
                before: start, seenBy: rule, bars: rawBars, day: ruleSchedule.tradeDate(at: start), previousCloses: previousCloses, position: position
            )
            let broken = BrokenBar(rule: rule, first: gapBars[0], gapStart: start, told: toldUntil[rule.id])

            if let hit = findFirstCrossing(
                rule: rule,
                symbol: sym,
                gapBars: gapBars,
                dayCount: dayBars.count,
                broken: broken,
                end: end,
                initialPrice: baselinePrice,
                previousCloses: previousCloses,
                schedule: ruleSchedule,
                position: position
            ) {
                let isStanding = gapBars.last.map { last in
                    isPast(
                        rule, price: last.close, before: baselinePrice, day: ruleSchedule.tradeDate(at: last.timestamp),
                        previousCloses: previousCloses, position: position
                    )
                } ?? false
                // After an outage the alert's first live value sounds when it is still past its level (`ALERTS.md` section 5): what
                // sounds is not told as missed.
                switch (present[rule.id] ?? rule).crossing(inGapEndedAt: end, at: now ?? end, schedule: ruleSchedule) {
                case .sounded:
                    soundsNow.insert(rule.id)
                    continue
                case .canStillSound where isStanding:
                    soundsNow.insert(rule.id)
                    awaited.append(hit)
                    continue
                case .canStillSound: undecided.insert(rule.id)
                case .hasToBeTold: if isStanding { standing.insert(rule.id) }
                }
                crossings.append(hit)
                // Keep alert's active/repeat state unchanged, recording only the missed-crossing summary (`ALERTS.md` §5).
                updatedRules[idx] = rule.copying(
                    missedWhileClosedSummary: .some(hit.descriptionClause)
                )
            }
        }

        var result = MissedAlertScanResult(
            rules: updatedRules,
            crossings: crossings,
            unwatchedAlertNotesById: unwatchedNotes,
            silentSummaryNotification: summary(of: crossings, from: start, to: end, why: why)
        )
        (result.soundsNow, result.awaited, result.undecided, result.standing) = (soundsNow, awaited, undecided, standing)
        return result
    }

    /// The candles of whole days between the start of the gap and the first one-minute candle. IBKR's days have the regular session only.
    private static func days(of daily: [Bar], from start: Date, to end: Date, before firstMinute: Date?, schedule: SessionSchedule) -> [Bar] {
        guard !daily.isEmpty else { return [] }
        let startDay = schedule.tradeDate(at: start), limit = firstMinute.map(schedule.tradeDate(at:)) ?? schedule.tradeDate(at: end)
        return daily.sorted { $0.timestamp < $1.timestamp }.filter { bar in
            let day = TradeDate(easternCalendarDateOf: bar.timestamp)
            guard day >= startDay, day < limit else { return false }
            return day > startDay || schedule.session(at: start) != .after
        }
    }

    // MARK: - The Minute in Which the Gap Begins (`A99`)

    private static let barSeconds: TimeInterval = 60

    /// The candle in which the gap begins. IB gives it whole, and nobody can tell what in it came before the gap and what after.
    private struct BrokenBar {
        let start: Date
        /// Whether its high and its low say something: the alert watched its first part, and nothing of it is told yet.
        let isWhole: Bool

        init?(rule: AlertRule, first: Bar, gapStart: Date, told: Date?) {
            guard first.timestamp < gapStart else { return nil }
            start = first.timestamp
            func isInside(_ date: Date) -> Bool { date >= first.timestamp && date <= gapStart }
            let hasCrossed = rule.sounds.contains { isInside($0.timestamp) } || rule.marks.contains { isInside($0.timestamp) }
            isWhole = rule.createdAt <= first.timestamp && rule.isArmed && !hasCrossed && (told ?? .distantPast) < first.timestamp
        }
    }

    /// The price from which the search starts: the last value that the alert saw. A value that the candles around the start do not know
    /// is an old one, of an alert that had no line; then it is the last candle that ended before the gap.
    private static func lastPrice(
        before start: Date, seenBy rule: AlertRule, bars: [Bar], day: TradeDate, previousCloses: [TradeDate: Double], position: Position?
    ) -> Double? {
        let ended = bars.last { $0.timestamp.addingTimeInterval(barSeconds) <= start }
        // The value of an alert on an option's own price has nothing to do with the candles of its stock.
        guard rule.subject.category != .option || !rule.condition.kind.watchesOptionContract else { return ended?.close }
        let seen = rule.lastEvaluatedValue.flatMap { price(ofValue: $0, rule: rule, day: day, previousCloses: previousCloses, position: position) }
        guard let seen else { return ended?.close }
        let around = [ended, bars.last { $0.timestamp < start }].compactMap(\.self)
        guard let low = around.map(\.low).min(), let high = around.map(\.high).max() else { return seen }
        let slack = max(0.02, high * 0.0005)
        return seen >= low - slack && seen <= high + slack ? seen : ended?.close ?? seen
    }

    /// The price behind the value of an alert: some kinds are measured in percent or in dollars of a position.
    private static func price(
        ofValue value: Double, rule: AlertRule, day: TradeDate, previousCloses: [TradeDate: Double], position: Position?
    ) -> Double? {
        let close = previousCloses[day] ?? position?.previousClose ?? rule.condition.capturedReferencePrice
        let scale = position.map { Double($0.quantity) * Double(max(1, $0.multiplier)) } ?? 0
        switch rule.condition.kind {
        case .upMoreThanPct: return close.map { $0 * (1 + value / 100) }
        case .downMoreThanPct: return close.map { $0 * (1 - value / 100) }
        case .positionPnLAbove, .positionPnLBelow: return scale == 0 ? nil : position.map { $0.averagePrice + value / scale }
        case .losesMoreThanToday: return nil
        default: return value
        }
    }

    /// Whether the price at the end of the gap is on the other side of the level than the one before it.
    private static func isPast(
        _ rule: AlertRule, price: Double, before: Double?, day: TradeDate, previousCloses: [TradeDate: Double], position: Position?
    ) -> Bool {
        guard let end = evaluateScalar(
            rule: rule, price: price, prevPrice: nil, initialPrice: before, tradeDate: day, previousCloses: previousCloses, position: position
        ) else { return false }
        if case .crossed(let level) = end.phrase { return before.map { ($0 >= level) != (price >= level) } ?? false }
        return end.met
    }

    /// The last time in the gap that a reminder was due and could not sound (`PLAN.md` A37, 6; A162 trade-date resolution).
    private static func missedReminder(_ rule: AlertRule, from start: Date, to end: Date, schedule: SessionSchedule) -> MissedAlertCrossing? {
        let spec = AlertReminderSpec.parse(rule.condition.parameters.choice(for: .value))
        guard !spec.isUnknown else { return nil }
        let grace = Double(AlertReminderTiming.graceMinutes * 60)
        var td = schedule.tradeDate(at: end)
        let stopBefore = schedule.previousTradingDay(before: schedule.tradeDate(at: start))
        while td >= stopBefore {
            if let due = spec.dueDate(on: td, schedule: schedule),
               rule.lastFiredReminderTradeDate != td,
               !rule.isQuietForToday(on: td),
               due > start,
               due > rule.createdAt,
               due.addingTimeInterval(grace) <= end {
                let dueWall = EasternWallTime(date: due)
                let name = rule.subject.underlyingSymbol ?? rule.subject.title
                return MissedAlertCrossing(
                    alertId: rule.id,
                    symbol: name,
                    timestamp: due,
                    tradeDate: td,
                    minuteOfDayET: dueWall.minuteOfDay,
                    crossingPrice: 0,
                    descriptionClause: "the \(name) reminder of \(KeelFormat.timeOfDay(minute: dueWall.minuteOfDay)) was due"
                )
            }
            td = schedule.previousTradingDay(before: td)
        }
        return nil
    }

    private static func isScannableFromOneMinuteBars(_ kind: AlertKindId) -> Bool {
        switch kind {
        case .risesAbove,
             .fallsBelow,
             .entersRange,
             .upMoreThanPct,
             .downMoreThanPct,
             .crossesPreviousClose,
             .backToMyCost,
             .positionPnLAbove,
             .positionPnLBelow,
             .nearMyStop,
             .losesMoreThanToday,
             .stockNearStrike,
             .stockCrossesBreakeven:
            return true
        default:
            return false
        }
    }

    private static func findFirstCrossing(
        rule: AlertRule,
        symbol: String,
        gapBars: [Bar],
        dayCount: Int,
        broken: BrokenBar?,
        end: Date,
        initialPrice: Double?,
        previousCloses: [TradeDate: Double],
        schedule: SessionSchedule,
        position: Position?
    ) -> MissedAlertCrossing? {
        let resetsDaily = (rule.condition.kind == .upMoreThanPct
            || rule.condition.kind == .downMoreThanPct
            || rule.condition.kind == .losesMoreThanToday)
        var wasNotMetConfirmed = false
        var currentScanTD: TradeDate? = nil
        var lastPrice = initialPrice
        var hit: MissedAlertCrossing?

        for (index, bar) in gapBars.enumerated() {
            let isDay = index < dayCount
            let wall = EasternWallTime(date: bar.timestamp)
            let session = isDay ? .regular : bar.session.flatMap(SessionKind.init(rawValue:)) ?? ruleScheduleOrDefault(schedule, bar: bar)
            let td = isDay ? wall.calendarDate : schedule.tradeDate(wallTime: wall)
            if resetsDaily && currentScanTD != nil && td != currentScanTD {
                wasNotMetConfirmed = false
            }
            currentScanTD = td
            let inHours = rule.hours.covers(
                session,
                subject: rule.subject,
                conditionKind: rule.condition.kind,
                schedule: schedule
            ) && !rule.isQuietForToday(on: td) && !(rule.repeatRule == .onceADay && !rule.sounds(on: td).isEmpty)
            var points = (bar.close >= bar.open)
                ? [bar.open, bar.low, bar.high, bar.close]
                : [bar.open, bar.high, bar.low, bar.close]

            if let seed = lastPrice, !wasNotMetConfirmed {
                if let evalSeed = evaluateScalar(
                    rule: rule,
                    price: seed,
                    prevPrice: nil,
                    initialPrice: initialPrice,
                    tradeDate: td,
                    previousCloses: previousCloses,
                    position: position
                ),
                   !evalSeed.met {
                    wasNotMetConfirmed = true
                }
            }

            // In the minute in which the gap begins the way starts at what the alert saw last, not at the open. Its high and low count
            // only for an alert that was not past its level then: otherwise they are the ones it has sounded for.
            if let broken, broken.start == bar.timestamp { points = broken.isWhole && wasNotMetConfirmed ? Array(points.dropFirst()) : [bar.close] }

            for p in points {
                guard let eval = evaluateScalar(
                    rule: rule,
                    price: p,
                    prevPrice: lastPrice,
                    initialPrice: initialPrice,
                    tradeDate: td,
                    previousCloses: previousCloses,
                    position: position
                ) else {
                    lastPrice = p
                    continue
                }
                if !eval.met {
                    wasNotMetConfirmed = true
                } else if wasNotMetConfirmed && !inHours {
                    // Outside its hours nothing would have sounded, and the hours that follow bring no stale crossing.
                    wasNotMetConfirmed = false
                } else if wasNotMetConfirmed, hit == nil {
                    let timeStr = MissedSentences.time(wall, inGapEndedAt: end)
                    let level = eval.level(comingFrom: lastPrice)
                    let what = MissedSentences.ownWords(of: rule, symbol: symbol, level: level) ?? "\(symbol) \(eval.verbPhrase(of: rule.subject))"
                    let clause = "\(what) \(isDay ? "on \(td.shortLabel)" : "at about \(timeStr)")"
                    hit = MissedAlertCrossing(
                        alertId: rule.id,
                        symbol: symbol,
                        timestamp: bar.timestamp,
                        tradeDate: td,
                        minuteOfDayET: wall.minuteOfDay,
                        crossingPrice: level,
                        descriptionClause: clause
                    )
                }
                lastPrice = p
            }
        }
        return hit
    }

    private static func ruleScheduleOrDefault(_ schedule: SessionSchedule, bar: Bar) -> SessionKind {
        schedule.session(wallTime: EasternWallTime(date: bar.timestamp))
    }

    private struct ScalarCheck {
        enum Phrase {
            case roseAbove(Double)
            case fellBelow(Double)
            case enteredRange(Double, Double)
            case crossed(Double)
            case movedPct(up: Bool, pct: Double)
        }

        let met: Bool
        let displayLevel: Double
        let phrase: Phrase

        /// The price that was crossed: of a range the end it came in by.
        func level(comingFrom before: Double?) -> Double {
            guard case .enteredRange(let lo, let hi) = phrase else { return displayLevel }
            return before.map { $0 > hi } ?? false ? hi : lo
        }

        func verbPhrase(of subject: AlertSubject) -> String {
            switch phrase {
            case .roseAbove(let lvl):
                return "rose above \(subject.priceText(lvl))"
            case .fellBelow(let lvl):
                return "fell below \(subject.priceText(lvl))"
            case .enteredRange(let lo, let hi):
                return "entered \(subject.priceText(lo)) to \(subject.priceText(hi))"
            case .crossed(let lvl):
                return "crossed \(subject.priceText(lvl))"
            case .movedPct(let up, let pct):
                return "was \(up ? "up" : "down") more than \(KeelFormat.decimal(pct, decimals: 1))%"
            }
        }
    }

    private static func evaluateScalar(
        rule: AlertRule,
        price: Double,
        prevPrice: Double?,
        initialPrice: Double?,
        tradeDate: TradeDate,
        previousCloses: [TradeDate: Double],
        position: Position?
    ) -> ScalarCheck? {
        let v = rule.condition.parameters
        let minTick = rule.subject.minTick
        switch rule.condition.kind {
        case .risesAbove:
            guard let lvl = v.number(for: .value) else { return nil }
            return ScalarCheck(met: price >= lvl, displayLevel: lvl, phrase: .roseAbove(lvl))

        case .fallsBelow:
            guard let lvl = v.number(for: .value) else { return nil }
            return ScalarCheck(met: price <= lvl, displayLevel: lvl, phrase: .fellBelow(lvl))

        case .entersRange:
            guard let a = v.number(for: .low), let b = v.number(for: .high) else { return nil }
            let lo = min(a, b)
            let hi = max(a, b)
            let inside = (price >= lo && price <= hi)
            let gapped = prevPrice.map { ($0 < lo && price > hi) || ($0 > hi && price < lo) } ?? false
            return ScalarCheck(met: inside || gapped, displayLevel: (lo + hi) / 2.0, phrase: .enteredRange(lo, hi))

        case .upMoreThanPct, .downMoreThanPct:
            let up = (rule.condition.kind == .upMoreThanPct)
            guard let prevClose = previousCloses[tradeDate] ?? position?.previousClose ?? rule.condition.capturedReferencePrice,
                  prevClose > 0,
                  let pct = v.number(for: .value) else { return nil }
            let level = up ? prevClose * (1.0 + pct / 100.0) : prevClose * (1.0 - pct / 100.0)
            let met = up ? (price >= level) : (price <= level)
            return ScalarCheck(met: met, displayLevel: level, phrase: .movedPct(up: up, pct: pct))

        case .crossesPreviousClose, .stockCrossesBreakeven:
            let lvl: Double?
            if rule.condition.kind == .stockCrossesBreakeven {
                lvl = rule.condition.capturedReferencePrice ?? rule.chartLevelPrice
            } else {
                lvl = previousCloses[tradeDate] ?? rule.condition.capturedReferencePrice ?? rule.chartLevelPrice
            }
            guard let lvl else { return nil }
            guard let prevPrice else {
                return ScalarCheck(met: false, displayLevel: lvl, phrase: .crossed(lvl))
            }
            let crossed = (prevPrice < lvl && price >= lvl) || (prevPrice > lvl && price <= lvl)
            return ScalarCheck(met: crossed, displayLevel: lvl, phrase: .crossed(lvl))

        case .backToMyCost:
            guard let cost = position?.averagePrice ?? rule.condition.capturedReferencePrice ?? rule.chartLevelPrice else {
                return nil
            }
            let baseline = initialPrice ?? prevPrice ?? price
            let up = baseline < cost
            return ScalarCheck(
                met: up ? (price >= cost) : (price <= cost),
                displayLevel: cost,
                phrase: up ? .roseAbove(cost) : .fellBelow(cost)
            )

        case .positionPnLAbove, .positionPnLBelow:
            let above = (rule.condition.kind == .positionPnLAbove)
            let isLong: Bool
            let lvl: Double?
            if let pos = position, pos.quantity != 0, let target = v.number(for: .value) {
                isLong = pos.quantity > 0
                let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
                lvl = AlertKindCatalog.snapToTick(pos.averagePrice + target / scale, minTick: minTick)
            } else {
                isLong = (position?.quantity ?? 1) > 0
                lvl = rule.chartLevelPrice
            }
            guard let lvl else { return nil }
            let up = above ? isLong : !isLong
            return ScalarCheck(
                met: up ? (price >= lvl) : (price <= lvl),
                displayLevel: lvl,
                phrase: up ? .roseAbove(lvl) : .fellBelow(lvl)
            )

        case .nearMyStop:
            let isShort = (position?.quantity ?? 1) < 0
            let lvl: Double?
            if let stop = rule.condition.capturedReferencePrice, let pct = v.number(for: .value) {
                let raw = isShort ? stop * (1.0 - pct / 100.0) : stop * (1.0 + pct / 100.0)
                lvl = AlertKindCatalog.snapToTick(raw, minTick: minTick)
            } else {
                lvl = rule.chartLevelPrice
            }
            guard let lvl else { return nil }
            return ScalarCheck(
                met: isShort ? (price >= lvl) : (price <= lvl),
                displayLevel: lvl,
                phrase: isShort ? .roseAbove(lvl) : .fellBelow(lvl)
            )

        case .losesMoreThanToday:
            let isShort = (position?.quantity ?? 1) < 0
            let lvl: Double?
            if let pos = position,
               pos.quantity != 0,
               let loss = v.number(for: .value),
               let prevClose = previousCloses[tradeDate] ?? pos.previousClose ?? rule.condition.capturedReferencePrice {
                let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
                lvl = AlertKindCatalog.snapToTick(prevClose - abs(loss) / scale, minTick: minTick)
            } else {
                lvl = rule.chartLevelPrice
            }
            guard let lvl else { return nil }
            return ScalarCheck(
                met: isShort ? (price >= lvl) : (price <= lvl),
                displayLevel: lvl,
                phrase: isShort ? .roseAbove(lvl) : .fellBelow(lvl)
            )

        case .stockNearStrike:
            guard let strike = rule.subject.contract?.option?.strike,
                  let pct = v.number(for: .value) else { return nil }
            let band = strike * (pct / 100.0)
            let lo = AlertKindCatalog.snapToTick(strike - band, minTick: minTick)
            let hi = AlertKindCatalog.snapToTick(strike + band, minTick: minTick)
            let inside = (price >= lo - 1e-9 && price <= hi + 1e-9)
            let gapped = prevPrice.map { ($0 < lo && price > hi) || ($0 > hi && price < lo) } ?? false
            let ref = prevPrice ?? initialPrice ?? price
            if ref > hi {
                return ScalarCheck(met: inside || gapped, displayLevel: hi, phrase: .fellBelow(hi))
            } else {
                return ScalarCheck(met: inside || gapped, displayLevel: lo, phrase: .roseAbove(lo))
            }

        default:
            return nil
        }
    }
}

extension AlertRule {
    /// This alert with the value that `old`, its state from before a gap, saw last, and armed as that one was.
    public func seeingAgain(what old: AlertRule) -> AlertRule {
        copying(isArmed: old.isArmed, lastEvaluatedValue: .some(old.lastEvaluatedValue))
    }
}
