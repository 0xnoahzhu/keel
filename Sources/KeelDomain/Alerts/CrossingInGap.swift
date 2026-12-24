import Foundation

/// What becomes of a crossing that the history shows for a stretch in which nobody watched (`PLAN.md` A107).
public enum CrossingInGap: Sendable, Hashable {
    /// The alert has sounded since: that tells it.
    case sounded
    /// The first price after the stretch decides: it sounds when it is still past the level.
    case canStillSound
    /// No price will sound for it any more: the entry has to say it.
    case hasToBeTold
}

extension AlertRule {
    /// The one place that decides whether a crossing in a stretch that ended at `end` is told by a sound or by the silent entry, for the alert
    /// as it is at `now`. After a sleep, a loss, both in either order, or another account the answer is the same: an alert that does not know
    /// its side any more takes it from the first price, without a sound.
    public func crossing(inGapEndedAt end: Date, at now: Date, schedule: SessionSchedule) -> CrossingInGap {
        if let lastSound, lastSound.timestamp >= end { return .sounded }
        guard AlertEvaluator.hasSide(condition.kind), watch.knowsSide, isArmed, let lostAt = watch.outageStart else { return .hasToBeTold }
        let day = schedule.tradeDate(at: now)
        guard !isQuietForToday(on: day), hours.covers(
            schedule.session(at: now), subject: subject, conditionKind: condition.kind, schedule: schedule
        ) else { return .hasToBeTold }
        // The level of a new trade date is another one, and the first price is only measured against that.
        if MissedAlertScanner.needsPreviousClose(condition.kind), (lastEvaluatedTradeDate ?? schedule.tradeDate(at: lostAt)) != day {
            return .hasToBeTold
        }
        return .canStillSound
    }
}

extension AlertEngineState {
    /// The entry has told that these stand past their level. Their next value takes the side, so that no sound tells it once more.
    public func crossingsWereTold(_ ids: Set<String>) -> AlertEngineState {
        guard !ids.isEmpty else { return self }
        var copy = self
        copy.rules = rules.map { ids.contains($0.id) && $0.watch.outageStart != nil ? $0.forgettingSide() : $0 }
        return copy
    }
}

extension MissedAlertScanner {
    /// Why nobody watched. The words are English, as every entry is kept.
    public enum Gap: String, Sendable, Hashable, Codable {
        case closed, outage, away

        var lead: String {
            switch self {
            case .closed: "While Keel was closed"
            case .outage: "While the connection was down"
            case .away: "While this account was not signed in"
            }
        }

        var idPrefix: String { "missed-\(rawValue)" }
    }

    /// The one silent entry about `crossings`.
    public static func summary(of crossings: [MissedAlertCrossing], from start: Date, to end: Date, why: Gap) -> NotificationItem? {
        guard let first = crossings.first else { return nil }
        let windowText = formatGapWindow(from: start, to: end)
        let body = "\(why.lead) (\(windowText)): \(crossings.map(\.descriptionClause).joined(separator: "; ")). Nothing sounded then."
        let isOne = crossings.count == 1
        return NotificationItem(
            id: "\(why.idPrefix)-\(Int(end.timeIntervalSince1970))",
            timestamp: end,
            kind: .priceAlert,
            symbol: isOne ? first.symbol : nil,
            title: isOne ? "\(why.lead): \(first.descriptionClause)" : "\(why.lead): \(crossings.count) alerts crossed",
            body: body,
            lead: body,
            destination: isOne ? "chart" : "notifications",
            actionLabel: isOne ? "Show \(first.symbol) Chart" : "",
            facts: [NotificationFact(label: "Gap", value: windowText)] + crossings.map { NotificationFact(label: $0.symbol, value: $0.descriptionClause) },
            needsAction: false,
            isUnread: true,
            // The little curve is of the day of the crossing, not of the one it was told on (`A121`).
            alertedLevel: isOne && first.crossingPrice > 0 ? AlertedLevel(price: first.crossingPrice, tradeDate: first.tradeDate) : nil
        )
    }

    /// An alert on a value of an option itself.
    private static func measuresOption(_ rule: AlertRule) -> Bool {
        rule.subject.category == .option && rule.condition.kind.watchesOptionContract
    }

    /// The hours that count for an alert: those of its own contract, when they are known.
    public static func schedule(of rule: AlertRule, else schedule: SessionSchedule = .usEquities) -> SessionSchedule {
        if measuresOption(rule) {
            if let contract = rule.subject.contract, contract.tradingHours != nil || contract.liquidHours != nil {
                return SessionSchedule.schedule(for: contract)
            }
            return schedule.profile != .usEquities ? schedule : .usOptions
        }
        if let contract = rule.subject.contract, contract.kind != .option, contract.tradingHours != nil || contract.liquidHours != nil {
            return SessionSchedule.schedule(for: contract)
        }
        return schedule
    }
}
