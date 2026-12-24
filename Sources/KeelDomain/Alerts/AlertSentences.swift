import Foundation

/// Sentences about an alert that has sounded or cannot sound now (`A103`). English, as everything the engine writes;
/// `EngineText` reads them back for the other language.
enum AlertSentences {
    /// Kinds that sound for an event: what happened stands in their sentence, and there is no value it happened at.
    static func isEvent(_ kind: AlertKindId) -> Bool { [.newHeadline, .haltedOrResumed, .reminderAtTime].contains(kind) }

    /// `"10:45 AM"`, and with its day when that is not the running one: `"Tue 10:45 AM"`, `"Dec 15 10:45 AM"` after a week.
    static func time(of sound: AlertSoundRecord, now: Date) -> String {
        let day = EasternWallTime(date: sound.timestamp).calendarDate, today = EasternWallTime(date: now).calendarDate
        guard day != today else { return sound.timeLabelET }
        let isThisWeek = (1...6).contains(today.calendarDays(from: day))
        return "\(isThisWeek ? day.weekday.shortName : day.shortLabel) \(sound.timeLabelET)"
    }

    /// `" at 185.02"`, or nothing for an event.
    static func atValue(_ sound: AlertSoundRecord, of kind: AlertKindId) -> String {
        sound.formattedValue.isEmpty || isEvent(kind) ? "" : " at \(sound.formattedValue)"
    }

    /// `"NVDA is above 188.50 now. Sounds after a dip to 188.40 and a new rise."`
    static func beyondNow(_ symbol: String, level: Double, decimals: Int, isUp: Bool, dipPhrase: String) -> String {
        let value = KeelFormat.decimal(level, decimals: decimals)
        return isUp ? "\(symbol) is above \(value) now. Sounds after \(dipPhrase) and a new rise."
            : "\(symbol) is below \(value) now. Sounds after \(dipPhrase) and a new fall."
    }

    /// `"NVDA passed through 178.00 to 180.00"` when the price was on one side of the range and then on the other.
    static func passedThrough(_ rule: AlertRule, value: Double?) -> String? {
        guard rule.condition.kind == .entersRange, let value, let symbol = rule.subject.underlyingSymbol,
              let one = rule.condition.parameters.number(for: .low), let other = rule.condition.parameters.number(for: .high),
              value < min(one, other) || value > max(one, other) else { return nil }
        let decimals = rule.subject.priceDecimals
        return "\(symbol) passed through \(KeelFormat.decimal(min(one, other), decimals: decimals)) to \(KeelFormat.decimal(max(one, other), decimals: decimals))"
    }

    /// The first sentence of an entry: `"185.02 at 1:53 PM ET. "`, a headline with its time, or what happened to the trading.
    static func whatHappened(_ sound: AlertSoundRecord, rule: AlertRule, moment: String) -> String {
        let value = sound.formattedValue, symbol = rule.subject.underlyingSymbol ?? ""
        switch rule.condition.kind {
        case .reminderAtTime: return "At \(moment). "
        case .newHeadline where !value.isEmpty: return "\(value) \u{00B7} \(moment). "
        case .haltedOrResumed where value == "Halted": return "Trading in \(symbol) was halted at \(moment). "
        case .haltedOrResumed: return "Trading in \(symbol) resumed at \(moment). "
        default: return value.isEmpty ? "At \(moment). " : "\(value) at \(moment). "
        }
    }

    /// `"1:53 PM ET at 185.02"`, `"10:37 AM ET \u{00B7} Halted"`, `"3:45 PM ET"`.
    static func fact(of sound: AlertSoundRecord, kind: AlertKindId) -> String {
        let time = "\(sound.timeLabelET) ET", value = sound.formattedValue
        guard !value.isEmpty, kind != .reminderAtTime else { return time }
        return isEvent(kind) ? "\(time) \u{00B7} \(value)" : "\(time) at \(value)"
    }
}
