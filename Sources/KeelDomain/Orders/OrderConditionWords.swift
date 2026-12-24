import Foundation

/// What the words for a condition are made of (`A88`). Keel writes price conditions only; the other kinds come with orders of other
/// programs and are told by their kind.
extension OrderConditionSpec {
    /// The number of the condition in its own unit: a price, `+2.00%`, `1,000,000` or `30%`; a dash when IBKR named none.
    public var valueLabel: String {
        guard let threshold, threshold.isFinite else { return KeelFormat.emDash }
        return switch kind {
        case .price: KeelFormat.price(threshold)
        case .percent: KeelFormat.percent(threshold)
        case .volume: KeelFormat.decimal(threshold, decimals: 0)
        case .margin: KeelFormat.percent(threshold, decimals: threshold == threshold.rounded() ? 0 : 2, signed: false)
        case .time: KeelFormat.emDash
        }
    }

    /// The moment of a time condition on the clock of the exchange: `"20261222 10:00:00 US/Eastern"` as IBKR sends it, or a time of
    /// day such as `"3:30 PM"`, which has no day. `nil` for another kind and for a text that is no time.
    public var watchedTime: (day: TradeDate?, minute: Int)? {
        guard kind == .time, let text = timeString?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        guard let day = TradeDate(yyyymmdd: String(text.prefix(8))) else { return TypedTime.minuteOfDay(text).map { (nil, $0) } }
        let rest = text.dropFirst(8)
        let parts = rest.drop { $0 == " " || $0 == "-" }.split(separator: " ", omittingEmptySubsequences: true)
        let numbers = parts.first?.split(separator: ":").compactMap { Int($0) } ?? []
        guard numbers.count >= 2, (0..<24).contains(numbers[0]), (0..<60).contains(numbers[1]) else { return nil }
        let minute = numbers[0] * 60 + numbers[1]
        let name = parts.count > 1 ? parts[1...].joined(separator: " ") : (rest.hasPrefix("-") ? "UTC" : "US/Eastern")
        if ["US/Eastern", "America/New_York", "EST", "EDT"].contains(name) { return (day, minute) }
        var calendar = Calendar(identifier: .gregorian)
        guard let zone = TimeZone(identifier: name) ?? TimeZone(abbreviation: name) else { return nil }
        calendar.timeZone = zone
        let moment = DateComponents(year: day.year, month: day.month, day: day.day, hour: minute / 60, minute: minute % 60)
        guard let date = calendar.date(from: moment) else { return nil }
        let wall = EasternWallTime(date: date)
        return (wall.calendarDate, wall.minuteOfDay)
    }

    /// The condition in English: `"SPY is above 615.00"`, `"the volume of SPY is above 1,000,000"`, `"the time is after 10:00 AM ET on
    /// Dec 22"`. A price that cancels an order `"rises above"` its level.
    func words(isCancel: Bool) -> String {
        let isAbove = `operator` == .above
        let name = symbol ?? "another symbol"
        let what: String
        switch kind {
        case .price where isCancel: return "\(name) \(isAbove ? "rises above" : "falls below") \(valueLabel)"
        case .time:
            let time = watchedTime.map { time in
                KeelFormat.timeOfDay(minute: time.minute) + " ET" + (time.day.map { " on \($0.shortLabel)" } ?? "")
            }
            return "the time is \(isAbove ? "after" : "before") \(time ?? KeelFormat.emDash)"
        case .price: what = name
        case .percent: what = "the change of \(name)"
        case .volume: what = "the volume of \(name)"
        case .margin: what = "the margin cushion"
        }
        return "\(what) is \(isAbove ? "above" : "below") \(valueLabel)"
    }

    /// What an order waits for that this condition holds back: `"SPY above 615.00"`, `"the volume of SPY above 1,000,000"`,
    /// `"10:00 AM ET on Dec 22"`.
    var awaited: String {
        let isAbove = `operator` == .above
        guard kind == .time else { return words(isCancel: false).replacingOccurrences(of: isAbove ? " is above " : " is below ", with: isAbove ? " above " : " below ") }
        let time = watchedTime.map { KeelFormat.timeOfDay(minute: $0.minute) + " ET" + ($0.day.map { " on \($0.shortLabel)" } ?? "") } ?? "its time"
        return isAbove ? time : "a time before \(time)"
    }
}

extension OrderDescriber {
    /// What holds an order back until it happens, `"SPY above 620.00 and 2:30 PM ET"`: the conditions that send it, and a time that is
    /// still to come (`REH-O22`). `nil` when nothing does.
    static func awaited(conditions: [OrderConditionSpec], cancelOrder: Bool, goodAfterTime: String?, now: Date) -> String? {
        let time = goodAfterTime.flatMap { raw in
            TypedTime.moment(of: raw, now: now).flatMap { $0 > now ? KeelFormat.timeOfDay(minute: EasternWallTime(date: $0).minuteOfDay) + " ET" : nil }
        }
        let conditions = cancelOrder ? [] : conditions
        let words = conditions.enumerated().reduce("") { text, part in
            part.offset == 0 ? part.element.awaited
                : text + (conditions[part.offset - 1].conjunctionIsAnd ? " and " : " or ") + part.element.awaited
        }
        let hasAlternatives = conditions.dropLast().contains { !$0.conjunctionIsAnd }
        let parts = [words, time ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: hasAlternatives ? ", and " : " and ")
    }

    /// `awaited(conditions:cancelOrder:goodAfterTime:now:)` of a draft.
    static func awaited(by draft: OrderDraft, now: Date) -> String? {
        let (conditions, isCancel) = draft.allConditions
        return awaited(conditions: conditions, cancelOrder: isCancel, goodAfterTime: draft.goodAfterTime, now: now)
    }

    /// `awaited(conditions:cancelOrder:goodAfterTime:now:)` of an order.
    static func awaited(by order: Order, now: Date) -> String? {
        awaited(conditions: order.conditions, cancelOrder: order.conditionsCancelOrder, goodAfterTime: order.goodAfterTime, now: now)
    }
}
