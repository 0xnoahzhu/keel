import Foundation

/// In which session an order works that is sent now (`HOURS-SPEC.md` §2): after the close, at the weekend and on the evening of a half
/// day it is that of another day, and every sentence about the order names it.
extension SessionSchedule {
    /// The trade date in which a day order with `choice` works when it is sent at `now`: the running one, or the next when its hours are over.
    public func workingDay(for choice: TradingHoursChoice, from now: Date) -> TradeDate {
        let day = tradeDate(at: now)
        guard choice != .earlyVenueOnly, isTradingDay(day),
              day.easternDate(minuteOfDay: choice.closingMinute(on: day, schedule: self)) <= now else { return day }
        return nextTradingDay(after: day)
    }

    /// Where a day order with `choice` begins on `day`: 9:30 AM, and 7:30 AM for some options. `nil` where it begins on the evening before.
    public func openingMinute(of choice: TradingHoursChoice, on day: TradeDate) -> Int? {
        let regular = regularOpenMinute(on: day) ?? defaultRegularOpenMinute
        if choice == .regular || profile == .regularHoursOnly { return regular }
        return profile == .extendedOptions ? preMarketOpenMinute(on: day) ?? regular : nil
    }
}

/// A day as the sentences about orders call it, seen from today.
public enum RelativeDay: Sendable, Hashable {
    case today
    case tomorrow
    case weekday(String)

    public init(_ day: TradeDate, seenFrom now: Date) {
        switch day.calendarDays(from: TradeDate(easternCalendarDateOf: now)) {
        case ...0: self = .today
        case 1: self = .tomorrow
        default: self = .weekday(day.weekday.fullName)
        }
    }
}

extension TimeInForce {
    /// The note of an order that works on `day`: a day order ends with the session of that day.
    public func note(workingOn day: TradeDate, seenFrom now: Date) -> String {
        guard self == .day else { return note }
        switch RelativeDay(day, seenFrom: now) {
        case .today: return note
        case .tomorrow: return "Cancelled at the end of tomorrow\u{2019}s session."
        case .weekday(let name): return "Cancelled at the end of the session on \(name)."
        }
    }
}

extension HoursSentences {
    /// The clause of `reviewHoursClause` for an order that is still to work at `now`. When its session is on another day it names the day:
    /// `"regular hours (tomorrow 9:30 AM to 4:00 PM ET)"`, `"extended hours (until Monday 8:00 PM ET)"`.
    public static func reviewHoursClause(
        choice: TradingHoursChoice, tif: TimeInForce = .day, workingFrom now: Date, schedule: SessionSchedule = .usEquities
    ) -> String {
        let day = schedule.workingDay(for: choice, from: now)
        let clause = reviewHoursClause(choice: choice, tif: tif, tradeDate: day, schedule: schedule)
        // The others have no end of a day in it.
        guard tif != .gtc, tif != .gtd, choice != .earlyVenueOnly else { return clause }
        // IBKR cancels these at once outside their hours: they do not wait for the next session.
        if tif == .ioc || tif == .fok { return day == schedule.tradeDate(at: now) ? clause : choice.reviewWords }
        let name: String
        switch RelativeDay(day, seenFrom: now) {
        case .today: return clause
        case .tomorrow: name = "tomorrow"
        case .weekday(let weekday): name = weekday
        }
        let end = KeelFormat.timeOfDay(minute: choice.closingMinute(on: day, schedule: schedule))
        if let start = schedule.openingMinute(of: choice, on: day) {
            return "\(choice.reviewWords) (\(name) \(KeelFormat.timeOfDay(minute: start)) to \(end) ET)"
        }
        // Stocks in extended hours begin on the evening before, and may work already.
        return name == "tomorrow"
            ? "\(choice.reviewWords) (until \(end) ET tomorrow)" : "\(choice.reviewWords) (until \(name) \(end) ET)"
    }
}
